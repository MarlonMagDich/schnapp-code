"""Numbered rules of docs/spielregeln.md: phases and time."""

from copy import deepcopy
from datetime import UTC, datetime, time, timedelta
from uuid import uuid4
from zoneinfo import ZoneInfo

import pytest
from regelhilfe import BERLIN, Gebiet, abgelehnt, ergebnis, minuten, ortszeit, regel
from spielhilfe import DORT, HIER, START, ZIEHEN, Partie, regeln

from schnapp.live.protokoll import geschehen_um
from schnapp.live.sichtbar import sicht
from schnapp.spiel import zustand as zs
from schnapp.spiel.kern import Aktion
from schnapp.spiel.uhr import moment, nacht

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
