import asyncio
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

from app.factory import create_app
from limiter.usage_service import UsageService
from services.job import queue_service
from services.job.job_manager import JobManager


def test_offline_quota_is_never_a_fresh_allowance() -> None:
    with patch("limiter.usage_service.get_db_pool", return_value=None):
        client = TestClient(create_app())
        assert client.get("/usage").status_code == 503
        with pytest.raises(HTTPException) as exc:
            asyncio.run(UsageService.check_daily_limit("test", 3, "upscale"))
        assert exc.value.status_code == 503


def test_lost_connection_does_not_admit_work_or_leak_slots() -> None:
    pool = MagicMock()
    pool.acquire.return_value.__aenter__ = AsyncMock(
        side_effect=OSError("private connection detail")
    )
    with patch("limiter.usage_service.get_db_pool", return_value=pool):
        response = TestClient(create_app()).get("/usage")
        assert response.status_code == 503
        assert "private connection" not in response.text
        with pytest.raises(HTTPException) as exc:
            asyncio.run(JobManager.check_register_and_reserve("offline", "test", "upscale"))
        assert exc.value.status_code == 503
        assert "offline" not in queue_service._active_jobs
        assert queue_service._pending_jobs == 0


def test_concurrent_quota_admission() -> None:
    """Use only a disposable database with a unique caller."""
    import os
    from uuid import uuid4

    from database.db_pool import close_db_pool, init_db_pool

    if os.getenv("ENVIRONMENT") != "test" or not os.getenv("DATABASE_URL", "").endswith(
        "/pixelforge_test"
    ):
        pytest.skip("Requires the dedicated test database")

    async def compete() -> None:
        await init_db_pool()
        caller = str(uuid4())
        try:
            results = await asyncio.gather(
                *(UsageService.reserve_daily_limit(caller, 3, "upscale") for _ in range(10))
            )
            assert sum(results) == 3
            usage = await UsageService.get_usage_status(caller, 3, "upscale")
            assert usage["uses_remaining"] == 0
            assert usage["reset_timestamp"] is not None
        finally:
            await close_db_pool()

    asyncio.run(compete())
