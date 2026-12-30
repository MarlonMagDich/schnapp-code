"""What people have reported, for the admin's chat. On the Werkstatt host: `betrieb/moderation.sh <command>`.

  list [--all]     open reports, the oldest first
  show <report>    one report with its context; for a message those around it
  photo <report>   the reported photo as JPEG on standard output
  remove <report>  removes the message or photo; for a person: replaces the name
  suspend <report> suspends the reported account: nothing works any more, connections end within seconds.
                   That takes the emergency button away too: refused during a running game without --anyway
  lift <report>    lifts the suspension
  done <report>    closes the report

<report> is the start of its id. `remove` and `suspend` leave the report open, `done` closes it.
"""

from __future__ import annotations

import argparse
import asyncio
import re
import sys
from pathlib import Path
from typing import Any

import psycopg
from psycopg.rows import dict_row

from schnapp import chat
from schnapp.settings import Settings

ERSATZNAME = "Spieler"
UMGEBUNG = 5  # messages shown before and after the reported one

_MELDUNG = (
    "SELECT r.*, g.name AS spiel, g.status, w.display_name AS wer, a.display_name AS wen,"
    " a.blocked_at IS NOT NULL AS gesperrt,"
    " (SELECT count(*) FROM reports o WHERE o.account_id = r.account_id) AS insgesamt"
    " FROM reports r JOIN games g ON g.id = r.game_id JOIN accounts a ON a.id = r.account_id"
    " LEFT JOIN accounts w ON w.id = r.reporter_id"
)


class Fehler(Exception):
    pass


async def _eine(conn: psycopg.AsyncConnection, anfang: str) -> dict[str, Any]:
    if not re.fullmatch(r"[0-9a-f-]{4,36}", anfang):
        raise Fehler("a report is named by at least 4 characters of its id")
    async with conn.cursor(row_factory=dict_row) as cursor:
        await cursor.execute(_MELDUNG + " WHERE r.id::text LIKE %s", (anfang + "%",))
        gefunden = await cursor.fetchall()
    if len(gefunden) != 1:
        raise Fehler("no such report" if not gefunden else "more than one report starts like this")
    return gefunden[0]


def _kopf(m: dict[str, Any]) -> str:
    stand = "done" if m["handled_at"] else "open"
    return (
        f"{str(m['id'])[:8]}  {m['created_at']:%Y-%m-%d %H:%M}  {stand}  {m['kind']}/{m['reason']}"
        f"  about „{m['wen']}“{' (suspended)' if m['gesperrt'] else ''}, reports about them: {m['insgesamt']}"
    )


async def liste(conn: psycopg.AsyncConnection, alle: bool) -> str:
    async with conn.cursor(row_factory=dict_row) as cursor:
        await cursor.execute(_MELDUNG + " WHERE r.handled_at IS NULL OR %s ORDER BY r.created_at", (alle,))
        zeilen = [_kopf(m) for m in await cursor.fetchall()]
    return "\n".join(zeilen) or "no reports"


async def zeigen(conn: psycopg.AsyncConnection, m: dict[str, Any], fotos: Path) -> str:
    aus = [
        _kopf(m),
        f"game: „{m['spiel'] or 'without a name'}“ ({m['status']}, {m['game_id']})",
        f"account: {m['account_id']}",
        f"reported by: {m['wer'] or 'deleted account'}",
        f"note: {m['note'] or '-'}",
    ]
    if m["kind"] == "nachricht":
        cursor = await conn.execute(
            "SELECT n.id = m.id, n.sent_at, a.display_name, n.text, m.team_id IS NULL"
            " FROM messages m JOIN messages n ON n.game_id = m.game_id"
            " AND n.team_id IS NOT DISTINCT FROM m.team_id AND n.nr BETWEEN m.nr - %(u)s AND m.nr + %(u)s"
            " JOIN accounts a ON a.id = n.account_id WHERE m.game_id = %(spiel)s AND m.id = %(id)s"
            " ORDER BY n.nr",
            {"u": UMGEBUNG, "spiel": m["game_id"], "id": m["target_id"]},
        )
        for i, (diese, zeit, name, text, gemeinsam) in enumerate(await cursor.fetchall()):
            if i == 0:
                aus.append("common chat:" if gemeinsam else "team chat:")
            inhalt = "(removed)" if text is None else text.replace("\n", "\n      ")
            aus.append(f"{'>>' if diese else '  '} {zeit:%H:%M} {name or 'deleted account'}: {inhalt}")
    elif m["kind"] == "foto":
        da = (fotos / f"{m['target_id']}.jpg").is_file()
        aus.append("photo: stored, see it with `photo`" if da else "photo: removed")
    return "\n".join(aus)


async def entfernen(conn: psycopg.AsyncConnection, m: dict[str, Any], fotos: Path) -> str:
    if m["kind"] == "nachricht":
        async with conn.transaction():
            weg = await chat.entfernen(conn, nachricht=(m["game_id"], m["target_id"]))
        return "message removed" if weg else "message was removed before"
    if m["kind"] == "foto":  # the file first, as in `Fotos.verwerfen`
        (fotos / f"{m['target_id']}.jpg").unlink(missing_ok=True)
        await conn.execute("DELETE FROM photos WHERE id = %s", (m["target_id"],))
        return "photo removed"
    await conn.execute(
        "UPDATE accounts SET display_name = %s WHERE id = %s AND deleted_at IS NULL",
        (ERSATZNAME, m["account_id"]),
    )
    return f"name replaced by „{ERSATZNAME}“"


async def ausfuehren(
    settings: Settings, befehl: str, meldung: str = "", alle: bool = False, trotzdem: bool = False
) -> str | bytes:
    async with await psycopg.AsyncConnection.connect(settings.database_url, autocommit=True) as conn:
        if befehl == "list":
            return await liste(conn, alle)
        m = await _eine(conn, meldung)
        if befehl == "show":
            return await zeigen(conn, m, settings.photo_dir)
        if befehl == "photo":
            datei = settings.photo_dir / f"{m['target_id']}.jpg"
            if m["kind"] != "foto" or not datei.is_file():
                raise Fehler("this report has no stored photo")
            return datei.read_bytes()
        if befehl == "remove":
            return await entfernen(conn, m, settings.photo_dir)
        if befehl == "done":
            await conn.execute("UPDATE reports SET handled_at = now() WHERE id = %s", (m["id"],))
            return "report closed"
        if befehl == "suspend" and not trotzdem:
            cursor = await conn.execute(
                "SELECT 1 FROM players p JOIN games g ON g.id = p.game_id WHERE p.account_id = %s"
                " AND p.left_at IS NULL AND g.status IN ('laeuft', 'pausiert')",
                (m["account_id"],),
            )
            if await cursor.fetchone():
                raise Fehler("in a running game, the emergency button would be gone: wait, or add --anyway")
        await conn.execute(
            "UPDATE accounts SET blocked_at = CASE WHEN %s THEN now() END WHERE id = %s"
            " AND deleted_at IS NULL",
            (befehl == "suspend", m["account_id"]),
        )
        return "account suspended" if befehl == "suspend" else "suspension lifted"


def _main() -> None:
    parser = argparse.ArgumentParser(
        prog="moderation", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    befehle = parser.add_subparsers(dest="befehl", required=True, metavar="command")
    befehle.add_parser("list").add_argument("--all", action="store_true", dest="alle")
    for name in ("show", "photo", "remove", "suspend", "lift", "done"):
        einer = befehle.add_parser(name)
        einer.add_argument("meldung")
        if name == "suspend":
            einer.add_argument("--anyway", action="store_true", dest="trotzdem")
    try:
        aus = asyncio.run(ausfuehren(Settings.from_env(), **vars(parser.parse_args())))
    except Fehler as fehler:
        sys.exit(str(fehler))
    if isinstance(aus, bytes):
        sys.stdout.buffer.write(aus)
    else:
        print(aus)


if __name__ == "__main__":
    _main()
