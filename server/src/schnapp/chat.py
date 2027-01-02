"""Team chat and common chat of a game (S-120 to S-123).

Whoever may read a message is decided in one place, `LESBAR`: members of the game, for the team chat only of
this team, and only what was sent since they joined. Being the host or an emergency changes nothing.
"""

from __future__ import annotations

import re
import unicodedata
from collections.abc import Mapping
from datetime import datetime
from typing import Any
from uuid import UUID

from psycopg import AsyncConnection
from psycopg.types.json import Jsonb

from schnapp.ablage import Ablage
from schnapp.errors import ApiError
from schnapp.spiel.fehler import Abgelehnt

LAENGE = 500  # characters of one message
JE_MINUTE = 20  # messages of one account
JE_CHAT = 5000  # messages of one chat of a game
STAPEL = 100  # messages sent to a phone at once
ALLE = "alle"  # name of the common chat where a team id stands otherwise

# `p` is the player who reads, `m` the message
LESBAR = "(m.team_id IS NULL OR m.team_id = p.team_id) AND m.sent_at >= p.joined_at"


def saeubern(roh: str) -> str:
    """Without control characters and those that turn the writing direction; line breaks stay."""
    text = unicodedata.normalize("NFC", roh.replace("\r\n", "\n").replace("\t", " "))
    text = "".join(
        z for z in text if z in "\n\u200d" or unicodedata.category(z) not in ("Cc", "Cf", "Cs", "Co")
    )
    text = re.sub(r"\n\s*\n\s*", "\n\n", text).strip()
    if not text.replace("\u200d", "").strip() or len(text) > LAENGE:
        raise ValueError("text")
    return text


async def senden(
    ablage: Ablage, spiel: UUID, konto: str, kennung: UUID, text: str, zeit: datetime, *, team: bool
) -> bool:
    """Under the lock of the game, so the numbers of a chat have one order. False: it was there already."""
    async with ablage.sperre(spiel), ablage.pool.connection() as conn, conn.transaction():
        cursor = await conn.execute("SELECT status FROM games WHERE id = %s FOR UPDATE", (spiel,))
        status = await cursor.fetchone()
        cursor = await conn.execute(
            "SELECT team_id FROM players WHERE game_id = %s AND account_id = %s AND left_at IS NULL",
            (spiel, konto),
        )
        mitglied = await cursor.fetchone()
        if status is None or mitglied is None:
            raise Abgelehnt("nicht_dabei")
        cursor = await conn.execute(
            "SELECT account_id::text FROM messages WHERE game_id = %s AND id = %s", (spiel, kennung)
        )
        if (da := await cursor.fetchone()) is not None:
            if da[0] != konto:
                raise ApiError("eingabe_ungueltig")
            return False
        if status[0] in ("beendet", "abgebrochen"):
            raise Abgelehnt("falsche_phase")
        chat = mitglied[0] if team else None
        if team and chat is None:
            raise Abgelehnt("kein_team")
        # Locked until the message is there: the deletion of the account waits and then finds it
        cursor = await conn.execute(
            "SELECT 1 FROM accounts WHERE id = %s AND deleted_at IS NULL FOR SHARE", (konto,)
        )
        if await cursor.fetchone() is None:
            raise ApiError("konto_fehlt")
        cursor = await conn.execute(
            "SELECT coalesce(max(stand), 0) + 1, count(*) FROM messages"
            " WHERE game_id = %s AND team_id IS NOT DISTINCT FROM %s",
            (spiel, chat),
        )
        naechste, zahl = await cursor.fetchone()
        if zahl >= JE_CHAT:
            raise Abgelehnt("chat_voll")
        await conn.execute(
            "INSERT INTO messages (game_id, id, team_id, account_id, nr, stand, text, written_at, sent_at)"
            " VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)",
            (spiel, kennung, chat, konto, naechste, naechste, text, zeit, ablage.uhr()),
        )
    return True


async def lesen(
    conn: AsyncConnection, spiel: UUID, konto: str, bekannt: Mapping[str, int]
) -> list[dict[str, Any]]:
    """What this person may read and does not know yet. `bekannt`: last `stand` per chat (`alle`, team id)."""
    cursor = await conn.execute(
        "SELECT m.id::text, m.team_id::text, m.account_id::text, m.nr, m.stand, m.text, m.written_at"  # noqa: S608
        " FROM players p JOIN messages m ON m.game_id = p.game_id"
        f" WHERE p.game_id = %s AND p.account_id = %s AND p.left_at IS NULL AND {LESBAR}"
        " AND m.stand > coalesce((%s::jsonb ->> coalesce(m.team_id::text, 'alle'))::integer, 0)"
        " ORDER BY m.team_id NULLS FIRST, m.stand LIMIT %s",
        (spiel, konto, Jsonb(dict(bekannt)), STAPEL),
    )
    felder = ("id", "team", "spieler", "nr", "stand", "text", "zeit")
    return [dict(zip(felder, (*z[:6], z[6].isoformat()), strict=True)) for z in await cursor.fetchall()]


async def empfaenger(conn: AsyncConnection, spiel: UUID, konto: str, *, team: bool) -> list[UUID]:
    """Who is told about a new message of this person: whoever may read it, without those who have blocked
    them."""
    cursor = await conn.execute(
        "SELECT p.account_id FROM players p JOIN players ich ON ich.game_id = p.game_id"
        " WHERE p.game_id = %s AND ich.account_id = %s AND p.left_at IS NULL"
        " AND p.account_id <> ich.account_id"
        " AND (NOT %s OR p.team_id = ich.team_id) AND NOT EXISTS (SELECT 1 FROM blocks b"
        " WHERE b.account_id = p.account_id AND b.blocked_id = ich.account_id)",
        (spiel, konto, team),
    )
    return [z[0] for z in await cursor.fetchall()]


async def entfernen(
    conn: AsyncConnection, *, konto: UUID | None = None, nachricht: tuple[UUID, UUID] | None = None
) -> int:
    """Empties the messages of an account or a single one (game, id: the phones choose
    the ids, they are unique only within a game). The rows stay and get a new `stand`, so that phones
    learn of it. Locks the games first, like everybody who writes a message, and
    touches only those: a message that comes into another game meanwhile stays. In a transaction."""
    spiel, kennung = nachricht or (None, None)
    werte = {"konto": konto, "spiel": spiel, "nachricht": kennung}
    cursor = await conn.execute(
        "SELECT id FROM games WHERE id IN (SELECT game_id FROM messages"
        " WHERE (account_id = %(konto)s OR game_id = %(spiel)s AND id = %(nachricht)s)"
        " AND removed_at IS NULL)"
        " ORDER BY id FOR UPDATE",
        werte,
    )
    werte["gesperrt"] = [z[0] for z in await cursor.fetchall()]
    cursor = await conn.execute(
        "UPDATE messages m SET text = NULL, removed_at = now(), stand = n.stand FROM"
        " (SELECT a.game_id, a.id, (SELECT max(k.stand) FROM messages k WHERE k.game_id = a.game_id"
        " AND k.team_id IS NOT DISTINCT FROM a.team_id)"
        " + row_number() OVER (PARTITION BY a.game_id, a.team_id ORDER BY a.nr) AS stand"
        " FROM messages a WHERE (a.account_id = %(konto)s"
        " OR a.game_id = %(spiel)s AND a.id = %(nachricht)s)"
        " AND a.game_id = ANY(%(gesperrt)s::uuid[]) AND a.removed_at IS NULL) n"
        " WHERE m.game_id = n.game_id AND m.id = n.id",
        werte,
    )
    return cursor.rowcount
