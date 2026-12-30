import asyncio
import json
import time
import uuid
from dataclasses import replace
from datetime import timedelta

import psycopg
import pytest
from firebase import FakeFirebase
from livehilfe import Handy, konto_anlegen, server
from spielhilfe import HIER, regeln
from websockets.asyncio.client import connect

from schnapp.live import protokoll, verbindung, zentrale
from schnapp.settings import Settings
from schnapp.spiel.kern import Aktion


@pytest.fixture(scope="module")
def firebase():
    f = FakeFirebase()
    for uid in ("a", "b", "c"):
        f.users[uid] = {"localId": uid, "validSince": "0"}
    return f


@pytest.fixture
def settings(database, tmp_path, firebase):
    return Settings(
        database_url=database,
        photo_dir=tmp_path,
        firebase_project=firebase.account["project_id"],
        firebase_service_account=firebase.account,
        pool_size=2,
    )


class Gruppe:
    """Players a (host), b and c in a game; a and b each found a team."""

    def __init__(self, app, firebase, database):
        self.app, self.firebase, self.database = app, firebase, database

    async def aufbauen(self):
        self.konten = {uid: str(konto_anlegen(self.database, uid)) for uid in "abc"}
        self.spiel = await self.app.state.ablage.anlegen(self.konten["a"], "klassisch", regeln())
        await self.direkt("beitreten", "b")
        self.a, self.b = await self.handy("a").verbinden(), await self.handy("b").verbinden()
        for wer, name, farbe in ((self.a, "Füchse", "rot"), (self.b, "Dachse", "blau")):
            assert (await wer.tue("team_anlegen", name=name, farbe=farbe, symbol="stern"))["ok"]
        await self.b.bis(lambda: self.b.arten().count("team_angelegt") == 2)
        self.teams = {x["name"]: t for t, x in self.b.sicht["teams"].items()}
        return self

    def handy(self, uid, **claims):
        return Handy(self.app, self.firebase.token(sub=uid, **claims), self.spiel)

    async def direkt(self, art, uid, **daten):
        """Around the live connection, as the routes of BA-09 will do."""
        jetzt = self.app.state.ablage.uhr()
        aktion = Aktion(art, jetzt, jetzt, self.konten[uid], daten=daten)
        await self.app.state.ablage.ausfuehren(self.spiel, aktion)

    async def starten(self):
        ordnung = [self.teams["Füchse"], self.teams["Dachse"]]
        assert (await self.a.tue("spiel_starten", ort=HIER, reihenfolge=ordnung))["ok"]
        await self.b.bis(lambda: self.b.sicht["phase"] == "verstecken")


@pytest.fixture
async def gruppe(settings, firebase, database):
    async with server(settings, firebase) as app:
        g = await Gruppe(app, firebase, database).aufbauen()
        yield g
        for h in (g.a, g.b):
            await h.trennen()


async def test_both_phones_follow_the_game(gruppe):
    await gruppe.starten()
    assert gruppe.b.arten()[-2:] == ["spiel_gestartet", "runde_begonnen"]
    assert gruppe.a.sicht["runde"]["mitte"] is None and "mitte" not in gruppe.b.sicht["runde"]
    vorher = len(gruppe.b.roh)
    assert (await gruppe.a.tue("hier_verstecken", ort=HIER | {"genauigkeit_m": 5}))["ok"]
    await gruppe.a.bis(lambda: gruppe.a.sicht["runde"]["mitte"] == HIER | {"genauigkeit_m": 5})
    assert (await gruppe.a.tue("pausieren"))["ok"]
    await gruppe.b.bis(lambda: gruppe.b.sicht["stopps"] == ["pause"])
    neu = gruppe.b.roh[vorher:]  # the seeker got the pause and nothing before it
    assert [n["art"] for n in neu] == ["ereignisse", "sicht"]
    assert [e["art"] for e in neu[0]["liste"]] == ["pause_begonnen"]
    assert set(neu[1]["felder"]) == {"stopps", "spieluhr"}


async def test_catching_up_after_a_dead_zone(gruppe, settings, firebase):
    await gruppe.starten()
    await gruppe.b.trennen()
    for was in ("pausieren", "fortsetzen", "pausieren"):
        assert (await gruppe.a.tue(was))["ok"]
    vorher = len(gruppe.b.roh)
    await gruppe.b.verbinden()
    neu = gruppe.b.roh[vorher:]
    assert [n["art"] for n in neu] == ["willkommen", "ereignisse", "sicht"]
    assert not neu[0]["von_vorn"] and len(neu[1]["liste"]) == 3 and neu[2]["voll"]
    # Nothing new: no message, but the full view
    await gruppe.b.trennen()
    vorher = len(gruppe.b.roh)
    await gruppe.b.verbinden()
    assert [n["art"] for n in gruppe.b.roh[vorher:]] == ["willkommen", "sicht"]
    # The same after a restart of the server
    vollstaendig = gruppe.b.liste
    await gruppe.b.trennen()
    async with server(settings, firebase) as neu_gestartet:
        neues = Handy(neu_gestartet, gruppe.b.token, gruppe.spiel)
        await neues.verbinden()
        assert neues.liste == vollstaendig and neues.sicht == gruppe.b.sicht
        await neues.trennen()


@pytest.mark.parametrize("stand", [{"strom": "alt", "nr": 2}, {"nr": 999}, {"strom": None}])
async def test_unknown_position_starts_anew(gruppe, stand):
    vorher = list(gruppe.b.liste)
    await gruppe.b.trennen()
    await gruppe.b.verbinden(**stand)
    assert gruppe.b.liste == vorher
    assert [n for n in gruppe.b.roh if n["art"] == "willkommen"][-1]["von_vorn"]


async def test_many_messages_come_in_portions(gruppe, monkeypatch):
    monkeypatch.setattr(verbindung, "STAPEL", 2)
    neues = await gruppe.handy("b").verbinden()
    assert neues.liste == gruppe.b.liste and len(neues.liste) >= 4
    assert all(len(n["liste"]) <= 2 for n in neues.roh if n["art"] == "ereignisse")
    await neues.trennen()


async def test_who_may_connect(gruppe, firebase, database):
    for token, spiel, fehler in (
        ("x", gruppe.spiel, "anmeldung_ungueltig"),
        (firebase.token(sub="b", exp=int(time.time()) - 60), gruppe.spiel, "anmeldung_ungueltig"),
        (firebase.token(sub="c"), gruppe.spiel, "nicht_dabei"),
        (firebase.token(sub="b"), uuid.uuid4(), "nicht_dabei"),
        (firebase.token(sub="u1"), gruppe.spiel, "konto_fehlt"),
        (firebase.token(sub="b"), "x", "eingabe_ungueltig"),
    ):
        h = await Handy(gruppe.app, token, spiel).verbinden()
        await h._liest
        assert (h.fehler, h.code, [n["art"] for n in h.roh]) == (fehler, 4000, ["fehler"])
    with psycopg.connect(database) as conn:
        conn.execute("UPDATE accounts SET blocked_at = now() WHERE firebase_uid = 'b'")
    h = await gruppe.handy("b").verbinden()
    assert h.fehler == "konto_gesperrt"


async def test_old_app(gruppe, monkeypatch):
    monkeypatch.setattr(protokoll, "AELTESTES", 2)
    h = await gruppe.handy("b").verbinden()
    assert h.fehler == "app_veraltet" and h.roh[0]["meldung"].startswith("Bitte aktualisieren")


async def test_first_message_must_be_the_sign_in(gruppe, monkeypatch):
    adresse = f"ws://127.0.0.1:{gruppe.app.state.port}/v1/live"
    for text, fehler in (
        ('{"art":"ping"}', "anmeldung_fehlt"),
        ("[]", "eingabe_ungueltig"),
        ("{", "eingabe_ungueltig"),
    ):
        async with connect(adresse) as ws:
            await ws.send(text)
            assert json.loads(await ws.recv())["fehler"] == fehler
    monkeypatch.setattr(protokoll, "ANMELDEFRIST", 0.05)
    async with connect(adresse) as ws, asyncio.timeout(5):
        await ws.wait_closed()


async def test_signs_of_life(gruppe, monkeypatch):
    await gruppe.b.ws.send('{"art":"ping"}')
    await gruppe.b.bis(lambda: gruppe.b.roh[-1]["art"] == "pong")
    monkeypatch.setattr(protokoll, "STILLE", 0.1)
    h = await gruppe.handy("b").verbinden()
    async with asyncio.timeout(5):
        await h._liest
    assert (h.fehler, h.code) == (None, 1001)


async def test_token_runs_out_and_is_renewed(gruppe, firebase, monkeypatch):
    monkeypatch.setattr(verbindung, "LEEWAY", 0)
    bald = int(time.time()) + 2
    altes, neues = [await gruppe.handy("b", exp=bald).verbinden() for _ in range(2)]
    await neues.ws.send(json.dumps({"art": "token", "token": firebase.token(sub="b")}))
    async with asyncio.timeout(5):
        await altes._liest
    assert altes.fehler == "anmeldung_ungueltig"
    assert (await neues.tue("standort", ort=HIER))["fehler"] == "falsche_phase"  # still connected
    await neues.ws.send(json.dumps({"art": "token", "token": firebase.token(sub="a")}))
    await neues._liest
    assert neues.fehler == "anmeldung_ungueltig"


async def test_blocked_while_connected(gruppe, database, monkeypatch):
    monkeypatch.setattr(verbindung, "NACHPRUEFEN", 0.05)
    h = await gruppe.handy("b").verbinden()
    with psycopg.connect(database) as conn:
        conn.execute("UPDATE accounts SET blocked_at = now() WHERE firebase_uid = 'b'")
    await h._liest
    assert h.fehler == "konto_gesperrt"


async def test_removed_player_gets_nothing_more(gruppe):
    assert (await gruppe.a.tue("spieler_entfernen", spieler=gruppe.konten["b"]))["ok"]
    await gruppe.b._liest
    assert gruppe.b.fehler == "nicht_dabei" and gruppe.b.arten()[-1] == "spieler_gegangen"
    assert (await gruppe.handy("b").verbinden()).fehler == "nicht_dabei"
    # Not even through an action that was on its way
    jetzt = gruppe.app.state.ablage.uhr()
    aktion = Aktion("beitreten", jetzt, jetzt, gruppe.konten["b"], daten={"team": gruppe.teams["Füchse"]})
    with pytest.raises(Exception, match="nicht_dabei"):
        await gruppe.app.state.ablage.ausfuehren(gruppe.spiel, aktion, nur_mitglied=True)


async def test_receipts(gruppe, monkeypatch):
    kennung = str(uuid.uuid4())
    vorher = len(gruppe.b.liste)
    daten = {"was": "notfall_zustimmen", "id": kennung}
    erste = await gruppe.b.tue(**daten)
    assert (erste["ok"], erste["endgueltig"], erste["fehler"]) == (False, True, "falsche_phase")
    assert erste["meldung"] == "Das geht gerade nicht."
    for was, felder, fehler in (
        ("zone_wechseln", {}, "aktion_unbekannt"),
        ("frage_stellen", {}, "eingabe_ungueltig"),
        ("gibtsnicht", {}, "aktion_unbekannt"),
        ("beitreten", {"team": "x"}, "eingabe_ungueltig"),
        ("pausieren", {"ort": HIER}, "eingabe_ungueltig"),
        ("standort", {"ort": {"lat": 100, "lon": 0}}, "eingabe_ungueltig"),
    ):
        assert (await gruppe.b.tue(was, **felder))["fehler"] == fehler

    async def kaputt(*_, **__):
        raise psycopg.OperationalError

    with monkeypatch.context() as m:
        m.setattr(gruppe.app.state.ablage, "ausfuehren", kaputt)
        q = await gruppe.b.tue("pausieren")
        assert (q["endgueltig"], q["fehler"]) == (False, "nicht_verfuegbar")
        m.setattr(gruppe.app.state.account_limiter, "allow", lambda _: False)
        q = await gruppe.b.tue("pausieren")
        assert (q["endgueltig"], q["fehler"]) == (False, "zu_viele_anfragen")
    assert len(gruppe.b.liste) == vorher


async def test_action_delivered_twice_counts_once(gruppe):
    await gruppe.starten()
    kennung = str(uuid.uuid4())
    for _ in range(2):  # the receipt of the first one got lost
        assert (await gruppe.a.tue("pausieren", id=kennung))["ok"]
        await gruppe.a.trennen()
        await gruppe.a.verbinden()
    assert gruppe.a.arten().count("pause_begonnen") == 1


async def test_wrong_clock_of_a_phone_does_not_matter(gruppe, database):
    await gruppe.starten()
    vor = (0, 40, 40, 3600 * 24 * 60)
    for uhr, sekunden in zip(
        (timedelta(days=3), timedelta(days=-900), timedelta(), timedelta()), vor, strict=True
    ):
        # Counts whenever it happened, unlike a location from before the game (S-94)
        assert (await gruppe.b.tue("notfall_ausloesen", ort=HIER, vor=sekunden, uhr=uhr))["ok"]
    with psycopg.connect(database) as conn:
        zeilen = conn.execute(
            "SELECT extract(epoch FROM received_at - occurred_at)::int FROM events"
            " WHERE kind = 'notfall_ausgeloest' ORDER BY seq"
        ).fetchall()
    assert [z[0] for z in zeilen] == [0, 40, 40, 14 * 24 * 3600]


async def test_only_the_newest_connections_stay(gruppe):
    neue = [await gruppe.handy("b").verbinden() for _ in range(3)]
    await gruppe.b._liest
    assert (gruppe.b.fehler, gruppe.b.code) == (None, 1001)
    assert all(n.code is None for n in neue)
    for n in neue:
        await n.trennen()


async def test_host_out_of_reach(gruppe, monkeypatch):
    z = gruppe.app.state.zentrale
    await z.gastgeber_pruefen()
    assert gruppe.b.sicht["gastgeber_weg_seit"] is None
    await gruppe.a.trennen()
    await z.gastgeber_pruefen()
    assert gruppe.b.sicht["gastgeber_weg_seit"] is None  # may come back at once
    monkeypatch.setattr(zentrale, "GASTGEBER_GEDULD", 0)
    await z.gastgeber_pruefen()
    await gruppe.b.bis(lambda: gruppe.b.sicht["gastgeber_weg_seit"])
    await gruppe.a.verbinden()
    await z.gastgeber_pruefen()
    await gruppe.b.bis(lambda: gruppe.b.sicht["gastgeber_weg_seit"] is None)


async def test_broken_stream_is_read_again(gruppe):
    """Something changed the game without the hub noticing: nobody may be told a wrong state."""
    ablage = gruppe.app.state.ablage
    beobachter, ablage.beobachter = ablage.beobachter, None
    await gruppe.direkt("beitreten", "c")
    ablage.beobachter = beobachter
    await gruppe.direkt("verlassen", "c")
    await gruppe.b._liest
    assert gruppe.b.code == 1001
    await gruppe.b.verbinden()
    assert gruppe.b.arten()[-2:] == ["spieler_beigetreten", "spieler_gegangen"]


async def test_logs_contain_nothing_personal(settings, firebase, database, caplog):
    with caplog.at_level("INFO"):
        async with server(replace(settings, pool_size=3), firebase) as app:
            g = await Gruppe(app, firebase, database).aufbauen()
            await g.starten()
            await g.a.tue("hier_verstecken", ort=HIER)
            await g.a.trennen()
            await g.b.trennen()
    for geheim in (g.a.token[:20], "47.66", "Füchse", "127.0.0.1"):
        assert geheim not in "\n".join(r.getMessage() for r in caplog.records if r.name.startswith("schnapp"))
