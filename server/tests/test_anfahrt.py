"""„Sucher absetzen“: the shared ride before the hiding time and the drop (S-165 to S-171)."""

from datetime import UTC, datetime, timedelta

import pytest
from regelhilfe import Gebiet, abgelehnt, minuten, regel
from spielhilfe import DORT, HIER, START, Partie, hat_ort

from schnapp.karte.gebiet import Spielgebiet
from schnapp.live.sichtbar import nachricht, sicht
from schnapp.spiel import wertung
from schnapp.spiel import zustand as zs


def fahrt(teams="ab", modus="klassisch", **werte):
    """A game on its first ride: a hides."""
    return Partie(teams, modus, rundenstart="absetzen", **werte).ohne_start()


@regel("S-04", "S-20", "S-165")
def test_every_round_starts_with_a_ride_without_a_place():
    p = Partie("ab", rundenstart="absetzen")
    arten = p.tue("spiel_starten", "a1", ort=HIER, reihenfolge=["a", "b"])
    assert arten == ["spiel_gestartet", "runde_begonnen"]
    assert (p.z.phase, p.z.stopps, p.z.runde.startpunkt) == (zs.ANFAHRT, {zs.ANFAHRT}, None)
    assert p.letztes("runde_begonnen").ort is None  # not even if the phone sends one
    with abgelehnt("ort_fehlt"):
        Partie("ab").tue("spiel_starten", "a1", reihenfolge=["a", "b"])


@regel("S-166")
def test_the_clock_stands_but_the_phones_go_on():
    p = fahrt(ortung=True)
    p.warte(minutes=50)
    assert p.z.spielzeit() == zs.NULL and not p.z.laeuft()
    assert "ortung_still" not in p.arten() and "standort_fehlt" not in p.arten()
    assert p.tue("standort", "b1", ort=DORT) == ["standort"]
    assert p.tue("standort", "a1", ort=HIER, vor=60) == ["standort"]
    assert p.z.teams["b"].ort == DORT


@regel("S-166")
def test_nothing_of_the_game_happens_during_the_ride():
    p = fahrt()
    for art, wer, daten in [
        ("frage_stellen", "b1", {}),
        ("thermometer_beginnen", "b1", {"ort": HIER}),
        ("fund_melden", "b1", {}),
        ("hier_verstecken", "a1", {"ort": HIER}),
        ("versteck_wechseln", "a1", {"ort": HIER}),
        ("verkehrsmittel", "a1", {"drin": True}),
        ("karte_spielen", "a1", {"karte": "veto-1"}),
        ("karte_abwerfen", "a1", {"karte": "veto-1"}),
        ("karten_waehlen", "a1", {"nr": 1, "karten": []}),
        ("fluch_aufheben", "a1", {"nr": 1}),
    ]:
        with abgelehnt("falsche_phase"):
            p.tue(art, wer, **daten)
    with abgelehnt("regeln_gesperrt"):
        p.tue("regeln_aendern", "a1", regeln=p.z.regeln.als_json())


@regel("S-166")
@pytest.mark.parametrize("weg, zurueck", [("pausieren", "fortsetzen"), (None, None)])
def test_locations_from_a_standstill_during_the_ride_are_refused(weg, zurueck):
    p = fahrt()
    p.warte(minutes=5)
    if weg:
        p.tue(weg, "a1")
        with abgelehnt("uhr_steht"):
            p.tue("standort", "b1", ort=DORT)
    else:
        p.tue("notfall_ausloesen", "b1")
        assert p.tue("standort", "b1", ort=DORT) == ["standort"]  # help must find them
    p.warte(minutes=5)
    if zurueck:
        p.tue(zurueck, "a1")
    else:
        for wer in ("a1", "b1"):
            p.tue("notfall_zustimmen", wer, wie="weiter")
    p.warte(minutes=5)
    with abgelehnt("veraltet"):
        p.tue("standort", "b1", ort=DORT, vor=7 * 60)
    assert p.tue("standort", "b1", ort=HIER, vor=12 * 60) == ["standort"]  # before the standstill
    assert p.tue("standort", "b1", ort=HIER) == ["standort"]
    assert p.neu_aufgebaut() == p.z


@regel("S-166")
def test_the_ride_shows_the_seekers_nothing_of_the_hiders():
    p = fahrt("abc", "versus")
    for wer in ("a1", "b1", "c1"):
        p.tue("standort", wer, ort=HIER)
    assert set(sicht(p.z, "a")["orte"]) == {"a", "b", "c"}
    assert set(sicht(p.z, "b")["orte"]) == {"b"}
    assert set(sicht(p.z, None)["orte"]) == set()
    for team in ("a", "b", None):
        s = sicht(p.z, team)
        assert (s["phase"], s["stopps"]) == ("anfahrt", ["anfahrt"])
        assert s["runde"]["startpunkt"] is None
    assert not hat_ort({k: w for k, w in sicht(p.z, "b").items() if k != "orte"})


@regel("S-04", "S-167")
def test_drop_is_the_start_point_and_begins_the_hiding_time():
    p = fahrt(versteckzeit_min=30)
    p.warte(hours=1)
    assert p.tue("hier_absetzen", "a1", ort=DORT) == ["abgesetzt"]
    r = p.z.runde
    assert (p.z.phase, p.z.stopps, r.startpunkt) == (zs.VERSTECKEN, set(), DORT)
    assert (p.z.spielzeit(), r.versteck_ende) == (zs.NULL, minuten(30))
    for team in ("a", "b"):
        assert sicht(p.z, team)["runde"]["startpunkt"] == DORT
    p.tue("hier_verstecken", "a1", ort=HIER)
    p.warte(minutes=29)
    assert p.z.phase == zs.VERSTECKEN
    p.warte(minutes=1)
    assert (p.z.phase, p.z.runde.suche_ab) == (zs.SUCHEN, minuten(30))
    assert p.neu_aufgebaut() == p.z


@regel("S-167")
def test_who_may_drop_and_when():
    p = fahrt("abc", "versus")
    with abgelehnt("nur_verstecker"):
        p.tue("hier_absetzen", "b1", ort=HIER)
    with abgelehnt("ort_fehlt"):
        p.tue("hier_absetzen", "a1")
    with abgelehnt("ort_ungenau"):
        p.tue("hier_absetzen", "a1", ort=HIER | {"genauigkeit_m": 201})  # half of a zone of 400 m
    p.tue("pausieren", "a1")
    with abgelehnt("uhr_steht"):
        p.tue("hier_absetzen", "a1", ort=HIER)
    p.tue("fortsetzen", "a1")
    p.tue("notfall_ausloesen", "b1")
    with abgelehnt("uhr_steht"):
        p.tue("hier_absetzen", "a1", ort=HIER)
    for wer in ("a1", "b1", "c1"):
        p.tue("notfall_zustimmen", wer, wie="weiter")
    p.tue("hier_absetzen", "a1", ort=HIER | {"genauigkeit_m": 200})
    with abgelehnt("falsche_phase"):
        p.tue("hier_absetzen", "a1", ort=HIER)
    sofort = Partie("ab")
    sofort.starten()
    with abgelehnt("falsche_phase"):  # „Sofort“ knows no drop
        sofort.tue("hier_absetzen", "a1", ort=HIER)


@regel("S-167")
def test_drop_only_in_the_game_area():
    gebiet = Gebiet()
    p = fahrt(gebiet=gebiet)
    gebiet._erlaubt = False
    with abgelehnt("absetzen_ausserhalb"):
        p.tue("hier_absetzen", "a1", ort=HIER)
    assert p.z.phase == zs.ANFAHRT
    gebiet._erlaubt = True
    p.tue("hier_absetzen", "a1", ort=HIER)


@regel("S-116", "S-167")
def test_drop_without_network():
    """Delivered 12 min late: the full hiding time, but the trains have run since the tap."""
    p = fahrt(ortung=True, versteckzeit_min=30)
    p.warte(minutes=40)
    p.tue("hier_absetzen", "a1", ort=DORT, vor=12 * 60)
    assert p.letztes("abgesetzt").zeit == p.jetzt - minuten(12)
    assert p.z.runde.versteck_ende == minuten(30)
    assert p.tue("standort", "b1", ort=DORT, vor=6 * 60) == ["standort"]  # still on the ride when measured
    # Pressed in the dead zone after the drop, delivered right behind it
    p.tue("hier_verstecken", "a1", ort=HIER, vor=60)
    p.warte(minutes=29)
    p.tue("standort", "a1", ort=HIER)
    p.warte(minutes=1)
    assert p.z.phase == zs.SUCHEN
    abfrage = p.spiel.reichweite_abfrage()
    assert (abfrage.start, abfrage.minuten) == (DORT, 42)
    assert abfrage.ab == p.letztes("abgesetzt").zeit


@regel("S-167")
def test_drop_of_an_earlier_ride_is_too_late():
    p = fahrt()
    p.warte(minutes=10)
    p.tue("notfall_ausloesen", "b1")
    for wer in ("a1", "b1"):
        p.tue("notfall_zustimmen", wer, wie="wiederholen")
    p.tue("runde_starten", "a1")
    assert p.z.phase == zs.ANFAHRT
    with abgelehnt("veraltet"):
        p.tue("hier_absetzen", "a1", ort=HIER, vor=60)


@regel("S-170")
def test_far_or_silent_teams_forbid_no_drop_and_only_hiders_see_them():
    p = fahrt("abc", "versus")
    p.tue("standort", "a1", ort=HIER)
    p.tue("standort", "b1", ort=DORT)  # more than a kilometre away; c says nothing at all
    p.warte(minutes=11)
    assert p.z.teams["b"].ort_zeit < p.jetzt - minuten(10)
    assert set(sicht(p.z, "a")["orte"]) == {"a", "b"}
    assert "a" not in sicht(p.z, "b")["orte"] and "c" not in sicht(p.z, "b")["orte"]
    assert p.tue("hier_absetzen", "a1", ort=HIER) == ["abgesetzt"]
    assert p.letztes("abgesetzt").daten == {}


@regel("S-168")
def test_undo_goes_on_with_the_ride_and_the_next_drop_starts_anew():
    p = fahrt(versteckzeit_min=30)
    p.tue("hier_absetzen", "a1", ort=HIER)
    bis = sicht(p.z, "a")["runde"]["zuruecknehmen_bis"]
    assert bis == (p.jetzt + minuten(2)).isoformat()
    assert "zuruecknehmen_bis" not in sicht(p.z, "b")["runde"]
    p.tue("verkehrsmittel", "a1", drin=True)
    p.warte(minutes=2)
    with abgelehnt("nur_verstecker"):
        p.tue("absetzen_zuruecknehmen", "b1")
    assert p.tue("absetzen_zuruecknehmen", "a1") == ["absetzen_zurueckgenommen"]
    r = p.z.runde
    assert (p.z.phase, p.z.stopps, r.startpunkt) == (zs.ANFAHRT, {zs.ANFAHRT}, None)
    assert not r.im_verkehrsmittel and r.zuruecknehmen_bis() is None
    assert sicht(p.z, "b")["runde"]["startpunkt"] is None
    with abgelehnt("veraltet"):  # pressed before the undo
        p.tue("hier_absetzen", "a1", ort=DORT, vor=60)
    p.warte(minutes=20)
    assert p.z.spielzeit() == minuten(2)
    p.tue("hier_absetzen", "a1", ort=DORT)
    assert (p.z.runde.startpunkt, p.z.runde.versteck_ende) == (DORT, minuten(32))
    assert p.neu_aufgebaut() == p.z


@regel("S-168")
def test_undo_ends_after_two_minutes_or_with_a_centre():
    p = fahrt()
    p.warte(minutes=9)
    p.tue("hier_absetzen", "a1", ort=HIER, vor=300)  # the two minutes begin on receipt
    p.warte(seconds=121)
    with abgelehnt("absetzen_fest"):
        p.tue("absetzen_zuruecknehmen", "a1")
    p = fahrt()
    p.tue("hier_absetzen", "a1", ort=HIER)
    p.tue("hier_verstecken", "a1", ort=HIER)
    assert sicht(p.z, "a")["runde"]["zuruecknehmen_bis"] is None
    with abgelehnt("absetzen_fest"):
        p.tue("absetzen_zuruecknehmen", "a1")
    p = fahrt()
    p.tue("hier_absetzen", "a1", ort=HIER)
    p.tue("notfall_ausloesen", "b1")
    with abgelehnt("uhr_steht"):
        p.tue("absetzen_zuruecknehmen", "a1")
    sofort = Partie("ab")
    sofort.starten()
    with abgelehnt("absetzen_fest"):
        sofort.tue("absetzen_zuruecknehmen", "a1")


@regel("S-168")
def test_undo_during_a_pause_keeps_the_pause():
    p = fahrt(versteckzeit_min=30)
    p.warte(minutes=10)
    p.tue("hier_absetzen", "a1", ort=HIER)
    p.warte(seconds=30)
    p.tue("pausieren", "a1")
    p.warte(seconds=60)
    assert p.tue("absetzen_zuruecknehmen", "a1") == ["absetzen_zurueckgenommen"]
    assert (p.z.phase, p.z.stopps) == (zs.ANFAHRT, {zs.ANFAHRT, zs.PAUSE})
    with abgelehnt("uhr_steht"):
        p.tue("hier_absetzen", "a1", ort=DORT)
    p.warte(hours=5)  # no riding, so the limit of 3 h does not count
    assert p.tue("fortsetzen", "a1") == ["pause_beendet"]
    assert p.z.stopps == {zs.ANFAHRT} and p.z.spielzeit() == timedelta(seconds=30)
    p.warte(minutes=5)
    p.tue("hier_absetzen", "a1", ort=DORT)
    assert p.z.laeuft() and p.z.runde.startpunkt == DORT
    assert p.z.runde.versteck_ende - p.z.spielzeit() == minuten(30)
    assert p.neu_aufgebaut() == p.z
    # The two minutes go on during the pause
    p.tue("pausieren", "a1")
    p.warte(seconds=121)
    with abgelehnt("absetzen_fest"):
        p.tue("absetzen_zuruecknehmen", "a1")


@regel("S-165", "S-167")
def test_game_from_before_gets_no_ride_without_knowing_its_area():
    """Its area does not say what was excluded, so nobody can tell where a drop would be allowed."""
    viereck = lambda x, y, w: [[x, y], [x + w, y], [x + w, y + w], [x, y + w]]  # noqa: E731
    area = {
        "form": {"type": "MultiPolygon", "coordinates": [[viereck(9, 47, 0.05), viereck(9.01, 47.01, 0.01)]]},
        "flaeche_m2": 2e7,
    }
    drin, loch = {"lon": 9.03, "lat": 47.03}, {"lon": 9.015, "lat": 47.015}
    weit_weg = {"lon": 10, "lat": 48}

    def bis_zur_zweiten_runde(area):
        p = Partie("ab", gebiet=Spielgebiet(area))
        p.tue("spiel_starten", "a1", ort=drin, reihenfolge=["a", "b"])
        p.tue("hier_verstecken", "a1", ort=drin)
        p.warte(minutes=p.z.regeln.versteckzeit_min)
        p.finden()
        p.warte(minutes=1)
        return p, p.z.regeln.als_json() | {"rundenstart": "absetzen"}

    p, mit_fahrt = bis_zur_zweiten_runde(area)
    with abgelehnt("absetzen_gebiet_alt"):
        p.tue("regeln_aendern", "a1", regeln=mit_fahrt)
    p.tue("regeln_aendern", "a1", regeln=mit_fahrt | {"rundenstart": "sofort"})
    p.tue("runde_starten", "b1", ort=drin)
    assert p.z.phase == zs.VERSTECKEN

    # Changed to rides before this was refused: still never a start point outside
    p = Partie("ab", rundenstart="absetzen", gebiet=Spielgebiet(area)).ohne_start()
    for wo in (weit_weg, loch):
        with abgelehnt("absetzen_ausserhalb"):
            p.tue("hier_absetzen", "a1", ort=wo)
    assert p.z.phase == zs.ANFAHRT
    p.tue("hier_absetzen", "a1", ort=drin)
    assert p.z.runde.startpunkt == drin

    # An area that knows its excluded parts can change between the rounds
    ausgenommen = {"type": "MultiPolygon", "coordinates": [[viereck(9.01, 47.01, 0.01)]]}
    p, mit_fahrt = bis_zur_zweiten_runde(area | {"ausgenommen": ausgenommen})
    p.tue("regeln_aendern", "a1", regeln=mit_fahrt)
    p.tue("runde_starten", "b1")
    with abgelehnt("absetzen_ausserhalb"):
        p.tue("hier_absetzen", "b1", ort=weit_weg)
    p.tue("hier_absetzen", "b1", ort=loch)
    assert p.z.runde.startpunkt == loch
    with abgelehnt("ort_nicht_erlaubt"):
        p.tue("hier_verstecken", "b1", ort=loch)


@regel("S-169")
def test_game_pauses_by_itself_after_three_hours_of_riding():
    p = fahrt()
    assert p.spiel.faellig() == START + timedelta(hours=3)
    p.warte(hours=1)
    p.tue("pausieren", "a1")
    p.warte(hours=5)
    p.tue("fortsetzen", "a1")
    p.warte(minutes=30)
    p.tue("notfall_ausloesen", "b1")
    p.warte(hours=1)
    for wer in ("a1", "b1"):
        p.tue("notfall_zustimmen", wer, wie="weiter")
    p.tue("hier_absetzen", "a1", ort=HIER)
    p.warte(minutes=1)
    p.tue("absetzen_zuruecknehmen", "a1")  # does not start the time anew
    assert p.warte(minutes=89) == []
    assert p.warte(minutes=1) == ["pause_begonnen"]
    assert p.z.stopps == {zs.ANFAHRT, zs.PAUSE}
    e = p.letztes("pause_begonnen")
    assert nachricht(p.z, e, "b")["daten"] == {"grund": "anfahrt"}
    with abgelehnt("uhr_steht"):
        p.tue("hier_absetzen", "a1", ort=HIER)
    assert all(sicht(p.z, team)["runde"]["fahrt_pause"] for team in ("a", "b", None))
    p.warte(hours=20)
    p.tue("fortsetzen", "a1")
    assert not sicht(p.z, "b")["runde"]["fahrt_pause"]
    assert p.warte(hours=2, minutes=59) == []
    assert p.warte(minutes=1) == ["pause_begonnen"]
    assert p.neu_aufgebaut() == p.z


@regel("S-169", "S-171")
@pytest.mark.parametrize("dauer", [{"dauer_stunden": 2}, {"dauer_tage": 1, "dauer_stunden": None}])
def test_ride_and_the_end_of_the_game(dauer):
    """In hours the ride is free, in days the end stays where it is."""
    p = fahrt(versteckzeit_min=30, **dauer)
    p.warte(hours=2, minutes=59)
    if "dauer_tage" not in dauer:
        assert p.z.spielzeit() == zs.NULL
        p.tue("hier_absetzen", "a1", ort=HIER)
        assert p.spiel._naechstes()[0] <= p.jetzt + minuten(30)
        p.tue("hier_verstecken", "a1", ort=HIER)
        p.warte(hours=1, minutes=59)
        assert p.z.phase == zs.SUCHEN
        p.warte(minutes=1)
    else:
        p.warte(minutes=1)
        assert zs.PAUSE in p.z.stopps
        p.bis(datetime(2027, 6, 1, 21, 59, tzinfo=UTC))
        assert p.z.phase == zs.ANFAHRT
        p.warte(minutes=1)  # midnight in Berlin
        [runde] = p.z.runden
        assert (runde["ende"], runde["gesucht"], runde["versteckt_s"]) == ("spielende", False, 0)
        assert not wertung.zaehlt(runde) and p.z.stopps == set()
    assert (p.z.phase, p.z.ende_grund) == (zs.ENDE, "zeit")


@regel("S-171")
def test_night_rest_during_the_ride():
    ruhe = {"beginn": "22:00", "ende": "08:00"}
    p = fahrt(start=START + timedelta(hours=11), dauer_tage=2, dauer_stunden=None, nachtruhe=ruhe)
    assert p.warte(hours=1) == ["nachtruhe_begonnen"]  # 22:00 in Berlin
    with abgelehnt("uhr_steht"):
        p.tue("standort", "b1", ort=HIER)
    with abgelehnt("uhr_steht"):
        p.tue("hier_absetzen", "a1", ort=HIER)
    assert p.warte(hours=10) == ["nachtruhe_beendet"]
    assert (p.z.phase, p.z.stopps) == (zs.ANFAHRT, {zs.ANFAHRT})
    assert p.warte(hours=1, minutes=59) == [] and p.warte(minutes=1) == ["pause_begonnen"]


@regel("S-165", "S-171")
def test_repeated_round_and_leaving_teams():
    p = fahrt("abc", "versus")
    p.tue("notfall_ausloesen", "b1")
    for wer in ("a1", "b1", "c1"):
        p.tue("notfall_zustimmen", wer, wie="wiederholen")
    assert (p.z.phase, p.z.naechstes_team, p.z.stopps) == (zs.WECHSEL, "a", set())
    assert p.z.laeuft()
    p.tue("runde_starten", "a1")
    assert (p.z.phase, p.z.runde.team) == (zs.ANFAHRT, "a")
    p.tue("verlassen", "c1")
    assert p.z.phase == zs.ANFAHRT
    p = fahrt("abc", "versus")
    p.tue("verlassen", "a1")
    assert (p.z.phase, p.z.naechstes_team) == (zs.WECHSEL, "b")
    assert not wertung.zaehlt(p.z.runden[-1])
    p.tue("runde_starten", "b1")
    assert p.z.phase == zs.ANFAHRT
    assert p.neu_aufgebaut() == p.z


@regel("S-165", "S-166", "S-167", "S-168")
@pytest.mark.parametrize("teams, modus", [("ab", "klassisch"), ("abc", "versus")])
def test_whole_game_counts_as_without_rides(teams, modus):
    """Three ways to the same hiding time: dropped with network, without it, and after an undo."""

    def spielen(start):
        p = Partie(teams, modus, rundenstart=start, dauer_stunden=10)
        for nr, team in enumerate(teams):
            p.starten() if nr == 0 else p.tue("runde_starten", f"{team}1", ort=HIER)
            if start == "absetzen":
                p.warte(minutes=40 + nr)
                if nr == len(teams) - 1:
                    p.tue("hier_absetzen", f"{team}1", ort=DORT)
                    p.tue("absetzen_zuruecknehmen", f"{team}1")
                    p.warte(minutes=3)
                p.tue("hier_absetzen", f"{team}1", ort=HIER, vor=300 * (nr == 0))
            p.tue("hier_verstecken", f"{team}1", ort=HIER)
            p.warte(minutes=p.z.regeln.versteckzeit_min)
            assert p.z.phase == zs.SUCHEN
            p.warte(minutes=20 * (nr + 1))
            for finder in teams[nr + 1 :] + teams[:nr]:
                p.finden(finder)
            p.warte(minutes=1)
        return p

    sofort, fahrten = spielen("sofort"), spielen("absetzen")
    assert sofort.z.phase == fahrten.z.phase == zs.ENDE
    assert fahrten.arten().count("abgesetzt") == len(teams) + 1
    for werten in (wertung.nach_zeit, wertung.nach_punkten):
        liste = werten(sofort.z)
        assert werten(fahrten.z) == liste
        assert wertung.sieger(fahrten.z, liste) == wertung.sieger(sofort.z, liste) != []
    assert fahrten.z.spielzeit() == sofort.z.spielzeit()
    assert fahrten.neu_aufgebaut() == fahrten.z
