"""Team chat and common chat over the real server."""

import asyncio
import json
import uuid

import psycopg
import pytest
from spielhilfe import HIER
from test_live import firebase, gruppe, settings  # noqa: F401  (fixtures)

from schnapp import chat
from schnapp.limits import RateLimiter

regel = pytest.mark.regel


def texte(handy, team=None):
    """What this phone has got of one chat, the newest state of each message."""
    stand = {}
    for n in handy.roh:
        for m in n["liste"] if n["art"] == "chat" else ():
            stand[m["id"]] = m
    return [m["text"] for m in stand.values() if m["team"] == team]


async def sagt(handy, text, an="alle", **mehr):
    return await handy.tue("chat_senden", an=an, text=text, **mehr)


@regel("S-120")
async def test_team_chat_stays_in_the_team(gruppe):  # noqa: F811
    g = gruppe
    await g.starten()
    fuechse, dachse = g.teams["Füchse"], g.teams["Dachse"]
    assert (await sagt(g.a, "Geheim: hinter der Kirche", "team"))["ok"]
    assert (await sagt(g.b, "Wir gehen zum See", "team"))["ok"]
    assert (await g.b.tue("notfall_ausloesen", ort=HIER))["ok"]  # opens the places, never the chat
    assert (await sagt(g.a, "Geheim: wir kommen", "team"))["ok"]
    assert (await sagt(g.a, "Hallo zusammen"))["ok"]
    await g.b.bis(lambda: texte(g.b) == ["Hallo zusammen"])
    await g.a.bis(lambda: len(texte(g.a, fuechse)) == 2)
    assert texte(g.b, dachse) == ["Wir gehen zum See"] and texte(g.b, fuechse) == []
    assert "Geheim" not in json.dumps(g.b.roh) and "See" not in json.dumps(g.a.roh)
    # A phone that names the other chat gets nothing of it, and no number tells how much there is
    neu = await g.handy("b").verbinden(chat={fuechse: 0, "alle": 0})
    await neu.bis(lambda: texte(neu))
    assert "Geheim" not in json.dumps(neu.roh)
    alle = [m for n in neu.roh if n["art"] == "chat" for m in n["liste"]]
    assert sorted((m["team"] == dachse, m["nr"], m["stand"]) for m in alle) == [(False, 1, 1), (True, 1, 1)]
    await neu.trennen()


@regel("S-120")
async def test_only_members_and_only_since_they_joined(gruppe):  # noqa: F811
    g = gruppe
    assert (await sagt(g.a, "vorher"))["ok"] and (await sagt(g.a, "vorher im Team", "team"))["ok"]
    fremd = g.handy("c")
    await fremd.verbinden()
    assert fremd.fehler == "nicht_dabei" and "vorher" not in json.dumps(fremd.roh)
    await g.direkt("beitreten", "c")
    c = await g.handy("c").verbinden()
    assert (await sagt(c, "x", "team"))["fehler"] == "kein_team"
    assert (await c.tue("beitreten", team=g.teams["Füchse"]))["ok"]
    assert (await sagt(g.a, "nachher", "team"))["ok"]
    await c.bis(lambda: texte(c, g.teams["Füchse"]) == ["nachher"])
    assert texte(c) == []
    # Changes sides in the lobby: from now on the other chat
    assert (await c.tue("beitreten", team=g.teams["Dachse"]))["ok"]
    assert (await sagt(g.a, "ohne c", "team"))["ok"] and (await sagt(g.b, "mit c", "team"))["ok"]
    await c.bis(lambda: texte(c, g.teams["Dachse"]) == ["mit c"])
    assert "ohne c" not in json.dumps(c.roh)
    await c.trennen()


async def test_dead_zone_and_repetition(gruppe):  # noqa: F811
    g, kennung = gruppe, str(uuid.uuid4())
    await sagt(g.a, "eins")
    await g.b.bis(lambda: texte(g.b) == ["eins"])
    await g.b.trennen()
    assert (await sagt(g.a, "zwei", id=kennung, vor=600))["ok"]
    assert (await sagt(g.a, "zwei", id=kennung))["ok"]  # the receipt was lost
    await g.b.verbinden(chat={"alle": 1})
    await g.b.bis(lambda: texte(g.b) == ["eins", "zwei"])
    [n] = [m for n in g.b.roh if n["art"] == "chat" for m in n["liste"] if m["id"] == kennung]
    with psycopg.connect(g.database) as c:
        zeile = c.execute(
            "SELECT count(*), extract(epoch FROM max(sent_at - written_at)) FROM messages WHERE id = %s",
            (kennung,),
        ).fetchone()
    assert zeile[0] == 1 and 599 < zeile[1] < 610 and n["nr"] == 2
    # The id of somebody else's message changes nothing
    assert (await sagt(g.b, "drei", id=kennung))["fehler"] == "eingabe_ungueltig"


@regel("S-121")
async def test_limits(gruppe, monkeypatch):  # noqa: F811
    g = gruppe
    for falsch in ("", " \n ", "x" * 501, "\u202e", 5):
        assert (await sagt(g.a, falsch))["fehler"] == "eingabe_ungueltig"
    assert (await sagt(g.a, "x" * 500))["ok"]
    g.app.state.chatlimit = RateLimiter(2)
    assert [(await sagt(g.a, "y"))["ok"] for _ in range(3)] == [True, True, False]
    q = await sagt(g.a, "y")
    assert (q["fehler"], q["endgueltig"]) == ("zu_viele_anfragen", False)
    monkeypatch.setattr(chat, "JE_CHAT", 3)
    assert (await sagt(g.b, "y"))["fehler"] == "chat_voll"


def test_text_is_cleaned():
    assert chat.saeubern(" a\r\nb\u202e\u0007\n\n\n\nc 👩\u200d🚒 ") == "a\nb\n\nc 👩\u200d🚒"


@regel("S-122", "S-123")
async def test_removed_text_and_end_of_the_game(gruppe):  # noqa: F811
    g = gruppe
    for text in ("eins", "böse", "drei"):
        await sagt(g.a, text)
    await sagt(g.a, "Team", "team")
    await g.b.bis(lambda: len(texte(g.b)) == 3)
    with psycopg.connect(g.database) as c:
        [kennung] = c.execute("SELECT id FROM messages WHERE text = 'böse'").fetchone()
    async with g.app.state.pool.connection() as conn, conn.transaction():
        assert await chat.entfernen(conn, nachricht=(g.spiel, kennung)) == 1
    # The server notices what a script has done
    async with asyncio.timeout(10):
        await g.b.bis(lambda: texte(g.b) == ["eins", None, "drei"])
    # Everything of an account, each chat with its own numbers
    async with g.app.state.pool.connection() as conn, conn.transaction():
        assert await chat.entfernen(conn, konto=uuid.UUID(g.konten["a"])) == 3
    await g.a.bis(lambda: texte(g.a) == [None] * 3 and texte(g.a, g.teams["Füchse"]) == [None])
    assert (await g.a.tue("spiel_abbrechen"))["ok"]
    assert (await sagt(g.a, "noch was"))["fehler"] == "falsche_phase"
    with psycopg.connect(g.database) as c:
        c.execute("DELETE FROM games")
        assert c.execute("SELECT count(*) FROM messages").fetchone() == (0,)
