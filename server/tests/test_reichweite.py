"""„Reichweite“: timetable service, reachable area, the question in the game; the centre stays possible."""

import asyncio
import json
import logging
import math
import random
from datetime import UTC, datetime, timedelta
from pathlib import Path

import httpx
import numpy as np
import pytest
from livehilfe import Handy, konto_anlegen, server
from shapely.geometry import Point
from spielhilfe import Partie, regeln
from test_api import bearer, firebase, settings  # noqa: F401  (fixtures)
from test_fragen import MITTE, abgelehnt, bei, flaechen, frage, gebiet, moeglich, partie, variante
from test_geo import ort, ziel

from schnapp.geo.kugel import entfernung_m
from schnapp.reichweite import dienst, runden
from schnapp.reichweite.dienst import KeinFahrplan, Motis, modi
from schnapp.reichweite.erreichbar import FUSS_M_MIN, HALT_M, RAD_M_MIN, Erreichbar
from schnapp.spiel import fragen
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Abfrage

regel = pytest.mark.regel
DATEN = Path(__file__).with_name("daten")
STADT, ZU_FUSS, AUSSERHALB = (
    (DATEN / f"fahrplan_{n}.json").read_bytes() for n in ("stadt", "zu_fuss", "ausserhalb")
)
AB = datetime(2027, 6, 1, 8, tzinfo=UTC)
NACHTS = {"nachtruhe": None}


# --- the service ---


def motis(antworten, **mehr):
    """`antworten`: function of the request, or one answer."""
    gefragt = []

    async def handler(request):
        gefragt.append(request)
        a = antworten(request) if callable(antworten) else antworten
        return await a if asyncio.iscoroutine(a) else a

    client = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    return Motis(client, "https://fahrplan/one-to-all", "Schnapp/1 (+https://x)", **mehr), gefragt


async def fahrzeiten(m, minuten=9, wahl=("BUS",)):
    return await m.fahrzeiten(ort(12.37311, 51.33972), AB, minuten, list(wahl), rad=False)


async def test_recorded_answer_of_a_city():
    m, _ = motis(httpx.Response(200, content=STADT))
    zeilen = await fahrzeiten(m)
    roh = json.loads(STADT)["all"]
    assert len(zeilen) == len(roh) > 20
    assert zeilen[0].tolist() == [
        roh[0]["place"]["lon"],
        roh[0]["place"]["lat"],
        roh[0]["duration"],
        roh[0]["k"] > 0,
    ]
    assert 0 < zeilen[:, 3].sum() < len(zeilen)  # by transport and on foot


async def test_only_place_time_and_transport_leave_the_server():
    m, gefragt = motis(httpx.Response(200, content=STADT))
    await fahrzeiten(m, wahl=modi(["bus", "tram"]))
    [r] = gefragt
    werte = dict(r.url.params)
    assert r.headers["user-agent"] == "Schnapp/1 (+https://x)"
    assert (werte["one"], werte["time"]) == ("51.340,12.373", "2027-06-01T08:00:00Z")
    assert werte["transitModes"] == "BUS,FUNICULAR,SUBWAY,TRAM"
    assert set(werte) == {
        *("one", "time", "maxTravelTime", "arriveBy", "transitModes", "preTransitModes", "maxPreTransitTime"),
        *("pedestrianSpeed", "cyclingSpeed", "useRoutedTransfers", "transferTimeFactor"),
    }


@pytest.mark.parametrize(
    "antwort",
    [
        httpx.Response(500),
        httpx.Response(422, json={"error": "too many results: 799562 > 524288"}),
        httpx.Response(200, content=AUSSERHALB),  # negative times outside the timetable
        httpx.Response(200, content=b"<html>"),
        httpx.Response(200, content=STADT[:3000]),
        # Cut off right after the list, with and without stops
        httpx.Response(200, content=b'{"all":[{"place":{"lat":51,"lon":12},"duration":1,"k":1}]'),
        httpx.Response(200, content=b'{"all":[]'),
        httpx.Response(200, content=b'{"all":[],"one":{"name":"A'),
        # The list inside another field, alone and beside the real one
        httpx.Response(200, content=b'{"x":{"all":[{"place":{"lat":51,"lon":12},"duration":1,"k":1}]}}'),
        httpx.Response(200, content=b'{"x":[{"all":[{"place":{"lat":51,"lon":12},"duration":1,"k":1}]}]}'),
        httpx.Response(200, content=b'{"x":{"all":[]}}'),
        httpx.Response(
            200, content=b'{"x":{"all":[{"place":{"lat":51,"lon":12},"duration":1,"k":1}]},"all":[]}'
        ),
        httpx.Response(200, content=b'[{"all":[]}]'),
        httpx.Response(200, content=b'{"all":[],"all":[{"place":{"lat":51,"lon":12},"duration":1,"k":1}]}'),
        httpx.Response(200, content=b'{"all":[{"place":{"lat":51,"lon":12},"duration":1,"k":1}],"all":[]}'),
        httpx.Response(200, content=b'{"all":[],"all":[]}'),
        httpx.Response(200, content=b'{"all":[{"place":{"lat":51}}]}'),
        httpx.Response(200, content=b'{"all":[{"place":{"lat":510,"lon":12},"duration":1,"k":1}]}'),
        httpx.Response(200, content=b'{"all":[{"place":{"lat":51,"lon":12},"duration":90,"k":1}]}'),
    ],
)
async def test_failures_of_the_service(antwort):
    with pytest.raises(KeinFahrplan):
        await fahrzeiten(motis(antwort)[0])


async def test_slow_dead_and_too_large(monkeypatch):
    async def langsam():
        await asyncio.sleep(5)

    with pytest.raises(KeinFahrplan):
        await fahrzeiten(motis(lambda r: langsam(), frist=0.05)[0])

    def tot(request):
        raise httpx.ConnectError("no network")

    with pytest.raises(KeinFahrplan):
        await fahrzeiten(motis(tot)[0])
    monkeypatch.setattr(dienst, "ANTWORT_MAX", 1000)
    with pytest.raises(KeinFahrplan):
        await fahrzeiten(motis(httpx.Response(200, content=STADT))[0])


async def test_limit_per_day(monkeypatch):
    monkeypatch.setattr(dienst, "JE_TAG", 2)
    m, gefragt = motis(httpx.Response(200, content=STADT))
    await fahrzeiten(m)
    await fahrzeiten(m)
    with pytest.raises(KeinFahrplan):
        await fahrzeiten(m)
    assert len(gefragt) == 2


async def test_nothing_reached():
    assert (await fahrzeiten(motis(httpx.Response(200, content=b'{"one":{},"all":[]}'))[0])).shape == (0, 4)


@regel("S-117")
def test_transport_of_the_service():
    fern = {"HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL", "COACH", "RAIL", "TRANSIT"}
    deutschlandticket = modi(["bus", "tram", "ubahn", "sbahn", "regionalzug", "faehre"])
    assert not fern & set(deutschlandticket)
    assert {"BUS", "TRAM", "SUBWAY", "SUBURBAN", "REGIONAL_RAIL", "FERRY"} <= set(deutschlandticket)
    assert fern & set(modi(["fernzug"])) == {"HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL"}
    assert "COACH" in modi(["fernzug", "bus"])
    assert modi([]) == modi(["rad"]) == modi(["rad", "auto"]) == []


# --- the area ---


def zeile(o, minuten):
    return [o["lon"], o["lat"], minuten]


@regel("S-117")
def test_circles():
    halt = bei(0, 20_000)
    e = Erreichbar.rechnen(MITTE, 30, FUSS_M_MIN, np.array([zeile(halt, 10), zeile(bei(1, 50_000), -1)]))
    for wo, erwartet in (
        (bei(1, 3000), True),
        (bei(1, 3400), False),
        (bei(0, 20_900), True),
        (bei(0, 21_400), False),
        (bei(1, 50_000), False),  # reached too late
    ):
        assert e.enthaelt(wo) == erwartet


def test_simplified_area_only_grows():
    w = random.Random(1)
    for zahl, umkreis in ((50, 3000), (9000, 40_000), (30_000, 40_000)):
        halte = np.array(
            [zeile(bei(w.uniform(0, 6.3), umkreis * w.random()), w.uniform(0, 40)) for _ in range(zahl)]
        )
        e = Erreichbar.rechnen(MITTE, 5, FUSS_M_MIN, halte)
        assert len(e.radien) <= runden_grenze()
        for lon, lat, minuten in halte[w.sample(range(zahl), 50)]:
            rand = ziel(ort(lon, lat), w.uniform(0, 6.3), minuten * FUSS_M_MIN + HALT_M - 1)
            assert e.enthaelt(rand)
        # Outside the game area nothing is kept, inside nothing is lost
        g = gebiet(umkreis=5000)
        nah = Erreichbar.rechnen(MITTE, 5, FUSS_M_MIN, halte, g.grenzen())
        for _ in range(300):
            wo = bei(w.uniform(0, 6.3), 5000 * w.random())
            genau = (
                any(
                    entfernung_m(wo, ort(lon, lat)) <= m * FUSS_M_MIN + HALT_M
                    for lon, lat, m in halte.tolist()
                )
                if zahl == 50
                else False
            )
            assert nah.enthaelt(wo) or not genau


def runden_grenze():
    from schnapp.reichweite.erreichbar import KREISE

    return KREISE


# --- random journeys through random timetables ---


class Netz:
    """Lines that run to and fro; the service knows the timetable, the hiders meet delays."""

    def __init__(self, w, breite=12_000, halte=60, linien=18):
        self.w = w
        self.halte = [bei(w.uniform(0, 6.3), breite * math.sqrt(w.random())) for _ in range(halte - 1)]
        self.halte.append(bei(1, 300))
        self.fahrten = []  # [(stop, minute), …]
        for _ in range(linien):
            weg = w.sample(range(halte - 1), w.randint(3, 8))
            weg.insert(w.randrange(len(weg)), halte - 1)  # every line passes the start
            takt, tempo = w.choice([7, 15, 30, 60]), w.uniform(300, 900)
            for start in np.arange(-60 + w.uniform(0, takt), 240, takt):
                for richtung in (weg, weg[::-1]):
                    zeit, fahrt = float(start), []
                    for a, b in zip([None, *richtung], richtung, strict=False):
                        zeit += 0 if a is None else 0.5 + self.weg(a, b) / tempo
                        fahrt.append((b, zeit))
                    self.fahrten.append(fahrt)

    def weg(self, a, b):
        return entfernung_m(self.halte[a], self.halte[b])

    def service(self, ab, minuten):
        """Earliest arrivals like the real service: changes on foot up to 15 minutes, whole minutes."""
        zeiten = {i: ab + entfernung_m(MITTE, h) / 102 for i, h in enumerate(self.halte)}
        verbindungen = sorted(
            (fahrt[i][1], nr, i) for nr, fahrt in enumerate(self.fahrten) for i in range(len(fahrt) - 1)
        )
        an_bord = set()
        for zeit, nr, i in verbindungen:
            von, (nach, an) = self.fahrten[nr][i][0], self.fahrten[nr][i + 1]
            if nr not in an_bord and zeiten[von] > zeit:
                continue
            an_bord.add(nr)
            for j in range(len(self.halte)):
                fuss = self.weg(nach, j) / 102
                if fuss <= 15 and an + fuss < zeiten[j]:
                    zeiten[j] = an + fuss
        return np.array(
            [
                [self.halte[i]["lon"], self.halte[i]["lat"], math.ceil(z - ab), 1]
                for i, z in zeiten.items()
                if z - ab <= minuten
            ]
        ).reshape(-1, 4)

    def reise(self, minuten, verspaetung):
        """Where somebody is after `minuten` who takes whatever comes, and how many vehicles it took."""
        w, zeit, wo, zahl = self.w, 0.0, MITTE, 0
        spaet = [w.uniform(0, verspaetung) for _ in self.fahrten]
        while True:
            fuss = [entfernung_m(wo, h) / FUSS_M_MIN for h in self.halte]
            moeglich = [
                (h, an + spaet[nr])
                for nr, fahrt in enumerate(self.fahrten)
                for stelle, (i, ab) in enumerate(fahrt[:-1])
                if fuss[i] <= 14 and zeit + fuss[i] <= ab + spaet[nr] <= zeit + fuss[i] + 15
                for h, an in fahrt[stelle + 1 :]
                if an + spaet[nr] <= minuten
            ]
            if not moeglich:
                break
            h, an = w.choice(moeglich)
            zeit, wo, zahl = an, self.halte[h], zahl + 1
        rest = (minuten - zeit) * FUSS_M_MIN
        return ziel(wo, w.uniform(0, 6.3), rest * w.random()), zahl


@regel("S-116", "S-119")
@pytest.mark.parametrize("nr", range(4))
def test_whatever_was_reached_stays_possible(nr):
    """On time always. With late connections the area may miss a place: then there is no answer."""
    w, g = random.Random(nr), gebiet(umkreis=25_000)
    [ebene] = g.ebenen()
    f, fehlt, gefahren, umgestiegen = fragen.frage("reichweite"), 0, 0, 0
    for minuten in (30, 60, 90):
        netz = Netz(w)
        vorher, nachher = runden.puffer_min(minuten)
        gesamt = vorher + minuten + nachher
        zeilen = netz.service(-vorher, gesamt)
        halte = np.column_stack([zeilen[:, :2], gesamt + 1 - zeilen[:, 2]])
        e = Erreichbar.rechnen(MITTE, minuten, FUSS_M_MIN, halte, g.grenzen())
        lage = fragen.Lage("gross", reichweite=e)
        dunkel = f.ausgeschlossen(ebene, lage, {}, None, "gezeigt")
        for verspaetung in [0] * 60 + [10] * 60:
            wo, zahl = netz.reise(minuten, verspaetung)
            gefahren, umgestiegen = gefahren + (zahl > 0), umgestiegen + (zahl > 1)
            try:
                assert f.antwort(lage, {}, None, wo) == "gezeigt"
            except Abgelehnt as grund:
                assert verspaetung and grund.code == "fahrplan_unvollstaendig"
                fehlt += 1
                continue
            assert not dunkel.intersects(Point(ebene.hin(np.array([[wo["lon"], wo["lat"]]]))[0]))
    assert gefahren > 150 and umgestiegen > 50 and fehlt <= 10, (gefahren, umgestiegen, fehlt)


# --- in the game ---


class Fahrplan:
    def __init__(self, ergebnis=None, grund=None):
        self.ergebnis, self._grund = ergebnis, grund

    def holen(self, nr):
        return self.ergebnis if nr == 1 else None

    def grund(self, nr):
        return self._grund


def mit_fahrplan(p, radius_min=30, **werte):
    p.spiel.fahrplan = Fahrplan(Erreichbar.rechnen(MITTE, radius_min, FUSS_M_MIN), **werte)
    return p


@regel("S-115")
def test_question():
    p = mit_fahrplan(partie())
    v = variante(p, "b", "reichweite")
    assert (v["ziehen"], v["behalten"], v["grund"]) == (3, 1, None)  # two teams seek (S-144)
    assert frage(p, "reichweite", MITTE) == "gezeigt"
    e = p.letztes("frage_gestellt")
    assert e.ort is None and (e.daten["ziehen"], e.daten["behalten"]) == (3, 1)
    # Answered in the same moment, and nothing of the timetables is in the history
    assert p.letztes("antwort_gesendet").daten["antwort"] == "gezeigt"
    assert "reichweite" not in json.dumps(p.letztes("antwort_gesendet").daten)
    assert not p.z.runde.fragen
    for team in "bc":  # Klassisch: once for all
        assert variante(p, team, "reichweite")["grund"] == "schon_gefragt"
        with abgelehnt("schon_gefragt"):
            frage(p, "reichweite", MITTE, f"{team}1")
    gesamt = flaechen(p, "b")["gesamt"]
    assert moeglich(gesamt, MITTE) and moeglich(gesamt, bei(1, 3000))
    assert not moeglich(gesamt, bei(1, 3500))
    p.spiel.fahrplan = Fahrplan()  # after a restart, until the timetables are there again
    assert flaechen(p, "b")["gesamt"] is None


@regel("S-115")
def test_once_per_round_for_all_teams_in_versus():
    p = mit_fahrplan(partie(modus="versus"))
    assert variante(p, "c", "reichweite")["grund"] is None
    frage(p, "reichweite", MITTE)
    vorher = p.arten()
    for team in "bc":
        assert variante(p, team, "reichweite")["grund"] == "schon_gefragt"
        with abgelehnt("schon_gefragt"):
            frage(p, "reichweite", MITTE, f"{team}1")
    assert p.arten() == vorher and vorher.count("frage_gestellt") == 1  # so no second 4 / 2 for the hiders


@regel("S-115", "S-118", "S-119")
def test_not_possible_and_free():
    def grund(p, code):
        assert variante(p, "b", "reichweite")["grund"] == code
        with abgelehnt(code):
            frage(p, "reichweite", MITTE)
        assert "frage_gestellt" not in p.arten()

    grund(partie(), "reichweite_aus")
    grund(mit_fahrplan(partie(), grund="fahrplan_unvollstaendig"), "fahrplan_unvollstaendig")
    grund(mit_fahrplan(partie(verkehrsmittel=["bus", "auto"])), "reichweite_auto")
    p = mit_fahrplan(partie())
    p.spiele("umzug-1")
    p.tue("hier_verstecken", "a1", ort=bei(1, 500))
    p.warte(minutes=p.z.regeln.versteckzeit_min)
    grund(p, "reichweite_umzug")
    # Not asked for yet, or the centre lies where nobody could have been
    for fahrplan, code in (
        (Fahrplan(), "fahrplan_fehlt"),
        (Fahrplan(Erreichbar.rechnen(bei(1, 9000), 5, FUSS_M_MIN)), "fahrplan_unvollstaendig"),
    ):
        p = partie()
        p.spiel.fahrplan = fahrplan
        with abgelehnt(code):
            frage(p, "reichweite", MITTE)
        assert "frage_gestellt" not in p.arten()


@regel("S-116")
def test_time_by_the_clock_on_the_wall():
    p = Partie("abc", gebiet=gebiet(), groesse="mittel", versteckzeit_min=30, **NACHTS)
    p.starten()
    p.warte(minutes=10)
    p.tue("pausieren", "a1")
    p.warte(minutes=20)
    p.tue("fortsetzen", "a1")
    p.tue("hier_verstecken", "a1", ort=MITTE)
    p.warte(minutes=20)
    a = p.spiel.reichweite_abfrage()
    assert (a.runde, a.minuten, a.ab) == (1, 50, p.letztes("runde_begonnen").wirksam)
    assert a.start == p.z.runde.startpunkt and a.grenzen == p.spiel.gebiet.grenzen()
    assert a.halte_nahe(1000) is None


# --- the running server ---


class Dienste:
    def __init__(self, firebase):  # noqa: F811
        self._firebase, self.gefragt = firebase, []
        self.antwort = lambda r: httpx.Response(200, content=self.rundherum(20))
        self.transport = httpx.MockTransport(self._antworten)

    @staticmethod
    def rundherum(meter):
        """One stop by bus, that far away."""
        o = bei(1, meter)
        platz = {"lat": o["lat"], "lon": o["lon"], "name": "Süd"}
        return json.dumps({"one": {}, "all": [{"place": platz, "duration": 10, "k": 1}]}).encode()

    async def _antworten(self, request):
        if request.url.host == "api.transitous.org":
            self.gefragt.append(request)
            return self.antwort(request)
        if "googleapis" in request.url.host or "google" in request.url.host:
            return await self._firebase.transport.handle_async_request(request)
        return httpx.Response(503)


async def im_spiel(app, database, firebase, monkeypatch, versteck=MITTE, sucher=MITTE, **werte):  # noqa: F811
    """Two teams, started at MITTE, the search has begun; returns the phone of the seekers and a client."""
    ablage = app.state.ablage
    # Always in the morning: late in the evening a game of one day cannot start any more (S-70)
    uhr = [ablage.uhr().replace(hour=8, minute=0)]
    ablage.uhr = lambda: uhr[0]
    for uid in ("u1", "u2"):
        firebase.users[uid] = {"localId": uid, "validSince": "0"}
    a, b = (str(konto_anlegen(database, uid)) for uid in ("u1", "u2"))
    g = gebiet()
    area = {"form": json.loads(json.dumps(g_form(g))), "flaeche_m2": g.flaeche_m2}
    spiel = await ablage.anlegen(a, "klassisch", regeln("mittel", **NACHTS, **werte), area=area)
    tue = lambda art, wer, wo=None, **d: ablage.ausfuehren(  # noqa: E731
        spiel, runden_aktion(art, uhr[0], wer, wo, d)
    )
    await tue("beitreten", b)
    teams = [str(x) for x in ("6f1c1c52-0f5e-4a59-9d0e-0a4f3b1c2d01", "6f1c1c52-0f5e-4a59-9d0e-0a4f3b1c2d02")]
    for wer, team, farbe in zip((a, b), teams, ("rot", "blau"), strict=True):
        await tue("team_anlegen", wer, team=team, name=farbe, farbe=farbe, symbol="stern")
    await tue("spiel_starten", a, MITTE, reihenfolge=teams)
    await tue("hier_verstecken", a, versteck)
    uhr[0] += timedelta(minutes=59)
    await tue("standort", a, versteck)
    await tue("standort", b, sucher)
    uhr[0] += timedelta(minutes=1)
    await ablage.fortschreiben(spiel)
    return spiel, a, b, tue


def g_form(g):
    from schnapp.karte import flaeche

    return flaeche.als_geojson(g.form)


def runden_aktion(art, zeit, wer, wo, daten):
    from schnapp.spiel.kern import Aktion

    return Aktion(art, zeit, zeit, wer, daten=daten, ort=wo)


@regel("S-118", "S-119")
async def test_from_the_phone_to_the_service(settings, firebase, database, monkeypatch, caplog):  # noqa: F811
    monkeypatch.setattr(runden, "NOCHMAL_NACH", 0)
    dienste = Dienste(firebase)
    async with server(settings, dienste) as app:
        spiel, a, _, tue = await im_spiel(app, database, firebase, monkeypatch)
        kopf_a, kopf = bearer(firebase.token()), bearer(firebase.token(sub="u2"))
        async with httpx.AsyncClient(base_url=f"http://127.0.0.1:{app.state.port}") as c:

            async def bereit(kopf=kopf):
                r = await c.post(f"/v1/spiele/{spiel}/reichweite", headers=kopf)
                return r.json().get("fehler", r.status_code)

            handy = await Handy(app, firebase.token(sub="u2"), spiel).verbinden()
            stellen = lambda: handy.tue(  # noqa: E731
                "frage_stellen", ort=MITTE, art="reichweite", parameter={}
            )
            assert (await stellen())["fehler"] == "fahrplan_fehlt"
            assert await bereit(kopf_a) == "nur_sucher" and not dienste.gefragt
            # Down, slow or refusing: free, and possible later
            gut, dienste.antwort = dienste.antwort, lambda r: httpx.Response(503)
            assert await bereit() == "fahrplan_fehlt"
            # Cut off right after the list of stops
            dienste.antwort = lambda r: httpx.Response(200, content=dienste.rundherum(20)[:-1])
            assert await bereit() == "fahrplan_fehlt"
            # The list inside another field
            dienste.antwort = lambda r: httpx.Response(200, content=b'{"x":%s}' % dienste.rundherum(20))
            assert await bereit() == "fahrplan_fehlt"
            assert (await stellen())["fehler"] == "fahrplan_fehlt" and "frage_gestellt" not in handy.arten()
            dienste.antwort = gut
            assert [await bereit(), await bereit()] == [200, 200]
            assert len(dienste.gefragt) == 4  # the second time from the memory
            werte = dienste.gefragt[-1].url.params
            assert werte["one"] == "47.660,9.170" and werte["maxTravelTime"] == "79"
            assert "+https://schnapp.marlonmagdich.de" in dienste.gefragt[-1].headers["user-agent"]
            assert (await stellen())["ok"]
            await handy.bis(lambda: "antwort_gesendet" in handy.arten())

            async def dunkel():
                r = await c.get(f"/v1/spiele/{spiel}/ausgeschlossen", headers=kopf)
                return r.json()["gesamt"]

            erste = await dunkel()
            assert erste and moeglich(erste, MITTE) and not moeglich(erste, bei(4, 9500))
            # After a restart: asked again; without an answer nothing is dark
            app.state.reichweiten.laufend.clear()
            app.state.flaechen._gemerkt.clear()
            dienste.antwort = lambda r: httpx.Response(503)
            assert await dunkel() is None
            dienste.antwort = gut
            # Somebody outside the game does not even set off the query
            konto_anlegen(database, "u3")
            firebase.users["u3"] = {"localId": "u3", "validSince": "0"}
            vorher = len(dienste.gefragt)
            fremd = await c.get(
                f"/v1/spiele/{spiel}/ausgeschlossen", headers=bearer(firebase.token(sub="u3"))
            )
            assert fremd.json()["fehler"] == "nicht_dabei" and len(dienste.gefragt) == vorher
            assert await dunkel() == erste and len(dienste.gefragt) == vorher + 1
            # Nothing outlives the round
            await tue("spiel_abbrechen", a)
            assert not app.state.reichweiten.laufend and not app.state.flaechen._gemerkt
            async with app.state.pool.connection() as conn:
                cursor = await conn.execute("SELECT payload::text, location::text FROM events")
                assert not any("duration" in str(z) or "Süd" in str(z) for z in await cursor.fetchall())
            await handy.trennen()
    # What the service writes to the journal: the failures, but neither places nor timetables
    zeilen = [r.getMessage() for r in caplog.records if r.levelno >= logging.WARNING]
    assert any(z.startswith("timetables: ") for z in zeilen)
    assert not any(x in z for z in zeilen for x in ("47.6", "9.17", "duration", "Süd", "one="))


@regel("S-118", "S-119")
@pytest.mark.parametrize("fall", ["zu_fuss", "leer", "mitte"])
async def test_gaps_in_the_timetables(settings, firebase, database, monkeypatch, fall):  # noqa: F811
    """Only walking comes back, nothing at all, or the centre was out of reach: the same words, asked once."""
    dienste = Dienste(firebase)
    inhalt = {"zu_fuss": ZU_FUSS, "leer": b'{"all":[]}', "mitte": Dienste.rundherum(20)}[fall]
    dienste.antwort = lambda r: httpx.Response(200, content=inhalt)
    async with server(settings, dienste) as app:
        spiel, _, b, _ = await im_spiel(app, database, firebase, monkeypatch)
        if fall == "mitte":
            monkeypatch.setattr(Erreichbar, "enthaelt", lambda self, wo: False)
        for _ in range(2):
            with abgelehnt("fahrplan_unvollstaendig"):
                await app.state.reichweiten.bereitstellen(spiel, b)
        assert len(dienste.gefragt) == 1
        katalog = await app.state.ablage.ansehen(spiel, lambda s: s.fragenkatalog(s.z.spieler[b].team))
        [k] = [k for k in katalog if k["art"] == "reichweite"]
        assert k["varianten"][0]["grund"] == "fahrplan_unvollstaendig"


@regel("S-118")
async def test_nothing_to_rule_out(settings, firebase, database, monkeypatch):  # noqa: F811
    """The whole game area was in reach: said before it costs anything."""
    monkeypatch.setattr(Dienste, "rundherum", staticmethod(lambda _: ueberall()))
    dienste = Dienste(firebase)
    async with server(settings, dienste) as app:
        spiel, _, b, _ = await im_spiel(app, database, firebase, monkeypatch)
        for _ in range(2):
            with abgelehnt("reichweite_alles"):
                await app.state.reichweiten.bereitstellen(spiel, b)
        assert len(dienste.gefragt) == 1


def ueberall():
    orte = [bei(w, m) for w in np.arange(0, 6.3, 0.3) for m in (4000, 8000)]
    return json.dumps(
        {"all": [{"place": {"lat": o["lat"], "lon": o["lon"]}, "duration": 5, "k": 1} for o in orte]}
    ).encode()


async def test_the_service_learns_neither_the_centre_nor_a_player(settings, firebase, database, monkeypatch):  # noqa: F811
    """Start, centre and seekers are at places that stay different when rounded as for the service."""
    versteck, sucher = bei(1, 1500), bei(3, 1200)
    rund = lambda o: (f"{o['lat']:.3f}", f"{o['lon']:.3f}")  # noqa: E731
    for i in (0, 1):
        assert len({rund(o)[i] for o in (MITTE, versteck, sucher)}) == 3
    dienste = Dienste(firebase)
    dienste.antwort = lambda r: httpx.Response(200, content=dienste.rundherum(1500))
    async with server(settings, dienste) as app:
        spiel, a, b, _ = await im_spiel(
            app, database, firebase, monkeypatch, versteck=versteck, sucher=sucher
        )
        s = await app.state.ablage.ansehen(spiel, lambda s: s)
        assert rund(s.z.runde.mitte) == rund(versteck)
        await app.state.reichweiten.bereitstellen(spiel, b)
        [r] = dienste.gefragt
        assert r.url.params["one"] == ",".join(rund(MITTE)) and not r.content
        alles = f"{r.url} {r.headers}"
        teams = [str(t) for t in s.z.teams]
        for geheim in (*rund(versteck), *rund(sucher), str(spiel), a, b, "u1", "u2", *teams):
            assert geheim not in alles


@regel("S-117")
async def test_without_public_transport_nobody_is_asked(settings, firebase, database, monkeypatch):  # noqa: F811
    dienste = Dienste(firebase)
    async with server(settings, dienste) as app:
        spiel, _, b, _ = await im_spiel(app, database, firebase, monkeypatch, verkehrsmittel=[])
        await app.state.reichweiten.bereitstellen(spiel, b)
        assert not dienste.gefragt
        [r] = app.state.reichweiten.laufend.values()
        assert r.ergebnis.radien.tolist() == [60 * FUSS_M_MIN + HALT_M]


@regel("S-117")
@pytest.mark.parametrize(("mittel", "m_min"), [([], FUSS_M_MIN), (["rad"], RAD_M_MIN)])
async def test_only_by_bicycle(mittel, m_min):
    """Without a service, but as far as a bicycle goes: a centre reached that way is possible."""
    abfrage = Abfrage(
        runde=1, start=MITTE, ab=AB, minuten=30, mittel=mittel, grenzen=None, ebenen=[], halte_nahe=None
    )
    e = await runden.Runden(None, None)._rechnen(abfrage)
    assert e.radien.tolist() == [30 * m_min + HALT_M]
    assert e.enthaelt(bei(1, 9000)) == (mittel == ["rad"])


@regel("S-117")
async def test_bicycle_and_bus():
    """By bicycle from the start point, on foot from every stop."""
    halt = bei(0, 30_000)

    class Bus:
        async def fahrzeiten(self, start, ab, minuten, modi, *, rad):
            assert rad and modi == ["BUS"]
            return np.array([[halt["lon"], halt["lat"], minuten + 1 - 10, 1]])  # 10 minutes are left

    abfrage = Abfrage(
        runde=1,
        start=MITTE,
        ab=AB,
        minuten=30,
        mittel=["rad", "bus"],
        grenzen=None,
        ebenen=[],
        halte_nahe=None,
    )
    e = await runden.Runden(None, Bus())._rechnen(abfrage)
    assert sorted(e.radien.tolist()) == [10 * FUSS_M_MIN + HALT_M, 30 * RAD_M_MIN + HALT_M]
    assert e.enthaelt(bei(1, 9000)) and e.enthaelt(bei(0, 31_100)) and not e.enthaelt(bei(0, 31_300))
