"""The disclaimer everybody confirms once per text version before the first game (D-12, R-46).

Only a substantial change raises VERSION; then everybody is asked once more, never during a running game.
"""

from __future__ import annotations

from uuid import UUID

from fastapi import APIRouter
from psycopg import AsyncConnection

from schnapp.errors import ApiError

router = APIRouter()

VERSION = 1
TITEL = "Bevor es losgeht"
ABSAETZE = (
    "Du spielst auf eigene Verantwortung. Schnapp haftet nicht für Unfälle und Schäden beim Spielen.",
    "Bleib von Privatgrundstücken weg.",
    "Handy nur im Stehen benutzen. Nicht beim Laufen, Radfahren oder Fahren.",
)
KNOPF = "Verstanden"


@router.get("/v1/hinweis")
async def hinweis() -> dict:
    return {"version": VERSION, "titel": TITEL, "absaetze": ABSAETZE, "knopf": KNOPF}


async def pruefe_bestaetigt(conn: AsyncConnection, konto: UUID | str) -> None:
    """The one check on every way into a game: creating, joining, invitation link."""
    cursor = await conn.execute("SELECT notice_version, simulated FROM accounts WHERE id = %s", (konto,))
    zeile = await cursor.fetchone()
    if zeile is None or (zeile[0] != VERSION and not zeile[1]):  # simulated ones read nothing
        raise ApiError("hinweis_fehlt")
