"""Every numbered rule of docs/spielregeln.md; the marker names the numbers a test proves."""

import re
from copy import deepcopy
from dataclasses import FrozenInstanceError, replace
from datetime import UTC, datetime, time, timedelta
from pathlib import Path
from uuid import uuid4
from zoneinfo import ZoneInfo

import pytest
from spielhilfe import DORT, FOTO, HIER, START, ZIEHEN, Partie, hat_ort, regeln

from schnapp.live.protokoll import geschehen_um
from schnapp.live.sichtbar import sicht
from schnapp.spiel import modi
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import TEXTE, Abgelehnt
from schnapp.spiel.fragen import Orte
from schnapp.spiel.kern import Aktion, Spiel
from schnapp.spiel.regeln import lies_regeln, pruefe_gebiet, standardregeln, vorlagen
from schnapp.spiel.uhr import moment, nacht

regel = pytest.mark.regel
BERLIN = ZoneInfo("Europe/Berlin")


def abgelehnt(code):
    return pytest.raises(Abgelehnt, match=f"^{code}$")


def minuten(n):
    return timedelta(minutes=n)


def ergebnis(p):
    return p.z.runden[-1]


# --- teams, host, start ---


@regel("S-01")
def test_enough_teams():
    with abgelehnt("zu_wenige_teams"):
        Partie("a").starten()
    with abgelehnt("zu_wenige_teams"):
        Partie("ab", "versus").starten()
    p = Partie("abc", "versus")
    p.tue("beitreten", "c1", team="b")  # c is empty now
    with abgelehnt("zu_wenige_teams"):
        p.starten("ab")
    p = Partie("abc")
    p.tue("beitreten", "c1", team="b")
    p.starten("ab")
    assert p.z.aktive_teams() == ["a", "b"]


@regel("S-02")
@pytest.mark.parametrize(
    "art",
    [
        "spiel_starten",
        "regeln_aendern",
        "pausieren",
        "fortsetzen",
        "spieler_entfernen",
        "fund_entscheiden",
        "spiel_abbrechen",
        "gastgeber_weitergeben",
    ],
)
def test_only_the_host(art):
    with abgelehnt("nur_gastgeber"):
        Partie().tue(art, "b1", spieler="a1")


@regel("S-03")
def test_order():
    p = Partie("abcd")
    p.tue("spiel_starten", "a1", ort=HIER, zufall=7)
    assert sorted(p.z.reihenfolge) == list("abcd")
    assert p.letztes("spiel_gestartet").daten["reihenfolge"] == p.z.reihenfolge
    folgen = set()
    for zufall in range(20):
        q = Partie("abcd")
        q.tue("spiel_starten", "a1", ort=HIER, zufall=zufall)
        folgen.add(tuple(q.z.reihenfolge))
    assert len(folgen) > 5
    with abgelehnt("reihenfolge_ungueltig"):
        Partie("abc").starten("aab")

    p = Partie("ab", durchgaenge=2)
    dran = []
    while p.z.phase != zs.ENDE:
        p.suchen("ba")
        dran.append(p.z.runde.team)
        p.finden("a" if p.z.runde.team == "b" else "b")
    assert dran == list("baba")
    assert p.z.ende_grund == "alle_dran"


@regel("S-04")
def test_start_point_and_next_round():
    p = Partie("abc")
    with abgelehnt("ort_fehlt"):
        p.tue("spiel_starten", "a1")
    p.suchen()
    assert p.letztes("runde_begonnen").ort == HIER == p.z.runde.startpunkt
    p.finden()
    with abgelehnt("nur_gastgeber"):
        p.tue("runde_starten", "c1", ort=DORT)
    with abgelehnt("ort_fehlt"):
        p.tue("runde_starten", "b1")
    p.tue("runde_starten", "b1", ort=DORT)
    assert (p.z.runde.team, p.z.runde.startpunkt) == ("b", DORT)


@regel("S-05")
def test_late_joiners():
    p = Partie("ab")
    p.tue("beitreten", "b2", team="a")
    p.tue("beitreten", "b2", team="b")
    p.suchen()
    p.tue("beitreten", "x1", team="b")
    assert p.z.mitglieder("b") == ["b1", "b2", "x1"]
    with abgelehnt("falsche_phase"):
        p.tue("beitreten", "b2", team="a")
    with abgelehnt("falsche_phase"):
        p.team("c")
    p.finden()
    p.team("c")
    assert p.z.reihenfolge == ["a", "b", "c"]
    p.tue("beitreten", "d1")
    with abgelehnt("name_vergeben"):
        p.tue("team_anlegen", "d1", team="d", name="team C", farbe="rot", symbol="stern")


@regel("S-06")
def test_ready_in_the_lobby():
    p = Partie("ab")
    assert p.tue("bereit_melden", "b1", bereit=False, fehlt=["standort"]) == ["spieler_bereit"]
    assert p.tue("bereit_melden", "b1", bereit=False, fehlt=["standort"]) == []  # nothing new
    p.tue("bereit_melden", "a1", bereit=True, fehlt=[])
    leute = sicht(p.z, "a")["spieler"]
    assert leute["a1"] == {"team": "a", "bereit": True, "fehlt": []}
    assert leute["b1"] == {"team": "b", "bereit": False, "fehlt": ["standort"]}
    p.tue("beitreten", "b1", team="a")
    assert p.z.spieler["b1"].fehlt == ["standort"]
    p.tue("beitreten", "b1", team="b")
    p.starten()  # not everybody is ready
    assert sicht(p.z, "a")["spieler"]["b1"] == {"team": "b"}
    with abgelehnt("falsche_phase"):
        p.tue("bereit_melden", "b1", bereit=True, fehlt=[])


@regel("S-08")
def test_name_and_colour_belong_to_one_team():
    p = Partie("ab")
    p.tue("beitreten", "c1")
    neu = {"team": "c", "name": "Füchse", "farbe": "blau", "symbol": "quadrat"}
    p.tue("beitreten", "b2", team="b")
    blau = p.z.teams["b"].farbe
    with abgelehnt("farbe_vergeben"):
        p.tue("team_anlegen", "c1", **neu | {"farbe": blau})
    with abgelehnt("name_vergeben"):
        p.tue("team_anlegen", "c1", **neu | {"name": "TEAM B", "farbe": "lila"})
    # Everybody has left b: the lobby gives name and colour back
    for wer in ("b1", "b2"):
        p.tue("beitreten", wer, team="a")
    p.tue("team_anlegen", "c1", **neu | {"name": "Team b", "farbe": blau})
    assert p.arten()[-3:] == ["team_angelegt", "spieler_beigetreten", "team_ausgeschieden"]
    assert p.z.aktive_teams() == ["a", "c"]
    # The colour decides the symbol, whatever the phone sent (D-29)
    assert (blau, neu["symbol"], p.z.teams["c"].symbol) == ("gelb", "quadrat", "stern")


# --- rule set ---


@regel("S-10")
@pytest.mark.parametrize(
    "groesse, dauer, versteckzeit, radius, foto, ruhe",
    [
        ("klein", (6, None), 30, 400, 10, False),
        ("mittel", (None, 1), 60, 400, 10, True),
        ("gross", (None, 3), 180, 800, 20, True),
    ],
)
def test_defaults(groesse, dauer, versteckzeit, radius, foto, ruhe):
    r = standardregeln(groesse)
    assert (r.dauer_stunden, r.dauer_tage) == dauer
    assert (r.versteckzeit_min, r.zonenradius_m, r.foto_antwort_min) == (versteckzeit, radius, foto)
    assert (r.antwortzeit_min, r.handkarten, r.mitte) == (5, 6, "ueberall")
    assert (r.nachtruhe is not None) == ruhe
    if ruhe:
        assert (r.nachtruhe.beginn, r.nachtruhe.ende) == (time(22), time(8))


@regel("S-11")
@pytest.mark.parametrize(
    "werte",
    [
        {"versteckzeit_min": 4},
        {"versteckzeit_min": 361},
        {"zonenradius_m": 49},
        {"zonenradius_m": 5001},
        {"antwortzeit_min": 0},
        {"foto_antwort_min": 121},
        {"handkarten": 0},
        {"handkarten": "6"},
        {"verlaengerung_min": 11},
        {"dauer_stunden": None},
        {"dauer_tage": 2},
        {"dauer_stunden": 1},
        {"dauer_stunden": 25},
        {"durchgaenge": 0},
        {"mitte": "wald"},
        {"verkehrsmittel": ["bus", "bus"]},
        {"nachtruhe": {"beginn": "22:00", "ende": "22:30"}},
        {"nachtruhe": {"beginn": "20:00", "ende": "13:00"}},
        {"unbekannt": 1},
    ],
)
def test_limits(werte):
    with abgelehnt("regeln_ungueltig"):
        regeln(**werte)


def test_rules_survive_json():
    r = regeln("gross", verkehrsmittel=["bus"])
    assert lies_regeln(r.als_json()) == r


@regel("S-12")
def test_very_small_area():
    assert standardregeln("mittel", 50e6) == standardregeln("mittel")
    r = standardregeln("klein", 1e6)
    assert (r.zonenradius_m, r.versteckzeit_min, r.antwortzeit_min, r.foto_antwort_min) == (120, 20, 3, 5)
    vorher = None
    for flaeche in (1e3, 1e4, 1e5, 1e6, 3e6, 1e7, 1e8, 1e10):
        for groesse in ("klein", "mittel", "gross"):
            klein, normal = standardregeln(groesse, flaeche), standardregeln(groesse)
            for wert in ("zonenradius_m", "versteckzeit_min", "antwortzeit_min", "foto_antwort_min"):
                assert getattr(klein, wert) <= getattr(normal, wert)
        radius = standardregeln("gross", flaeche).zonenradius_m
        assert vorher is None or radius >= vorher
        vorher = radius

    stunden = [standardregeln("klein", f).dauer_stunden for f in (1e6, 3e6, 14e6, 15e6)]
    assert stunden == [2, 4, 4, 6]


@regel("S-15")
@pytest.mark.parametrize("flaeche", [2e4, 1e6, 1e7, 1e9])
def test_short_rules(flaeche):
    for groesse, v in vorlagen(flaeche).items():
        standard, kurz = lies_regeln(v["standard"]), lies_regeln(v["kurz"])
        assert standard == standardregeln(groesse, flaeche)
        assert 5 <= kurz.versteckzeit_min <= max(5, standard.versteckzeit_min / 2)
        assert (kurz.antwortzeit_min, kurz.foto_antwort_min, kurz.handkarten) == (3, 5, 4)
        assert kurz.zonenradius_m == standard.zonenradius_m


class Gebiet:
    def __init__(self, flaeche_m2=1e8, erlaubt=True, fehlt=None):
        self.flaeche_m2, self._erlaubt, self.fehlt = flaeche_m2, erlaubt, fehlt

    def erlaubt(self, ort, regeln):
        return self._erlaubt

    def mitte_fehlt(self, regeln):
        return self.fehlt

    halt = None

    def halt_nahe(self, ort):
        return self.halt

    def orte(self, art):
        return Orte()

    def orte_grund(self):
        return None


@regel("S-13")
def test_zone_too_large():
    pruefe_gebiet(regeln(zonenradius_m=300), 1e6)
    with abgelehnt("zone_zu_gross"):
        pruefe_gebiet(regeln(zonenradius_m=400), 1e6)
    with abgelehnt("zone_zu_gross"):
        Partie(gebiet=Gebiet(1e6))


@regel("S-14")
def test_rules_are_locked():
    p = Partie("ab")
    p.tue("regeln_aendern", "a1", regeln=regeln(handkarten=5).als_json())
    p.suchen()
    neu = regeln(handkarten=4, versteckzeit_min=10).als_json()
    with abgelehnt("regeln_gesperrt"):
        p.tue("regeln_aendern", "a1", regeln=neu)
    p.finden()
    assert p.z.phase == zs.WECHSEL
    with abgelehnt("regeln_ungueltig"):
        p.tue("regeln_aendern", "a1", regeln=neu | {"handkarten": 99})
    assert sicht(p.z, "b")["regeln_vorher"] is None
    p.tue("regeln_aendern", "a1", regeln=neu)
    assert p.letztes("regeln_geaendert").daten["geaendert"] == ["handkarten", "versteckzeit_min"]
    assert sicht(p.z, "b")["regeln_vorher"] == regeln(handkarten=5).als_json()
    p.suchen()
    assert sicht(p.z, "b")["regeln_vorher"] is None
    assert (ergebnis(p)["regeln_version"], p.z.runde.regeln_version) == (2, 3)
    assert p.z.regeln.handkarten == 4


def test_changed_duration_must_lie_ahead():
    p = Partie("ab", dauer_stunden=6).suchen()
    p.finden(vorher={"hours": 3})
    with abgelehnt("zu_spaet"):
        p.tue("regeln_aendern", "a1", regeln=regeln(dauer_stunden=3).als_json())
    p.tue("regeln_aendern", "a1", regeln=regeln(dauer_stunden=4).als_json())


# --- phases ---


@regel("S-20")
def test_phases():
    p = Partie("abc", "versus")
    phasen = [p.z.phase]

    def schritt(tun):
        tun()
        phasen.append(p.z.phase)

    schritt(lambda: p.starten("abc"))
    p.tue("hier_verstecken", "a1", ort=HIER)
    schritt(lambda: p.warte(minutes=30))
    schritt(lambda: p.lage("b", True))
    p.warte(seconds=1)
    schritt(lambda: p.lage("b", False))
    schritt(lambda: p.finden("b"))
    schritt(lambda: p.warte(minutes=2))
    schritt(lambda: p.tue("runde_starten", "a1", ort=HIER))
    schritt(lambda: p.tue("spiel_abbrechen", "a1"))
    erwartet = "lobby verstecken suchen endphase suchen gefunden wechsel verstecken ende"
    assert phasen == erwartet.split()
    with abgelehnt("falsche_phase"):
        p.tue("pausieren", "a1")


@regel("S-21")
def test_centre_set_early():
    p = Partie(gebiet=Gebiet())
    p.starten()
    p.warte(minutes=5)
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(minutes=5)
    p.tue("hier_verstecken", "a1", ort=DORT)
    assert p.warte(minutes=19) == [] and p.z.phase == zs.VERSTECKEN
    p.warte(minutes=1)
    assert p.z.phase == zs.SUCHEN and p.z.runde.mitte == DORT
    assert p.z.zeit == START + minuten(30)
    with abgelehnt("falsche_phase"):
        p.tue("hier_verstecken", "a1", ort=HIER)
    p = Partie(gebiet=Gebiet(erlaubt=False))
    p.starten()
    with abgelehnt("ort_nicht_erlaubt"):
        p.tue("hier_verstecken", "a1", ort=HIER)
    with abgelehnt("nur_verstecker"):
        p.tue("hier_verstecken", "b1", ort=HIER)


@regel("S-22")
def test_no_start_without_a_possible_centre():
    gebiet = Gebiet(fehlt="halte_laden")
    p = Partie(gebiet=gebiet)
    with abgelehnt("halte_laden"):
        p.starten()
    gebiet.fehlt = "halte_unerreichbar"
    with abgelehnt("halte_unerreichbar"):
        p.starten()
    gebiet.fehlt = None
    p.starten()


@regel("S-22")
def test_automatic_centre():
    p = Partie()
    p.starten()
    p.warte(minutes=25)
    p.tue("standort", "a1", ort=DORT)
    p.tue("standort", "a1", ort=HIER, vor=60)  # older one arrives later
    assert p.warte(minutes=5) == ["mitte_gesetzt", "suche_begonnen"]
    assert p.z.runde.mitte == DORT and p.letztes("mitte_gesetzt").daten == {"automatisch": True}


@regel("S-23")
def test_no_usable_location():
    p = Partie()
    p.starten()
    p.warte(minutes=19)
    p.tue("standort", "a1", ort=DORT)
    assert p.warte(minutes=11) == ["standort_fehlt"]
    assert p.z.stopps == {zs.KEIN_STANDORT}
    p.warte(minutes=20)
    p.tue("standort", "b1", ort=DORT)
    assert not p.z.laeuft()
    assert p.tue("standort", "a1", ort=HIER) == ["standort", "mitte_gesetzt", "suche_begonnen"]
    assert p.z.runde.mitte == HIER and p.versteckt() == zs.NULL


@regel("S-24")
def test_still_in_a_vehicle():
    def unterwegs():
        p = Partie()
        p.starten()
        p.warte(minutes=28)
        p.tue("standort", "a1", ort=HIER)
        p.tue("verkehrsmittel", "a1", drin=True)
        assert p.warte(minutes=2) == ["versteckzeit_verlaengert"]
        p.warte(minutes=4)
        p.tue("standort", "a1", ort=DORT)
        assert p.z.phase == zs.VERSTECKEN
        return p

    p = unterwegs()
    p.tue("verkehrsmittel", "a1", drin=False)
    assert p.z.phase == zs.SUCHEN and p.z.runde.mitte == DORT
    p = unterwegs()
    p.warte(minutes=6)
    assert p.z.phase == zs.SUCHEN and p.z.zeit == START + minuten(40)
    p = unterwegs()
    p.tue("hier_verstecken", "a1", ort=HIER)
    assert p.z.phase == zs.SUCHEN and p.z.runde.mitte == HIER
    # With a centre no extension
    p = Partie()
    p.starten()
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.tue("verkehrsmittel", "a1", drin=True)
    p.warte(minutes=30)
    assert p.z.phase == zs.SUCHEN


@regel("S-25")
def test_final_phase():
    p = Partie("abc").suchen()
    p.lage("b", True)
    p.lage("c", True)
    p.warte(seconds=1)
    p.lage("b", False)
    assert p.z.phase == zs.ENDPHASE
    p.lage("c", False)
    assert p.z.phase == zs.SUCHEN
    assert p.arten().count("endphase_begonnen") == p.arten().count("endphase_vorbei") == 1
    assert p.z.regeln.endphase_fuer_sucher and not regeln(endphase_fuer_sucher=False).endphase_fuer_sucher


def test_seekers_already_in_the_zone_when_the_search_starts():
    p = Partie()
    p.starten()
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(seconds=1)
    p.lage("b", True)
    # A final phase in the same moment would show that the centre had been set before
    assert p.warte(minutes=30) == ["suche_begonnen"]
    p.warte(seconds=1)
    assert p.lage("b", True) == ["sucher_in_zone", "endphase_begonnen"]


@regel("S-26")
def test_place_becomes_inaccessible():
    gebiet = Gebiet()
    p = Partie(gebiet=gebiet).suchen()
    nah = {"lat": HIER["lat"] + 0.0035, "lon": HIER["lon"]}  # 389 m, the zone has 400 m
    knapp = {"lat": HIER["lat"], "lon": HIER["lon"] + 0.0054}  # 404 m
    with abgelehnt("ort_fehlt"):
        p.tue("versteck_wechseln", "a1")
    for ort in (DORT, knapp):
        with abgelehnt("ausserhalb_zone"):
            p.tue("versteck_wechseln", "a1", ort=ort)
    gebiet._erlaubt = False
    with abgelehnt("ort_nicht_erlaubt"):
        p.tue("versteck_wechseln", "a1", ort=nah)
    gebiet._erlaubt = True
    assert "versteck_gewechselt" not in p.arten()
    p.tue("versteck_wechseln", "a1", ort=nah)
    assert p.letztes("versteck_gewechselt").ort == nah and p.z.runde.mitte == HIER


# --- questions and cards ---


@regel("S-30")
def test_one_open_question_per_team():
    p = Partie("abc")
    p.starten()
    with abgelehnt("falsche_phase"):
        p.tue("frage_stellen", "b1", art="radar")
    p = Partie("abc").suchen()
    p.tue("frage_stellen", "b1", art="radar")
    with abgelehnt("frage_offen"):
        p.tue("frage_stellen", "b1", art="radar")
    p.tue("frage_stellen", "c1", art="radar")
    with abgelehnt("nur_sucher"):
        p.tue("frage_stellen", "a1", art="radar")


@regel("S-31")
def test_answer_leaves_by_itself():
    p = Partie("abc").suchen()
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("frage_stellen", "c1", art="foto")
    assert p.warte(minutes=4, seconds=59) == []
    assert p.warte(seconds=1) == ["antwort_gesendet", *ZIEHEN]
    gesendet = p.letztes("antwort_gesendet").daten
    assert (gesendet["fuer"], gesendet["antwort"], gesendet["frueh"]) == ("b", "ja", False)
    assert p.warte(minutes=5) == ["antwort_gesendet"]  # no photo, no cards


@regel("S-31")
def test_hiders_cannot_change_a_fixed_answer():
    p = Partie("abc").suchen()
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("frage_stellen", "c1", art="foto")
    with abgelehnt("antwort_fest"):
        p.tue("antwort_senden", "a1", fuer="b", antwort="nein")
    assert p.z.runde.fragen["b"].daten["antwort"] == "ja"
    p.tue("antwort_senden", "a1", fuer="b")
    assert p.letztes("antwort_gesendet").daten["antwort"] == "ja"
    p.tue("antwort_senden", "a1", fuer="c", antwort=FOTO)
    assert p.letztes("antwort_gesendet").daten["antwort"] == FOTO


@regel("S-31")
@pytest.mark.parametrize("fest", ["ja", None])
def test_early_answer_to_a_question_stored_without_photo_mark(fest):
    p = Partie().suchen()
    p.tue("frage_stellen", "b1", art="radar" if fest else "foto")
    e = p.verlauf[-1]
    p.verlauf[-1] = replace(e, daten={k: v for k, v in e.daten.items() if k != "foto"})
    p.spiel = Spiel.aus_verlauf(p.verlauf)
    if fest:
        with abgelehnt("antwort_fest"):
            p.tue("antwort_senden", "a1", fuer="b", antwort="neu")
        p.tue("antwort_senden", "a1", fuer="b")
    else:
        p.tue("antwort_senden", "a1", fuer="b", antwort="neu")
    assert p.letztes("antwort_gesendet").daten["antwort"] == (fest or "neu")


@regel("S-32")
def test_answer_sent_early():
    p = Partie().suchen()
    p.tue("frage_stellen", "b1", art="radar")
    assert p.z.runde.fragen["b"].daten["antwort"] == "ja"
    p.warte(minutes=1)
    with abgelehnt("nur_verstecker"):
        p.tue("antwort_senden", "b1", fuer="b")
    p.tue("antwort_senden", "a1", fuer="b")
    assert p.letztes("antwort_gesendet").daten["frueh"]
    with abgelehnt("keine_frage"):
        p.tue("antwort_senden", "a1", fuer="b")
    assert p.warte(minutes=10) == []


@regel("S-33")
def test_locations_of_both_sides_are_known_to_the_server():
    p = Partie("abc").suchen()
    for wer, ort in (("a1", HIER), ("b1", DORT), ("c1", HIER)):
        p.tue("standort", wer, ort=ort)
    r = p.z.runde
    assert {t: p.z.teams[t].ort for t in p.z.aktive_teams() if t != r.team} == {"b": DORT, "c": HIER}
    assert p.letztes("standort").team == "c"  # the filter can tell the sides apart by the team


@regel("S-34")
def test_who_sees_an_answer():
    assert modi.modus("klassisch").sieht_antwort(None, "b", "c")
    assert not modi.modus("versus").sieht_antwort(None, "b", "c")
    assert modi.modus("versus").sieht_antwort(None, "b", "b")


@regel("S-35")
def test_hand():
    p = Partie("ab", handkarten=2).suchen()
    p.gib("tasche-1", "zeit10-1")
    p.tue("frage_stellen", "b1", art="radar")
    p.warte(minutes=5)
    [ziehung] = p.z.runde.ziehungen.values()
    wahl = {"nr": ziehung.nr, "karten": ziehung.karten[:1]}
    with abgelehnt("hand_voll"):
        p.tue("karten_waehlen", "a1", **wahl)
    p.tue("karte_abwerfen", "a1", karte="tasche-1")
    with abgelehnt("karte_fehlt"):
        p.tue("karte_spielen", "a1", karte="tasche-1")
    p.finden()
    assert ergebnis(p)["hand"] == ["zeit10-1"]
    p.suchen()
    assert p.z.runde.hand == []


# --- time ---


@regel("S-40")
def test_real_and_received_time():
    p = Partie().suchen()
    p.warte(minutes=10)
    p.tue("fund_melden", "b1", vor=120)
    e = p.letztes("fund_gemeldet")
    assert e.empfangen - e.zeit == minuten(2)
    p.tue("fund_zurueckziehen", "b1")
    p.gib("veto-1", "veto-2")
    p.tue("karte_abwerfen", "a1", karte="veto-1", vor=-600)
    assert p.letztes("karte_abgeworfen").zeit == p.jetzt
    p.tue("karte_abwerfen", "a1", karte="veto-2", vor=540)
    e = p.letztes("karte_abgeworfen")
    assert (e.zeit, e.gilt_ab, p.z.zeit) == (p.jetzt - minuten(9), p.jetzt, p.jetzt)


@regel("S-40")
@pytest.mark.parametrize("takt_zuerst", [True, False])
def test_delayed_action_meets_the_state_of_the_server_time(takt_zuerst):
    p = Partie()
    p.starten()
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(minutes=29)
    p.jetzt += minuten(2)
    if takt_zuerst:
        p.warte(seconds=0)
    p.tue("pausieren", "a1", vor=90)  # really pressed 30 s before the search began
    assert p.arten()[-2:] == ["suche_begonnen", "pause_begonnen"]
    assert p.z.phase == zs.SUCHEN and p.versteckt() == minuten(1)
    e = p.letztes("pause_begonnen")
    assert (e.zeit, e.gilt_ab) == (p.jetzt - timedelta(seconds=90), p.jetzt)
    p.jetzt += minuten(1)
    with abgelehnt("uhr_steht"):
        p.tue("fund_melden", "b1", vor=120)  # happened before the pause, but the clock stands now
    assert p.neu_aufgebaut() == p.z


@regel("S-40")
def test_running_times_begin_at_the_server_time():
    p = Partie().suchen()
    p.warte(minutes=10)
    assert p.tue("frage_stellen", "b1", art="radar", vor=400) == ["frage_gestellt"]
    assert p.spiel.faellig() == p.jetzt + minuten(5)


@regel("S-60")
def test_late_claim_counts_from_its_real_time():
    p = Partie().suchen()
    p.jetzt += minuten(10)
    p.tue("fund_melden", "b1", vor=120)
    p.tue("fund_bestaetigen", "a1", von="b")
    assert ergebnis(p)["versteckt_s"] == 8 * 60


@regel("S-92")
def test_every_action_carries_its_id():
    """That it counts once is proven with the database: test_ablage.py, test_live.py."""
    p, kennung = Partie().suchen(), uuid4()
    p.spiel.ausfuehren(Aktion("pausieren", p.jetzt, p.jetzt, "a1", id=kennung))
    assert [e.aktion_id for e in p.spiel.neu] == [kennung]


@regel("S-93")
@pytest.mark.parametrize("falsch", [timedelta(), timedelta(days=-400), timedelta(hours=5)])
def test_only_the_difference_of_the_device_times_counts(falsch):
    vor = timedelta(seconds=90)
    uhr = START + falsch
    assert geschehen_um(START, uhr - vor, uhr) == START - vor
    assert geschehen_um(START, uhr + vor, uhr) == START  # the clock was set back in between
    assert geschehen_um(START, uhr - timedelta(days=99), uhr) == START - timedelta(days=14)


@regel("S-94")
def test_action_of_an_earlier_round_is_refused():
    p = Partie("abc", durchgaenge=2).suchen()
    p.warte(minutes=10)
    p.finden("b")
    with abgelehnt("veraltet"):
        p.tue("runde_starten", "a1", ort=HIER, vor=60)
    p.suchen()  # b hides, c seeks as before
    p.gib("veto-1")
    for art, wer, daten in (
        ("fund_melden", "c1", {}),
        ("frage_stellen", "c1", {"art": "radar"}),
        ("karte_abwerfen", "b1", {"karte": "veto-1"}),
        ("pausieren", "a1", {}),
    ):
        with abgelehnt("veraltet"):
            p.tue(art, wer, vor=31 * 60, **daten)
        p.tue(art, wer, vor=60, **daten)
        if art == "pausieren":
            break
        if art == "fund_melden":
            p.tue("fund_zurueckziehen", "c1")
    p.tue("notfall_ausloesen", "c1", vor=3600)  # always


@regel("S-94")
def test_answer_to_something_older_is_refused():
    p = Partie("abc").suchen()
    p.warte(minutes=5)
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("fund_melden", "c1")
    p.warte(minutes=1)
    for art, daten in (("antwort_senden", {"fuer": "b"}), ("fund_bestreiten", {"von": "c"})):
        with abgelehnt("veraltet"):
            p.tue(art, "a1", vor=120, **daten)
        p.tue(art, "a1", vor=30, **daten)
    p.tue("notfall_ausloesen", "b1")
    p.warte(minutes=1)
    with abgelehnt("veraltet"):
        p.tue("notfall_zustimmen", "a1", vor=90)
    p.tue("notfall_zustimmen", "a1", vor=30)


@regel("S-95", "S-60")
def test_late_claim_counts_although_much_has_happened_since():
    """Locations arrive all the time; they must not push the claim to the present."""
    p = Partie("abc").suchen()
    p.warte(minutes=10)
    p.lage("a", False)
    p.warte(minutes=3)  # the hiding clock stands from minute 12
    p.lage("a", True)
    p.warte(minutes=7)
    p.tue("pausieren", "a1")
    p.warte(minutes=30)
    p.tue("fortsetzen", "a1")
    p.warte(minutes=10)
    for vor, versteckt in ((60, 28), (15 * 60, 19), (50 * 60 - 30, 10.5), (47 * 60 + 30, 12), (45 * 60, 14)):
        kopie = deepcopy(p)
        kopie.tue("standort", "a1", ort=HIER)
        kopie.tue("fund_melden", "b1", vor=vor)
        kopie.tue("fund_bestaetigen", "a1", von="b")
        assert ergebnis(kopie)["versteckt_s"] == versteckt * 60, vor
        assert kopie.neu_aufgebaut() == kopie.z


@regel("S-95")
def test_earliest_moment_of_a_late_claim():
    p = Partie("abc").suchen()
    p.warte(minutes=10)
    p.tue("fund_melden", "b1", vor=10 * 60)
    assert p.z.runde.funde["b"].versteckt == minuten(0)
    p.tue("fund_zurueckziehen", "b1")
    p.warte(minutes=5)
    p.tue("fund_melden", "b1", vor=12 * 60)  # not again from before the withdrawal
    assert p.z.runde.funde["b"].versteckt == minuten(10)
    # Claim and withdrawal from the same dead zone
    p.tue("fund_melden", "c1", vor=120)
    p.tue("fund_zurueckziehen", "c1", vor=60)
    assert set(p.z.runde.funde) == {"b"}


@regel("S-96")
def test_centre_set_without_network():
    p = Partie()
    p.starten()
    p.warte(minutes=40)
    assert p.z.stopps == {zs.KEIN_STANDORT}
    assert p.tue("hier_verstecken", "a1", ort=DORT, vor=20 * 60) == ["mitte_gesetzt"]
    assert p.z.runde.mitte == DORT and not p.z.laeuft()  # pressed before the standstill
    assert p.tue("hier_verstecken", "a1", ort=DORT, vor=5 * 60) == ["mitte_gesetzt", "suche_begonnen"]
    assert p.z.laeuft()
    p = Partie()
    p.starten()
    p.warte(minutes=40)
    p.tue("pausieren", "a1")
    with abgelehnt("uhr_steht"):
        p.tue("hier_verstecken", "a1", ort=DORT, vor=20 * 60)


@regel("S-97")
def test_roles_see_only_their_part():
    """Every event and field for every role: test_sichtbar.py."""
    p = Partie().suchen()
    assert "mitte" in sicht(p.z, "a")["runde"] and "mitte" not in sicht(p.z, "b")["runde"]


@regel("S-41")
def test_missed_things_happen_at_their_due_time():
    p = Partie().suchen()
    p.tue("frage_stellen", "b1", art="radar")
    p.lage("a", False)
    assert p.spiel.faellig() == p.jetzt + minuten(2)
    assert p.warte(days=2) == [
        "versteckzeit_steht",
        "antwort_gesendet",
        *ZIEHEN,
        "runde_beendet",
        "spiel_beendet",
    ]
    zeiten = [e.zeit - START for e in p.verlauf[-6:]]
    assert zeiten == [minuten(n) for n in (32, 35, 35, 35, 360, 360)]
    assert p.spiel.faellig() is None


@regel("S-42", "S-45")
def test_pause():
    p = Partie().suchen()
    p.tue("frage_stellen", "b1", art="radar")
    p.lage("a", False)
    p.warte(minutes=1)
    p.tue("pausieren", "a1")
    assert p.warte(hours=5) == []
    for art, wer in (("frage_stellen", "b1"), ("fund_melden", "b1"), ("karte_abwerfen", "a1")):
        with abgelehnt("uhr_steht"):
            p.tue(art, wer, **({"art": "radar"} if art == "frage_stellen" else {"karte": "veto-1"}))
    with abgelehnt("uhr_steht"):
        p.tue("standort", "b1", ort=HIER)
    p.tue("fortsetzen", "a1")
    assert p.warte(seconds=59) == []
    assert p.warte(seconds=1) == ["versteckzeit_steht"]
    assert p.warte(minutes=3) == ["antwort_gesendet", *ZIEHEN]

    p = Partie()
    p.starten()
    p.tue("pausieren", "a1")
    with abgelehnt("uhr_steht"):
        p.tue("hier_verstecken", "a1", ort=HIER)


def ortszeit(*teile, zone=BERLIN):
    return datetime(*teile, tzinfo=zone).astimezone(UTC)


@regel("S-43")
@pytest.mark.parametrize(
    "tag, stunden",
    [((2027, 6, 1), 10), ((2027, 3, 27), 9), ((2027, 10, 30), 11)],  # normal, spring, autumn
)
def test_night_rest(tag, stunden):
    p = Partie(start=ortszeit(*tag, 10), groesse="gross", versteckzeit_min=60)
    p.suchen()
    p.bis(ortszeit(*tag, 21, 58))
    p.tue("frage_stellen", "b1", art="radar")
    versteckt = p.versteckt()
    abend = ortszeit(*tag, 22)
    assert p.bis(abend) == ["nachtruhe_begonnen"]
    with abgelehnt("uhr_steht"):
        p.tue("standort", "b1", ort=HIER)
    morgen = abend + timedelta(hours=stunden)
    assert morgen.astimezone(BERLIN).hour == 8
    assert p.bis(morgen - timedelta(seconds=1)) == []
    assert p.bis(morgen) == ["nachtruhe_beendet"]
    assert p.versteckt() == versteckt + minuten(2)
    assert p.warte(minutes=3) == ["antwort_gesendet", *ZIEHEN]


@regel("S-43")
def test_night_rest_uses_the_time_zone_of_the_area():
    tokio = ZoneInfo("Asia/Tokyo")
    p = Partie(start=ortszeit(2027, 6, 1, 10, zone=tokio), zone="Asia/Tokyo", groesse="gross")
    p.suchen()
    p.bis(ortszeit(2027, 6, 1, 22, zone=tokio))
    assert p.arten()[-1] == "nachtruhe_begonnen"


@regel("S-43")
def test_times_missing_or_doubled_by_the_clock_change():
    fruehjahr, herbst = datetime(2027, 3, 28).date(), datetime(2027, 10, 31).date()
    umstellung = datetime(2027, 3, 28, 1, tzinfo=UTC)
    for uhrzeit in (time(2), time(2, 30), time(2, 59)):
        assert abs(moment(fruehjahr, uhrzeit, BERLIN) - umstellung) <= timedelta(seconds=1)
    assert moment(fruehjahr, time(3), BERLIN) == umstellung
    assert moment(herbst, time(2, 30), BERLIN) == datetime(2027, 10, 31, 0, 30, tzinfo=UTC)
    assert moment(herbst, time(2, 30), BERLIN, zweites=True) == datetime(2027, 10, 31, 1, 30, tzinfo=UTC)
    von, bis = nacht(datetime(2027, 10, 30, 23, tzinfo=UTC), time(22), time(2, 30), BERLIN)
    assert bis - von == timedelta(hours=5, minutes=30)


@regel("S-44")
def test_overlapping_stops():
    p = Partie(start=ortszeit(2027, 6, 1, 10), groesse="gross", versteckzeit_min=60)
    p.suchen()
    p.bis(ortszeit(2027, 6, 1, 21))
    p.tue("pausieren", "a1")
    p.bis(ortszeit(2027, 6, 1, 23))
    assert p.z.stopps == {zs.PAUSE, zs.NACHTRUHE}
    p.tue("fortsetzen", "a1")
    assert not p.z.laeuft()
    p.bis(ortszeit(2027, 6, 2, 8))
    assert p.z.laeuft() and p.versteckt() == timedelta(hours=10)


# --- zone ---


@regel("S-50", "S-51", "S-53")
def test_zone_left():
    p = Partie().suchen()
    p.warte(minutes=10)
    assert p.lage("a", False) == ["zone_verlassen"]
    assert p.lage("a", False) == []
    assert p.warte(minutes=1, seconds=59) == []
    assert p.warte(seconds=1) == ["versteckzeit_steht"]
    p.warte(minutes=8)
    assert p.versteckt() == minuten(12) and p.z.laeuft()
    p.lage("a", True)
    p.lage("a", False)
    p.warte(minutes=1)
    p.lage("a", True)  # back in time
    p.finden(vorher={"minutes": 4})
    assert (ergebnis(p)["versteckt_s"], ergebnis(p)["gestanden_s"]) == (17 * 60, 8 * 60)


@regel("S-52")
def test_outside_during_the_hiding_time():
    p = Partie()
    p.starten()
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(seconds=1)
    p.lage("a", False)
    assert p.warte(minutes=30) == ["suche_begonnen"]
    assert p.warte(minutes=2) == ["versteckzeit_steht"]


# --- find ---


@regel("S-60")
def test_find_counts_from_the_claim():
    p = Partie().suchen()
    p.warte(minutes=20)
    p.tue("fund_melden", "b1")
    with abgelehnt("schon_gemeldet"):
        p.tue("fund_melden", "b1")
    with abgelehnt("nur_verstecker"):
        p.tue("fund_bestaetigen", "b1", von="b")
    p.warte(minutes=3)
    p.tue("fund_bestaetigen", "a1", von="b")
    e = ergebnis(p)
    assert (e["versteckt_s"], e["finder"], e["ende"]) == (20 * 60, ["b"], "gefunden")


@regel("S-61")
def test_disputed_find():
    p = Partie().suchen()
    p.warte(minutes=20)
    p.tue("fund_melden", "b1")
    p.tue("fund_bestreiten", "a1", von="b")
    p.warte(minutes=30)
    assert p.versteckt() == minuten(20)
    p.tue("fund_zurueckziehen", "b1")
    p.warte(minutes=5)
    assert p.versteckt() == minuten(25)
    with abgelehnt("kein_fund"):
        p.tue("fund_bestaetigen", "a1", von="b")
    p.tue("fund_melden", "b1")
    p.tue("fund_bestreiten", "a1", von="b")
    p.warte(minutes=30)
    p.tue("fund_bestaetigen", "a1", von="b")
    assert ergebnis(p)["versteckt_s"] == 25 * 60 and p.z.laeuft()


@regel("S-62")
@pytest.mark.parametrize("gefunden", [True, False])
def test_host_decides(gefunden):
    p = Partie().suchen()
    p.tue("fund_melden", "b1")
    p.tue("fund_bestreiten", "a1", von="b")
    p.warte(minutes=4)
    with abgelehnt("noch_warten"):
        p.tue("fund_entscheiden", "a1", von="b", gefunden=gefunden)
    p.warte(minutes=1)
    p.tue("fund_entscheiden", "a1", von="b", gefunden=gefunden)
    assert p.z.phase == (zs.WECHSEL if gefunden else zs.SUCHEN) and p.z.laeuft()


@regel("S-63")
def test_two_teams_within_a_minute():
    p = Partie("abcd", "versus").suchen()
    p.warte(minutes=10)
    p.finden("b")
    p.warte(seconds=59)
    p.tue("fund_melden", "c1")
    p.warte(minutes=1)
    with abgelehnt("fund_zu_spaet"):
        p.tue("fund_melden", "d1")
    assert p.z.phase == zs.GEFUNDEN  # the claim of c is still open
    p.tue("fund_bestaetigen", "a1", von="c")
    assert ergebnis(p)["finder"] == ["b", "c"] and ergebnis(p)["versteckt_s"] == 600


@regel("S-63")
def test_later_claim_confirmed_first():
    p = Partie("abc", "versus").suchen()
    p.tue("fund_melden", "b1")
    p.warte(seconds=50)
    p.finden("c")
    p.warte(minutes=3)
    p.tue("fund_bestaetigen", "a1", von="b")
    assert ergebnis(p)["finder"] == ["b", "c"] and ergebnis(p)["versteckt_s"] == 0


@regel("S-63")
def test_window_runs_while_the_first_claim_is_pending():
    p = Partie("abc", "versus").suchen()
    p.tue("fund_melden", "b1")
    p.warte(seconds=61)
    for vor in (0, 30):  # the server time decides
        with abgelehnt("fund_zu_spaet"):
            p.tue("fund_melden", "c1", vor=vor)
    p.tue("fund_zurueckziehen", "b1")
    p.tue("fund_melden", "c1")  # the first claim is gone, so is its window
    p.tue("fund_bestaetigen", "a1", von="c")
    p.warte(minutes=1)
    assert ergebnis(p)["finder"] == ["c"] and ergebnis(p)["versteckt_s"] == 61


@regel("S-63")
def test_window_of_a_delayed_first_claim_starts_on_arrival():
    p = Partie("abcd", "versus").suchen()
    p.warte(minutes=10)
    p.tue("fund_melden", "b1", vor=61)
    p.tue("fund_melden", "c1")
    p.tue("fund_bestaetigen", "a1", von="b")
    p.tue("fund_bestaetigen", "a1", von="c")
    assert p.z.phase == zs.GEFUNDEN and p.spiel.faellig() == p.jetzt + minuten(1)
    p.warte(seconds=59)
    p.finden("d")
    assert p.neu_aufgebaut() == p.z
    assert p.warte(seconds=1) == ["runde_beendet"]
    assert ergebnis(p)["finder"] == ["b", "c", "d"] and ergebnis(p)["versteckt_s"] == 600 - 61


@regel("S-63")
def test_classic_ends_with_the_first_confirmed_find():
    p = Partie("abc").suchen()
    p.tue("fund_melden", "b1")
    p.warte(minutes=2)
    p.tue("fund_melden", "c1")  # no window here
    p.tue("fund_bestaetigen", "a1", von="c")
    assert p.z.phase == zs.WECHSEL
    assert ergebnis(p)["finder"] == ["c"] and ergebnis(p)["versteckt_s"] == 120


@regel("S-63")
@pytest.mark.parametrize("zuerst, danach, versteckt", [("b", "c", 90), ("c", "b", 120)])
def test_classic_has_one_finder_even_with_simultaneous_claims(zuerst, danach, versteckt):
    p = Partie("abc").suchen()
    p.warte(minutes=2)
    p.tue("fund_melden", "b1", vor=30)
    p.tue("fund_melden", "c1")
    p.tue("fund_bestaetigen", "a1", von=zuerst)
    assert p.z.phase == zs.WECHSEL
    with abgelehnt("nur_verstecker"):  # the round is over, nobody hides any more
        p.tue("fund_bestaetigen", "a1", von=danach)
    assert ergebnis(p)["finder"] == [zuerst] and ergebnis(p)["versteckt_s"] == versteckt


# --- end ---


@regel("S-70", "S-72")
def test_end_in_played_hours():
    p = Partie(dauer_stunden=4).suchen()
    p.tue("pausieren", "a1")
    p.warte(hours=10)
    p.tue("fortsetzen", "a1")
    assert p.warte(hours=3, minutes=29) == []
    p.warte(minutes=1)
    assert p.z.phase == zs.ENDE and p.z.ende_grund == "zeit"
    e = ergebnis(p)
    assert (e["ende"], e["versteckt_s"], e["finder"]) == ("spielende", 3.5 * 3600, [])


@regel("S-70")
@pytest.mark.parametrize("ruhe, ende", [(True, (2027, 6, 3, 22)), (False, (2027, 6, 4, 0))])
def test_end_after_days(ruhe, ende):
    werte = {} if ruhe else {"nachtruhe": None}
    p = Partie(start=ortszeit(2027, 6, 1, 15), groesse="gross", **werte).suchen()
    p.tue("pausieren", "a1")
    p.warte(hours=1)
    p.tue("fortsetzen", "a1")
    p.bis(ortszeit(2027, 6, 10, 0))
    assert p.z.phase == zs.ENDE and p.letztes("spiel_beendet").zeit == ortszeit(*ende)


@regel("S-71")
def test_start_too_late():
    with abgelehnt("nachtruhe"):
        Partie(start=ortszeit(2027, 6, 1, 23), groesse="gross").starten()
    with abgelehnt("zu_spaet"):
        Partie(start=ortszeit(2027, 6, 1, 20, 1), groesse="mittel").starten()
    Partie(start=ortszeit(2027, 6, 1, 20), groesse="mittel").starten()


@regel("S-73")
def test_open_claim_at_the_end():
    def kurz_vor_schluss():
        p = Partie(dauer_stunden=4).suchen()
        p.warte(hours=3, minutes=29)
        p.tue("fund_melden", "b1")
        assert p.warte(minutes=1) == ["schluss_erreicht"]
        p.warte(minutes=10)
        return p

    p = kurz_vor_schluss()
    p.tue("fund_bestaetigen", "a1", von="b")
    assert p.z.phase == zs.ENDE and ergebnis(p)["ende"] == "gefunden"
    assert ergebnis(p)["versteckt_s"] == 209 * 60
    p = kurz_vor_schluss()
    p.tue("fund_zurueckziehen", "b1")
    assert p.z.phase == zs.ENDE and ergebnis(p)["versteckt_s"] == 210 * 60


@regel("S-73")
def test_emergency_postpones_the_end():
    p = Partie(start=ortszeit(2027, 6, 1, 10), groesse="mittel").suchen()
    p.bis(ortszeit(2027, 6, 1, 21, 50))
    p.tue("notfall_ausloesen", "b1")
    p.bis(ortszeit(2027, 6, 1, 23))
    assert p.z.phase == zs.SUCHEN
    p.tue("notfall_zustimmen", "a1")
    p.tue("notfall_zustimmen", "b1")
    assert p.z.phase == zs.ENDE


# --- people and disturbances ---


@regel("S-80")
def test_host_passed_on():
    p = Partie("abc")
    p.tue("gastgeber_weitergeben", "a1", spieler="c1")
    p.tue("verlassen", "c1")
    assert p.z.gastgeber == "a1"
    with abgelehnt("nicht_dabei"):
        p.tue("gastgeber_weitergeben", "a1", spieler="c1")


@regel("S-81")
def test_host_out_of_reach():
    p = Partie("ab").suchen()
    with abgelehnt("gastgeber_da"):
        p.tue("gastgeber_uebernehmen", "b1")
    p.tue("gastgeber_verbindung", da=False)
    p.warte(minutes=9)
    with abgelehnt("gastgeber_da"):
        p.tue("gastgeber_uebernehmen", "b1")
    p.tue("gastgeber_verbindung", da=True)
    p.tue("gastgeber_verbindung", da=False)
    p.warte(minutes=10)
    p.tue("gastgeber_uebernehmen", "b1")
    assert p.z.gastgeber == "b1" and p.z.gastgeber_weg_seit is None


@regel("S-82")
def test_hiding_team_leaves():
    p = Partie("abc")
    p.tue("beitreten", "a2", team="a")
    p.suchen()
    p.tue("verlassen", "a1")
    assert p.z.phase == zs.SUCHEN and p.z.gastgeber == "b1"
    p.tue("verlassen", "a2")
    assert p.z.phase == zs.WECHSEL and p.z.naechstes_team == "b"
    assert ergebnis(p)["ende"] == "abgebrochen"


@regel("S-82")
def test_seeking_team_leaves():
    p = Partie("abc", "versus").suchen()
    p.lage("b", True)
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("fund_melden", "b1")
    p.tue("fund_bestreiten", "a1", von="b")
    p.tue("spieler_entfernen", "a1", spieler="b1")
    r = p.z.runde
    assert p.z.phase == zs.SUCHEN and p.z.laeuft() and not (r.fragen or r.funde or r.in_zone)
    with abgelehnt("nicht_dabei"):
        p.tue("frage_stellen", "b1", art="radar")


@regel("S-82")
def test_next_team_leaves_between_rounds():
    p = Partie("abc").suchen()
    p.finden()
    p.tue("verlassen", "b1")
    assert p.z.naechstes_team == "c"
    p.suchen()
    p.finden("a")
    assert p.z.ende_grund == "alle_dran"


@regel("S-83")
def test_too_few_teams():
    p = Partie("ab").suchen()
    p.tue("verlassen", "b1")
    assert p.z.phase == zs.ENDE and p.z.ende_grund == "zu_wenige_teams"


@regel("S-84")
def test_battery_empty():
    p = Partie("ab")
    p.tue("beitreten", "a2", team="a")
    p.suchen()
    p.tue("standort", "a1", ort=HIER)
    p.tue("ortung_uebernehmen", "a2", spieler="a2")
    p.tue("standort", "a2", ort=DORT)
    assert p.z.teams["a"].ort == DORT
    p.stumm("a")
    p.stumm("b")
    p.warte(hours=1)
    p.tue("standort", "a2", ort=DORT)
    assert not p.z.laeuft()
    p.tue("standort", "b1", ort=HIER)
    assert p.z.laeuft() and p.versteckt() == zs.NULL


@regel("S-85")
def test_emergency():
    p = Partie("abc").suchen()
    with abgelehnt("kein_notfall"):
        p.tue("notfall_zustimmen", "a1")
    p.tue("notfall_ausloesen", "c1", ort=HIER)
    p.tue("standort", "a1", ort=HIER)  # everyone sees everyone
    p.warte(minutes=20)
    p.tue("notfall_zustimmen", "a1")
    p.tue("notfall_zustimmen", "b1")
    assert p.z.stopps == {zs.NOTFALL}
    p.tue("notfall_zustimmen", "c1")
    assert p.z.laeuft() and p.versteckt() == zs.NULL and p.z.notfall is None


@regel("S-85")
@pytest.mark.parametrize(
    "phase", ["verstecken", "suchen", "endphase", "gefunden", "wechsel", "pause", "nacht"]
)
def test_emergency_from_every_phase(phase):
    p = Partie("abc", "versus", start=ortszeit(2027, 6, 1, 12), groesse="gross")
    p.starten() if phase in ("verstecken", "pause", "nacht") else p.suchen()
    if phase == "endphase":
        p.lage("b", True)
    elif phase in ("gefunden", "wechsel"):
        p.tue("fund_melden", "b1")
        p.tue("fund_bestaetigen", "a1", von="b")
        if phase == "wechsel":
            p.warte(minutes=2)
    elif phase == "pause":
        p.tue("pausieren", "a1")
    elif phase == "nacht":
        p.bis(ortszeit(2027, 6, 2, 1))
        assert zs.NACHTRUHE in p.z.stopps
    vorher, stopps = p.z.phase, set(p.z.stopps)
    p.tue("notfall_ausloesen", "c1")
    p.warte(hours=1)
    assert not p.z.laeuft() and p.z.phase == vorher
    for team in "abc":
        p.tue("notfall_zustimmen", f"{team}1")
    assert p.z.phase == vorher and p.z.stopps == stopps


@regel("S-85")
def test_everything_stops_in_an_emergency():
    p = Partie("abc").suchen()
    p.tue("fund_melden", "b1")
    p.lage("a", True)
    p.tue("notfall_ausloesen", "c1", ort=HIER)
    for art, wer, daten in (
        ("fund_bestaetigen", "a1", {"von": "b"}),
        ("fund_bestreiten", "a1", {"von": "b"}),
        ("fund_zurueckziehen", "b1", {}),
        ("fund_melden", "c1", {}),
        ("verkehrsmittel", "a1", {"drin": True}),
        ("versteck_wechseln", "a1", {"ort": HIER}),
        ("frage_stellen", "c1", {"art": "radar"}),
    ):
        with abgelehnt("falsche_phase" if art == "verkehrsmittel" else "uhr_steht"):
            p.tue(art, wer, **daten)
    # Whoever hurries to help changes neither zone nor final phase
    for _ in range(3):
        p.warte(seconds=20)
        p.tue("standort", "a1", ort=DORT)
        p.tue("standort", "c1", ort=HIER)
    assert p.z.phase == zs.SUCHEN and not p.z.runde.in_zone and p.z.runde.ausserhalb_seit is None


@regel("S-88")
def test_every_phone_shows_its_place_only_in_an_emergency():
    p = Partie("abc").suchen()
    p.tue("beitreten", "a2", team="a")
    with abgelehnt("kein_notfall"):
        p.tue("notfall_standort", "a2", ort=HIER)
    p.warte(minutes=5)
    p.tue("notfall_ausloesen", "c1", ort=HIER)
    with abgelehnt("veraltet"):  # where somebody was before is nobody's concern
        p.tue("notfall_standort", "a2", ort=HIER, vor=60)
    p.warte(seconds=30)
    p.tue("notfall_standort", "a2", ort=DORT)
    p.tue("standort", "b1", ort=DORT)
    assert set(p.z.notfall.orte) == {"c1", "a2", "b1"}
    p.tue("notfall_standort", "a2", ort=HIER, vor=20)  # an older one never replaces a newer one
    assert p.z.notfall.orte["a2"][0] == DORT
    p.tue("verlassen", "a2")
    assert set(p.z.notfall.orte) == {"c1", "b1"}


@regel("S-89")
def test_teams_have_to_choose_the_same():
    p = Partie("abc").suchen()
    p.tue("notfall_ausloesen", "c1")
    p.tue("notfall_zustimmen", "a1", wie="weiter")
    p.tue("notfall_zustimmen", "b1", wie="beenden")
    p.tue("notfall_zustimmen", "c1", wie="beenden")
    assert p.z.notfall is not None
    p.tue("notfall_ausloesen", "a1")  # help is needed again: nothing agreed on any more
    assert not p.z.notfall.wahl and set(p.z.notfall.rufe) == {"a1", "c1"}
    p.warte(seconds=1)
    for team in "abc":
        p.tue("notfall_zustimmen", f"{team}1", wie="beenden")
    assert (p.z.phase, p.z.ende_grund, p.z.notfall) == (zs.ENDE, "notfall", None)
    assert ergebnis(p)["ende"] == "abgebrochen"


@regel("S-89")
def test_repeated_round_counts_for_nobody():
    p = Partie("abc", durchgaenge=1).suchen("abc")
    p.warte(minutes=30)
    p.tue("notfall_ausloesen", "b1")
    for team in "abc":
        p.tue("notfall_zustimmen", f"{team}1", wie="wiederholen")
    assert (p.z.phase, p.z.naechstes_team) == (zs.WECHSEL, "a") and p.z.laeuft()
    assert ergebnis(p)["ende"] == "wiederholt" and p.z.runden_von("a") == 0
    p.tue("notfall_ausloesen", "b1")
    with abgelehnt("falsche_phase"):  # no round to repeat
        p.tue("notfall_zustimmen", "a1", wie="wiederholen")
    for team in "abc":
        p.tue("notfall_zustimmen", f"{team}1")
    p.tue("runde_starten", "a1", ort=HIER)
    assert (p.z.runde.team, p.z.runde.nr, p.z.runden_von("a")) == ("a", 2, 1)


@regel("S-89")
def test_last_disagreeing_team_leaves():
    p = Partie("abc").suchen("abc")
    p.tue("notfall_ausloesen", "b1")
    p.tue("notfall_zustimmen", "b1", wie="wiederholen")
    p.tue("notfall_zustimmen", "c1", wie="wiederholen")
    p.tue("verlassen", "a1")
    # The hiding team is gone: its round is over anyway, and the others are agreed
    assert p.z.notfall is None and p.z.phase == zs.WECHSEL and p.z.naechstes_team == "b"


# --- history ---


def volles_spiel():
    p = Partie("abc", "versus", durchgaenge=1)
    p.suchen("abc")
    for wer in ("a1", "b1", "c1"):
        p.tue("standort", wer, ort=DORT)
    p.warte(minutes=3)
    p.lage("b", True)
    p.tue("frage_stellen", "b1", art="radar", ort=HIER)
    p.gib("veto-1")
    p.tue("notfall_ausloesen", "c1", ort=HIER)
    return p


@regel("S-90")
def test_rebuilt_from_the_history():
    p = volles_spiel()
    assert p.neu_aufgebaut() == p.z
    assert all(e.zeit <= e.empfangen for e in p.verlauf)
    assert [e.seq for e in p.verlauf] == list(range(1, len(p.verlauf) + 1))


@regel("S-91")
def test_places_only_in_the_place_field():
    p = volles_spiel()
    assert sum(e.ort is not None for e in p.verlauf) >= 6
    assert not any(hat_ort(e.daten) for e in p.verlauf)


# --- remaining clauses of rules tested above ---


@regel("S-03", "S-10")
def test_each_team_hides_once_by_default():
    p = Partie("abc")
    dran = []
    while p.z.phase != zs.ENDE:
        p.suchen("cab")
        dran.append(p.z.runde.team)
        p.finden("a" if p.z.runde.team != "a" else "b")
    assert dran == list("cab") and p.z.regeln.durchgaenge == 1


@regel("S-11")
@pytest.mark.parametrize(
    "werte",
    [
        {"antwortzeit_min": 61},
        {"foto_antwort_min": 0},
        {"handkarten": 13},
        {"verlaengerung_min": -1},
        {"durchgaenge": 21},
        {"dauer_stunden": None, "dauer_tage": 0},
        {"dauer_stunden": None, "dauer_tage": 15},
        {"versteckort": "keller"},
        {"verkehrsmittel": ["rakete"]},
    ],
)
def test_other_ends_of_the_limits(werte):
    with abgelehnt("regeln_ungueltig"):
        regeln(**werte)


@regel("S-14")
def test_rules_are_locked_in_every_phase_of_a_round():
    neu = regeln(handkarten=4).als_json()
    p = Partie("abc", "versus")
    p.starten()
    gesehen = set()

    def gesperrt():
        gesehen.add(p.z.phase)
        with abgelehnt("regeln_gesperrt"):
            p.tue("regeln_aendern", "a1", regeln=neu)

    gesperrt()
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(minutes=30)
    gesperrt()
    p.lage("b", True)
    gesperrt()
    p.finden("b")
    gesperrt()
    assert gesehen == set(zs.RUNDENPHASEN)
    assert p.z.regeln_version == p.z.runde.regeln_version == 1


@regel("S-22")
def test_location_exactly_ten_minutes_old():
    p = Partie()
    p.starten()
    p.warte(minutes=20)
    p.tue("standort", "a1", ort=DORT)
    assert p.warte(minutes=10) == ["mitte_gesetzt", "suche_begonnen"]


@regel("S-22", "S-40")
def test_age_of_a_delayed_location_counts_from_its_real_time():
    p = Partie()
    p.starten()
    p.warte(minutes=29)
    p.tue("standort", "a1", ort=DORT, vor=570)  # 9.5 min old on arrival, 10.5 min at the end
    assert p.warte(minutes=1) == ["standort_fehlt"]
    assert p.z.runde.mitte is None


@regel("S-24")
def test_extension_names_no_reason():
    p = Partie()
    p.starten()
    p.tue("verkehrsmittel", "a1", drin=True)
    p.warte(minutes=30)
    e = p.letztes("versteckzeit_verlaengert")
    assert (e.team, e.spieler, e.ort, e.daten) == (None, None, None, {"minuten": 10})


@regel("S-30")
def test_questions_in_the_final_phase_but_not_after_the_find():
    p = Partie("abc", "versus").suchen()
    p.lage("b", True)
    assert p.z.phase == zs.ENDPHASE
    p.tue("frage_stellen", "b1", art="radar")
    p.finden("b")
    assert p.z.phase == zs.GEFUNDEN
    with abgelehnt("falsche_phase"):
        p.tue("frage_stellen", "c1", art="radar")


@regel("S-35")
def test_every_card_is_recorded():
    p = Partie().suchen()
    p.gib("veto-1", "tasche-1")
    p.tue("karte_abwerfen", "a1", karte="veto-1")
    p.tue("karte_spielen", "a1", karte="tasche-1")
    with abgelehnt("karte_fehlt"):
        p.tue("karte_abwerfen", "a1", karte="veto-1")
    assert p.letztes("karten_gewaehlt").daten["karten"] == ["veto-1", "tasche-1"]
    assert [(e.art, e.daten["karte"]) for e in p.verlauf if e.art.startswith("karte_")] == [
        ("karte_abgeworfen", "veto-1"),
        ("karte_gespielt", "tasche-1"),
    ]
    assert p.z.runde.hand == []


@regel("S-42")
def test_pause_keeps_the_rest_of_hiding_time_and_window():
    p = Partie("abc", "versus")
    p.starten()
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(minutes=20)
    p.tue("pausieren", "a1")
    p.warte(hours=1)
    p.tue("fortsetzen", "a1")
    assert p.warte(minutes=9, seconds=59) == []
    assert p.warte(seconds=1) == ["suche_begonnen"]
    p.finden("b")
    p.warte(seconds=40)
    p.tue("pausieren", "a1")
    p.warte(hours=1)
    p.tue("fortsetzen", "a1")
    assert p.warte(seconds=19) == []
    assert p.warte(seconds=1) == ["runde_beendet"]


@regel("S-45")
def test_nothing_is_played_while_the_clock_stands():
    p = Partie("abc").suchen()
    p.gib("veto-1")
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("pausieren", "a1")
    for art in ("karte_spielen", "karte_abwerfen", "antwort_senden"):
        with abgelehnt("uhr_steht"):
            p.tue(art, "a1", karte="veto-1", fuer="b")
    p.tue("fortsetzen", "a1")
    p.finden()
    p.tue("pausieren", "a1")
    with abgelehnt("uhr_steht"):
        p.tue("runde_starten", "a1", ort=HIER)


@regel("S-50", "S-53")
def test_warning_at_once_and_stopped_time_only_in_the_result():
    p = Partie().suchen()
    p.lage("a", False)
    e = p.letztes("zone_verlassen")
    assert (e.team, e.gilt_ab) == ("a", p.jetzt)
    p.warte(minutes=5)
    p.lage("a", True)
    p.finden()
    mit_standzeit = [e.art for e in p.verlauf if "gestanden" in str(e.daten)]
    assert mit_standzeit == ["runde_beendet"] and ergebnis(p)["gestanden_s"] == 180


@regel("S-61")
def test_dispute_stops_the_other_clocks_too():
    p = Partie("abc").suchen()
    p.tue("frage_stellen", "c1", art="radar")
    p.tue("fund_melden", "b1")
    p.tue("fund_bestreiten", "a1", von="b")
    assert p.warte(hours=1) == []
    p.tue("fund_zurueckziehen", "b1")
    assert p.warte(minutes=4, seconds=59) == []
    assert p.warte(seconds=1) == ["antwort_gesendet", *ZIEHEN]


@regel("S-62")
def test_host_decides_a_claim_nobody_answers():
    p = Partie().suchen()
    p.tue("fund_melden", "b1")
    p.warte(minutes=4, seconds=59)
    with abgelehnt("noch_warten"):
        p.tue("fund_entscheiden", "a1", von="b", gefunden=True)
    p.warte(seconds=1)
    p.tue("fund_entscheiden", "a1", von="b", gefunden=True)
    assert ergebnis(p)["finder"] == ["b"] and ergebnis(p)["versteckt_s"] == 0


@regel("S-80")
def test_successor_is_who_joined_earliest():
    p = Partie("abc")
    p.tue("verlassen", "b1")
    p.tue("beitreten", "b1", team="b")  # back again, now the latest
    p.tue("verlassen", "a1")
    assert p.z.gastgeber == "c1"


@regel("S-90")
def test_rebuilt_after_places_have_been_deleted():
    p = volles_spiel()
    assert {"standort", "frage_gestellt", "karten_gezogen"} <= set(p.arten())
    with pytest.raises(FrozenInstanceError):
        p.verlauf[0].art = "anders"
    ohne = Spiel.aus_verlauf(replace(e, ort=None) for e in p.verlauf).z
    assert (ohne.phase, ohne.stopps, ohne.runden) == (p.z.phase, p.z.stopps, p.z.runden)
    assert ohne.spielzeit() == p.z.spielzeit() and ohne.runde.hand == p.z.runde.hand


# --- completeness ---


def test_every_rule_has_a_test():
    text = (Path(__file__).parents[3] / "docs/spielregeln.md").read_text()
    regeln_im_text = re.findall(r"^- \*\*(S-\d+)\*\*", text, re.M)
    assert len(regeln_im_text) == len(set(regeln_im_text)) > 40
    quelle = "".join(
        Path(__file__).with_name(n).read_text()
        for n in (
            "test_spielregeln.py",
            "test_fragen.py",
            "test_reichweite.py",
            "test_spiele.py",
            "test_ortung.py",
            "test_chat.py",
            "test_karten.py",
            "test_wertung.py",
            "test_testspiel.py",
        )
    )
    geprueft = {
        n for zeile in re.findall(r"^@regel\((.*)\)$", quelle, re.M) for n in re.findall(r"S-\d+", zeile)
    }
    assert set(regeln_im_text) == geprueft


def test_every_refusal_has_a_text():
    quelle = "".join(f.read_text() for f in (Path(__file__).parents[1] / "src/schnapp").rglob("*.py"))
    codes = set(re.findall(r'Abgelehnt\("(\w+)"\)', quelle))
    codes |= {"fluch_foto", "fluch_sperrt"}
    # Reasons in the catalogue of the questions, refused by `Frage.pruefen`
    codes |= {"orte_laden", "orte_fehlen", "nicht_im_kleinen", "thermometer_start"}
    codes |= {"reichweite_aus", "reichweite_auto", "reichweite_umzug"}
    codes |= {"fahrplan_fehlt", "fahrplan_unvollstaendig", "reichweite_alles"}
    assert codes == set(TEXTE)
