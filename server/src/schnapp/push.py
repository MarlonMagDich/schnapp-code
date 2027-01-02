"""Push messages through Firebase, for Android and iPhone.

Google and Apple see every message, and it stands on the lock screen. So a message is only one of the fixed
texts of `mitteilungen.py` plus the id of the game: `senden` takes no text and no data.
"""

from __future__ import annotations

import asyncio
import logging
import time
from collections.abc import AsyncIterator, Callable, Collection, Iterable
from contextlib import AbstractAsyncContextManager, asynccontextmanager, nullcontext
from dataclasses import dataclass
from functools import partial
from typing import Annotated, Literal
from uuid import UUID
from weakref import WeakValueDictionary

import httpx
import jwt
from fastapi import APIRouter, Request, Response
from psycopg_pool import AsyncConnectionPool
from pydantic import BaseModel, ConfigDict, Field, StringConstraints

from schnapp.deps import CurrentAccount
from schnapp.google import GoogleAccess
from schnapp.mitteilungen import ARTEN, IMMER, KEIN_ZUSATZ, SCHALTER, THEMEN, Art, Zusatz

log = logging.getLogger(__name__)
router = APIRouter()

SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
SEND_URL = "https://fcm.googleapis.com/v1/projects/{project}/messages:send"
JE_KONTO = 5  # devices of one account; the oldest one falls out
GLEICHZEITIG = 10
SENDEFRIST = 10  # seconds for one request; signing off waits at most this long
HALTBAR = 3600  # seconds until an undelivered message is worthless, unless its kind says something else
STILLE = "stille.wav"


@dataclass(frozen=True)
class Handy:
    """A phone and what its settings ask for. Android phones read their own settings again when a message
    arrives; for an iPhone everything must be right in the message."""

    fid: str
    registration: UUID
    system: str
    aus: frozenset[str] = frozenset()
    ton: bool = True
    vibration: bool = True

    def erlaubt(self, art: str | None) -> str | None:
        """None: this phone is not to show it."""
        if art is None or ARTEN[art].schalter == IMMER:
            return art
        return None if ARTEN[art].schalter in self.aus else art

    def klang(self, art: Art, leise: bool) -> str | None:
        """Sound file on an iPhone. Without any, it does not vibrate either."""
        if art.alarm or (self.ton and not leise):
            return f"{SCHALTER[art.schalter][0]}.wav"
        return STILLE if self.vibration else None


def nachricht(
    h: Handy,
    art: str | None,
    spiel: UUID,
    bis: int,
    weg: Iterable[str | int] = (),
    leise: bool = False,
    zusatz: Zusatz = KEIN_ZUSATZ,
) -> dict:
    """`bis`: Unix time after which neither system delivers it any more. `art` None: only takes away the
    notifications about the subjects `weg` (or single reminders by their number)."""
    a = None if art is None else ARTEN[art]
    # Android counts from the arrival at Firebase, up to SENDEFRIST from now. 0: at once or never
    ttl = max(0, int(bis - time.time() - SENDEFRIST))
    daten = {"spiel": str(spiel)}
    if zusatz.folge:
        daten["folge"] = str(zusatz.folge)
    if weg := ",".join(str(nr) for nr in sorted(THEMEN.get(t, t) for t in weg)):
        daten["weg"] = weg
    if a is not None:
        daten |= {"art": art, "nr": str(THEMEN[a.thema]), "schalter": a.schalter, "aktion": a.aktion}
        if zusatz.marke:
            daten["marke"] = zusatz.marke
        if zusatz.frage:
            daten["frage"] = str(zusatz.frage)
    if h.system == "android":  # the app shows it itself (`hintergrund.dart`), only so it can have buttons
        if a is not None:
            daten |= {"titel": a.titel, "text": a.text}
            daten |= ({"leise": "1"} if leise else {}) | ({"alarm": "1"} if a.alarm else {})
        system = {"android": {"priority": "NORMAL" if a is None else "HIGH", "ttl": f"{ttl}s"}}
    else:
        koepfe, aps = {"apns-expiration": str(bis)}, {"content-available": 1}
        if a is None:
            koepfe |= {"apns-push-type": "background", "apns-priority": "5"}
        else:
            # The same id as a notification of the app itself: a newer one takes its place
            koepfe |= {"apns-push-type": "alert", "apns-priority": "10"}
            koepfe["apns-collapse-id"] = str(THEMEN[a.thema])
            aps |= {
                "alert": {"title": a.titel, "body": a.text},
                "category": a.aktion,
                "thread-id": str(spiel),
                "interruption-level": "time-sensitive" if SCHALTER[a.schalter][1] == "dringend" else "active",
            }
            if klang := h.klang(a, leise):
                aps["sound"] = klang
        system = {"apns": {"headers": koepfe, "payload": {"aps": aps}}}
    return {"message": {"fid": h.fid, "data": daten} | system}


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
    def __init__(
        self,
        pool: AsyncConnectionPool,
        client: httpx.AsyncClient,
        account: dict,
        aus: frozenset[str] = frozenset(),
    ):
        self._aus = aus  # switched off for everybody
        self._pool, self._client = pool, client
        self._access = GoogleAccess(client, account, SCOPE)
        self._url = SEND_URL.format(project=account["project_id"])
        self._platz = asyncio.Semaphore(GLEICHZEITIG)
        self._telefone: WeakValueDictionary[str, Telefon] = WeakValueDictionary()

    def telefon(self, fid: str) -> Telefon:
        return self._telefone.setdefault(fid, Telefon())

    async def senden(
        self,
        konten: Iterable[UUID],
        art: str | None,
        spiel: UUID,
        weg: Collection[str | int] = (),
        leise: bool = False,
        zusatz: Zusatz = KEIN_ZUSATZ,
    ) -> int:
        """To all devices of these accounts that have not switched it off; returns how many Firebase
        accepted. Never raises because of Google: the message also waits in the app. `weg`: subjects whose
        notifications are out of date."""
        if art is not None and ARTEN[art].schalter in self._aus:
            art = None
        if art is None and not weg:
            return 0
        bis = int(time.time()) + (HALTBAR if art is None else ARTEN[art].haltbar)
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT fid, registration, system, muted, sound, vibration FROM devices"
                " WHERE account_id = ANY(%s)",
                (list(konten),),
            )
            alle = [Handy(f, r, s, frozenset(m), *rest) for f, r, s, m, *rest in await cursor.fetchall()]
        # Whoever has switched it off still gets rid of what is out of date
        handys = [(h, h.erlaubt(art)) for h in alle if weg or h.erlaubt(art)]
        ergebnisse = await asyncio.gather(
            *(
                self._einzeln(h, partial(nachricht, h, a, spiel, bis, weg, leise, zusatz), bis)
                for h, a in handys
            )
        )
        if tot := [h.registration for (h, _), e in zip(handys, ergebnisse, strict=True) if e is None]:
            async with self._pool.connection() as conn:
                await conn.execute("DELETE FROM devices WHERE registration = ANY(%s)", (tot,))
        return sum(e is True for e in ergebnisse)

    async def _gilt(self, registration: UUID) -> bool:
        async with self._pool.connection() as conn:
            cursor = await conn.execute("SELECT 1 FROM devices WHERE registration = %s", (registration,))
            return await cursor.fetchone() is not None

    async def _einzeln(self, h: Handy, bauen: Callable[[], dict], bis: int) -> bool | None:
        """None: this device does not exist any more."""
        async with self._platz:
            for versuch in range(2):
                if versuch:
                    await asyncio.sleep(1)
                try:
                    token = await self._access.token()
                    async with self.telefon(h.fid).benachrichtigen():
                        # Meanwhile the phone may have signed off or changed hands
                        if not await self._gilt(h.registration):
                            return False
                        # The request may still wait for a connection: it ends with the deadline too
                        rest = bis - time.time()
                        if rest <= 0:
                            return False
                        async with asyncio.timeout(min(SENDEFRIST, rest)):
                            antwort = await self._client.post(
                                self._url,
                                json=bauen(),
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
    # Unknown names come from another version of the app and do no harm
    aus: list[Annotated[str, StringConstraints(max_length=20)]] = Field([], max_length=20)
    ton: bool = True
    vibration: bool = True
    ton_im_versteck: bool = False  # older apps send it; notifications stay silent in the hiding place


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
            "INSERT INTO devices (fid, account_id, system, muted, sound, vibration)"
            " VALUES (%s, %s, %s, %s, %s, %s)"
            " ON CONFLICT (fid) DO UPDATE SET registration = CASE"
            " WHEN devices.account_id = excluded.account_id THEN devices.registration"
            " ELSE excluded.registration END, account_id = excluded.account_id,"
            " system = excluded.system, muted = excluded.muted, sound = excluded.sound,"
            " vibration = excluded.vibration, seen_at = clock_timestamp()",
            (g.fid, konto.id, g.system, g.aus, g.ton, g.vibration),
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
