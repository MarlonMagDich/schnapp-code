"""Deleting the account by a link to its address: for Apple accounts, whose sign-in exists only on iPhones.

The link carries a pass of our own that opens nothing but the deletion. Firebase only sends the email;
its own code in the link confirms the address, which is confirmed already, and grants nothing.
Firebase's pages see the link, so the pass alone deletes nothing either: it needs the confirmation code
that only the page shows on which the link was requested.
"""

from __future__ import annotations

import asyncio
import hashlib
import hmac
import logging
import secrets
import time
from collections.abc import Callable
from typing import Annotated

import jwt
import psycopg
from fastapi import APIRouter, Request, Response
from psycopg_pool import AsyncConnectionPool, PoolTimeout
from pydantic import BaseModel, ConfigDict, StringConstraints
from starlette.responses import JSONResponse

from schnapp.auth import SITZUNG_FRIST, Identities
from schnapp.errors import ApiError
from schnapp.limits import RateLimiter
from schnapp.logs import describe

log = logging.getLogger(__name__)
router = APIRouter()

SEITE = "https://schnapp.marlonmagdich.de/konto-loeschen"
GUELTIG = 3600  # seconds
ZWECK = "konto-loeschen"
ZEICHEN = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"  # without 0, 1, I, L and O, which look alike
PRUEFEN_NACH = 2 * SITZUNG_FRIST  # room for the clock differences between database, service and Firebase


class Anfrage(BaseModel):
    model_config = ConfigDict(extra="forbid")
    email: Annotated[
        str, StringConstraints(strip_whitespace=True, max_length=254, pattern=r"^[^@\s]+@[^@\s]+$")
    ]


class Einloesen(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: Annotated[str, StringConstraints(max_length=1000)]
    bestaetigung: Annotated[str, StringConstraints(max_length=40)]


class Loeschlink:
    def __init__(
        self,
        pool: AsyncConnectionPool,
        firebase: Identities,
        account: dict,
        clock: Callable[[], float] = time.time,
    ):
        self._pool, self._firebase, self._clock = pool, firebase, clock
        # Derived, so links outlive a restart and there is no further secret to keep
        self._key = hashlib.sha256(b"loeschlink\0" + account["private_key"].encode()).digest()
        self._limiter = RateLimiter(2)
        self._versuche = RateLimiter(5)
        self._laufend: set[asyncio.Task] = set()

    def anfordern(self, email: str) -> str:
        """The confirmation code, for every address. The email goes in the background: the time an answer
        takes must not tell whether there is an account."""
        if not self._limiter.allow(email.lower()):
            raise ApiError("zu_viele_anfragen", {"Retry-After": "30"})
        bestaetigung = "".join(secrets.choice(ZEICHEN) for _ in range(8))
        aufgabe = asyncio.create_task(self._senden(email, bestaetigung))
        self._laufend.add(aufgabe)
        aufgabe.add_done_callback(self._laufend.discard)
        return f"{bestaetigung[:4]}-{bestaetigung[4:]}"

    async def _senden(self, email: str, bestaetigung: str) -> None:
        try:
            uid = await self._firebase.fuer_loeschlink(email)
            sitzung = await self._sitzung(uid) if uid is not None else None
            if sitzung is not None:
                code = self.ausstellen(uid, bestaetigung)
                await self._firebase.link_senden(sitzung, f"{SEITE}#code={code}")
        except Exception as fehler:
            log.warning("deletion link not sent: %s", describe(fehler))

    async def _sitzung(self, uid: str) -> str | None:
        """The row stands before Firebase is asked: if the answer or the clean-up fails, or the server stops,
        `nachholen` still finds an identity that this created again."""
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "INSERT INTO identity_checks (firebase_uid) VALUES (%s) RETURNING id", (uid,)
            )
            (nummer,) = await cursor.fetchone()
        sitzung = await self._firebase.sitzung(uid)
        await self._erledigt(nummer)
        return sitzung

    async def _erledigt(self, nummer: int) -> None:
        async with self._pool.connection() as conn:
            await conn.execute("DELETE FROM identity_checks WHERE id = %s", (nummer,))

    async def nachholen(self) -> None:
        """Sign-ins with an unknown outcome, once Firebase can no longer carry them out."""
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT id, firebase_uid FROM identity_checks"
                " WHERE started_at < now() - make_interval(secs => %s) ORDER BY id",
                (PRUEFEN_NACH,),
            )
            offen = await cursor.fetchall()
        for nummer, uid in offen:
            try:
                if await self._firebase.leer_neu_angelegt(uid):
                    await self._firebase.loeschen(uid)
                await self._erledigt(nummer)
            except (psycopg.OperationalError, PoolTimeout):
                raise
            except Exception as fehler:
                log.warning("identity check still open: %s", describe(fehler))

    async def fertig(self) -> None:
        """Waits for the emails under way."""
        await asyncio.gather(*self._laufend)

    def _abdruck(self, uid: str, bestaetigung: str) -> str:
        """Keyed: whoever has the link cannot try out codes without asking the server."""
        roh = "".join(z for z in bestaetigung.upper() if z in ZEICHEN)
        return hmac.new(self._key, f"{uid}\0{roh}".encode(), hashlib.sha256).hexdigest()

    def ausstellen(self, uid: str, bestaetigung: str) -> str:
        inhalt = {
            "sub": uid,
            "aud": ZWECK,
            "exp": int(self._clock()) + GUELTIG,
            "bestaetigung": self._abdruck(uid, bestaetigung),
        }
        return jwt.encode(inhalt, self._key, algorithm="HS256")

    async def pruefen(self, code: str, bestaetigung: str) -> str:
        """The account a pass and its confirmation code belong to.
        After the deletion there is none: a link works once."""
        try:
            inhalt = jwt.decode(
                code,
                self._key,
                algorithms=["HS256"],
                audience=ZWECK,
                options={"require": ["sub", "aud", "exp", "bestaetigung"], "verify_exp": False},
            )
        except jwt.PyJWTError:
            raise ApiError("link_ungueltig") from None
        uid = inhalt["sub"]
        if self._clock() >= inhalt["exp"]:
            raise ApiError("link_ungueltig")
        if not self._versuche.allow(uid):
            raise ApiError("zu_viele_anfragen", {"Retry-After": "12"})
        if not hmac.compare_digest(self._abdruck(uid, bestaetigung), str(inhalt["bestaetigung"])):
            raise ApiError("bestaetigung_falsch")
        try:
            da = await self._firebase.vorhanden([uid])
        except Exception as fehler:
            log.warning("deletion link not checked: %s", describe(fehler))
            raise ApiError("nicht_verfuegbar", {"Retry-After": "10"}) from None
        if uid not in da:
            raise ApiError("link_ungueltig")
        return uid


def geloescht(fertig: bool) -> Response:
    """204 only when nothing is left to do; 202 while the rest is still being made up for."""
    return Response(status_code=204) if fertig else JSONResponse({"stand": "laeuft"}, status_code=202)


def _dienst(request: Request) -> Loeschlink:
    dienst = request.app.state.loeschlink
    if dienst is None:
        raise ApiError("nicht_verfuegbar")
    return dienst


@router.post("/v1/konto/loeschlink")
async def anfordern(request: Request, a: Anfrage) -> dict:
    """The same answer whether there is an account or not. Only Apple accounts get an email."""
    return {"bestaetigung": _dienst(request).anfordern(a.email)}


@router.post("/v1/konto/loeschlink/einloesen", status_code=204)
async def einloesen(request: Request, e: Einloesen) -> Response:
    uid = await _dienst(request).pruefen(e.code, e.bestaetigung)
    # Shielded: a closed page must not interrupt it halfway
    return geloescht(await asyncio.shield(request.app.state.loescher.loeschen(uid)))
