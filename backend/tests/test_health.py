from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient

from app.factory import create_app


def test_health_endpoint_reports_api_availability() -> None:
    response = TestClient(create_app()).get("/")

    assert response.status_code == 200
    assert response.json() == {
        "status": "online",
        "message": "PixelForge API is running",
        "docs": "/api/docs",
    }


def test_readiness_tracks_pool_without_changing_liveness() -> None:
    client = TestClient(create_app())
    with patch("api.routes.ops.health.get_db_pool") as get_pool:
        get_pool.return_value = None
        assert client.get("/readyz").status_code == 503
        pool = AsyncMock()
        get_pool.return_value = pool
        assert client.get("/readyz").status_code == 204
        pool.execute.assert_awaited_once()
        pool.execute.side_effect = TimeoutError("private connection detail")
        failed = client.get("/readyz")
        assert failed.status_code == 503
        assert failed.content == b""
        assert client.get("/").status_code == 200
        assert "/readyz" not in client.get("/openapi.json").json()["paths"]
