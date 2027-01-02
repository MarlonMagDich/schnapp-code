"""Numbered rules of docs/spielregeln.md: questions, zone, find and end."""

from dataclasses import replace

import pytest
from regelhilfe import abgelehnt, ergebnis, minuten, ortszeit, regel
from spielhilfe import DORT, FOTO, HIER, ZIEHEN, Partie

from schnapp.spiel import modi
from schnapp.spiel import zustand as zs
from schnapp.spiel.kern import Spiel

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
