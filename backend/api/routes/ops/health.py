"""Operational health endpoint for PixelForge."""

import asyncio

import asyncpg
from fastapi import APIRouter, Response

from app.metrics import database
from database.db_pool import get_db_pool

router = APIRouter(tags=["health"])


@router.get(
    "/",
    summary="API health check",
    description="Returns basic API availability information and the docs path.",
    response_description="API health status.",
)
async def root() -> dict:
    """Return basic API availability metadata."""
    return {
        "status": "online",
        "message": "PixelForge API is running",
        "docs": "/api/docs",
    }


@router.get("/readyz", include_in_schema=False)
async def readiness() -> Response:
    """Check the live pool without triggering quota fallback or exposing DB details."""
    pool = get_db_pool()
    if pool is None:
        database.set(0)
        return Response(status_code=503)
    try:
        async with asyncio.timeout(2):
            await pool.execute("SELECT 1 FROM ip_usage_hourly LIMIT 0")
    except (OSError, asyncpg.PostgresError, asyncpg.InterfaceError):
        database.set(0)
        return Response(status_code=503)
    database.set(1)
    return Response(status_code=204)
