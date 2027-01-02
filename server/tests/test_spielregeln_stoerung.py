"""Numbered rules of docs/spielregeln.md: people, disturbances and history."""

import pytest
from regelhilfe import abgelehnt, ergebnis, ortszeit, regel, volles_spiel
from spielhilfe import DORT, HIER, Partie, hat_ort

from schnapp.spiel import zustand as zs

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
