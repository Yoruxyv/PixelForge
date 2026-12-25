"""Run via stdin inside the API image against an isolated acceptance database."""
import asyncio
import os
import sys

import asyncpg

from repository.usage_repo import UsageRepository


async def main(mode, key):
    connection = await asyncpg.connect(os.environ["DATABASE_URL"], timeout=5, command_timeout=5)
    try:
        if mode == "write":
            await UsageRepository.increment_usage(connection, key)
        count = await UsageRepository.get_usage_sum(connection, key)
        print(f"{mode} {key} count={count}")
        if count != 1:
            raise RuntimeError("Unexpected persisted usage count")
    finally:
        await connection.close()


asyncio.run(main(*sys.argv[1:]))
