"""The questions: answers, cards, ruled-out areas, change of the zone; the centre always stays possible."""

import json
import math
import random
from itertools import pairwise

import numpy as np
import pytest
import shapely
from shapely.geometry import Point
from spielhilfe import FOTO, Partie
from test_geo import ORTE, irgendwo, ort, ziel

from schnapp.geo.ebene import vereinigt
from schnapp.karte import flaeche, orte
from schnapp.karte.gebiet import Spielgebiet
from schnapp.live import sichtbar
from schnapp.live.flaechen import Flaechen, ausgeschlossen, gefragt_von
from schnapp.spiel import fragen
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.zustand import Antwort

regel = pytest.mark.regel
MITTE = ort(9.17, 47.66)
OST, WEST = math.pi / 2, -math.pi / 2


def abgelehnt(code):
    return pytest.raises(Abgelehnt, match=f"^{code}$")


def bei(winkel, meter, genau=10, von=MITTE):
    return ziel(von, winkel, meter) | {"genauigkeit_m": genau}


def gebiet(wo=(9.17, 47.66), umkreis=10_000, stellen=()):
    form = flaeche.aus_umkreis(*wo, umkreis)
    area = {"form": flaeche.als_geojson(form), "flaeche_m2": flaeche.groesse_m2(form)}
    liste = [{"art": a, "name": n, "ort": [o["lon"], o["lat"]]} for a, n, o in stellen]
    return Spielgebiet(area, orte=liste)


MUSEEN = [
    ("museum", "West", bei(WEST, 3000)),
    ("museum", "Mitte", bei(0, 500)),
    ("museum", "Mitte", bei(0, 600)),  # the same one, mapped twice
    ("museum", "Ost", bei(OST, 3000)),
    ("zoo", "Zoo", bei(OST, 1000)),
]


def partie(teams="abc", modus="klassisch", stellen=MUSEEN, groesse="mittel", **werte):
    """Search has begun, the centre is MITTE."""
    p = Partie(teams, modus, gebiet=gebiet(stellen=stellen), groesse=groesse, nachtruhe=None, **werte)
    p.starten()
    p.tue("hier_verstecken", "a1", ort=MITTE)
    p.warte(minutes=p.z.regeln.versteckzeit_min)
    return p


def frage(p, art, wo, wer="b1", **parameter):
    p.tue("frage_stellen", wer, art=art, parameter=parameter, ort=wo)
    return p.letztes("frage_gestellt").daten["antwort"]


def variante(p, team, art, **parameter):
    [k] = [k for k in p.spiel.fragenkatalog(team) if k["art"] == art]
    [v] = [v for v in k["varianten"] if v["parameter"] == parameter]
    return v


# --- answers ---


@regel("S-100", "S-104")
def test_radar():
    for meter, erwartet in ((1990, "ja"), (2010, "nein")):
        assert frage(partie(), "radar", bei(1, meter), radius_m=2000) == erwartet
    p = partie()
    for parameter in ({"radius_m": 1999}, {"radius_m": 500_000}, {}, {"radius_m": 2000, "x": 1}):
        with abgelehnt("frage_unbekannt"):
            frage(p, "radar", MITTE, **parameter)
    with abgelehnt("frage_unbekannt"):
        frage(p, "orakel", MITTE)


@regel("S-100")
def test_answers_come_from_the_centre_not_from_the_hiders():
    """Both the hiding spot and the phone lie where every answer would be the other one."""
    versteck, handy = bei(OST, 300), bei(OST, 1000)
    stellen = [
        ("museum", "Links", bei(WEST, 1000)),
        ("museum", "Rechts", bei(OST, 1200)),
        ("zoo", "Zoo", bei(OST, 1000)),
    ]
    faelle = {
        "radar": (bei(OST, 1250), {"radius_m": 1000}, "nein"),
        "thermometer": (bei(OST, 1200), {"strecke_m": 2000}, "kaelter"),
        "vergleich": (bei(WEST, 900), {"ortsart": "museum"}, "ja"),
        "entfernung": (bei(OST, 1800), {"ortsart": "zoo"}, "weiter"),
        "tentakel": (
            bei(WEST, 500),
            {"ortsart": "museum", "reichweite_m": 2000},
            {"nr": 0, "ort": "Links"},
        ),
    }
    # A new kind needs its case here; „Reichweite“ has only one answer (`test_reichweite.py`)
    assert set(faelle) == {f.art for f in fragen.alle() if not f.foto} - {"reichweite"}
    for art, (wo, parameter, erwartet) in faelle.items():
        p = partie(stellen=stellen)
        p.tue("versteck_wechseln", "a1", ort=versteck)
        p.tue("standort", "a1", ort=handy)
        if art == "thermometer":
            p.tue("thermometer_beginnen", "b1", ort=bei(WEST, 1000))
        lage, f = p.spiel.lage("b"), fragen.frage(art)
        ort_der_frage = f.vorbereiten(lage, parameter, wo)
        for falsch in (versteck, handy):
            assert f.antwort(lage, parameter, ort_der_frage, falsch) != erwartet, art
        assert frage(p, art, wo, **parameter) == erwartet, art
        p.warte(minutes=5)
        assert p.letztes("antwort_gesendet").daten["antwort"] == erwartet, art


@regel("S-105")
def test_thermometer():
    p = partie()
    with abgelehnt("thermometer_start"):
        frage(p, "thermometer", bei(OST, 100), strecke_m=500)
    with abgelehnt("nur_sucher"):
        p.tue("thermometer_beginnen", "a1", ort=MITTE)
    with abgelehnt("ort_fehlt"):
        p.tue("thermometer_beginnen", "b1")
    p.tue("thermometer_beginnen", "b1", ort=bei(WEST, 5000))
    p.tue("thermometer_beginnen", "b1", ort=bei(OST, 2000))  # replaces it
    with abgelehnt("thermometer_kurz"):
        frage(p, "thermometer", bei(OST, 1600), strecke_m=500)
    assert frage(p, "thermometer", bei(OST, 1400), strecke_m=500) == "waermer"
    p.warte(minutes=5)
    with abgelehnt("thermometer_start"):  # used up
        frage(p, "thermometer", bei(OST, 100), strecke_m=500)
    p.tue("thermometer_beginnen", "b1", ort=bei(OST, 1000))
    assert frage(p, "thermometer", bei(WEST, 1100), strecke_m=500) == "kaelter"
    assert p.neu_aufgebaut() == p.z


@regel("S-106", "S-109")
def test_vergleich():
    p = partie()
    assert frage(p, "vergleich", bei(0, 1500), ortsart="museum") == "ja"
    assert p.letztes("frage_gestellt").ort["ziel"] == {"nr": 1, "name": "Mitte"}
    assert sichtbar.sicht(p.z, "a")["runde"]["fragen"]["b"]["ziel"] == {"nr": 1, "name": "Mitte"}
    assert frage(p, "vergleich", bei(OST, 2500), "c1", ortsart="museum") == "nein"
    for art in ("zoo", "kino"):  # one, none
        assert variante(p, "b", "vergleich", ortsart=art)["meldung"] == "Eure letzte Frage ist noch offen."
    p.warte(minutes=5)
    with abgelehnt("orte_fehlen"):
        frage(p, "vergleich", MITTE, ortsart="zoo")


@regel("S-107")
def test_entfernung():
    # From the centre the zoo is 1000 m away
    for meter, erwartet in ((1200, "naeher"), (800, "weiter")):
        wo = bei(0, meter, von=MUSEEN[-1][2])
        assert frage(partie(), "entfernung", wo, ortsart="zoo") == erwartet


@regel("S-108")
def test_tentakel():
    p = partie()
    art = {"ortsart": "museum", "reichweite_m": 10_000}
    assert frage(p, "tentakel", bei(OST, 1500), **art) == {"nr": 1, "ort": "Mitte"}
    weit = [*MUSEEN, ("museum", "Fern", bei(OST, 5000))]
    p = partie(stellen=weit)
    assert frage(p, "tentakel", bei(OST, 4000), ortsart="museum", reichweite_m=2000) == "ausserhalb"
    with abgelehnt("orte_zu_weit"):
        frage(p, "tentakel", bei(WEST, 5000), "c1", ortsart="museum", reichweite_m=2000)
    p = partie(groesse="klein")
    with abgelehnt("nicht_im_kleinen"):
        frage(p, "tentakel", bei(OST, 1500), **art)


@regel("S-109")
def test_places_have_to_be_there():
    g = gebiet()
    laden = Spielgebiet({"form": flaeche.als_geojson(g.form), "flaeche_m2": g.flaeche_m2})
    p = partie()
    p.spiel.gebiet = laden
    with abgelehnt("orte_laden"):
        frage(p, "entfernung", MITTE, ortsart="zoo")
    assert set(fragen.ORTSARTEN) == set(orte._ORTE)


@regel("S-110")
def test_inaccurate_locations():
    p = partie()
    with abgelehnt("ort_ungenau"):
        frage(p, "radar", bei(OST, 10, genau=600), radius_m=1000)
    with abgelehnt("ort_ungenau"):
        frage(p, "entfernung", bei(OST, 10, genau=1500), ortsart="zoo")
    p.tue("thermometer_beginnen", "b1", ort=bei(OST, 2000, genau=400))
    with abgelehnt("ort_ungenau"):
        frage(p, "thermometer", bei(OST, 100), strecke_m=500)
    with abgelehnt("ort_ungenau"):  # names no accuracy
        frage(p, "radar", MITTE, radius_m=100)
    frage(p, "radar", MITTE, radius_m=250)


# --- catalogue and cards ---


@regel("S-101")
def test_catalogue_says_what_is_possible():
    p = Partie(gebiet=gebiet(stellen=MUSEEN))
    gruende = lambda: {v["grund"] for k in p.spiel.fragenkatalog("b") for v in k["varianten"]}  # noqa: E731
    assert gruende() == {"falsche_phase"}
    p = partie()
    assert variante(p, "b", "radar", radius_m=500)["grund"] is None
    assert variante(p, "b", "thermometer", strecke_m=500)["grund"] == "thermometer_start"
    assert variante(p, "b", "vergleich", ortsart="kino")["meldung"] == (
        "Davon gibt es in eurem Gebiet zu wenige."
    )
    assert {v["grund"] for k in p.spiel.fragenkatalog("a") for v in k["varianten"]} == {"nur_sucher"}
    p.tue("frage_stellen", "b1")
    assert gruende() == {"frage_offen"}
    p.tue("pausieren", "a1")
    assert gruende() == {"uhr_steht"}


@regel("S-101")
def test_catalogue_names_what_the_location_decides():
    p = partie(stellen=[*MUSEEN, ("museum", "Fern", bei(OST, 5000))])
    p.tue("thermometer_beginnen", "b1", ort=MITTE)
    katalog = {k["art"]: k for k in p.spiel.fragenkatalog("b")}
    vorbehalt = {art: {v["grund"] for v in k["vorbehalt"]} for art, k in katalog.items()}
    assert vorbehalt["foto"] == set() and all(v["meldung"] for k in katalog.values() for v in k["vorbehalt"])
    w, gesehen = random.Random(3), set()
    for art, k in katalog.items():
        for v in k["varianten"]:
            if v["grund"]:
                continue
            for _ in range(20):
                wo = irgendwo(w, MITTE, 9000) | {"genauigkeit_m": w.choice([5, 400, 2000])}
                try:
                    fragen.frage(art).vorbereiten(p.spiel.lage("b"), v["parameter"], wo)
                except Abgelehnt as grund:
                    assert grund.code in vorbehalt[art]
                    gesehen.add((art, grund.code))
    assert gesehen == {(art, code) for art, codes in vorbehalt.items() for code in codes}


@regel("S-102", "S-103")
def test_cards_and_repeated_questions():
    p = partie("ab")
    karten = {
        k["art"]: (k["varianten"][0]["ziehen"], k["varianten"][0]["behalten"])
        for k in p.spiel.fragenkatalog("b")
    }
    assert karten == {
        **dict.fromkeys(("vergleich", "entfernung"), (3, 1)),
        **dict.fromkeys(("radar", "thermometer"), (2, 1)),
        **{"foto": (1, 1), "tentakel": (4, 2), "reichweite": (4, 2)},
    }
    p = partie()  # two seeking teams: one card less (S-144)
    for faktor, wer in ((1, "b1"), (2, "c1"), (3, "b1")):  # Klassisch: both teams together, also open ones
        frage(p, "radar", MITTE, wer, radius_m=500)
        daten = p.letztes("frage_gestellt").daten
        assert (daten["faktor"], daten["ziehen"], daten["behalten"]) == (faktor, faktor, faktor)
        if wer == "c1":
            p.warte(minutes=5)
    assert variante(p, "c", "radar", radius_m=1000)["faktor"] == 1

    p = partie(modus="versus")
    for wer in ("b1", "c1"):
        frage(p, "radar", MITTE, wer, radius_m=500)
        assert p.letztes("frage_gestellt").daten["faktor"] == 1
    p.finden("b")


# --- photo and change of the zone ---


@regel("S-112")
def test_photo():
    p = partie()
    p.tue("frage_stellen", "b1", art="foto")
    e = p.letztes("frage_gestellt")
    assert (e.daten["antwort"], e.daten["minuten"], e.ort) == (None, 10, None)
    with abgelehnt("foto_fehlt"):
        p.tue("antwort_senden", "a1", fuer="b")
    p.warte(minutes=9)
    p.tue("antwort_senden", "a1", fuer="b", antwort=FOTO)
    assert p.letztes("antwort_gesendet").daten["antwort"] == FOTO
    assert variante(p, "b", "foto", motiv="baum")["faktor"] == 2
    # Too late: over without a photo, and not counted
    p.tue("frage_stellen", "b1", art="foto")
    p.warte(minutes=10)
    assert p.letztes("antwort_gesendet").daten["antwort"] is None
    assert sichtbar.sicht(p.z, "b")["runde"]["antworten"][-1]["antwort"] is None
    assert variante(p, "b", "foto", motiv="baum")["faktor"] == 2
    with abgelehnt("keine_frage"):
        p.tue("antwort_senden", "a1", fuer="b", antwort=FOTO)


@regel("S-112", "S-114")
@pytest.mark.parametrize("modus", ["klassisch", "versus"])
def test_who_sees_a_photo(modus):
    p = partie(modus=modus)
    p.tue("frage_stellen", "b1", art="foto")
    p.tue("antwort_senden", "a1", fuer="b", antwort=FOTO)
    for runde in (1, 2):  # also in the next round, when somebody else hides
        assert p.z.runde.nr == runde
        sehen = {t for t in "abc" if sichtbar.foto(p.z, t, FOTO["foto"])}
        assert sehen == ({"a", "b", "c"} if modus == "klassisch" else {"a", "b"})
        assert not sichtbar.foto(p.z, None, FOTO["foto"]) and not sichtbar.foto(p.z, "b", "anderes")
        if runde == 1:
            p.finden("b")
            p.warte(minutes=2)
            p.tue("runde_starten", "a1", ort=MITTE)


@regel("S-113")
def test_change_of_the_zone():
    p = partie()
    frage(p, "radar", bei(OST, 100), radius_m=500)
    p.warte(minutes=5)
    p.tue("thermometer_beginnen", "b1", ort=bei(OST, 5000))
    p.lage("b", True)
    frage(p, "radar", bei(OST, 100), "c1", radius_m=500)
    assert flaechen(p, "b")["gesamt"]
    neu = bei(OST, 6000)
    assert p.spiele("umzug-1") == ["karte_gespielt", "umzug_begonnen"]
    with abgelehnt("ort_nicht_erlaubt"):
        p.tue("hier_verstecken", "a1", ort=bei(OST, 20_000))
    p.tue("hier_verstecken", "a1", ort=neu)
    assert p.warte(minutes=p.z.regeln.versteckzeit_min) == ["suche_begonnen"]
    r = sichtbar.sicht(p.z, "b")["runde"]
    assert (r["fragen"], [a["gueltig"] for a in r["antworten"]], list(r["thermometer"])) == (
        {},
        [False],
        ["b"],
    )
    danach = flaechen(p, "b")
    # The centre can be anywhere again
    assert danach.pop("rand") and len(danach.pop("teile")) == 1
    assert danach == {
        "gesamt": None,
        "anteil": 0,
        "antworten": [{"runde": 1, "team": "b", "nummer": 1, "flaeche": None, "anteil": 0}],
    }
    assert p.warte(minutes=10) == []  # the open question lapsed
    assert [e.daten["antwort"] for e in p.verlauf if e.art == "antwort_gesendet"] == ["ja"]  # history
    # New answers are about the new zone and cost the normal price again
    assert frage(p, "radar", bei(OST, 100), radius_m=500) == "nein"
    assert p.letztes("frage_gestellt").daten["faktor"] == 1
    assert p.neu_aufgebaut() == p.z


# --- areas ---


def flaechen(p, team):
    g = p.spiel.gebiet
    liste = [
        ({"runde": p.z.runde.nr, "team": a.team, "nummer": n}, a, p.spiel.lage(start=a.start))
        for n, a in sichtbar.antworten(p.z, team)
    ]
    return Flaechen()._rechnen("spiel", g.ebenen(), liste, p.z.regeln.zonenradius_m)


def moeglich(geojson, p):
    form = flaeche.aus_eigenem(geojson)
    return form.is_empty or not form.intersects(flaeche.punkt(p["lon"], p["lat"], form))


@regel("S-111")
def test_areas_of_every_kind():
    """What each answer says about chosen points of the map."""
    p = partie()
    punkte = {"mitte": MITTE, "ost": bei(OST, 4000), "west": bei(WEST, 4000), "nord": bei(0, 8000)}

    def frei():
        p.warte(minutes=5)
        form = flaechen(p, "b")["antworten"][-1]["flaeche"]
        return {n for n, o in punkte.items() if moeglich(form, o)}

    frage(p, "radar", bei(OST, 100), radius_m=2000)
    assert frei() == {"mitte"}
    frage(p, "radar", bei(OST, 4000), radius_m=1000)
    assert frei() == {"mitte", "west", "nord"}
    p.tue("thermometer_beginnen", "b1", ort=bei(OST, 3000))
    frage(p, "thermometer", bei(OST, 1000), strecke_m=2000)
    assert frei() == {"mitte", "west", "nord"}
    frage(p, "vergleich", bei(0, 1500), ortsart="museum")
    assert frei() == {"mitte", "nord"}
    frage(p, "vergleich", bei(OST, 4000), ortsart="museum")
    assert frei() == {"mitte", "west", "nord"}
    frage(p, "entfernung", bei(WEST, 1000), ortsart="zoo")  # 2000 m from it, the centre 1000 m
    assert frei() == {"mitte"}
    frage(p, "entfernung", bei(OST, 900), ortsart="zoo")
    assert frei() == set(punkte)  # rules out hardly 90 m around the zoo
    frage(p, "tentakel", bei(OST, 100), ortsart="museum", reichweite_m=10_000)
    assert frei() == {"mitte", "nord"}
    # All together
    gesamt = flaechen(p, "b")["gesamt"]
    assert {n for n, o in punkte.items() if moeglich(gesamt, o)} == {"mitte"}


@regel("S-111")
def test_without_an_answer_the_edge_surrounds_the_whole_area():
    p = partie()
    [e] = p.spiel.gebiet.ebenen()
    alles = flaechen(p, "b")
    assert (alles["gesamt"], alles["anteil"], alles["antworten"]) == (None, 0, [])
    rand = shapely.transform(flaeche.aus_eigenem(alles["rand"]), lambda k: e.hin(flaeche.in_grad(k)))
    radius = p.z.regeln.zonenradius_m
    assert rand.contains(e.gebiet.buffer(radius * 0.99))
    assert e.gebiet.buffer(radius * 1.1).contains(rand)
    assert len(alles["teile"]) == 1


@regel("S-111")
def test_a_place_in_each_part_that_is_left():
    p = partie()
    [e] = p.spiel.gebiet.ebenen()
    # Everything is ruled out but two spots of 30 m, far apart
    spots = [e.kreis(bei(wo, 6000), 30, aussen=False) for wo in (OST, WEST)]
    dunkel = e.gebiet.difference(shapely.union_all(spots))
    *_, teile = Flaechen._zusammen([e], [[dunkel]], 500)
    orte = [shapely.Point(xy) for xy in e.hin(np.array(teile))]
    assert len(orte) == 2 and all(sum(s.contains(o) for o in orte) == 1 for s in spots)


@regel("S-111")
def test_share_and_how_far_the_hiders_can_be():
    p = partie()
    radius = p.z.regeln.zonenradius_m
    frage(p, "radar", bei(OST, 100, genau=0), radius_m=2000)
    p.warte(minutes=5)
    alles = flaechen(p, "b")
    # A circle of 2 km (and 10 m) is left of one of 10 km
    assert alles["anteil"] == alles["antworten"][0]["anteil"] == pytest.approx(1 - 0.0404, abs=0.002)
    for winkel in (0, 1, 2, 3, 4, 5, 6):
        drin, draussen = (bei(winkel, 2010 + d, von=bei(OST, 100)) for d in (radius - 1, radius + 40))
        assert not moeglich(alles["rand"], drin) and moeglich(alles["rand"], draussen)
    # Nothing reaches beyond the edge of the game area
    frage(p, "radar", bei(OST, 9500), radius_m=1000)
    p.warte(minutes=5)
    assert moeglich(flaechen(p, "b")["antworten"][1]["flaeche"], bei(OST, 10_200))


@regel("S-111")
def test_inaccuracy_makes_the_ruled_out_area_smaller():
    g = gebiet(stellen=MUSEEN)
    lage = lambda start=None: fragen.Lage("mittel", g.flaeche_m2, g.orte, None, start)  # noqa: E731
    for art, parameter, antworten in (
        ("radar", {"radius_m": 5000}, ("ja", "nein")),
        ("thermometer", {"strecke_m": 2000}, ("waermer", "kaelter")),
        ("entfernung", {"ortsart": "zoo"}, ("naeher", "weiter")),
        (
            "tentakel",
            {"ortsart": "museum", "reichweite_m": 10_000},
            ("ausserhalb", {"nr": 1, "ort": "Mitte"}),
        ),
    ):
        for antwort in antworten:
            formen = [
                fragen.frage(art).ausgeschlossen(
                    g.ebenen()[0], lage(bei(WEST, 3000, genau)), parameter, bei(OST, 3000, genau), antwort
                )
                for genau in (0, 200, 400)
            ]
            for eng, weit in pairwise(formen):
                assert weit.area < eng.area and weit.difference(eng.buffer(0.5)).area < 1, (art, antwort)


@regel("S-111")
def test_nothing_ruled_out_without_place():
    g = gebiet(stellen=MUSEEN)
    lage = fragen.Lage("mittel", g.flaeche_m2, g.orte)
    a = Antwort("b", "radar", {"parameter": {"radius_m": 1000}}, "nein", ort=None)
    assert ausgeschlossen(g.ebenen()[0], lage, a) is None  # deleted
    a.ort = ort(-170, -47)
    assert ausgeschlossen(g.ebenen()[0], lage, a).is_empty  # asked from the other side of the globe
    a.art, a.ort = "thermometer", MITTE
    assert ausgeschlossen(g.ebenen()[0], lage, a) is None  # start deleted
    assert Flaechen()._rechnen("x", [], [({"nummer": 1}, a, lage)]) == {
        "gesamt": None,
        "anteil": 0,
        "rand": None,
        "teile": [],
        "antworten": [{"nummer": 1, "flaeche": None, "anteil": 0}],
    }


@regel("S-111")
def test_long_narrow_area():
    form = flaeche.aus_punkten([(0, 0), (60, 0), (60, 1), (0, 1)])
    area = {"form": flaeche.als_geojson(form), "flaeche_m2": flaeche.groesse_m2(form)}
    w = random.Random(5)
    wo = lambda: ort(w.uniform(0, 60), w.uniform(0, 1))  # noqa: E731
    stellen = [{"art": "zoo", "name": f"Zoo {i}", "ort": [(o := wo())["lon"], o["lat"]]} for i in range(12)]
    g = Spielgebiet(area, orte=stellen)
    assert len(g.ebenen()) > 1

    def flaeche_von(art, parameter, wer, mitte, start=None):
        lage, f = fragen.Lage("gross", g.flaeche_m2, g.orte, None, start), fragen.frage(art)
        o = f.vorbereiten(lage, parameter, wer)
        a = Antwort("b", art, {"parameter": parameter}, f.antwort(lage, parameter, o, mitte), ort=o)
        return Flaechen()._rechnen("x", g.ebenen(), [({"nummer": 1}, a, lage)])["gesamt"]

    wer = ort(3, 0.5) | {"genauigkeit_m": 10}
    nein = flaeche_von("radar", {"radius_m": 50_000}, wer, ort(50, 0.5))
    assert not moeglich(nein, ort(3.2, 0.5)) and moeglich(nein, ort(3.6, 0.5))
    ja = flaeche_von("radar", {"radius_m": 50_000}, wer, ort(3.2, 0.5))
    assert moeglich(ja, ort(3.2, 0.5))
    assert not any(moeglich(ja, ort(lon, 0.5)) for lon in (0.5, 10, 30, 59))
    for _ in range(25):
        mitte = wo()
        for art, parameter in (
            ("radar", {"radius_m": 500_000}),
            ("thermometer", {"strecke_m": 75_000}),
            ("vergleich", {"ortsart": "zoo"}),
            ("entfernung", {"ortsart": "zoo"}),
        ):
            hier, start = (wo() | {"genauigkeit_m": 10} for _ in range(2))
            if art == "thermometer" and abs(hier["lon"] - start["lon"]) < 1:
                continue
            form = flaeche_von(art, parameter, hier, mitte, start)
            assert form is None or moeglich(form, mitte), (art, mitte)


@regel("S-111")
@pytest.mark.parametrize("breite", [0.000004, 0.00001, 0.001])
@pytest.mark.parametrize("quer", [False, True])
def test_strip_hardly_wider_than_a_line(breite, quer):
    """Half a metre wide, but 6,700 km long: still a valid area by its size."""
    dreh = lambda lang, kurz: (kurz, lang) if quer else (lang, kurz)  # noqa: E731
    form = flaeche.aus_punkten([dreh(*p) for p in ((0, 0), (60, 0), (60, breite), (0, breite))])
    g = Spielgebiet({"form": flaeche.als_geojson(form), "flaeche_m2": flaeche.groesse_m2(form)}, orte=[])
    assert len(g.ebenen()) > 1
    lage, parameter = fragen.Lage("gross", g.flaeche_m2, g.orte), {"radius_m": 50_000}
    # In the middle of a piece and where two of them meet
    for lang in (3, 15, 30):
        wer = ort(*dreh(lang, breite / 2)) | {"genauigkeit_m": 10}
        for antwort, weg, bleibt in (
            ("ja", (lang - 2, lang + 2, 50), (lang - 0.4, lang, lang + 0.4)),
            ("nein", (lang - 0.4, lang + 0.01, lang + 0.4), (lang - 2, lang + 2, 50)),
        ):
            a = Antwort("b", "radar", {"parameter": parameter}, antwort, ort=wer)
            gesamt = Flaechen()._rechnen("x", g.ebenen(), [({"nummer": 1}, a, lage)])["gesamt"]
            assert not any(moeglich(gesamt, ort(*dreh(x, breite / 2))) for x in weg), (lang, antwort)
            assert all(moeglich(gesamt, ort(*dreh(x, breite / 2))) for x in bleibt), (lang, antwort)


@regel("S-106", "S-111")
@pytest.mark.parametrize("abstand", [0, 0.2, 0.9, 5])
def test_two_places_side_by_side(abstand):
    """The line between them divides the whole area, however close they are."""
    stellen = [("museum", "Links", MITTE), ("museum", "Rechts", bei(OST, abstand) if abstand else MITTE)]
    g = gebiet(stellen=stellen)
    lage, f = fragen.Lage("mittel", g.flaeche_m2, g.orte), fragen.frage("vergleich")
    [ebene], parameter, antworten = g.ebenen(), {"ortsart": "museum"}, set()
    for wer in (bei(WEST, 3000), bei(OST, 3000)):
        o = f.vorbereiten(lage, parameter, wer)
        for mitte in (bei(w, 4000) for w in (WEST, OST, 1, 4)):
            antwort = f.antwort(lage, parameter, o, mitte)
            antworten.add(antwort)
            form = f.ausgeschlossen(ebene, lage, parameter, o, antwort)
            assert not form.intersects(Point(ebene.hin(np.array([[mitte["lon"], mitte["lat"]]]))[0]))
    assert antworten == ({"ja", "nein"} if abstand else {"ja"})


@regel("S-33")
@pytest.mark.parametrize("modus", ["klassisch", "versus"])
def test_only_the_own_team_and_the_hiders_see_where_a_question_was_asked(modus):
    p = partie(modus=modus)
    p.tue("thermometer_beginnen", "b1", ort=bei(OST, 5000))
    frage(p, "thermometer", bei(OST, 1000), strecke_m=2000)
    p.warte(minutes=5)
    [a] = p.z.runde.antworten
    wo = {"ort": [a.ort["lon"], a.ort["lat"]], "start": [a.start["lon"], a.start["lat"]]}
    assert gefragt_von(p.z, "a", a) == gefragt_von(p.z, "b", a) == wo
    assert gefragt_von(p.z, "c", a) == gefragt_von(p.z, None, a) == {"ort": None, "start": None}


@regel("S-114")
def test_versus_keeps_answers_and_areas_apart():
    p = partie(modus="versus")
    frage(p, "radar", bei(OST, 100), "b1", radius_m=2000)
    frage(p, "radar", bei(WEST, 4000), "c1", radius_m=1000)
    assert set(sichtbar.sicht(p.z, "a")["runde"]["fragen"]) == {"b", "c"}
    assert set(sichtbar.sicht(p.z, "b")["runde"]["fragen"]) == {"b"}
    p.warte(minutes=5)
    wer = {t: [a["team"] for a in flaechen(p, t)["antworten"]] for t in "abc"}
    assert wer == {"a": ["b", "c"], "b": ["b"], "c": ["c"]}
    assert [a["team"] for a in sichtbar.sicht(p.z, "c")["runde"]["antworten"]] == ["c"]
    assert flaechen(p, "b")["gesamt"] != flaechen(p, "c")["gesamt"]
    assert sichtbar.antworten(p.z, None) == []


# --- random (T11) ---


def verrauscht(w, wahr, genau):
    return irgendwo(w, wahr, genau) | {"genauigkeit_m": genau}


@regel("S-111")
@pytest.mark.parametrize("nr", range(len(ORTE)))
def test_centre_always_stays_possible(nr):
    """Thousands of centres and questions all over the world. Locations are off by up to their accuracy:
    neither the answer to the reported location nor the one to the true location may rule out the centre."""
    w, anzahl = random.Random(nr), 0
    for umkreis in (700, 8000, 120_000, 600_000):
        if abs(ORTE[nr][1]) + umkreis / 111_000 > 84:
            continue
        mitte_gebiet = ort(*ORTE[nr])
        arten = list(fragen.ORTSARTEN)[:4]
        stellen = [
            (art, f"{art} {i}", irgendwo(w, mitte_gebiet, umkreis))
            for art, zahl in zip(arten, (2, 5, 30, 300), strict=True)
            for i in range(zahl)
        ]
        g = gebiet(ORTE[nr], umkreis, stellen)
        ebene = g.ebenen()[0]
        for runde in range(8):
            mitte, formen = irgendwo(w, mitte_gebiet, umkreis * 0.999), []
            punkt = Point(ebene.hin(np.array([[mitte["lon"], mitte["lat"]]]))[0])
            for _ in range(18):
                f = w.choice([f for f in fragen.alle() if not f.foto])
                genau = w.choice([0, 5, 30, umkreis / 50])
                # Sometimes from outside the area
                wahr, start = (irgendwo(w, mitte_gebiet, umkreis * 1.3) for _ in range(2))
                gemeldet = verrauscht(w, wahr, genau)
                lage = fragen.Lage("gross", g.flaeche_m2, g.orte, None, verrauscht(w, start, genau))
                moegliche = [v for v, grund in f.varianten(lage) if not grund]
                parameter = w.choice(moegliche)
                try:
                    o = f.vorbereiten(lage, parameter, gemeldet)
                except Abgelehnt:
                    continue
                antworten = [f.antwort(lage, parameter, o, mitte)]
                if f.art in ("radar", "entfernung", "thermometer"):
                    echt = fragen.Lage("gross", g.flaeche_m2, g.orte, None, start)
                    antworten.append(f.antwort(echt, parameter, wahr, mitte))
                for antwort in antworten:
                    form = f.ausgeschlossen(ebene, lage, parameter, o, antwort)
                    anzahl += 1
                    assert not form.intersects(punkt), (f.art, parameter, antwort, umkreis)
                formen.append(form)
            gesamt = ebene.als_geojson(vereinigt(formen), ecken=w.choice([300, 12_000]))
            assert moeglich(gesamt, mitte), (umkreis, runde)
            json.dumps(gesamt)
    assert anzahl > 200


@regel("S-111")
def test_areas_are_worked_out_once(monkeypatch):
    p = partie()
    f, g = Flaechen(), p.spiel.gebiet
    frage(p, "radar", bei(OST, 100), radius_m=2000)
    p.warte(minutes=5)
    liste = lambda: [  # noqa: E731
        ({"nummer": n}, a, p.spiel.lage(start=a.start)) for n, a in sichtbar.antworten(p.z, "b")
    ]
    erst = f._rechnen("s", g.ebenen(), liste())
    monkeypatch.setattr(fragen.Radar, "ausgeschlossen", None)
    assert f._rechnen("s", g.ebenen(), liste()) == erst and erst["gesamt"]
    p.z.runde.antworten[0].ort = None  # deleted meanwhile
    assert f._rechnen("s", g.ebenen(), liste())["gesamt"] is None
