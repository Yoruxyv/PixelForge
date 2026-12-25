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


def test_metrics_are_private_and_exclude_probe_traffic() -> None:
    from prometheus_client import generate_latest

    from app.metrics import registry

    client = TestClient(create_app())
    assert client.get("/metrics").status_code == 404
    count = registry.get_sample_value("pixelforge_api_seconds_count")
    errors = registry.get_sample_value("pixelforge_api_errors_total")
    assert count is not None and errors is not None
    with patch("limiter.usage_service.get_db_pool", return_value=None):
        assert client.get("/").status_code == 200
        assert client.get("/readyz").status_code == 503
        assert client.get("/usage?feature=upscale").status_code == 503

    assert registry.get_sample_value("pixelforge_api_seconds_count") == count + 1
    assert registry.get_sample_value("pixelforge_api_errors_total") == errors + 1
    assert registry.get_sample_value("pixelforge_database_ready") == 0
    output = generate_latest(registry)
    assert b"testclient" not in output
    assert b"upscale" not in output
