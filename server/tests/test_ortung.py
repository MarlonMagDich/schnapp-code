"""Synthetic walks through the engine: poor reception, jumps, dead zone, change of the phone (BA-10/T11).

A walk is a list of (seconds, metres north, metres east of the centre, accuracy). All of them are constructed,
none is recorded on a phone; they imitate noise that grows between houses, single fixes far away, gaps and old
places after a gap. Recorded walks from real phones follow in BA-20/T19 (D-15).
"""

import math
import random
from datetime import timedelta

import pytest
from spielhilfe import HIER, START, Partie
from test_spielregeln import Gebiet, abgelehnt, minuten, regel

from schnapp.live.sichtbar import sicht
from schnapp.spiel import zustand as zs

ZONE = 400  # radius of the small game
GRAD = math.pi / 180 * 6_371_000


def ort(nord, ost=0, genau=10):
    return {
        "lat": HIER["lat"] + nord / GRAD,
        "lon": HIER["lon"] + ost / GRAD / math.cos(math.radians(HIER["lat"])),
        "genauigkeit_m": genau,
    }


def suche(teams="ab", **werte):
    return Partie(teams, ortung=True, **werte)


def gestartet(**werte):
    """The search has begun and every team has just been located."""
    p = suche(**werte).suchen()
    p.tue("standort", "a1", ort=ort(0))
    for t in p.z.aktive_teams()[1:]:
        p.tue("standort", f"{t}1", ort=ort(3000))
    return p


def gehen(p, wer, weg):
    """Plays a walk and returns what followed, with the second. The other teams stand where they are."""
    team = p.z.spieler[wer].team
    andere = [t for t in p.z.aktive_teams() if t != team and p.z.teams[t].ort]
    anfang, folgen = p.jetzt, []
    for s, nord, ost, genau in weg:
        folgen += [(s, a) for a in p.bis(max(p.jetzt, anfang + timedelta(seconds=s)))]
        for t in andere:
            p.tue("standort", p.z.teams[t].ortungshandy, ort=p.z.teams[t].ort)
        neu = p.tue("standort", wer, ort=ort(nord, ost, genau))
        folgen += [(s, a) for a in neu if a != "standort"]
    return folgen


def strecke(von, bis, tempo=1.4, abstand=15, genau=10, ab=0):
    """Straight north or south at walking speed."""
    dauer = abs(bis - von) / tempo
    n = max(1, round(dauer / abstand))
    return [(ab + i * abstand, von + (bis - von) * i / n, 0, genau) for i in range(n + 1)]


def arten(folgen):
    return [a for _, a in folgen]


@regel("S-50", "S-54")
def test_out_of_the_zone_and_back():
    p = gestartet()
    folgen = gehen(p, "a1", strecke(0, 700))
    assert arten(folgen) == ["zone_verlassen", "versteckzeit_steht"]
    # Certain from 410 m on, noticed with the second location outside
    assert (410 / 1.4) <= folgen[0][0] <= (410 / 1.4) + 30
    assert folgen[1][0] >= folgen[0][0] + 120
    folgen = gehen(p, "a1", strecke(700, 100, ab=15))
    assert arten(folgen) == ["zone_betreten"]
    assert p.z.runde.ausserhalb_seit is None


@regel("S-54")
@pytest.mark.parametrize("seed", range(20))
def test_poor_reception_at_the_edge_warns_nobody(seed):
    """Half an hour at 370 m between houses: the measured place jumps over the edge again and again."""
    w, p, weg = random.Random(seed), gestartet(), []
    for s in range(0, 1800, 15):
        genau = w.choice([20, 40, 65, 90])
        # 95 % of the fixes are within twice what the phone calls its accuracy at 68 %
        fehler = min(abs(w.gauss(0, genau / 1.5)), genau * 1.2)
        richtung = w.uniform(0, 2 * math.pi)
        weg.append((s, 370 + fehler * math.cos(richtung), fehler * math.sin(richtung), genau))
    assert any(math.hypot(n, o) > ZONE for _, n, o, _ in weg)
    assert gehen(p, "a1", weg) == []


@regel("S-54")
def test_single_wrong_location():
    p = gestartet()
    weg = [(s, 100, 0, 10) for s in range(0, 300, 15)]
    weg[7] = (105, 550, 0, 15)
    assert gehen(p, "a1", weg) == []
    # Seekers walk past: one wrong fix in the zone is no final phase
    weg = [(s, 700, 0, 15) for s in range(150, 450, 15)]
    weg[7] = (255, 380, 0, 15)
    assert gehen(p, "b1", weg) == []


@regel("S-54")
@pytest.mark.parametrize("team, wer, ziel", [("a", "a1", 550), ("b", "b1", 0)])
def test_only_the_location_right_before_confirms(team, wer, ziel):
    """An unclear one, a gap or another phone in between: the older reading confirms nothing."""

    def neu():
        p = suche()
        p.tue("beitreten", f"{team}2", team=team)
        p.suchen()
        p.tue("standort", "a1", ort=ort(0))
        p.tue("standort", "b1", ort=ort(3000))
        p.warte(minutes=1)
        assert p.tue("standort", wer, ort=ort(ziel)) == ["standort"]
        p.warte(seconds=15)
        return p

    p = neu()
    assert p.tue("standort", wer, ort=ort(ziel))[1:] != []
    p = neu()
    p.tue("standort", wer, ort=ort(410, genau=100))  # in or out: cannot be said
    p.warte(seconds=15)
    assert p.tue("standort", wer, ort=ort(ziel)) == ["standort"]
    p = neu()  # the same measurement again
    erste = p.z.teams[team].ort_zeit
    assert p.tue("standort", wer, ort=ort(ziel), vor=15) == ["standort"]
    assert p.z.teams[team].ort_zeit == erste
    assert p.z.phase == zs.SUCHEN and not p.z.runde.in_zone and p.z.runde.ausserhalb_seit is None
    folge = ["zone_verlassen"] if team == "a" else ["sucher_in_zone", "endphase_begonnen"]
    assert p.tue("standort", wer, ort=ort(ziel)) == ["standort", *folge]
    p = neu()
    p.warte(minutes=4)
    assert p.tue("standort", wer, ort=ort(ziel)) == ["standort"]
    p = neu()
    p.tue("ortung_uebernehmen", wer, spieler=f"{team}2")
    assert p.tue("standort", f"{team}2", ort=ort(ziel)) == ["standort"]
    p.warte(seconds=15)
    assert p.tue("standort", f"{team}2", ort=ort(ziel))[1:] != []
    assert p.neu_aufgebaut() == p.z


@regel("S-55", "S-25")
def test_seekers_walk_through_the_zone():
    p = gestartet()
    folgen = gehen(p, "b1", [(60, 1500, 0, 10), *strecke(1000, -700, ab=120)])
    assert arten(folgen) == ["sucher_in_zone", "endphase_begonnen", "sucher_aus_zone", "endphase_vorbei"]
    assert folgen[0][0] - 120 >= (1000 - ZONE) / 1.4 - 1


@regel("S-150")
def test_hiders_stay_at_their_place_in_the_final_phase():
    p = gestartet()
    assert gehen(p, "a1", strecke(0, 200)) == []  # before it they may walk about in the zone
    gehen(p, "b1", strecke(3000, 100, tempo=20, ab=15))
    assert p.z.phase == zs.ENDPHASE and p.z.runde.platz == ort(200)
    # A noisy phone that lies still, and one wrong location, are no reason to warn
    assert gehen(p, "a1", [(15, 240, 0, 40), (30, 160, 0, 40), (45, 330, 0, 10), (60, 200, 0, 10)]) == []
    uhr = p.versteckt()
    folgen = gehen(p, "a1", strecke(200, 320, ab=15))
    assert arten(folgen) == ["platz_verlassen"]
    assert p.versteckt() > uhr and p.z.laeuft()  # a warning, nothing else
    assert sicht(p.z, "a")["runde"]["vom_platz"] is True
    assert "vom_platz" not in str(sicht(p.z, "b"))
    assert arten(gehen(p, "a1", [*strecke(320, 210, ab=15), (120, 210, 0, 10)])) == ["platz_betreten"]
    # The old place is inaccessible: the reported one counts from now on
    p.tue("versteck_wechseln", "a1", ort=ort(320))
    assert arten(gehen(p, "a1", strecke(210, 320, ab=15)))[-1:] in ([], ["platz_betreten"])
    assert not p.z.runde.vom_platz
    # When the seekers are gone, they are free again
    gehen(p, "b1", strecke(100, 3000, tempo=20, ab=15))
    assert p.z.phase == zs.SUCHEN and p.z.runde.platz is None
    assert gehen(p, "a1", strecke(320, 0, ab=15)) == []
    assert p.neu_aufgebaut() == p.z


@regel("S-150")
def test_rough_locations_do_not_end_the_warning():
    p = gestartet()
    p.warte(minutes=2)
    p.tue("standort", "a1", ort=ort(0, genau=80))
    gehen(p, "b1", strecke(3000, 100, tempo=20, ab=15))
    assert p.z.phase == zs.ENDPHASE and p.z.runde.platz == ort(0, genau=80)
    assert arten(gehen(p, "a1", strecke(0, 200, ab=15))) == ["platz_verlassen"]
    # Far away, though the accuracies together would cover the way; then near, but too rough to say
    assert gehen(p, "a1", [(s, 170, 0, 80) for s in (15, 30, 45)]) == []
    assert gehen(p, "a1", [(s, 10, 0, 80) for s in (15, 30, 45)]) == []
    assert p.z.runde.vom_platz
    assert arten(gehen(p, "a1", [(s, 20, 0, 15) for s in (15, 30)])) == ["platz_betreten"]


@regel("S-150")
def test_place_of_the_final_phase_needs_a_good_location():
    p = gestartet()
    p.warte(minutes=2)
    p.tue("standort", "a1", ort=ort(0, genau=300))
    gehen(p, "b1", strecke(3000, 100, tempo=20, ab=15))
    assert p.z.phase == zs.ENDPHASE and p.z.runde.platz is None
    p.tue("standort", "a1", ort=ort(50, genau=20))
    assert p.z.runde.platz == ort(50, genau=20)


@regel("S-55")
def test_rough_locations_never_bring_seekers_into_the_zone():
    p = gestartet()
    p.warte(minutes=3)
    assert gehen(p, "b1", [(s, 100, 0, 150) for s in range(0, 120, 15)]) == []
    assert arten(gehen(p, "b1", [(s, 100, 0, 90) for s in range(0, 120, 15)])) == [
        "sucher_in_zone",
        "endphase_begonnen",
    ]


@regel("S-55")
def test_early_and_automatic_centre_look_the_same_to_seekers():
    """Seekers wait at the hiding place: nothing they get says how the centre was set."""

    def erlebt(heimlich):
        p, gesehen = suche(), []
        p.starten()
        for s in range(0, 40 * 60, 15):
            p.bis(START + timedelta(seconds=s))
            p.tue("standort", "a1", ort=ort(0))
            p.tue("standort", "b1", ort=ort(50))
            heimlich(p, s)
            gesehen.append((s, sicht(p.z, "b")))
        assert p.z.phase == zs.ENDPHASE
        return gesehen

    automatisch = erlebt(lambda p, s: None)
    frueh = erlebt(lambda p, s: p.tue("hier_verstecken", "a1", ort=ort(0)) if s == 300 else None)
    spaet = erlebt(lambda p, s: p.tue("hier_verstecken", "a1", ort=ort(20)) if s in (900, 1785) else None)
    assert automatisch == frueh == spaet


@regel("S-56")
def test_jump_is_no_location():
    p = gestartet()
    p.warte(seconds=15)
    with abgelehnt("standort_sprung"):
        p.tue("standort", "a1", ort=ort(5000))
    p.tue("standort", "a1", ort=ort(20))
    # A train is fast, too
    p.warte(seconds=15)
    p.tue("standort", "a1", ort=ort(1500))
    # The first place was the wrong one: after 2 min the new one counts
    p.warte(minutes=2, seconds=1)
    p.tue("standort", "a1", ort=ort(60_000))
    p.warte(seconds=15)
    with abgelehnt("ort_ungenau"):
        p.tue("standort", "a1", ort=ort(60_000, genau=1001))


@regel("S-56")
def test_nothing_from_a_pause_is_stored():
    p = gestartet()
    p.warte(minutes=5)
    p.tue("pausieren", "a1")
    with abgelehnt("uhr_steht"):
        p.tue("standort", "a1", ort=ort(0))
    p.warte(minutes=30)
    p.tue("fortsetzen", "a1")
    p.warte(minutes=1)
    with abgelehnt("veraltet"):  # recorded in the pause without network
        p.tue("standort", "a1", ort=ort(0), vor=600)
    p.tue("standort", "a1", ort=ort(0), vor=32 * 60)  # from before the pause
    with abgelehnt("veraltet"):  # from before the game
        p.tue("standort", "a1", ort=ort(0), vor=24 * 3600)


@regel("S-56")
def test_rough_location_is_no_centre():
    p = suche()
    p.starten()
    p.warte(minutes=25)
    p.tue("standort", "a1", ort=ort(0))
    with abgelehnt("ort_ungenau"):
        p.tue("hier_verstecken", "a1", ort=ort(0, genau=201))
    p.tue("hier_verstecken", "a1", ort=ort(0, genau=200))
    p.tue("hier_verstecken", "a1", ort=HIER)  # a phone that names no accuracy
    p.warte(minutes=5)
    with abgelehnt("ort_ungenau"):
        p.tue("versteck_wechseln", "a1", ort=ort(0, genau=201))
    assert p.tue("versteck_wechseln", "a1", ort=ort(300)) == ["versteck_gewechselt"]


@regel("S-54")
def test_dead_zone_says_nothing_about_now():
    """Outside for a moment, then without network: the old place arrives with the next connection."""
    p = gestartet()
    p.warte(minutes=2)
    for vor in (110, 95):
        assert p.tue("standort", "a1", ort=ort(500), vor=vor) == ["standort"]
    assert gehen(p, "a1", [(s, 200, 0, 10) for s in range(0, 60, 15)]) == []


@regel("S-87", "S-84")
def test_dead_zone_until_the_game_stands_still():
    p = gestartet()
    assert p.warte(minutes=2, seconds=59) == []
    assert p.warte(seconds=1) == ["ortung_still"] * 2
    assert sicht(p.z, "a")["ortung"] == {"handy": "a1", "akku": None, "still": True}
    p.tue("standort", "b1", ort=ort(3000))
    assert not p.z.teams["b"].still
    # A pause does not count
    p.tue("pausieren", "a1")
    p.warte(hours=5)
    p.tue("fortsetzen", "a1")
    assert p.warte(minutes=6, seconds=59) == ["ortung_still"]
    assert p.warte(seconds=1) == ["standort_fehlt"]
    assert p.z.stopps == {zs.KEIN_STANDORT} and sicht(p.z, "b")["stopps"] == ["unterbrochen"]
    assert not sicht(p.z, "b")["eigener_standort_fehlt"]
    p.warte(hours=1)
    p.tue("standort", "a1", ort=ort(100))
    assert p.z.laeuft() and p.versteckt() == minuten(10)
    assert p.neu_aufgebaut() == p.z


@regel("S-84")
def test_silent_on_the_hiding_way():
    """In the underground: the team hears of it, but nothing stops before the end of the hiding time."""
    p = suche()
    p.starten()
    assert p.warte(minutes=30) == ["ortung_still", "ortung_still", "standort_fehlt"]
    p = suche()
    p.starten()
    p.warte(minutes=25)
    p.tue("standort", "a1", ort=ort(0))
    p.tue("hier_verstecken", "a1", ort=HIER)
    assert p.warte(minutes=14, seconds=59) == ["ortung_still", "suche_begonnen"]
    assert p.warte(seconds=1) == ["standort_fehlt"]


@regel("S-96", "S-23")
@pytest.mark.parametrize("vorher, vor", [(False, 0), (True, 0), (False, 100), (True, 100)])
def test_hiding_place_ends_the_standstill_at_the_deadline(vorher, vor):
    """With and without an earlier centre, also when it arrives late."""
    p = suche()
    p.starten()
    p.warte(minutes=25)
    if vorher:
        p.tue("hier_verstecken", "a1", ort=HIER)
    assert p.warte(minutes=5)[-1] == "standort_fehlt"
    p.warte(minutes=2)
    assert p.tue("hier_verstecken", "a1", ort=HIER, vor=vor) == ["mitte_gesetzt", "suche_begonnen"]
    assert p.neu_aufgebaut() == p.z


@regel("S-96", "S-23", "S-55")
@pytest.mark.parametrize("vor", [121, 900])
def test_hiding_place_pressed_before_the_deadline_leaves_the_standstill(vor):
    """Delivered late: it is the centre, but seekers notice nothing until a location arrives."""
    p = suche()
    p.starten()
    assert p.warte(minutes=30)[-1] == "standort_fehlt"
    p.warte(minutes=2)
    vorher = sicht(p.z, "b")
    assert p.tue("hier_verstecken", "a1", ort=ort(20), vor=vor) == ["mitte_gesetzt"]
    assert p.z.stopps == {zs.KEIN_STANDORT} and sicht(p.z, "b") == vorher
    assert p.neu_aufgebaut() == p.z
    # An old location releases nothing either, and a place pressed in the standstill still counts after it
    assert p.tue("standort", "a1", ort=ort(0), vor=900) == ["standort", "standort_fehlt"]
    p.warte(minutes=1)
    assert p.tue("hier_verstecken", "a1", ort=ort(0), vor=100) == ["mitte_gesetzt", "suche_begonnen"]
    assert p.neu_aufgebaut() == p.z


@regel("S-23", "S-55")
@pytest.mark.parametrize("wann", [300, 1500, 1790])
@pytest.mark.parametrize("letzter", [None, 600, 1190, 1210])
def test_missing_location_looks_the_same_with_and_without_centre(letzter, wann):
    """No or only an old place at the deadline: a standstill must not tell seekers that no centre was set."""

    def erlebt(gesetzt):
        p, gesehen = suche(), []
        p.starten()
        for s in range(0, 45 * 60, 10):
            p.bis(START + timedelta(seconds=s))
            if s == letzter or s == 40 * 60:
                p.tue("standort", "a1", ort=ort(0))
            if s % 60 == 0:
                p.tue("standort", "b1", ort=ort(3000))
            if gesetzt and s == wann:
                p.tue("hier_verstecken", "a1", ort=ort(0))
            if s == 1800:
                assert p.z.laeuft() == (letzter == 1210)
            gesehen.append((s, sicht(p.z, "b")))
        assert p.z.phase == zs.SUCHEN and p.z.laeuft()
        assert p.neu_aufgebaut() == p.z
        return gesehen

    assert erlebt(True) == erlebt(False)


@regel("S-86")
def test_one_phone_per_team():
    p = suche()
    for wer in ("a2", "a3"):
        p.tue("beitreten", wer, team="a")
    p.tue("bereit_melden", "a1", bereit=True, fehlt=["standort"])
    p.tue("bereit_melden", "a2", bereit=True, fehlt=["mitteilungen"])
    assert sicht(p.z, "a")["ortung"] is None  # nobody is located in the lobby
    p.suchen()
    assert p.z.teams["a"].ortungshandy == "a2"
    p.tue("standort", "a2", ort=ort(0), akku=14)
    assert sicht(p.z, "a")["ortung"] == {"handy": "a2", "akku": 14, "still": False}
    assert sicht(p.z, "b")["ortung"]["handy"] == "b1"
    with abgelehnt("anderes_handy"):
        p.tue("standort", "a3", ort=ort(0))
    # Any member, for any phone of the team
    assert p.tue("ortung_uebernehmen", "a1", spieler="a3") == ["ortungshandy_gewechselt"]
    assert p.tue("ortung_uebernehmen", "a2", spieler="a3") == []
    with abgelehnt("anderes_handy"):
        p.tue("standort", "a2", ort=ort(0))
    # The new phone lies 900 m away: no jump, and the battery is its own
    p.tue("standort", "a3", ort=ort(900), akku=50, laedt=True)
    assert sicht(p.z, "a")["ortung"]["akku"] is None
    for fremd in ("b1", "gibtsnicht"):
        with pytest.raises(Exception, match=r"nicht_(im_team|dabei)"):
            p.tue("ortung_uebernehmen", "a1", spieler=fremd)
    p.tue("verlassen", "a3")
    assert p.z.teams["a"].ortungshandy == "a2"  # a1 has not allowed it
    assert p.neu_aufgebaut() == p.z


@regel("S-86", "S-84")
def test_phone_switch_during_a_walk():
    """The first phone dies outside the zone, the second one goes on from there."""
    p = suche()
    p.tue("beitreten", "a2", team="a")
    p.suchen()
    p.tue("standort", "b1", ort=ort(3000))
    folgen = gehen(p, "a1", strecke(0, 480))
    assert arten(folgen) == ["zone_verlassen"]
    assert "ortung_still" in p.warte(minutes=4)
    p.tue("ortung_uebernehmen", "a2", spieler="a2")
    p.tue("standort", "b1", ort=ort(3000))
    folgen = gehen(p, "a2", strecke(480, 100))
    assert arten(folgen) == ["zone_betreten"]
    assert p.z.laeuft() and p.z.runde.gestanden > zs.NULL


@regel("S-86")
def test_who_comes_late_can_be_located():
    p = suche("abc")
    p.suchen()
    p.finden()
    p.tue("beitreten", "d1")
    p.tue("team_anlegen", "d1", team="d", name="D", farbe="rot")
    assert p.z.teams["d"].ortungshandy == "d1"


def fahrt(p, sekunden, tempo=15, ab=0, abstand=15):
    return gehen(p, "a1", [(s, ab + s * tempo, 0, 20) for s in range(0, sekunden, abstand)])


@regel("S-24")
def test_vehicle_is_noticed_and_the_next_stop_counts():
    p = suche(gebiet=(gebiet := Gebiet()))
    gebiet.halt = False
    p.starten()
    p.warte(minutes=27)
    folgen = fahrt(p, 300)
    assert arten(folgen) == ["verkehrsmittel", "versteckzeit_verlaengert"]
    assert p.z.runde.im_verkehrsmittel and p.letztes("verkehrsmittel").spieler is None
    # A traffic light, then on
    p.warte(seconds=15)
    ampel = 285 * 15
    assert arten(gehen(p, "a1", [(s, ampel, 0, 20) for s in (0, 15, 30, 45)])) == []
    p.warte(seconds=15)
    assert arten(fahrt(p, 60, ab=ampel + 225)) == []
    gebiet.halt = True
    p.warte(seconds=15)
    ziel = ampel + 225 + 45 * 15
    assert arten(gehen(p, "a1", [(0, ziel + 10, 0, 20)])) == []  # one estimate alone says nothing
    p.warte(seconds=15)
    assert arten(gehen(p, "a1", [(0, ziel + 10, 0, 20)])) == [
        "verkehrsmittel",
        "mitte_gesetzt",
        "suche_begonnen",
    ]
    assert p.z.runde.mitte == ort(ziel + 10, genau=20)


@regel("S-24")
def test_one_wrong_location_is_no_vehicle():
    p = suche()
    p.starten()
    p.tue("beitreten", "a2", team="a")
    # Out and back is two fast estimates only if both are certain: here the way back is unclear
    assert gehen(p, "a1", [(0, 0, 0, 10), (15, 400, 0, 10), (30, 390, 0, 60), (45, 800, 0, 10)]) == []
    # Fast, then another phone: the first estimate of the new one confirms nothing
    p.tue("ortung_uebernehmen", "a1", spieler="a2")
    assert gehen(p, "a2", [(15, 800, 0, 10), (30, 1100, 0, 10)]) == []
    assert gehen(p, "a2", [(15, 1400, 0, 10)]) == [(15, "verkehrsmittel")]
    assert p.neu_aufgebaut() == p.z


@regel("S-24")
def test_without_known_stops_standing_twice_counts():
    p = suche()
    p.starten()
    p.warte(minutes=27)
    fahrt(p, 300)
    p.warte(seconds=15)
    folgen = gehen(p, "a1", [(0, 4275, 0, 20), (15, 4280, 0, 20)])
    assert folgen[-1] == (15, "suche_begonnen")


@regel("S-24")
def test_said_by_hand_before_the_departure():
    p = suche()
    p.starten()
    p.warte(minutes=20)
    p.tue("verkehrsmittel", "a1", drin=True)
    assert gehen(p, "a1", [(s, 5, 0, 10) for s in range(0, 120, 15)]) == []
    assert p.z.runde.im_verkehrsmittel
    p.warte(seconds=15)
    assert fahrt(p, 120) == []
    p.warte(seconds=15)
    assert arten(gehen(p, "a1", [(s, 1575 + s, 0, 10) for s in (0, 15, 30)])) == ["verkehrsmittel"]
    assert not p.z.runde.im_verkehrsmittel


@regel("S-24")
def test_walking_and_bad_reception_are_no_vehicle():
    w, p = random.Random(1), suche()
    p.starten()
    weg = [(s, s * 1.4 + w.uniform(-45, 45), w.uniform(-45, 45), 50) for s in range(0, 1500, 15)]
    gehen(p, "a1", weg)
    assert "verkehrsmittel" not in p.arten()
