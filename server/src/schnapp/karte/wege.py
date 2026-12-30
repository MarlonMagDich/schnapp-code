"""Addresses of the map: configuration and styles for everybody, search and area check for accounts, the map
data of a game only for its players."""

from __future__ import annotations

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Query, Request, Response
from pydantic import AfterValidator

from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError
from schnapp.karte import gebiet, orte, stil
from schnapp.spiel.regeln import vorlagen

router = APIRouter()

# Limits of OpenFreeMap for one download (openfreemap.org/tos, 2026-12-19); the app keeps to them
OFFLINE = {"kacheln": 3000, "megabyte": 50, "gleichzeitig": 4}
SUCHEN_JE_MINUTE = 20


@router.get("/v1/karte")
async def einstellungen(request: Request) -> dict:
    namen = await request.app.state.kartenstil.namen()
    return {
        "stile": {modus: f"/karte/stil/{name}.json" for modus, name in namen.items()},
        "nennung": stil.NENNUNG,
        "offline": OFFLINE,
    }


@router.get("/karte/stil/{name}.json")
async def stil_lesen(request: Request, name: str) -> Response:
    text = await request.app.state.kartenstil.text(name)
    if text is None:
        raise ApiError("nicht_gefunden")
    return Response(
        text, media_type="application/json", headers={"Cache-Control": "public, max-age=31536000, immutable"}
    )


def _suchtext(text: str) -> str:
    text = " ".join(text.split())
    if len(text) < 2 or not text.isprintable():
        raise ValueError
    return text


@router.get("/v1/orte")
async def suchen(
    request: Request,
    konto: CurrentAccount,
    q: Annotated[str, Query(max_length=100), AfterValidator(_suchtext)],
) -> dict:
    if not request.app.state.suchlimit.allow(str(konto.id)):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
    return {"orte": await request.app.state.ortssuche.suchen(q)}


@router.post("/v1/gebiet")
async def gebiet_pruefen(request: Request, konto: CurrentAccount, eingabe: gebiet.GebietEingabe) -> dict:
    """Checks an area and answers with the form that would count. Nothing is stored."""
    # A place not yet in the cache costs a request to the search service
    if isinstance(eingabe, gebiet.PerOrt) and not request.app.state.suchlimit.allow(str(konto.id)):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
    fertig = await gebiet.bauen(eingabe, request.app.state.ortssuche)
    return fertig | {"regeln": vorlagen(fertig["flaeche_m2"])}


@router.get("/v1/spiele/{spiel}/karte")
async def spielkarte(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """`daten` is null while stops, lines and places are still being loaded."""
    pool = request.app.state.pool
    async with pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT g.area FROM games g JOIN players p ON p.game_id = g.id"
            " WHERE g.id = %s AND p.account_id = %s AND p.left_at IS NULL",
            (spiel, konto.id),
        )
        zeile = await cursor.fetchone()
    if zeile is None:  # the same answer for a game that does not exist
        raise ApiError("nicht_dabei")
    return {"gebiet": zeile[0], "daten": await orte.lesen(pool, spiel)}
