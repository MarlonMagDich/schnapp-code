"""Creating a game, the own games, and what the live view does not contain: names and the invitation."""

from __future__ import annotations

from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Request
from psycopg import AsyncConnection
from pydantic import AfterValidator, BaseModel, ConfigDict, StringConstraints
from shapely.geometry import shape
from tzfpy import get_tz

from schnapp import einladung
from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError
from schnapp.hinweis import pruefe_bestaetigt
from schnapp.karte import gebiet
from schnapp.konto import GELOESCHT
from schnapp.spiel import modi
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.regeln import lies_regeln, vorlagen

router = APIRouter()

ANLEGEN_JE_MINUTE = 6
OFFENE_SPIELE = 5  # per host; every game loads map data from services of others
_OFFEN = ["lobby", "laeuft", "pausiert"]


def _einzeilig(text: str) -> str | None:
    text = " ".join(text.split())
    if not text.isprintable():
        raise ValueError
    return text or None


class NeuesSpiel(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: Annotated[str, StringConstraints(max_length=40), AfterValidator(_einzeilig)] | None = None
    modus: Literal["klassisch", "versus"]
    gebiet: gebiet.GebietEingabe
    regeln: dict[str, Any]


def zeitzone(area: dict[str, Any]) -> str:
    """Local time of the area, wherever the host is while creating the game."""
    innen = shape(area["form"]).representative_point()
    return get_tz((innen.x + 180) % 360 - 180, innen.y) or "Etc/UTC"


async def _offene(conn: AsyncConnection, gastgeber: UUID) -> int:
    cursor = await conn.execute(
        "SELECT count(*) FROM games WHERE host_id = %s AND status = ANY(%s) AND test_since IS NULL",
        (gastgeber, _OFFEN),
    )
    return (await cursor.fetchone())[0]


@router.post("/v1/spiele")
async def anlegen(request: Request, konto: CurrentAccount, neu: NeuesSpiel) -> dict:
    app = request.app.state
    if not app.anlegelimit.allow(str(konto.id)):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
    async with app.pool.connection() as conn:
        await pruefe_bestaetigt(conn, konto.id)
        if await _offene(conn, konto.id) >= OFFENE_SPIELE:  # before any map data is loaded
            raise ApiError("zu_viele_spiele")
    regeln = lies_regeln(neu.regeln)
    area = await gebiet.bauen(neu.gebiet, app.ortssuche)
    jetzt = app.ablage.uhr()

    async def dazu(conn: AsyncConnection, spiel: UUID) -> None:
        # Again with the new game counted, one creation of this host after the other
        await conn.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (f"spiele:{konto.id}",))
        if await _offene(conn, konto.id) > OFFENE_SPIELE:
            raise ApiError("zu_viele_spiele")
        await einladung.erneuern(conn, spiel, jetzt)

    spiel = await app.ablage.anlegen(konto.id, neu.modus, regeln, zeitzone(area), area, neu.name, dazu=dazu)
    return {"spiel": str(spiel)}


@router.get("/v1/spiele")
async def eigene(request: Request, konto: CurrentAccount) -> dict:
    """Only games the person takes part in and that are not over; there is no list of others (R-40)."""
    async with request.app.state.pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT g.id, g.name, g.mode, g.status, g.area->>'name', g.host_id = p.account_id,"
            " (SELECT count(*) FROM players m WHERE m.game_id = g.id AND m.left_at IS NULL),"
            " g.test_since IS NOT NULL"
            " FROM players p JOIN games g ON g.id = p.game_id"
            " WHERE p.account_id = %s AND p.left_at IS NULL AND g.status = ANY(%s)"
            " ORDER BY g.status = 'lobby', g.created_at DESC",
            (konto.id, _OFFEN),
        )
        felder = ("spiel", "name", "modus", "stand", "gebiet", "gastgeber", "spieler", "test")
        return {
            "spiele": [dict(zip(felder, (str(z[0]), *z[1:]), strict=True)) for z in await cursor.fetchall()]
        }


@router.get("/v1/spiele/{spiel}")
async def lesen(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """Asked again when the live view shows somebody unknown. Names are never part of the history, so they
    disappear with the account."""
    async with request.app.state.pool.connection() as conn:
        await _mitglied(conn, spiel, konto.id)
        cursor = await conn.execute(
            "SELECT name, mode, area, test_since IS NOT NULL FROM games WHERE id = %s", (spiel,)
        )
        name, modus, area, test = await cursor.fetchone()
        cursor = await conn.execute(
            "SELECT a.id, a.display_name, a.symbol, a.deleted_at IS NOT NULL,"
            " EXISTS (SELECT 1 FROM blocks b WHERE b.account_id = %s AND b.blocked_id = a.id)"
            " FROM players p JOIN accounts a ON a.id = p.account_id WHERE p.game_id = %s",
            (konto.id, spiel),
        )
        leute = {
            str(i): {"name": GELOESCHT if weg else n, "symbol": s, "blockiert": blockiert}
            for i, n, s, weg, blockiert in await cursor.fetchall()
        }
        jetzt = request.app.state.ablage.uhr()
        eingeladen = await einladung.lesen(conn, spiel, jetzt, request.app.state.settings.public_url)
    return {
        "spiel": str(spiel),
        "name": name,
        "test": test,
        "modus": modus,
        "mindest_teams": modi.modus(modus).mindest_teams,
        "gebiet": area and {k: area[k] for k in ("name", "flaeche_m2", "zone")},
        "vorlagen": area and vorlagen(area["flaeche_m2"]),
        "spieler": leute,
        "einladung": eingeladen,
    }


@router.post("/v1/spiele/{spiel}/einladung")
async def neu_einladen(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """A new code; the old one no longer works from now on."""
    ablage = request.app.state.ablage
    async with ablage.sperre(spiel), ablage.pool.connection() as conn, conn.transaction():
        await _mitglied(conn, spiel, konto.id)
        cursor = await conn.execute(
            "SELECT host_id, status, test_since IS NOT NULL FROM games WHERE id = %s FOR UPDATE", (spiel,)
        )
        gastgeber, status, test = await cursor.fetchone()
        if gastgeber != konto.id:
            raise Abgelehnt("nur_gastgeber")
        if test:
            raise ApiError("nicht_im_testspiel")
        if status not in _OFFEN:
            raise Abgelehnt("falsche_phase")
        await einladung.erneuern(conn, spiel, ablage.uhr())
        return await einladung.lesen(conn, spiel, ablage.uhr(), request.app.state.settings.public_url)


async def _mitglied(conn: AsyncConnection, spiel: UUID, konto: UUID) -> None:
    cursor = await conn.execute(
        "SELECT 1 FROM players WHERE game_id = %s AND account_id = %s AND left_at IS NULL", (spiel, konto)
    )
    if await cursor.fetchone() is None:  # the same answer for a game that does not exist
        raise ApiError("nicht_dabei")
