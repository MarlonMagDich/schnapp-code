"""The only way into a game of somebody else (R-09, R-40): one code per game, as a link or typed in.

It is random, expires, can be replaced by the host and falls away when somebody is removed or the game ends.
"""

from __future__ import annotations

import secrets
from datetime import datetime, timedelta
from typing import Annotated, Any
from uuid import UUID

from fastapi import APIRouter, Request
from psycopg import AsyncConnection
from pydantic import AfterValidator, BaseModel, ConfigDict, StringConstraints

from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError
from schnapp.hinweis import pruefe_bestaetigt
from schnapp.konto import GELOESCHT
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Aktion

router = APIRouter()

ZEICHEN = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"  # without 0, O, 1, I and L
LAENGE = 8  # 31 ** 8, about 850 thousand million codes
GUELTIG = timedelta(days=7)
VERSUCHE_JE_MINUTE = 10  # per account, right ones included


def _lesbar(roh: str) -> str:
    """As people type it: small letters, spaces and dashes do not matter. What cannot be a code is treated
    like a wrong one, so the answer is always the same."""
    return "".join(z for z in roh.upper() if z.isalnum())


class Code(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: Annotated[str, StringConstraints(max_length=40), AfterValidator(_lesbar)]


async def erneuern(conn: AsyncConnection, spiel: UUID, jetzt: datetime) -> None:
    code = "".join(secrets.choice(ZEICHEN) for _ in range(LAENGE))
    await conn.execute(
        "INSERT INTO invitations (game_id, code, expires_at) VALUES (%s, %s, %s)"
        " ON CONFLICT (game_id) DO UPDATE SET code = excluded.code, expires_at = excluded.expires_at",
        (spiel, code, jetzt + GUELTIG),
    )


async def lesen(conn: AsyncConnection, spiel: UUID, jetzt: datetime, adresse: str) -> dict[str, Any] | None:
    cursor = await conn.execute(
        "SELECT code, expires_at FROM invitations WHERE game_id = %s AND expires_at > %s", (spiel, jetzt)
    )
    zeile = await cursor.fetchone()
    if zeile is None:
        return None
    code, bis = zeile
    return {"code": code, "link": f"{adresse}/e/{code}", "gueltig_bis": bis.isoformat()}


async def _spiel(conn: AsyncConnection, code: str, jetzt: datetime, konto: UUID) -> UUID:
    """Somebody the host has blocked gets the answer for a wrong code, unless they are in the game already."""
    cursor = await conn.execute(
        "SELECT i.game_id FROM invitations i JOIN games g ON g.id = i.game_id"
        " WHERE i.code = %(code)s AND i.expires_at > %(jetzt)s AND (NOT EXISTS (SELECT 1 FROM blocks b"
        " WHERE b.account_id = g.host_id AND b.blocked_id = %(konto)s) OR EXISTS (SELECT 1 FROM players p"
        " WHERE p.game_id = g.id AND p.account_id = %(konto)s AND p.left_at IS NULL))",
        {"code": code, "jetzt": jetzt, "konto": konto},
    )
    zeile = await cursor.fetchone()
    if zeile is None:
        raise ApiError("einladung_ungueltig")
    return zeile[0]


def _versuch(request: Request, konto: UUID) -> None:
    if not request.app.state.einladungslimit.allow(str(konto)):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})


@router.post("/v1/einladung")
async def ansehen(request: Request, konto: CurrentAccount, e: Code) -> dict:
    """What somebody is invited to, before they join. Names only the game and its host."""
    _versuch(request, konto.id)
    jetzt = request.app.state.ablage.uhr()
    async with request.app.state.pool.connection() as conn:
        await pruefe_bestaetigt(conn, konto.id)
        spiel = await _spiel(conn, e.code, jetzt, konto.id)
        cursor = await conn.execute(
            "SELECT g.name, g.mode, g.status, g.area->>'name', h.display_name,"
            " (SELECT count(*) FROM players p WHERE p.game_id = g.id AND p.left_at IS NULL),"
            " EXISTS (SELECT 1 FROM players p WHERE p.game_id = g.id AND p.left_at IS NULL"
            " AND p.account_id = %s)"
            " FROM games g JOIN accounts h ON h.id = g.host_id WHERE g.id = %s",
            (konto.id, spiel),
        )
        name, modus, status, gebiet, gastgeber, spieler, dabei = await cursor.fetchone()
    return {
        "spiel": str(spiel),
        "name": name,
        "modus": modus,
        "laeuft": status != "lobby",
        "gebiet": gebiet,
        "gastgeber": gastgeber or GELOESCHT,
        "spieler": spieler,
        "dabei": dabei,
    }


@router.post("/v1/einladung/annehmen")
async def annehmen(request: Request, konto: CurrentAccount, e: Code) -> dict:
    _versuch(request, konto.id)
    ablage = request.app.state.ablage
    jetzt = ablage.uhr()
    async with request.app.state.pool.connection() as conn:
        await pruefe_bestaetigt(conn, konto.id)
        spiel = await _spiel(conn, e.code, jetzt, konto.id)
    if await ablage.ansehen(spiel, lambda s: s.z.dabei(str(konto.id))):
        return {"spiel": str(spiel)}

    async def noch_gueltig(conn: AsyncConnection) -> None:
        """Under the lock of the game: it may have been replaced meanwhile."""
        if await _spiel(conn, e.code, jetzt, konto.id) != spiel:
            raise ApiError("einladung_ungueltig")

    aktion = Aktion("beitreten", jetzt, jetzt, str(konto.id), daten={"team": None})
    try:
        await ablage.ausfuehren(spiel, aktion, dazu=noch_gueltig)
    except Abgelehnt:  # the game has just ended
        raise ApiError("einladung_ungueltig") from None
    return {"spiel": str(spiel)}
