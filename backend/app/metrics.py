"""Optional private single-worker metrics with fixed, low-cardinality series."""

import os
from contextlib import asynccontextmanager

from prometheus_client import CollectorRegistry, Counter, Gauge, Histogram, start_http_server

registry = CollectorRegistry()
database = Gauge("pixelforge_database_ready", "Last database readiness result", registry=registry)
errors = Counter("pixelforge_api_errors", "Non-probe HTTP 5xx responses", registry=registry)
duration = Histogram(
    "pixelforge_api_seconds",
    "Time to response headers excluding health probes",
    registry=registry,
)


@asynccontextmanager
async def serve_metrics():
    """Bind a separate listener only when the monitoring overlay requests it."""
    if os.environ.get("PIXELFORGE_METRICS") != "true":
        yield
        return

    server, thread = start_http_server(9101, registry=registry)
    try:
        yield
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
