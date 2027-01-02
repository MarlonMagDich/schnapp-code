"""Test games: a whole game in which simulated players play both sides, on a clock the test turns itself."""

import asyncio
import random
from collections import Counter
from datetime import UTC, datetime, timedelta
from itertools import pairwise
from uuid import UUID

import pytest
from regelhilfe import regel
from test_api import client, firebase, settings  # noqa: F401  (fixtures)
from test_spiele import KREIS, gruppe, leute  # noqa: F401

from schnapp import hinweis
from schnapp.geo.kugel import entfernung_m
from schnapp.live import sichtbar
from schnapp.spiel import karten
from schnapp.spiel.kern import Spiel
from schnapp.spiel.regeln import standardregeln
from schnapp.testspiel import betrieb
from schnapp.testspiel.mitspieler import AM_ZIEL_M, TEMPO_M_S, Mitspieler, Umfeld, Zug, richtung, verschoben

HIER = {"lat": 47.66, "lon": 9.17}


class Zeit:
    def __init__(self):
        self.jetzt = datetime.now(UTC)

    def __call__(self):
        return self.jetzt


@pytest.fixture
def app(client):  # noqa: F811
    return client._transport.app.state


@pytest.fixture
def zeit(app, monkeypatch):
    """The clock of the server; the simulated players move only when the test says so."""
    monkeypatch.setattr(Spiel, "ortung_ueberwachen", True)

    async def nichts():
        return None

    monkeypatch.setattr(app.testspiele, "runde", nichts)
    # A game shuffles the cards and replaces questions by chance of the system: without this a seeded
    # game still differs from run to run. Only the games get the seed, `random` itself stays as it is
    anlegen = Spiel.__init__

    def wiederholbar(self, *args, **kwargs):
        anlegen(self, *args, **kwargs)
        self.zufall = random.Random(1)

    monkeypatch.setattr(Spiel, "__init__", wiederholbar)
    uhr = Zeit()
    app.ablage.uhr = uhr
    return uhr


async def beginnen(gruppe, rolle, **mehr):  # noqa: F811
    status, antwort = await gruppe.frage("mia", "POST", "/v1/testspiel", {"rolle": rolle, **mehr})
    assert status == 200, antwort
    return antwort["spiel"]


def ereignisse(gruppe, spiel):  # noqa: F811
    sql = "SELECT kind, account_id::text, team_id::text, payload, location, occurred_at FROM events"
    return gruppe.sql(f"{sql} WHERE game_id = %s ORDER BY seq", spiel)


async def spielen(app, gruppe, zeit, spiel, samen, sekunden=1500, nebenbei=None):  # noqa: F811
    """Everybody is simulated here, the person too, who also starts the rounds."""
    ich = gruppe.konten["mia"]
    simulierte = [
        str(z[0]) for z in gruppe.sql("SELECT id FROM accounts WHERE simulated ORDER BY display_name")
    ]
    t = app.testspiele
    for i, konto in enumerate([ich, *simulierte]):
        t._koepfe[spiel, konto] = Mitspieler(konto, random.Random(samen + i))
    for _ in range(int(sekunden / betrieb.SCHRITT_S)):
        zeit.jetzt += timedelta(seconds=betrieb.SCHRITT_S)
        for s in await app.ablage.faellige():
            await app.ablage.fortschreiben(s)
        phase = await app.ablage.ansehen(spiel, lambda s: s.z.phase)
        if phase == "ende":
            return
        if phase == "wechsel":
            await t._tun(spiel, ich, "runde_starten", {}, HIER | {"genauigkeit_m": 5})
        for konto in (ich, *simulierte):
            await t.schritt(spiel, konto)
            if nebenbei:
                await nebenbei()
    raise AssertionError(f"not over: {phase}")


@regel("S-160", "S-161")
@pytest.mark.parametrize(("rolle", "samen"), [("sucher", 1), ("verstecker", 2)])
async def test_a_whole_game(app, gruppe, zeit, rolle, samen):  # noqa: F811
    spiel = UUID(await beginnen(gruppe, rolle, ort=HIER))
    await spielen(app, gruppe, zeit, spiel, samen)
    alle = ereignisse(gruppe, spiel)
    arten = Counter(e[0] for e in alle)
    assert arten["runde_beendet"] == arten["runde_begonnen"] == 2
    assert alle[-1][0] == "spiel_beendet" and alle[-1][3]["grund"] in ("alle_dran", "zeit")
    # Every part of the game is seen, not only its end
    assert arten["frage_gestellt"] >= 4 and arten["antwort_gesendet"] >= 3 and arten["karten_gewaehlt"] >= 2
    assert arten["endphase_begonnen"] and arten["fund_bestaetigt"] and arten["mitte_gesetzt"] >= 2
    assert not arten["standort_fehlt"]
    ich = gruppe.konten["mia"]
    erster = next(e[2] for e in alle if e[0] == "runde_begonnen")
    eigenes = next(e[2] for e in alle if e[0] == "team_angelegt" and e[1] == ich)
    assert (erster == eigenes) == (rolle == "verstecker")
    # Nobody walks faster than people do, and nobody leaves the area
    orte: dict = {}
    for e in alle:
        if e[0] == "standort":
            if vorher := orte.get(e[1]):
                weg, dauer = entfernung_m(vorher[0], e[4]), (e[5] - vorher[1]).total_seconds()
                assert weg <= TEMPO_M_S * 1.1 * dauer + AM_ZIEL_M + 1
            orte[e[1]] = e[4], e[5]
            assert entfernung_m(HIER, e[4]) <= betrieb.RADIUS_M + 1


async def test_everything_for_a_review_on_the_map(app, gruppe, zeit):  # noqa: F811
    """BA-18/T08: the ways, zones, start points and questions of every round stand in the history, with the
    clock of the game; the area and the rules of each round in their own rows (docs/architektur.md)."""
    spiel = UUID(await beginnen(gruppe, "sucher", ort=HIER))
    await spielen(app, gruppe, zeit, spiel, 5)
    alle = ereignisse(gruppe, spiel)
    teams = {e[2] for e in alle if e[0] == "team_angelegt"}
    regeln = gruppe.sql("SELECT rules FROM rounds WHERE game_id = %s ORDER BY number", spiel)
    grenzen = [i for i, e in enumerate(alle) if e[0] in ("runde_begonnen", "runde_beendet")]
    assert len(grenzen) == 2 * len(regeln) == 4
    for (von, bis), (r,) in zip(zip(grenzen[::2], grenzen[1::2], strict=True), regeln, strict=True):
        runde = alle[von : bis + 1]
        assert runde[0][4] and r["zonenradius_m"] > 0  # the start point
        # Photo and Reichweite are asked without a place: the way says where the team was then
        ohne = ("foto", "reichweite")
        fragen = [e for e in runde if e[0] == "frage_gestellt" and e[3]["art"] not in ohne]
        assert all(e[4] for e in fragen)
        assert all(e[4] for e in runde if e[0] in ("mitte_gesetzt", "thermometer_begonnen"))
        assert any(e[0] == "mitte_gesetzt" for e in runde)
        zeiten = [e[5] for e in runde]
        assert zeiten == sorted(zeiten)
        for team in teams:
            weg = [e[5] for e in runde if e[0] == "standort" and e[2] == team and e[4]]
            punkte = [zeiten[0], *weg, zeiten[-1]]
            luecken = [b - a for a, b in pairwise(punkte)]
            assert max(luecken) <= timedelta(minutes=2), (team, max(luecken))
    assert gruppe.sql("SELECT area->'form' IS NOT NULL, time_factor FROM games WHERE id = %s", spiel) == [
        (True, betrieb.FAKTOR)
    ]


@regel("S-162", "S-163", "S-164")
async def test_look_back_and_statistics(app, gruppe, zeit):  # noqa: F811
    """A played game, told from its history alone; as a test game it counts nowhere."""
    spiel = UUID(await beginnen(gruppe, "verstecker", ort=HIER))
    gesehen: dict = {}
    ich = gruppe.konten["mia"]

    def merken(s):
        sicht = sichtbar.sicht(s.z, s.z.spieler[ich].team)
        if sicht["runde"]:
            gesehen[str(sicht["runde"]["nr"])] = sicht["runde"]["antworten"]
        return sicht

    await spielen(app, gruppe, zeit, spiel, 2, nebenbei=lambda: app.ablage.ansehen(spiel, merken))
    status, r = await gruppe.frage("mia", "GET", f"/v1/spiele/{spiel}/rueckblick")
    assert status == 200 and r["test"] and r["fragen"]["1"] and r["fragen"] == gesehen
    # The same as everybody saw at the end, only without any place
    assert r["sicht"] == await app.ablage.ansehen(spiel, merken) | {"orte": {}}
    assert (await gruppe.frage("ben", "GET", f"/v1/spiele/{spiel}/rueckblick"))[1]["fehler"] == "nicht_dabei"

    leer = {"spiele": 0, "gewonnen": 0, "gefunden": 0, "laengste": None, "beste": [], "letzte": []}
    assert await gruppe.frage("mia", "GET", "/v1/statistik") == (200, leer)
    gruppe.sql("UPDATE games SET test_since = NULL, time_factor = 1 WHERE id = %s RETURNING id", spiel)
    _, s = await gruppe.frage("mia", "GET", "/v1/statistik")
    eigene, andere = r["sicht"]["ergebnisse"]
    assert eigene["team"] == r["team"]
    sieg = r["sicht"]["sieger"] == [r["team"]]
    assert (s["spiele"], s["gewonnen"], s["gefunden"]) == (1, int(sieg), int(r["team"] in andere["finder"]))
    assert s["laengste"]["versteckt_s"] == int(eigene["versteckt_s"])
    zeiten = {"Mia": eigene, "Mia (simuliert)": andere, "Ben (simuliert)": andere}
    assert {b["name"]: b["versteckt_s"] for b in s["beste"]} == {
        n: int(e["versteckt_s"]) for n, e in zeiten.items()
    }
    assert [b["name"] for b in s["beste"] if b["ich"]] == ["Mia"]
    assert s["beste"] == sorted(s["beste"], key=lambda b: -b["versteckt_s"])
    platz = next(w["platz"] for w in r["sicht"]["wertung"] if w["team"] == r["team"])
    [letztes] = s["letzte"]
    assert (letztes["spiel"], letztes["teams"], letztes["platz"]) == (str(spiel), 2, platz)
    gruppe.sql("UPDATE players SET left_at = now() WHERE account_id = %s RETURNING 1", ich)
    assert await gruppe.frage("mia", "GET", "/v1/statistik") == (200, leer)


@regel("S-164")
async def test_no_look_back_before_the_end(gruppe, zeit):  # noqa: F811
    spiel = await beginnen(gruppe, "sucher")
    status, antwort = await gruppe.frage("mia", "GET", f"/v1/spiele/{spiel}/rueckblick")
    assert (status, antwort["fehler"]) == (409, "falsche_phase")


@regel("S-162")
async def test_setting_up(app, gruppe, zeit):  # noqa: F811
    spiel = await beginnen(gruppe, "sucher")
    status, d = await gruppe.frage("mia", "GET", f"/v1/spiele/{spiel}")
    assert status == 200 and d["test"] and d["einladung"] is None and d["gebiet"]["name"] == "Leipzig"
    assert sorted(s["name"] for s in d["spieler"].values()) == ["Ben (simuliert)", "Mia", "Mia (simuliert)"]
    assert (await gruppe.frage("mia", "POST", f"/v1/spiele/{spiel}/einladung"))[1]["fehler"] == (
        "nicht_im_testspiel"
    )
    [eins] = (await gruppe.frage("mia", "GET", "/v1/spiele"))[1]["spiele"]
    assert eins["test"] and eins["stand"] == "laeuft"
    # The next one ends the one before and is no open game that counts
    zweites = await beginnen(gruppe, "verstecker")
    assert gruppe.sql("SELECT status FROM games WHERE id = %s", spiel) == [("abgebrochen",)]
    for _ in range(3):
        await gruppe.anlegen()
    assert len((await gruppe.frage("mia", "GET", "/v1/spiele"))[1]["spiele"]) == 4
    assert gruppe.sql("SELECT count(*) FROM accounts WHERE simulated") == [(2,)]
    assert zweites != spiel


async def test_nobody_gets_past_the_disclaimer(gruppe):  # noqa: F811
    gruppe.hinweis("mia", None)
    status, antwort = await gruppe.frage("mia", "POST", "/v1/testspiel", {"rolle": "sucher"})
    assert (status, antwort["fehler"]) == (403, "hinweis_fehlt")
    assert hinweis.VERSION  # simulated players have confirmed none and still take part


@regel("S-162")
async def test_limit_of_the_server(app, gruppe, zeit, monkeypatch):  # noqa: F811
    monkeypatch.setattr(betrieb, "GLEICHZEITIG", 1)
    await beginnen(gruppe, "sucher")
    await beginnen(gruppe, "sucher")  # the own one gives way
    status, antwort = await gruppe.frage("ben", "POST", "/v1/testspiel", {"rolle": "sucher"})
    assert (status, antwort["fehler"]) == (503, "zu_viele_testspiele")


@regel("S-162")
async def test_starts_at_the_same_time(app, gruppe, zeit, monkeypatch):  # noqa: F811
    """Neither two open games of one person nor more on the server than allowed."""
    monkeypatch.setattr(betrieb, "GLEICHZEITIG", 1)

    def start(wer):
        return gruppe.frage(wer, "POST", "/v1/testspiel", {"rolle": "sucher"})

    offen = "SELECT count(*) FROM games WHERE test_since IS NOT NULL AND status = 'laeuft'"
    assert [status for status, _ in await asyncio.gather(start("mia"), start("mia"))] == [200, 200]
    assert gruppe.sql(offen) == [(1,)]
    gruppe.sql("UPDATE games SET status = 'abgebrochen' RETURNING 1")
    antworten = await asyncio.gather(start("mia"), start("ben"))
    assert sorted(status for status, _ in antworten) == [200, 503]
    assert gruppe.sql(offen) == [(1,)]


@regel("S-163")
async def test_ended_before_a_round_counted(app, gruppe, zeit):  # noqa: F811
    """Still listed, as the way to its look back, but in none of the figures."""
    spiel = await beginnen(gruppe, "sucher")
    await app.testspiele._beenden(UUID(spiel), gruppe.konten["mia"])
    gruppe.sql("UPDATE games SET test_since = NULL, time_factor = 1 WHERE id = %s RETURNING id", spiel)
    _, s = await gruppe.frage("mia", "GET", "/v1/statistik")
    [letztes] = s.pop("letzte")
    assert (letztes["spiel"], letztes["teams"], letztes["platz"]) == (spiel, 2, None)
    assert s == {"spiele": 0, "gewonnen": 0, "gefunden": 0, "laengste": None, "beste": []}
    assert (await gruppe.frage("mia", "GET", f"/v1/spiele/{spiel}/rueckblick"))[0] == 200


@regel("S-160")
async def test_the_clock_runs_faster_only_there(app, gruppe, zeit):  # noqa: F811
    test, echt = UUID(await beginnen(gruppe, "sucher")), UUID(await gruppe.anlegen())
    ab = zeit.jetzt
    zeit.jetzt += timedelta(seconds=30)
    assert await app.ablage.jetzt(test) - ab == timedelta(seconds=30 * betrieb.FAKTOR)
    assert await app.ablage.jetzt(echt) - ab == timedelta(seconds=30)
    # The due time is stored as a real moment: hiding ends after a tenth of its minutes
    ((faellig,),) = gruppe.sql("SELECT next_due_at FROM games WHERE id = %s", test)
    assert faellig - ab <= timedelta(minutes=betrieb.VERSTECKZEIT_MIN / betrieb.FAKTOR)


async def test_an_equal_area_is_not_asked_for_twice(app, gruppe, zeit):  # noqa: F811
    erstes = await beginnen(gruppe, "sucher")
    gruppe.sql(
        "INSERT INTO game_maps (game_id, stops, lines, places, scope, loaded_at)"
        " VALUES (%s, '[]', '[]', '[]',"
        """ '{"halte": "alle", "linien": "alle", "orte": "alle"}', now())"""
        " ON CONFLICT (game_id) DO UPDATE SET stops = excluded.stops, lines = excluded.lines,"
        " places = excluded.places, scope = excluded.scope, loaded_at = excluded.loaded_at",
        erstes,
    )
    zweites = await beginnen(gruppe, "sucher")
    assert gruppe.sql("SELECT loaded_at IS NOT NULL FROM game_maps WHERE game_id = %s", zweites) == [(True,)]


def test_ways():
    ziel = verschoben(HIER, 1.0, 500)
    assert abs(entfernung_m(HIER, ziel) - 500) < 1
    assert abs(richtung(HIER, ziel) - 1.0) < 0.01


# --- single decisions ---


def umfeld(sicht, jetzt, **mehr):
    alles = {"im_gebiet": lambda o: True, "fragen": [], "moeglich": lambda o: True} | mehr
    return Umfeld(sicht=sicht, jetzt=jetzt, **alles)


def sicht(phase="suchen", stopps=(), team="a", **runde):
    regeln = standardregeln("klein").als_json() | {"zonenradius_m": 200}
    r = {"nr": 1, "team": "a", "startpunkt": HIER, "alte_zonen": [], "mitte": HIER, "funde": {}}
    r |= {"ziehungen": [], "fragen": {}, "hand": [], "handlimit": 4, "sucher_in_zone": [], "flueche": []}
    r |= {"antworten": [], "thermometer": {}, "versteck_ende_s": 600}
    return {
        "phase": phase,
        "stopps": list(stopps),
        "spieler": {"ich": {"team": team}},
        "notfall": None,
        "orte": {team: {"ort": HIER, "zeit": None}},
        "ortung": {"handy": "ich"},
        "regeln": regeln,
        "spieluhr": {"stand_s": 0, "seit": None},
        "runde": r | runde,
    }


def was(kopf, s, minuten=60):
    """All actions within some minutes, locations left out."""
    jetzt, zuege = datetime.now(UTC), []
    for i in range(minuten * 3):
        zuege += [
            z for z in kopf.schritt(umfeld(s, jetzt + timedelta(seconds=20 * i))) if z.was != "standort"
        ]
    return zuege


def test_a_claim_is_confirmed_only_in_the_zone():
    fund = {"b": {"stand": "offen", "eingang_s": 5}}
    for weg, erwartet in ((150, "fund_bestaetigen"), (900, "fund_bestreiten")):
        s = sicht(funde=fund)
        s["orte"]["b"] = {"ort": verschoben(HIER, 0, weg), "zeit": None}
        assert was(Mitspieler("ich", random.Random(1)), s, 2)[0].was == erwartet


def test_the_seekers_give_in_when_the_hiders_object():
    s = sicht(team="b", stopps=["streit"], funde={"b": {"stand": "streit", "eingang_s": 5}})
    assert {z.was for z in was(Mitspieler("ich", random.Random(1)), s)} == {"fund_zurueckziehen"}


def test_nothing_happens_in_a_pause():
    assert was(Mitspieler("ich", random.Random(1)), sicht(stopps=["pause"])) == []


def test_in_an_emergency_they_agree_with_the_people():
    s = sicht()
    s["notfall"] = {"orte": {"ich": {}}, "wahl": {"b": "beenden"}}
    assert was(Mitspieler("ich"), s, 1)[0] == Zug("notfall_zustimmen", {"wie": "beenden"})
    s["notfall"]["wahl"] = {}
    assert was(Mitspieler("ich"), s, 1) == []


def test_only_the_locating_phone_acts():
    s = sicht(hand=["veto-1"], fragen={"b": {"nr": 1, "foto": True}})
    s["ortung"]["handy"] = "andere"
    assert was(Mitspieler("ich", random.Random(1)), s) == []


def test_a_refused_card_is_not_tried_again():
    kopf, s = (
        Mitspieler("ich", random.Random(1)),
        sicht(hand=["veto-1"], fragen={"b": {"nr": 1, "foto": False}}),
    )
    s["runde"]["fragen"]["b"]["nr"] = 1
    zug = next(z for z in was(kopf, s) if z.was == "karte_spielen")
    kopf.abgelehnt(zug)
    assert not [z for z in was(kopf, s) if z.was == "karte_spielen"]


def test_time_bonuses_are_kept():
    ziehung = {"nr": 1, "karten": ["zeit5-1", "zeit10-1", "veto-1"], "behalten": 1}
    s = sicht(hand=["zeit5-2", "zeit5-3", "zeit5-4", "zeit5-5"], ziehungen=[ziehung])
    zug = was(Mitspieler("ich", random.Random(1)), s, 5)[0]
    assert zug.daten["karten"] == ["veto-1"] and len(zug.daten["abwerfen"]) == 1
    assert karten.karte("zeit5-1").bonus_min == 5
