"""Every numbered rule of docs/spielregeln.md; the marker names the numbers a test proves."""

import re
from dataclasses import FrozenInstanceError, replace
from pathlib import Path

import pytest
from regelhilfe import abgelehnt, ergebnis, regel, volles_spiel
from spielhilfe import DORT, HIER, ZIEHEN, Partie, regeln

from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import TEXTE
from schnapp.spiel.kern import Spiel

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

    def gesperrt(p=p):
        gesehen.add(p.z.phase)
        with abgelehnt("regeln_gesperrt"):
            p.tue("regeln_aendern", "a1", regeln=neu)

    gesperrt(Partie("abc", "versus", rundenstart="absetzen").ohne_start())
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
    quelle = "".join(f.read_text() for f in sorted(Path(__file__).parent.glob("test_*.py")))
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
