"""Points and places with examples calculated by hand (BA-15/T11)."""

import json
import os
from pathlib import Path

from spielhilfe import Partie
from test_spielregeln import abgelehnt, ergebnis, regel

from schnapp.live.sichtbar import sicht
from schnapp.spiel import wertung
from schnapp.spiel import zustand as zs

VORLAGE = Path(__file__).parents[2] / "app/test/spiel/versus_ende.json"


def runde(p, minuten, finder="", zone="", karten=()):
    """One round: `minuten` hidden, then found by `finder`, while `zone` are already inside."""
    p.suchen()
    p.gib(*karten)
    for t in zone:
        p.lage(t, True)
    p.warte(minutes=minuten)
    for t in finder:
        p.finden(t)
    p.warte(minutes=1)
    return ergebnis(p)


def tafel(p, *felder):
    """The same for everybody."""
    sichten = [sicht(p.z, t) for t in (*p.z.teams, None)]
    assert all(s["wertung"] == sichten[0]["wertung"] for s in sichten)
    return {w["team"]: tuple(w[f] for f in felder) for w in sichten[0]["wertung"]}


def sieger(p):
    return sicht(p.z, None)["sieger"]


@regel("S-151")
def test_classic_longest_time_with_bonus():
    p = Partie("abc")
    runde(p, 40, "b")
    assert sieger(p) == []  # not over yet
    assert tafel(p, "platz", "zeit_s") == {"a": (1, 2400), "b": (None, None), "c": (None, None)}
    runde(p, 30, "a", karten=["zeit10-1", "zeit5-1"])
    runde(p, 44, "a")
    assert p.z.ende_grund == "alle_dran"
    # a 40; b 30 + 15 = 45; c 44
    assert tafel(p, "platz", "zeit_s") == {"b": (1, 2700), "c": (2, 2640), "a": (3, 2400)}
    assert [w["team"] for w in sicht(p.z, "a")["wertung"]] == ["b", "c", "a"]
    assert sieger(p) == ["b"]


@regel("S-151")
def test_classic_longest_of_several_rounds_and_tie():
    p = Partie("ab", durchgaenge=2)
    for minuten, finder in ((10, "b"), (25, "a"), (25, "b"), (5, "a")):
        runde(p, minuten, finder)
    assert tafel(p, "platz", "zeit_s") == {"a": (1, 1500), "b": (1, 1500)}
    assert sorted(sieger(p)) == ["a", "b"]


@regel("S-152", "S-153", "S-154")
def test_versus_by_hand():
    p = Partie("abc", "versus")
    e = runde(p, 60, "b", zone="bc")
    assert (e["finder"], e["in_zone"], e["sucher"]) == (["b"], ["b", "c"], ["b", "c"])
    assert sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"] == {"b": 100, "c": 50}
    runde(p, 30, "ac", karten=["zeit10-1"])  # both within a minute: 100 each
    assert sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"] == {"a": 100, "c": 100}
    runde(p, 20, "b")
    # Hiding: a 60 = 100; b 30 + 10 = 40 of 60 = 66.7; c 20 of 60 = 33.3
    # Seeking: a (100 + 0) / 2; b (100 + 100) / 2; c (50 + 100) / 2
    assert tafel(p, "platz", "verstecken", "suchen", "gesamt") == {
        "b": (1, 67, 100, 83.5),
        "a": (2, 100, 50, 75),
        "c": (3, 33, 75, 54),
    }
    assert sieger(p) == ["b"]
    # The app shows the same game in `fund_test.dart`; renew after a wanted change: SCHNAPP_VORLAGE=1
    gesendet = sicht(p.z, "b")
    felder = ("modus", "phase", "ende_grund", "teams", "spieler", "ergebnisse", "wertung", "sieger")
    vorlage = {f: gesendet[f] for f in (*felder, "runde", "naechstes_team")}
    if os.environ.get("SCHNAPP_VORLAGE"):
        VORLAGE.write_text(json.dumps(vorlage, ensure_ascii=False, indent=2) + "\n")
    assert json.loads(VORLAGE.read_text()) == vorlage


@regel("S-154")
def test_versus_tie_leaves_the_next_place_free():
    p = Partie("abcd", "versus")
    for _ in "abcd":
        versteckt = p.z.naechstes_team or "a"
        # c finds everybody, nobody else anybody; c itself is found by d
        runde(p, 30, "d" if versteckt == "c" else "c")
    # Hiding 100 each; seeking a 0, b 0, c 100, d 100/3 = 33
    assert tafel(p, "platz", "suchen", "gesamt") == {
        "c": (1, 100, 100),
        "d": (2, 33, 66.5),
        "a": (3, 0, 50),
        "b": (3, 0, 50),
    }
    assert wertung.raenge([{"n": 5}, {"n": 5}, {"n": 1}], lambda w: w["n"])[-1]["platz"] == 3


@regel("S-152")
def test_half_points_round_up():
    assert [wertung.gerundet(*b) for b in ((100, 200), (100, 201), (250, 3), (200, 3), (0, 7))] == [
        *(1, 0, 83, 67, 0)
    ]


@regel("S-153")
def test_coming_while_the_find_is_settled_brings_nothing():
    p = Partie("abcd", "versus").suchen()
    p.lage("b", True)
    p.warte(minutes=10)
    p.tue("fund_melden", "b1")
    p.tue("fund_bestreiten", "a1", von="b")
    p.warte(minutes=10)  # the clock stands, c walks to the crowd
    p.lage("c", True)
    p.tue("fund_bestaetigen", "a1", von="b")
    p.warte(minutes=1)
    assert sicht(p.z, "d")["ergebnisse"][-1]["suchpunkte"] == {"b": 100, "c": 0, "d": 0}


@regel("S-153")
def test_a_withdrawn_first_claim_brings_no_late_comer_into_the_zone():
    """b was there first and withdraws, c walks up meanwhile, d is confirmed: c gains nothing."""

    def punkte(*, streit, danach=0):
        p = Partie("abcde", "versus").suchen()
        p.lage("e", True)
        p.warte(minutes=10)
        p.tue("fund_melden", "b1")
        if streit:
            p.tue("fund_bestreiten", "a1", von="b")
            p.warte(minutes=10)
        p.warte(seconds=1)
        p.lage("c", True)
        if not streit:  # d claims while the claim of b still stands
            p.tue("fund_melden", "d1")
        p.tue("fund_zurueckziehen", "b1")
        p.warte(seconds=danach)
        if streit:
            p.tue("fund_melden", "d1")
        p.tue("fund_bestaetigen", "a1", von="d")
        p.warte(minutes=1)
        assert p.neu_aufgebaut() == p.z
        return sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"]

    assert punkte(streit=False) == {"b": 0, "c": 0, "d": 100, "e": 50}
    assert punkte(streit=True) == {"b": 0, "c": 0, "d": 100, "e": 50}
    # Much later it is a find of its own, and c was there before it
    assert punkte(streit=True, danach=61) == {"b": 0, "c": 50, "d": 100, "e": 50}


@regel("S-153", "S-95")
def test_a_late_claim_counts_with_the_zone_of_its_real_time():
    """b finds them in a dead zone, c walks up and e leaves before the server hears of it."""

    def punkte(*, zuerst=""):
        p = Partie("abcde", "versus").suchen()
        p.lage("e", True)
        p.warte(minutes=10)  # b claims now, unheard
        p.warte(minutes=2)
        p.lage("c", True)
        p.lage("e", False)
        p.warte(minutes=3)
        if zuerst:  # heard first, though it was later
            p.tue("fund_melden", f"{zuerst}1")
        p.tue("fund_melden", "b1", vor=300)
        for team in filter(None, (zuerst, "b")):
            p.tue("fund_bestaetigen", "a1", von=team)
        p.warte(minutes=1)
        assert p.neu_aufgebaut() == p.z
        return sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"]

    assert punkte() == {"b": 100, "c": 0, "d": 0, "e": 50}
    assert punkte(zuerst="d") == {"b": 100, "c": 0, "d": 100, "e": 50}


@regel("S-153")
def test_a_location_heard_after_the_claim_counts_from_when_it_was_measured():
    p = Partie("abc", "versus").suchen()
    p.warte(minutes=10)
    p.tue("fund_melden", "b1", vor=5)
    mitte = p.z.runde.mitte
    for vor in (30, 20):
        p.tue("standort", p.z.teams["c"].ortungshandy, vor=vor, ort=mitte)
    p.tue("fund_bestaetigen", "a1", von="b")
    p.warte(minutes=1)
    assert sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"] == {"b": 100, "c": 50}


@regel("S-153", "S-54")
def test_zone_times_of_one_team_do_not_depend_on_those_of_another():
    """c is there before the claim, d comes after it, but the locations of d are heard first."""
    p = Partie("abcd", "versus").suchen()
    p.warte(minutes=10)
    mitte = p.z.runde.mitte
    for team, *zeiten in (("d", 10, 5), ("c", 40, 30)):
        for vor in zeiten:
            p.tue("standort", p.z.teams[team].ortungshandy, vor=vor, ort=mitte)
    p.tue("fund_melden", "b1", vor=20)
    p.tue("fund_bestaetigen", "a1", von="b")
    p.warte(minutes=1)
    assert p.neu_aufgebaut() == p.z
    assert sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"] == {"b": 100, "c": 50, "d": 0}


@regel("S-153", "S-95")
def test_an_earlier_claim_heard_later_and_withdrawn_still_sets_the_time():
    """b was there first but is heard after d and withdraws; c came between the two claims."""
    p = Partie("abcde", "versus").suchen()
    p.lage("e", True)
    p.warte(minutes=12)
    p.lage("c", True)
    p.warte(minutes=3)
    p.tue("fund_melden", "d1")
    p.tue("fund_melden", "b1", vor=300)
    p.tue("fund_zurueckziehen", "b1")
    p.tue("fund_bestaetigen", "a1", von="d")
    p.warte(minutes=1)
    assert p.neu_aufgebaut() == p.z
    assert sicht(p.z, "a")["ergebnisse"][-1]["suchpunkte"] == {"b": 0, "c": 0, "d": 100, "e": 50}


@regel("S-153", "S-72")
def test_nobody_found_at_the_end_of_the_game():
    p = Partie("abc", "versus", dauer_stunden=2).suchen()
    p.gib("zeit5-1")
    p.lage("c", True)
    p.warte(hours=2)
    e = ergebnis(p)
    # 2 hours less 30 minutes of hiding time
    assert (e["ende"], e["versteckt_s"], e["finder"]) == ("spielende", 90 * 60, [])
    assert p.z.ende_grund == "zeit"
    assert tafel(p, "platz", "zeit_s", "verstecken", "suchen", "gesamt") == {
        "a": (1, 95 * 60, 100, None, 50),
        "c": (2, None, None, 50, 25),
        "b": (3, None, None, 0, 0),
    }
    assert sieger(p) == ["a"]


@regel("S-72")
def test_full_time_in_classic():
    p = Partie(dauer_stunden=2).suchen()
    p.warte(hours=2)
    assert tafel(p, "platz", "zeit_s") == {"a": (1, 5400), "b": (None, None)}


@regel("S-155")
def test_game_over_before_the_search():
    p = Partie("abc", "versus", dauer_stunden=2)
    runde(p, 85, "b")  # 116 of 120 minutes
    p.tue("runde_starten", "a1", ort={"lat": 47.66, "lon": 9.17})
    p.warte(hours=1)
    assert ergebnis(p)["ende"] == "spielende" and not ergebnis(p)["gesucht"]
    letzte = sicht(p.z, "a")["ergebnisse"][-1]
    assert letzte["zeit_s"] is letzte["suchpunkte"] is None
    # a is not blamed for having found nobody in a round without a search
    assert tafel(p, "verstecken", "suchen") == {"a": (100, None), "b": (None, 100), "c": (None, 0)}


@regel("S-155", "S-156")
def test_repeated_and_broken_off_rounds():
    p = Partie("abc", "versus").suchen()
    p.warte(minutes=50)
    p.tue("notfall_ausloesen", "b1")
    for t in "abc":
        p.tue("notfall_zustimmen", f"{t}1", wie="wiederholen")
    assert tafel(p, "platz", "gesamt") == dict.fromkeys("abc", (None, None))
    runde(p, 10, "b")
    p.suchen()
    p.warte(minutes=90)
    p.tue("spiel_abbrechen", "a1")
    assert ergebnis(p)["ende"] == "abgebrochen"
    assert tafel(p, "platz", "zeit_s", "suchen") == {
        "a": (1, 600, None),
        "b": (1, None, 100),
        "c": (3, None, 0),
    }
    assert sieger(p) == []


@regel("S-155")
def test_team_that_leaves_is_in_no_standing():
    p = Partie("abcd", "versus")
    runde(p, 60, "b")
    p.suchen()
    p.warte(minutes=5)
    p.tue("beitreten", "x1")
    p.tue("verlassen", "a1")  # the longest time goes with its team
    p.finden("c")
    p.warte(minutes=1)
    assert ergebnis(p)["sucher"] == ["c", "d"]
    assert tafel(p, "verstecken", "suchen", "gesamt") == {
        "b": (100, 100, 100),
        "c": (None, 50, 25),
        "d": (None, 0, 0),
    }


@regel("S-155")
def test_team_that_joins_later():
    p = Partie("abc", "versus")
    runde(p, 60, "b")
    p.team("d")
    runde(p, 30, "d")
    assert tafel(p, "suchen")["d"] == (100,) and tafel(p, "suchen")["c"] == (0,)


@regel("S-157")
def test_everything_about_a_finished_round():
    p = Partie().suchen()
    p.gib("zeit10-1", "veto-1", "veto-2")
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("karte_spielen", "a1", karte="veto-1", fuer="b")
    p.tue("frage_stellen", "b1", art="radar")
    p.warte(minutes=5)
    p.lage("a", False)
    p.warte(minutes=5)
    p.finden("b")
    for t in ("a", "b", None):
        r = sicht(p.z, t)["ergebnisse"][-1]
        assert (r["versteckt_s"], r["gestanden_s"], r["zeitbonus_min"], r["zeit_s"]) == (420, 180, 10, 1020)
        assert (r["hand"], r["gespielt"], r["fragen"]) == (["zeit10-1", "veto-2"], ["veto-1"], {"b": 2})
        assert "in_zone" not in r


@regel("S-62", "S-63")
def test_what_the_app_needs_to_settle_a_find():
    p = Partie("abc", "versus").suchen()
    p.warte(minutes=3)
    p.lage("a", False)
    p.warte(minutes=7)  # 5 of them stopped
    assert sicht(p.z, "b")["runde"]["fund_bis_s"] is None
    p.tue("fund_melden", "b1")
    a, b = (sicht(p.z, t)["runde"] for t in "ab")
    assert b["fund_bis_s"] == a["fund_bis_s"] == (30 + 10 + 1) * 60
    # The seekers are not told that the clock of the hiders stood
    assert (a["funde"]["b"]["versteckt_s"], b["funde"]["b"]["versteckt_s"]) == (300, 600)
    frist = b["funde"]["b"]["entscheiden_ab"]
    p.warte(seconds=299)
    with abgelehnt("noch_warten"):
        p.tue("fund_entscheiden", "a1", von="b", gefunden=True)
    p.warte(seconds=1)
    assert p.jetzt.isoformat() == frist
    p.tue("fund_entscheiden", "a1", von="b", gefunden=True)
    k = Partie().suchen()
    k.tue("fund_melden", "b1")
    assert sicht(k.z, "b")["runde"]["fund_bis_s"] is None


def test_results_from_before_the_scoring():
    p = Partie("abc", "versus").suchen()
    p.gib("veto-1")
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("karte_spielen", "a1", karte="veto-1", fuer="b")
    p.warte(minutes=10)
    p.finden("b")
    p.warte(minutes=1)
    neu = dict(ergebnis(p))
    assert neu["fragen"] and neu["gespielt"] == ["veto-1"]
    for e in p.verlauf:
        if e.art == "runde_beendet":
            for feld in ("sucher", "gesucht", "fragen", "gespielt"):
                del e.daten["ergebnis"][feld]
    alt = p.neu_aufgebaut()
    assert alt.phase == zs.WECHSEL and alt.runden[0] == neu
    assert sicht(alt, "a")["wertung"] == sicht(p.z, "a")["wertung"]
