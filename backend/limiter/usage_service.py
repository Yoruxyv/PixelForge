"""Usage quota service for PixelForge features.

This service implements 24-hour feature usage accounting on top of
``UsageRepository``. Usage is tracked per ``client_ip:feature`` key so each AI
tool can have independent limits.

Quota reads and reservations fail closed while storage is unavailable.
"""

import asyncio
import logging
from contextlib import asynccontextmanager

import asyncpg
from fastapi import HTTPException

from core.config import settings
from database.db_pool import get_db_pool
from repository.usage_repo import UsageRepository
from utils.error import codes
from utils.error.responses import build_error_payload

logger = logging.getLogger(__name__)


WINDOW_HOURS = 24
WINDOW_MS = WINDOW_HOURS * 60 * 60 * 1000


@asynccontextmanager
async def _quota_connection():
    """Bound the whole operation, including pool acquisition and commit."""
    try:
        async with asyncio.timeout(4):
            pool = get_db_pool()
            if pool is None:
                raise ConnectionError("Usage pool unavailable")
            async with pool.acquire() as connection:
                yield connection
    except (OSError, asyncpg.PostgresError, asyncpg.InterfaceError) as exc:
        logger.warning("Quota storage unavailable (%s)", type(exc).__name__)
        raise HTTPException(
            status_code=503,
            detail=build_error_payload(codes.INTERNAL_ERROR, "Usage temporarily unavailable."),
        ) from exc


class UsageService:
    """Feature usage tracking and daily limit enforcement service."""

    @staticmethod
    def _get_feature_key(ip_address: str, feature: str) -> str:
        """Build the database usage key for a client and feature.

        Args:
            ip_address:
                Client identifier.
            feature:
                Feature name.

        Returns:
            str:
                Combined usage key.
        """
        return f"{ip_address}:{feature}"

    @classmethod
    async def check_daily_limit(
        cls,
        ip_address: str,
        limit_24h: int,
        feature: str,
    ) -> bool:
        """Check whether a client still has quota for a feature.

        Args:
            ip_address:
                Client identifier.
            limit_24h:
                Maximum allowed usage in the rolling 24-hour window.
            feature:
                AI feature being checked.

        Returns:
            bool:
                ``True`` when usage is available, otherwise ``False``.
        """
        if limit_24h <= 0:
            return False

        async with _quota_connection() as conn:
            return (
                await UsageRepository.get_usage_sum(conn, cls._get_feature_key(ip_address, feature))
                < limit_24h
            )

    @classmethod
    async def reserve_daily_limit(cls, ip_address: str, limit_24h: int, feature: str) -> bool:
        """Serialize concurrent admissions even when the first bucket does not exist."""
        key = cls._get_feature_key(ip_address, feature)
        async with _quota_connection() as conn, conn.transaction():
            await conn.execute("SELECT pg_advisory_xact_lock(hashtext($1))", key)
            if await UsageRepository.get_usage_sum(conn, key) >= limit_24h:
                return False
            await UsageRepository.increment_usage(conn, key)
            return True

    @classmethod
    async def decrement_daily_limit(
        cls,
        ip_address: str,
        feature: str,
    ) -> None:
        """Refund one feature usage after a failed job.

        Args:
            ip_address:
                Client identifier.
            feature:
                Feature whose counter should be decremented.
        """
        pool = get_db_pool()

        if pool is None:
            logger.error("Quota refund failed: pool unavailable.")
            return

        feature_ip = cls._get_feature_key(
            ip_address,
            feature,
        )

        try:
            async with pool.acquire() as conn:
                await UsageRepository.decrement_usage(
                    conn,
                    feature_ip,
                )

        except Exception:
            logger.exception("Database error during usage refund.")

    @classmethod
    async def get_usage_status(
        cls,
        ip_address: str,
        limit_24h: int,
        feature: str,
    ) -> dict:
        """Return remaining usage and reset information for a feature.

        Args:
            ip_address:
                Client identifier.
            limit_24h:
                Maximum allowed usage in the rolling 24-hour window.
            feature:
                Feature being queried.

        Returns:
            dict:
                ``uses_remaining`` and optional ``reset_timestamp``.
        """
        if limit_24h <= 0:
            return {
                "uses_remaining": 0,
                "reset_timestamp": None,
            }

        async with _quota_connection() as conn:
            rec = await UsageRepository.get_usage_and_oldest_bucket(
                conn, cls._get_feature_key(ip_address, feature)
            )

        used = rec["used"] if rec and rec["used"] is not None else 0

        oldest_ms = rec["oldest_bucket_ms"] if rec else None

        uses_remaining = max(
            0,
            limit_24h - used,
        )

        reset_timestamp = (
            int(oldest_ms + WINDOW_MS) if used >= limit_24h and oldest_ms is not None else None
        )

        return {
            "uses_remaining": uses_remaining,
            "reset_timestamp": reset_timestamp,
        }

    @classmethod
    async def run_database_cleanup(cls) -> int:
        """Delete expired usage records from the database.

        Returns:
            int:
                Number of deleted records.
        """
        pool = get_db_pool()

        if pool is None:
            logger.warning("DB pool not ready for cleanup.")
            return 0

        try:
            async with pool.acquire() as conn:
                deleted = await UsageRepository.delete_expired_records(
                    conn,
                    settings.USAGE_RETENTION_HOURS,
                )

            logger.info(
                "Usage cleanup complete: %s rows removed.",
                deleted,
            )

            return deleted

        except Exception as e:
            logger.exception(
                "Database cleanup failed: %s",
                e,
            )

            return 0
