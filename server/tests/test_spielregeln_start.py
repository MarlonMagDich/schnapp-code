"""Numbered rules of docs/spielregeln.md: teams, host, start and the rule set."""

from datetime import time

import pytest
from regelhilfe import Gebiet, abgelehnt, ergebnis, regel
from spielhilfe import DORT, HIER, Partie, regeln

from schnapp.live.sichtbar import sicht
from schnapp.spiel import zustand as zs
from schnapp.spiel.regeln import lies_regeln, pruefe_gebiet, standardregeln, vorlagen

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


@regel("S-165")
def test_start_of_a_round_is_a_rule():
    for groesse in ("klein", "mittel", "gross"):
        assert standardregeln(groesse).rundenstart == "sofort"
    frueher = regeln().als_json()
    del frueher["rundenstart"]  # as stored with games from before the rule
    assert lies_regeln(frueher) == regeln()
    assert regeln(rundenstart="absetzen").als_json()["rundenstart"] == "absetzen"
    with abgelehnt("regeln_ungueltig"):
        regeln(rundenstart="spaeter")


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
