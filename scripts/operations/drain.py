"""CI only. Hold a real usage read across SIGTERM, then let it drain."""
import asyncio
import os
import sys

import asyncpg
import httpx


async def main():
    url = os.environ["DATABASE_URL"]
    if os.getenv("ENVIRONMENT") != "test" or not url.endswith("/pixelforge_test"):
        raise RuntimeError("Requires disposable test database")
    db = await asyncpg.connect(url, command_timeout=4)
    proc = await asyncio.create_subprocess_exec(
        sys.executable, "-m", "uvicorn", "main:app", "--port", "18085", "--no-proxy-headers"
    )
    try:
        async with httpx.AsyncClient(trust_env=False, base_url="http://127.0.0.1:18085") as client:
            async with asyncio.timeout(30):
                while proc.returncode is None:
                    try:
                        (await client.get("/readyz")).raise_for_status()
                        break
                    except httpx.ConnectError:
                        await asyncio.sleep(0.1)
                else:
                    raise RuntimeError("API failed to start")
            async with db.transaction():
                await db.execute("LOCK TABLE ip_usage_hourly IN ACCESS EXCLUSIVE MODE")
                read = asyncio.create_task(client.get("/usage"))
                async with asyncio.timeout(2):
                    while not await db.fetchval(
                        """SELECT EXISTS (SELECT FROM pg_locks
                           WHERE relation='ip_usage_hourly'::regclass
                           AND mode='AccessShareLock' AND NOT granted)"""
                    ):
                        await asyncio.sleep(0.05)
                proc.terminate()
                await asyncio.sleep(0.25)
                assert not read.done()
            response = await read
            assert response.status_code == 200 and "uses_remaining" in response.json()
            await asyncio.wait_for(proc.wait(), 10)
            assert proc.returncode in (0, -15)
            print("SIGTERM during blocked /usage: HTTP 200 and worker exited")
    finally:
        await db.close()
        if proc.returncode is None:
            proc.kill()
            await proc.wait()


asyncio.run(main())
