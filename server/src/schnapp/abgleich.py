"""After restoring a backup: deletes accounts again that were deleted since then.

python -m schnapp.abgleich              only counts
python -m schnapp.abgleich --loeschen   deletes; the running server finishes within a minute
"""

from __future__ import annotations

import asyncio
import sys

import httpx
import psycopg

from schnapp.auth import Identities
from schnapp.konto import ohne_identitaet, vormerken
from schnapp.settings import Settings


async def abgleichen(settings: Settings, loeschen: bool, client: httpx.AsyncClient) -> tuple[int, int]:
    firebase = Identities(client, settings.firebase_service_account)
    async with await psycopg.AsyncConnection.connect(settings.database_url, autocommit=True) as conn:
        cursor = await conn.execute(
            "SELECT firebase_uid FROM accounts WHERE firebase_uid IS NOT NULL AND NOT simulated"
        )
        uids = [z[0] for z in await cursor.fetchall()]
        fehlend = await ohne_identitaet(firebase, uids)
        for uid in fehlend if loeschen else ():
            await vormerken(conn, uid)
    return len(uids), len(fehlend)


async def _main(loeschen: bool) -> None:
    async with httpx.AsyncClient(timeout=20) as client:
        alle, fehlend = await abgleichen(Settings.from_env(), loeschen, client)
    print(f"accounts {alle}, without sign-in {fehlend}, {'marked for deletion' if loeschen else 'unchanged'}")


if __name__ == "__main__":
    asyncio.run(_main("--loeschen" in sys.argv[1:]))
