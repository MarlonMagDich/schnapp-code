"""Push messages through Firebase, for Android and iPhone.

Google and Apple see every message, and it stands on the lock screen. So a message is only one of the fixed
texts below plus the id of the game: `senden` takes no text and no data. Kinds and recipients: BA-16.
"""

from __future__ import annotations

import asyncio
import logging
import time
from collections.abc import AsyncIterator, Iterable
from contextlib import AbstractAsyncContextManager, asynccontextmanager, nullcontext
from dataclasses import dataclass
from typing import Annotated, Literal
from uuid import UUID
from weakref import WeakValueDictionary

import httpx
import jwt
from fastapi import APIRouter, Request, Response
from psycopg_pool import AsyncConnectionPool
from pydantic import BaseModel, ConfigDict, StringConstraints

from schnapp.deps import CurrentAccount
from schnapp.google import GoogleAccess

log = logging.getLogger(__name__)
router = APIRouter()

SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
SEND_URL = "https://fcm.googleapis.com/v1/projects/{project}/messages:send"
JE_KONTO = 5  # devices of one account; the oldest one falls out
GLEICHZEITIG = 10
SENDEFRIST = 10  # seconds for one request; signing off waits at most this long
HALTBAR = 3600  # seconds until an undelivered message is worthless


@dataclass(frozen=True)
class Mitteilung:
    titel: str
    text: str


MITTEILUNGEN = {
    "neues": Mitteilung("Schnapp", "In deinem Spiel gibt es etwas Neues."),
    "notfall": Mitteilung("Notfall", "Jemand aus deinem Spiel braucht Hilfe. Öffne Schnapp."),
}


def nachricht(fid: str, art: str, spiel: UUID, bis: int) -> dict:
    """`bis`: Unix time after which neither system delivers it any more."""
    m = MITTEILUNGEN[art]
    # Android counts from the arrival at Firebase, up to SENDEFRIST from now. 0: at once or never
    ttl = max(0, int(bis - time.time() - SENDEFRIST))
    return {
        "message": {
            "fid": fid,
            "notification": {"title": m.titel, "body": m.text},
            "data": {"art": art, "spiel": str(spiel)},
            "android": {"priority": "HIGH", "ttl": f"{ttl}s"},
            "apns": {
                "headers": {"apns-priority": "10", "apns-expiration": str(bis)},
                "payload": {"aps": {"sound": "default"}},
            },
        }
    }


class Telefon:
    """Lets either one message go to a phone or its registration change, so that nothing for the old account
    leaves after the change. A change goes first: it waits for the request under way at most, never for
    messages queued before it. In memory: there is only one server process."""

    def __init__(self):
        self._sperre = asyncio.Lock()
        self._aenderungen = 0

    @asynccontextmanager
    async def aendern(self) -> AsyncIterator[None]:
        self._aenderungen += 1
        try:
            async with self._sperre:
                yield
        finally:
            self._aenderungen -= 1

    @asynccontextmanager
    async def benachrichtigen(self) -> AsyncIterator[None]:
        while True:
            async with self._sperre:
                if not self._aenderungen:
                    yield
                    return
            # The lock is first come, first served: queue again, now behind the change


class Push:
    def __init__(self, pool: AsyncConnectionPool, client: httpx.AsyncClient, account: dict):
        self._pool, self._client = pool, client
        self._access = GoogleAccess(client, account, SCOPE)
        self._url = SEND_URL.format(project=account["project_id"])
        self._platz = asyncio.Semaphore(GLEICHZEITIG)
        self._telefone: WeakValueDictionary[str, Telefon] = WeakValueDictionary()

    def telefon(self, fid: str) -> Telefon:
        return self._telefone.setdefault(fid, Telefon())

    async def senden(self, konten: Iterable[UUID], art: str, spiel: UUID) -> int:
        """To all devices of these accounts; returns how many Firebase accepted. Never raises because of
        Google: the message also waits in the app."""
        bis = int(time.time()) + HALTBAR
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT fid, registration FROM devices WHERE account_id = ANY(%s)", (list(konten),)
            )
            geraete = await cursor.fetchall()
        ergebnisse = await asyncio.gather(*(self._einzeln(f, r, art, spiel, bis) for f, r in geraete))
        if weg := [r for (_, r), e in zip(geraete, ergebnisse, strict=True) if e is None]:
            async with self._pool.connection() as conn:
                await conn.execute("DELETE FROM devices WHERE registration = ANY(%s)", (weg,))
        return sum(e is True for e in ergebnisse)

    async def _gilt(self, registration: UUID) -> bool:
        async with self._pool.connection() as conn:
            cursor = await conn.execute("SELECT 1 FROM devices WHERE registration = %s", (registration,))
            return await cursor.fetchone() is not None

    async def _einzeln(self, fid: str, registration: UUID, art: str, spiel: UUID, bis: int) -> bool | None:
        """None: this device does not exist any more."""
        async with self._platz:
            for versuch in range(2):
                if versuch:
                    await asyncio.sleep(1)
                try:
                    token = await self._access.token()
                    async with self.telefon(fid).benachrichtigen():
                        # Meanwhile the phone may have signed off or changed hands
                        if not await self._gilt(registration):
                            return False
                        # The request may still wait for a connection: it ends with the deadline too
                        rest = bis - time.time()
                        if rest <= 0:
                            return False
                        async with asyncio.timeout(min(SENDEFRIST, rest)):
                            antwort = await self._client.post(
                                self._url,
                                json=nachricht(fid, art, spiel, bis),
                                headers={"Authorization": f"Bearer {token}"},
                            )
                except (
                    TimeoutError,
                    httpx.HTTPError,
                    ValueError,
                    KeyError,
                    TypeError,
                    jwt.PyJWTError,
                ) as fehler:
                    log.warning("push not sent: %s", type(fehler).__name__)
                    continue
                if antwort.is_success:
                    return True
                if antwort.status_code == 404:  # UNREGISTERED: app removed
                    return None
                log.warning("push refused: %s", antwort.status_code)
                if antwort.status_code != 429 and antwort.status_code < 500:
                    return False
        return False


Fid = Annotated[str, StringConstraints(min_length=1, max_length=200, pattern=r"^[\x21-\x7e]+$")]


class Geraet(BaseModel):
    model_config = ConfigDict(extra="forbid")
    fid: Fid
    system: Literal["android", "ios"]


class Abmeldung(BaseModel):
    model_config = ConfigDict(extra="forbid")
    fid: Fid


def _sperre(request: Request, fid: str) -> AbstractAsyncContextManager:
    """Outside the database connection, which must have committed before the lock is free again."""
    push: Push | None = request.app.state.push
    return push.telefon(fid).aendern() if push else nullcontext()


@router.put("/v1/geraet", status_code=204)
async def geraet_melden(request: Request, konto: CurrentAccount, g: Geraet) -> Response:
    async with _sperre(request, g.fid), request.app.state.pool.connection() as conn, conn.transaction():
        await conn.execute(
            "INSERT INTO devices (fid, account_id, system) VALUES (%s, %s, %s)"
            " ON CONFLICT (fid) DO UPDATE SET registration = CASE"
            " WHEN devices.account_id = excluded.account_id THEN devices.registration"
            " ELSE excluded.registration END, account_id = excluded.account_id,"
            " system = excluded.system, seen_at = clock_timestamp()",
            (g.fid, konto.id, g.system),
        )
        await conn.execute(
            "DELETE FROM devices WHERE fid IN (SELECT fid FROM devices WHERE account_id = %s"
            " ORDER BY seen_at DESC OFFSET %s)",
            (konto.id, JE_KONTO),
        )
    return Response(status_code=204)


@router.post("/v1/geraet/abmelden", status_code=204)
async def geraet_abmelden(request: Request, konto: CurrentAccount, a: Abmeldung) -> Response:
    async with _sperre(request, a.fid), request.app.state.pool.connection() as conn:
        await conn.execute("DELETE FROM devices WHERE fid = %s AND account_id = %s", (a.fid, konto.id))
    return Response(status_code=204)
