"""Accounts: age, name and symbol, disclaimer, own places, deletion.

Deleting has two parts. At once and in one transaction: everything personal in `accounts`. Afterwards,
repeated until it has worked: leave the games, empty the places, delete the identity at Firebase.
"""

from __future__ import annotations

import asyncio
import logging
import re
import time
import unicodedata
from collections.abc import Iterable
from contextlib import suppress
from typing import Annotated, Any, Literal
from uuid import UUID

import httpx
import jwt
import psycopg
from fastapi import APIRouter, Request, Response
from psycopg import AsyncConnection, Rollback
from psycopg_pool import AsyncConnectionPool, PoolTimeout
from pydantic import AfterValidator, BaseModel, ConfigDict, Field, StringConstraints

from schnapp import chat, hinweis
from schnapp.auth import LEEWAY, AuthUnavailable, Identities, InvalidToken, TokenVerifier
from schnapp.deps import CurrentAccount, SignedIn
from schnapp.errors import ApiError
from schnapp.foto import Fotos
from schnapp.live.zentrale import Zentrale
from schnapp.loeschlink import Loeschlink, geloescht
from schnapp.logs import describe
from schnapp.push import Push
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Aktion

log = logging.getLogger(__name__)
router = APIRouter()

GELOESCHT = "Gelöschtes Konto"  # name of a deleted account in old results
NAME_MAX = 24
# Not the symbols of the teams. The app draws them (`profil_symbole.dart`, a test compares both lists)
Symbol = Literal[
    "pfote", "hase", "vogel", "kaefer", "baum", "blume",
    "rakete", "anker", "blitz", "fahrrad", "zelt", "kompass",
]  # fmt: skip
FRISCH = 300  # seconds: deleting needs a sign-in this recent
_ZU_ENDE = ("beendet", "abgebrochen")


def _name(roh: str) -> str:
    """One line, no invisible characters that could imitate somebody else."""
    name = re.sub(r"\s+", " ", unicodedata.normalize("NFC", roh)).strip()
    if not 1 <= len(name) <= NAME_MAX or any(unicodedata.category(z)[0] == "C" for z in name):
        raise ValueError("name")
    if not any(z.isalnum() for z in name) or name.casefold() == GELOESCHT.casefold():
        raise ValueError("name")
    return name


class _Eingabe(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Neu(_Eingabe):
    """Only this confirmation is stored, never an age or a date of birth."""

    ab_16: Literal[True]


class Profil(_Eingabe):
    name: Annotated[str, StringConstraints(max_length=200), AfterValidator(_name)]
    symbol: Symbol


class Bestaetigung(_Eingabe):
    version: int


class Auswahl(_Eingabe):
    spiele: Annotated[list[UUID], Field(min_length=1, max_length=500)]


async def _antwort(conn: AsyncConnection, konto: UUID) -> dict[str, Any]:
    cursor = await conn.execute(
        "SELECT display_name, symbol, notice_version, EXISTS (SELECT 1 FROM players p JOIN games g"
        " ON g.id = p.game_id WHERE p.account_id = a.id AND p.left_at IS NULL"
        " AND g.status IN ('laeuft', 'pausiert')) FROM accounts a WHERE id = %s",
        (konto,),
    )
    zeile = await cursor.fetchone()
    if zeile is None:
        raise ApiError("konto_fehlt")
    name, symbol, version, im_spiel = zeile
    return {
        "id": str(konto),
        "name": name,
        "symbol": symbol,
        # A new version is never asked during a running game
        "hinweis_faellig": version != hinweis.VERSION and not im_spiel,
    }


@router.get("/v1/konto")
async def lesen(request: Request, konto: CurrentAccount) -> dict:
    async with request.app.state.pool.connection() as conn:
        return await _antwort(conn, konto.id)


@router.post("/v1/konto")
async def anlegen(request: Request, ausweis: SignedIn, _: Neu) -> dict:
    """Also for a repeated request: then the account that is already there."""
    async with request.app.state.pool.connection() as conn, conn.transaction():
        # Waits for a deletion of the same sign-in that is being stored right now
        await conn.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (ausweis.uid,))
        cursor = await conn.execute("SELECT 1 FROM account_deletions WHERE firebase_uid = %s", (ausweis.uid,))
        if await cursor.fetchone():
            raise ApiError("anmeldung_ungueltig")
        cursor = await conn.execute("SELECT 1 FROM accounts WHERE firebase_uid = %s", (ausweis.uid,))
        if await cursor.fetchone() is None:
            # This request may have been checked before a deletion that is finished by now. Its row goes only
            # after the identity, so under the lock Firebase knows
            try:
                await request.app.state.verifier.jetzt_gueltig(ausweis)
            except InvalidToken:
                raise ApiError("anmeldung_ungueltig") from None
            except AuthUnavailable:
                raise ApiError("nicht_verfuegbar", {"Retry-After": "10"}) from None
        await conn.execute(
            "INSERT INTO accounts (firebase_uid, age_confirmed_on) VALUES (%s, current_date)"
            " ON CONFLICT (firebase_uid) DO NOTHING",
            (ausweis.uid,),
        )
        cursor = await conn.execute(
            "SELECT id, blocked_at IS NOT NULL FROM accounts WHERE firebase_uid = %s", (ausweis.uid,)
        )
        konto, gesperrt = await cursor.fetchone()
        if gesperrt:
            raise ApiError("konto_gesperrt")
        return await _antwort(conn, konto)


@router.put("/v1/konto/profil")
async def profil(request: Request, konto: CurrentAccount, p: Profil) -> dict:
    async with request.app.state.pool.connection() as conn, conn.transaction():
        await conn.execute(
            "UPDATE accounts SET display_name = %s, symbol = %s WHERE id = %s AND deleted_at IS NULL",
            (p.name, p.symbol, konto.id),
        )
        return await _antwort(conn, konto.id)


@router.put("/v1/konto/hinweis")
async def bestaetigen(request: Request, konto: CurrentAccount, b: Bestaetigung) -> dict:
    if b.version != hinweis.VERSION:  # the text changed while the page was open
        raise ApiError("hinweis_veraltet")
    async with request.app.state.pool.connection() as conn, conn.transaction():
        await conn.execute(
            "UPDATE accounts SET notice_version = %s, notice_confirmed_at = now()"
            " WHERE id = %s AND deleted_at IS NULL AND notice_version IS DISTINCT FROM %s",
            (b.version, konto.id, b.version),
        )
        return await _antwort(conn, konto.id)


# --- own places ---

# Places the person sent, and the centre the server took over from one of them
_ORTE_LEEREN = (
    "UPDATE events e SET location = NULL WHERE e.game_id = %(spiel)s AND e.location IS NOT NULL"
    " AND (e.account_id = %(konto)s OR e.account_id IS NULL"
    " AND EXISTS (SELECT 1 FROM events o WHERE o.game_id = e.game_id AND o.account_id = %(konto)s"
    " AND o.team_id = e.team_id AND o.location = e.location))"
)


@router.get("/v1/konto/orte")
async def orte(request: Request, konto: CurrentAccount) -> dict:
    """Games with own places. While somebody still plays, the game needs them (`loeschbar`)."""
    async with request.app.state.pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT g.id, g.name, coalesce(g.started_at, g.created_at), o.zahl,"
            " g.status = ANY(%s) OR p.left_at IS NOT NULL"
            " FROM (SELECT game_id, count(*) AS zahl FROM events"
            " WHERE account_id = %s AND location IS NOT NULL GROUP BY game_id) o"
            " JOIN games g ON g.id = o.game_id"
            " LEFT JOIN players p ON p.game_id = g.id AND p.account_id = %s ORDER BY 3 DESC",
            (list(_ZU_ENDE), konto.id, konto.id),
        )
        return {
            "spiele": [
                {"id": str(i), "name": n, "beginn": b.isoformat(), "orte": z, "loeschbar": bool(frei)}
                for i, n, b, z, frei in await cursor.fetchall()
            ]
        }


@router.post("/v1/konto/orte/loeschen", status_code=204)
async def orte_loeschen(request: Request, konto: CurrentAccount, a: Auswahl) -> Response:
    async with request.app.state.pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT count(*) FROM players p JOIN games g ON g.id = p.game_id WHERE p.account_id = %s"
            " AND g.id = ANY(%s) AND (g.status = ANY(%s) OR p.left_at IS NOT NULL)",
            (konto.id, a.spiele, list(_ZU_ENDE)),
        )
        if (await cursor.fetchone())[0] != len(set(a.spiele)):
            raise ApiError("spiel_laeuft_noch")
    for spiel in set(a.spiele):
        await asyncio.shield(orte_leeren(request.app.state.zentrale, spiel, konto.id))
    return Response(status_code=204)


async def orte_leeren(zentrale: Zentrale, spiel: UUID, konto: UUID) -> None:
    """The events stay, so the history can still be followed. Copies in memory are read again."""
    async with zentrale.ablage.sperre(spiel):
        async with zentrale.ablage.pool.connection() as conn, conn.transaction():
            await conn.execute("SELECT 1 FROM games WHERE id = %s FOR UPDATE", (spiel,))
            cursor = await conn.execute(_ORTE_LEEREN, {"spiel": spiel, "konto": konto})
        if cursor.rowcount:
            zentrale.neu_lesen(spiel)


# --- deletion ---


@router.delete("/v1/konto", status_code=204)
async def loeschen(request: Request, ausweis: SignedIn, laeuft: bool = False) -> Response:
    """Also with a sign-in that has no account yet, or a blocked one.
    `laeuft`: the client understands 202. Apps from before that take every success for „deleted“ but show
    the text of an error, so they get one."""
    if time.time() - ausweis.auth_time > FRISCH + LEEWAY:
        raise ApiError("anmeldung_zu_alt")
    # Shielded: an app that hangs up must not interrupt it halfway
    fertig = await asyncio.shield(request.app.state.loescher.loeschen(ausweis.uid))
    if not fertig and not laeuft:
        raise ApiError("loeschung_laeuft")
    return geloescht(fertig)


class Loescher:
    def __init__(
        self,
        pool: AsyncConnectionPool,
        zentrale: Zentrale,
        push: Push,
        firebase: Identities,
        verifier: TokenVerifier,
        fotos: Fotos,
    ):
        self._pool, self._zentrale, self._push = pool, zentrale, push
        self._firebase, self._verifier, self._fotos = firebase, verifier, fotos
        self._sperre = asyncio.Lock()

    async def loeschen(self, uid: str) -> bool:
        """After this nothing personal is left in `accounts`; the rest follows now or is made up for later.
        True only if every step has worked."""
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT fid FROM devices d JOIN accounts a ON a.id = d.account_id WHERE a.firebase_uid = %s",
                (uid,),
            )
            fids = [z[0] for z in await cursor.fetchall()]
        for fid in fids:  # no message under way may arrive after the deletion
            async with self._push.telefon(fid).aendern(), self._pool.connection() as conn:
                await conn.execute(
                    "DELETE FROM devices d USING accounts a"
                    " WHERE a.id = d.account_id AND d.fid = %s AND a.firebase_uid = %s",
                    (fid, uid),
                )
        async with self._pool.connection() as conn:
            konto = await vormerken(conn, uid)
        if konto is not None:
            self._zentrale.konto_trennen(str(konto))
        try:
            async with self._sperre:
                await self._abschliessen(uid)
        except Exception as fehler:
            log.warning("deletion continues later: %s", describe(fehler))
            return False
        return True

    async def nachholen(self) -> None:
        async with self._pool.connection() as conn:
            cursor = await conn.execute("SELECT firebase_uid FROM account_deletions ORDER BY requested_at")
            offen = await cursor.fetchall()
        for (uid,) in offen:
            try:
                async with self._sperre:
                    await self._abschliessen(uid)
            except (psycopg.OperationalError, PoolTimeout):
                raise
            except Exception as fehler:
                log.warning("deletion still open: %s", describe(fehler))

    async def _abschliessen(self, uid: str) -> None:
        """What is left to do stands in the row, never in the request: a repeated one no longer finds the
        account. The row goes last, after every step has worked."""
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT account_id FROM account_deletions WHERE firebase_uid = %s", (uid,)
            )
            zeile = await cursor.fetchone()
        if zeile is None:  # finished by another request meanwhile
            return
        konto = zeile[0]
        if konto is not None:
            async with self._pool.connection() as conn:
                cursor = await conn.execute("SELECT game_id FROM players WHERE account_id = %s", (konto,))
                spiele = [z[0] for z in await cursor.fetchall()]
            ablage = self._zentrale.ablage
            for spiel in spiele:
                jetzt = await ablage.jetzt(spiel)
                with suppress(Abgelehnt):  # over, or left before
                    await ablage.ausfuehren(
                        spiel, Aktion("verlassen", jetzt, jetzt, str(konto)), nur_mitglied=True
                    )
                await orte_leeren(self._zentrale, spiel, konto)
            await self._fotos.loeschen(konto)
            async with self._pool.connection() as conn:
                await conn.execute("DELETE FROM actions WHERE account_id = %s", (konto,))
        await self._firebase.loeschen(uid)
        # Before the row goes: from then on nothing else keeps the old sign-in from getting a new account
        self._verifier.vergessen(uid)
        async with self._pool.connection() as conn:
            await conn.execute("DELETE FROM account_deletions WHERE firebase_uid = %s", (uid,))
        log.info("account deleted")


async def _nachrichten_leeren(conn: AsyncConnection, konto: UUID) -> None:
    """Empties the messages and leaves the account locked, so that no further one can follow.

    `chat.senden` locks the game, then the account; the same order here. A message that came in between, in a
    game not locked yet, shows only once the account is locked: then let go of everything and start again."""
    while True:
        async with conn.transaction() as versuch:
            await chat.entfernen(conn, konto=konto)
            await conn.execute("SELECT 1 FROM accounts WHERE id = %s FOR UPDATE", (konto,))
            cursor = await conn.execute(
                "SELECT 1 FROM messages WHERE account_id = %s AND removed_at IS NULL LIMIT 1", (konto,)
            )
            if await cursor.fetchone() is None:
                return
            raise Rollback(versuch)


async def vormerken(conn: AsyncConnection, uid: str) -> UUID | None:
    """Removes everything personal from the account and remembers what is left to do."""
    async with conn.transaction():
        await conn.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (uid,))
        cursor = await conn.execute("SELECT id FROM accounts WHERE firebase_uid = %s", (uid,))
        if (da := await cursor.fetchone()) is not None:
            await _nachrichten_leeren(conn, da[0])
        cursor = await conn.execute(
            "UPDATE accounts SET firebase_uid = NULL, display_name = NULL, symbol = NULL,"
            " age_confirmed_on = NULL, notice_version = NULL, notice_confirmed_at = NULL, blocked_at = NULL,"
            " deleted_at = now() WHERE firebase_uid = %s RETURNING id",
            (uid,),
        )
        zeile = await cursor.fetchone()
        konto = zeile[0] if zeile else None
        if konto is not None:
            await conn.execute("DELETE FROM devices WHERE account_id = %s", (konto,))
            await conn.execute("DELETE FROM actions WHERE account_id = %s", (konto,))
            await conn.execute("DELETE FROM blocks WHERE %s IN (account_id, blocked_id)", (konto,))
            # Reports about this account have nothing left to refer to; its own ones stay without a name
            await conn.execute("DELETE FROM reports WHERE account_id = %s", (konto,))
            await conn.execute(
                "UPDATE reports SET reporter_id = NULL, note = NULL WHERE reporter_id = %s", (konto,)
            )
        await conn.execute(
            "INSERT INTO account_deletions (firebase_uid, account_id) VALUES (%s, %s)"
            " ON CONFLICT (firebase_uid) DO UPDATE"
            " SET account_id = coalesce(account_deletions.account_id, excluded.account_id)",
            (uid, konto),
        )
    return konto


async def ohne_identitaet(firebase: Identities, uids: Iterable[str]) -> list[str]:
    """Accounts whose sign-in no longer exists: after a restore these were deleted since the backup."""
    uids, fehlend = list(uids), []
    for i in range(0, len(uids), 100):
        teil = uids[i : i + 100]
        da = await firebase.vorhanden(teil)
        fehlend += [u for u in teil if u not in da]
    return fehlend


async def nachholen(*dienste: Loescher | Loeschlink, abstand: float = 60.0) -> None:
    while True:
        for dienst in dienste:
            try:
                await dienst.nachholen()
            except (psycopg.Error, PoolTimeout, httpx.HTTPError, jwt.PyJWTError) as fehler:
                log.warning("deletions not readable: %s", type(fehler).__name__)
        await asyncio.sleep(abstand)
