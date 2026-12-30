"""Reporting a message, a photo or a person to the admin, and blocking somebody (R-40).

A report only refers to what it is about. Whoever reports needs to have seen it: the answer for anything else
is the same as for something that does not exist. The admin handles reports with `moderation.py`.
"""

from __future__ import annotations

import logging
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Request, Response
from psycopg import AsyncConnection
from pydantic import AfterValidator, BaseModel, ConfigDict, StringConstraints

from schnapp import chat
from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError
from schnapp.konto import GELOESCHT
from schnapp.live import sichtbar

log = logging.getLogger(__name__)
router = APIRouter()

JE_MINUTE = 10  # reports of one account
BLOCKIERT_HOECHSTENS = 500


class Meldung(BaseModel):
    model_config = ConfigDict(extra="forbid")

    art: Literal["nachricht", "foto", "person"]
    id: UUID
    grund: Literal["beleidigung", "belaestigung", "sexuell", "gefahr", "sonstiges"]
    text: Annotated[str, StringConstraints(max_length=2000), AfterValidator(chat.saeubern)] | None = None


async def _wessen(conn: AsyncConnection, spiel: UUID, konto: UUID, m: Meldung, gesehen: bool) -> UUID:
    """Whom the report is about; only for something this person has been able to see. Also possible after
    leaving, for everything from before."""
    if m.art == "nachricht":
        cursor = await conn.execute(
            "SELECT m.account_id FROM players p JOIN messages m ON m.game_id = p.game_id"  # noqa: S608
            f" WHERE p.game_id = %s AND p.account_id = %s AND m.id = %s AND {chat.LESBAR}"
            " AND (p.left_at IS NULL OR m.sent_at <= p.left_at)",
            (spiel, konto, m.id),
        )
    elif m.art == "foto":
        cursor = await conn.execute(
            "SELECT account_id FROM photos WHERE game_id = %s AND id = %s AND %s", (spiel, m.id, gesehen)
        )
    else:
        cursor = await conn.execute(
            "SELECT o.account_id FROM players o JOIN players p ON p.game_id = o.game_id"
            " WHERE o.game_id = %s AND p.account_id = %s AND o.account_id = %s",
            (spiel, konto, m.id),
        )
    zeile = await cursor.fetchone()
    if zeile is None or zeile[0] == konto:
        raise ApiError("nicht_gefunden")
    return zeile[0]


@router.post("/v1/spiele/{spiel}/meldungen", status_code=204)
async def melden(request: Request, konto: CurrentAccount, spiel: UUID, m: Meldung) -> Response:
    """The same thing once per person: a repeated report only renews reason and text."""
    if not request.app.state.meldelimit.allow(str(konto.id)):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
    wer = str(konto.id)
    gesehen = m.art == "foto" and await request.app.state.ablage.ansehen(
        spiel, lambda s: wer in s.z.spieler and sichtbar.foto(s.z, s.z.spieler[wer].team, str(m.id))
    )
    async with request.app.state.pool.connection() as conn:
        wessen = await _wessen(conn, spiel, konto.id, m, bool(gesehen))
        async with conn.transaction():
            # First the game, then the accounts, like a deletion: it waits and then finds the report
            await conn.execute("SELECT 1 FROM games WHERE id = %s FOR KEY SHARE", (spiel,))
            cursor = await conn.execute(
                "SELECT id FROM accounts WHERE id = ANY(%s) AND deleted_at IS NULL ORDER BY id FOR SHARE",
                ([konto.id, wessen],),
            )
            if len(await cursor.fetchall()) < 2:  # nothing is left of that person
                raise ApiError("nicht_gefunden")
            await conn.execute(
                "INSERT INTO reports (game_id, reporter_id, account_id, kind, target_id, reason, note)"
                " VALUES (%s, %s, %s, %s, %s, %s, %s) ON CONFLICT (reporter_id, game_id, kind, target_id)"
                " DO UPDATE SET reason = excluded.reason, note = coalesce(excluded.note, reports.note),"
                " handled_at = NULL",
                (spiel, konto.id, wessen, m.art, m.id, m.grund, m.text),
            )
    log.info("report received: %s", m.art)
    return Response(status_code=204)


# --- blocking ---


@router.get("/v1/konto/blockiert")
async def blockierte(request: Request, konto: CurrentAccount) -> dict:
    async with request.app.state.pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT a.id, coalesce(a.display_name, %s) FROM blocks b JOIN accounts a ON a.id = b.blocked_id"
            " WHERE b.account_id = %s ORDER BY 2, 1",
            (GELOESCHT, konto.id),
        )
        return {"blockiert": [{"id": str(i), "name": n} for i, n in await cursor.fetchall()]}


@router.put("/v1/konto/blockiert/{wen}", status_code=204)
async def blockieren(request: Request, konto: CurrentAccount, wen: UUID) -> Response:
    """Only somebody from a common game; nobody learns whether another account exists."""
    async with request.app.state.pool.connection() as conn, conn.transaction():
        cursor = await conn.execute(
            "SELECT id FROM accounts WHERE id = ANY(%s) AND deleted_at IS NULL ORDER BY id FOR SHARE",
            ([konto.id, wen],),
        )
        da = len(await cursor.fetchall()) == 2
        cursor = await conn.execute(
            "SELECT EXISTS (SELECT 1 FROM players p JOIN players o ON o.game_id = p.game_id"
            " WHERE p.account_id = %s AND o.account_id = %s),"
            " (SELECT count(*) FROM blocks WHERE account_id = %s)",
            (konto.id, wen, konto.id),
        )
        gemeinsam, zahl = await cursor.fetchone()
        if not da or not gemeinsam:
            raise ApiError("nicht_gefunden")
        if zahl >= BLOCKIERT_HOECHSTENS:
            raise ApiError("zu_viele_anfragen")
        await conn.execute(
            "INSERT INTO blocks (account_id, blocked_id) VALUES (%s, %s) ON CONFLICT DO NOTHING",
            (konto.id, wen),
        )
    return Response(status_code=204)


@router.delete("/v1/konto/blockiert/{wen}", status_code=204)
async def freigeben(request: Request, konto: CurrentAccount, wen: UUID) -> Response:
    async with request.app.state.pool.connection() as conn:
        await conn.execute("DELETE FROM blocks WHERE account_id = %s AND blocked_id = %s", (konto.id, wen))
    return Response(status_code=204)
