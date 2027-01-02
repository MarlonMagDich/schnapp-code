"""Own statistics and the look back at a game, both worked out anew from the history each time (S-163, S-164).

Only games the person was in until the end; test games count nowhere. Everything about a game passes the one
filter (`live/sichtbar.py`), so afterwards nobody learns more than during the game and its result.
"""

from __future__ import annotations

from typing import Any
from uuid import UUID

from fastapi import APIRouter, Request
from psycopg import AsyncConnection

from schnapp.ablage import lesen
from schnapp.deps import CurrentAccount
from schnapp.live import sichtbar
from schnapp.spiel import wertung
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import Abgelehnt

router = APIRouter()

LETZTE = 30
BESTE = 5
_ZU_ENDE = ["beendet", "abgebrochen"]
# Enough to know teams, rounds and the standing; a game has thousands of other events
_ERGEBNISSE = (
    *("spiel_angelegt", "team_angelegt", "spieler_beigetreten", "spieler_gegangen", "team_ausgeschieden"),
    *("gastgeber_gewechselt", "regeln_geaendert", "spiel_gestartet", "naechstes_team"),
    *("runde_begonnen", "runde_beendet", "spiel_beendet"),
)


async def _stand(conn: AsyncConnection, spiel: UUID) -> zs.Zustand:
    z = zs.Zustand()
    async for e in lesen(conn, spiel, nur=_ERGEBNISSE):
        z.anwenden(e)
    return z


def _im_team(z: zs.Zustand, team: str) -> list[str]:
    """Who belonged to it until the end."""
    return [konto for konto, s in z.spieler.items() if s.aktiv and s.team == team]


@router.get("/v1/statistik")
async def statistik(request: Request, konto: CurrentAccount) -> dict:
    ich = str(konto.id)
    zahlen = {"spiele": 0, "gewonnen": 0, "gefunden": 0}
    beste: dict[str, dict[str, Any]] = {}  # account → longest round
    letzte = []
    async with request.app.state.pool.connection() as conn, conn.transaction():
        cursor = await conn.execute(
            "SELECT g.id, g.name, g.area->>'name', g.started_at"
            " FROM players p JOIN games g ON g.id = p.game_id"
            " WHERE p.account_id = %s AND p.left_at IS NULL AND g.test_since IS NULL AND g.status = ANY(%s)"
            " AND g.started_at IS NOT NULL ORDER BY g.started_at DESC",
            (konto.id, _ZU_ENDE),
        )
        for spiel, name, gebiet, beginn in await cursor.fetchall():
            z = await _stand(conn, spiel)
            team = z.spieler[ich].team
            runden = [r for r in z.runden if wertung.zaehlt(r)]
            if team is None:
                continue
            sicht = sichtbar.sicht(z, team)
            wo = {"spiel": str(spiel), "name": name, "gebiet": gebiet, "am": beginn.isoformat()}
            platz = next((w["platz"] for w in sicht["wertung"] if w["team"] == team), None)
            if len(letzte) < LETZTE:
                fertig = z.ende_grund in wertung.REGULAER
                letzte.append(wo | {"teams": len(z.teams), "platz": platz if fertig else None})
            if not runden:  # ended before any round counted: only the way to its look back
                continue
            zahlen["spiele"] += 1
            zahlen["gewonnen"] += team in sicht["sieger"]
            zahlen["gefunden"] += sum(team in r["finder"] for r in runden)
            for r in runden:
                zeit = int(r["versteckt_s"])
                for wer in _im_team(z, r["team"]):
                    if wer not in beste or zeit > beste[wer]["versteckt_s"]:
                        beste[wer] = wo | {"versteckt_s": zeit, "farbe": z.teams[r["team"]].farbe}
        cursor = await conn.execute(
            "SELECT id::text, display_name FROM accounts a WHERE id = ANY(%s::uuid[]) AND deleted_at IS NULL"
            " AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.account_id = %s AND b.blocked_id = a.id)",
            (list(beste), konto.id),
        )
        namen = dict(await cursor.fetchall())
    eigene = beste.get(ich)
    leute = sorted((b["versteckt_s"], wer) for wer, b in beste.items() if wer in namen)[::-1]
    gezeigt = leute[:BESTE]
    if eigene and ich not in (wer for _, wer in gezeigt):  # one always sees oneself
        gezeigt[-1:] = [(eigene["versteckt_s"], ich)]
    return zahlen | {
        "laengste": eigene and {k: eigene[k] for k in ("spiel", "name", "gebiet", "am", "versteckt_s")},
        "beste": [
            {"name": namen[wer], "ich": wer == ich, "farbe": beste[wer]["farbe"], "versteckt_s": zeit}
            for zeit, wer in gezeigt
        ],
        "letzte": letzte,
    }


@router.get("/v1/spiele/{spiel}/rueckblick")
async def rueckblick(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """A game that is over: the last view, and for every round its questions as the own team knew them."""
    async with request.app.state.pool.connection() as conn, conn.transaction():
        cursor = await conn.execute(
            "SELECT g.status, g.name, g.area->>'name', g.started_at, g.test_since IS NOT NULL"
            " FROM players p JOIN games g ON g.id = p.game_id"
            " WHERE g.id = %s AND p.account_id = %s AND p.left_at IS NULL",
            (spiel, konto.id),
        )
        zeile = await cursor.fetchone()
        if zeile is None:
            raise Abgelehnt("nicht_dabei")
        status, name, gebiet, beginn, test = zeile
        if status not in _ZU_ENDE:
            raise Abgelehnt("falsche_phase")
        z, fragen = zs.Zustand(), {}
        async for e in lesen(conn, spiel, ohne=("standort",)):
            if e.art == "runde_beendet":
                team = z.spieler[str(konto.id)].team
                fragen[str(z.runde.nr)] = sichtbar.sicht(z, team)["runde"]["antworten"]
            z.anwenden(e)
    team = z.spieler[str(konto.id)].team
    return {
        "name": name,
        "gebiet": gebiet,
        "am": beginn and beginn.isoformat(),
        "test": test,
        "team": team,
        "sicht": sichtbar.sicht(z, team),
        "fragen": fragen,
    }
