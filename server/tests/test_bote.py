"""From what happens in a game to the message at Firebase, over the real server."""

import asyncio

import psycopg
import pytest
from spielhilfe import HIER
from test_live import firebase, gruppe, settings  # noqa: F401  (fixtures)

from schnapp import bote as b


async def warten(bedingung, frist=5):
    async with asyncio.timeout(frist):
        while not bedingung():  # noqa: ASYNC110
            await asyncio.sleep(0.01)


def schreiben(database, sql, *werte):
    with psycopg.connect(database) as conn:
        conn.execute(sql, werte)


@pytest.fixture
async def post(gruppe, firebase, database):  # noqa: F811
    """Phones `a` and `b` (Android); returns what arrived at one: (kind, subjects taken away)."""
    for uid in "ab":
        sql = "INSERT INTO devices (fid, account_id, system) VALUES (%s, %s, 'android')"
        schreiben(database, sql, uid, gruppe.konten[uid])
    firebase.pushes.clear()

    def an(fid):
        daten = [p["message"] for p in firebase.pushes if p["message"]["fid"] == fid]
        return [(n["data"].get("art"), n["data"].get("weg", "")) for n in daten]

    return an


async def test_event_reaches_everybody_else_once(gruppe, post):  # noqa: F811
    await gruppe.starten()
    await warten(lambda: post("b"))
    assert [art for art, _ in post("b")] == ["runde"] and not [x for x in post("a") if x[0]]
    assert (await gruppe.a.tue("pausieren", id="5b0c5c0e-6b1c-4a52-8a5e-0c6b3b0f5a11"))["ok"]
    await warten(lambda: post("b")[-1][0] == "pause")
    vorher = len(post("b"))
    # The phone sends it again because the receipt was lost: no second notification
    assert (await gruppe.a.tue("pausieren", id="5b0c5c0e-6b1c-4a52-8a5e-0c6b3b0f5a11"))["ok"]
    await asyncio.sleep(0.1)
    assert len(post("b")) == vorher
    assert "20,21" in post("b")[-1][1] and "20,21" in post("a")[-1][1]  # reminders planned on the phones


async def test_hiding_team_gets_it_silently(gruppe, post, firebase):  # noqa: F811
    await gruppe.starten()
    assert (await gruppe.a.tue("hier_verstecken", ort=HIER | {"genauigkeit_m": 5}))["ok"]
    firebase.pushes.clear()
    assert (await gruppe.b.tue("chat_senden", an="alle", text="Wo seid ihr?"))["ok"]
    assert (await gruppe.a.tue("chat_senden", an="alle", text="Am See"))["ok"]
    await warten(lambda: post("a") and post("b"))
    daten = {p["message"]["fid"]: p["message"]["data"] for p in firebase.pushes}
    assert daten["a"]["leise"] == "1" and "leise" not in daten["b"]
    assert "See" not in str(firebase.pushes) and "Wo seid" not in str(firebase.pushes)


async def test_lively_chat_is_put_together(gruppe, post, database, monkeypatch):  # noqa: F811
    monkeypatch.setattr(b, "CHAT_ABSTAND", 0.4)
    for n in range(4):
        assert (await gruppe.a.tue("chat_senden", an="alle", text=f"{n}"))["ok"]
    await warten(lambda: len(post("b")) == 2)
    await asyncio.sleep(0.5)
    assert post("b") == [("chat_alle", "")] * 2 and not post("a")
    sql = "INSERT INTO blocks (account_id, blocked_id) VALUES (%s, %s)"
    schreiben(database, sql, gruppe.konten["b"], gruppe.konten["a"])
    assert (await gruppe.a.tue("chat_senden", an="alle", text="noch da?"))["ok"]
    await asyncio.sleep(0.2)
    assert len(post("b")) == 2  # blocked people are not heard


async def test_what_piles_up_is_put_together(gruppe, post, monkeypatch):  # noqa: F811
    """While the first message is under way: a pause that is over again is told only once."""
    dienst = gruppe.app.state.push
    weiter, echt = asyncio.Event(), dienst.senden

    async def langsam(*args):
        await weiter.wait()
        return await echt(*args)

    await gruppe.starten()
    await warten(lambda: post("b"))
    monkeypatch.setattr(dienst, "senden", langsam)
    for was in ("pausieren", "fortsetzen", "pausieren", "fortsetzen"):
        assert (await gruppe.a.tue(was))["ok"]  # the game does not wait for Firebase
    weiter.set()
    await warten(lambda: not gruppe.app.state.bote._post)
    assert [art for art, _ in post("b") if art] == ["runde", "pause", "weiter"]


async def test_same_name_in_message_and_connection(gruppe, post, firebase):  # noqa: F811
    """The phone recognises what it has told already, and what is older than the last message."""
    await gruppe.starten()
    assert (await gruppe.a.tue("pausieren"))["ok"]
    assert (
        await gruppe.a.tue("chat_senden", id="5b0c5c0e-6b1c-4a52-8a5e-0c6b3b0f5a12", an="alle", text="x")
    )["ok"]
    await warten(lambda: [art for art, _ in post("b") if art] == ["runde", "pause", "chat_alle"])
    daten = [p["message"]["data"] for p in firebase.pushes if p["message"]["fid"] == "b"]
    await gruppe.b.bis(lambda: any(e["art"] == "pause_begonnen" for e in gruppe.b.liste))
    live = {e["art"]: e["marke"] for e in gruppe.b.liste}
    assert len(set(live.values())) == len(live)
    marken = {d["art"]: d["marke"] for d in daten if "art" in d}
    assert marken == {
        "runde": live["runde_begonnen"],
        "pause": live["pause_begonnen"],
        "chat_alle": "5b0c5c0e-6b1c-4a52-8a5e-0c6b3b0f5a12",
    }
    folgen = [int(d["folge"]) for d in daten]
    assert folgen == sorted(set(folgen))


async def test_only_the_alarm_sounds_in_the_hiding_place(gruppe, post, firebase):  # noqa: F811
    await gruppe.starten()
    assert (await gruppe.a.tue("hier_verstecken", ort=HIER | {"genauigkeit_m": 5}))["ok"]
    assert (await gruppe.b.tue("notfall_ausloesen", ort=HIER | {"genauigkeit_m": 5}))["ok"]
    assert (await gruppe.b.tue("chat_senden", an="alle", text="Hilfe"))["ok"]
    await warten(lambda: {"notfall", "chat_alle"} <= {art for art, _ in post("a")})
    daten = {d["art"]: d for p in firebase.pushes if "art" in (d := p["message"]["data"])}
    assert daten["notfall"]["alarm"] == "1" and "alarm" not in daten["chat_alle"]
    assert daten["chat_alle"]["leise"] == "1"
