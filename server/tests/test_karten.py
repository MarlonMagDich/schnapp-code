"""The cards: one test or more per card, and the rules S-130 to S-145."""

import json
import random
from collections import Counter
from datetime import timedelta

import pytest
from karten_simulation import simulieren
from spielhilfe import DORT, FOTO, HIER, ZIEHEN, Partie, regeln
from test_fragen import partie as mit_karte
from test_spielregeln import abgelehnt, ergebnis, minuten

from schnapp.live import sichtbar
from schnapp.live.strom import Strom
from schnapp.settings import Settings, SettingsError
from schnapp.spiel import karten
from schnapp.spiel import zustand as zs
from schnapp.spiel.kern import Spiel

regel = pytest.mark.regel
FLUECHE = [k for k in karten.ALLE if k.sorte == karten.FLUCH]


def gefragt(p, wer="b1", **frage):
    """A question and its answer; the waiting draw."""
    p.tue("frage_stellen", wer, **frage)
    p.tue("antwort_senden", p.z.runde.team + "1", fuer=wer[0])
    return list(p.z.runde.ziehungen.values())[-1]


def sicht(p, team):
    return sichtbar.sicht(p.z, team)["runde"]


# --- the deck ---


def test_every_card_is_complete():
    assert len(karten.KARTEN) == len(karten.ALLE)
    for k in karten.ALLE:
        assert k.titel and k.text.endswith(".") and k.anzahl > 0, k.art
        if k.sorte == karten.ZEIT:
            assert f"{k.bonus_min} Minuten" in k.text and "Ende der Runde" in k.text
        elif k.sorte == karten.FLUCH:
            assert k.foto == (k.dauer_min is None), k.art
            assert ("Foto" in k.text or "Selfie" in k.text) if k.foto else f"{k.dauer_min} Minuten" in k.text
        else:
            assert hasattr(Spiel, f"_spiele_{k.art}")


def test_approved_cards_are_unchanged():
    k = karten.KARTEN
    assert k["zeit10"].bonus_min == 10
    assert (k["treppenfluch"].dauer_min, k["treppenfluch"].treppen) == (20, True)
    assert (k["schweigefluch"].dauer_min, k["schweigefluch"].sperrt) == (15, True)
    assert (k["touristenfluch"].foto, k["touristenfluch"].sperrt) == (True, True)
    assert {"veto", "umzug"} <= set(k)


@regel("S-130")
def test_deck_and_order_stand_in_the_history():
    p = Partie().suchen()
    p.spiel.zufall = random.Random(7)
    assert p.z.runde.stapel == []
    p.tue("frage_stellen", "b1", art="radar")
    assert p.tue("antwort_senden", "a1", fuer="b") == ["antwort_gesendet", *ZIEHEN]
    gemischt = p.letztes("karten_gemischt").daten["stapel"]
    assert sorted(gemischt) == sorted(karten.stapel(p.z.regeln, ohne_treppen=False))
    assert gemischt != karten.stapel(p.z.regeln, ohne_treppen=False)
    assert p.letztes("karten_gezogen").daten["karten"] == gemischt[:2]
    assert p.neu_aufgebaut() == p.z
    p.finden()
    p.suchen()
    gefragt(p, "a1")
    assert p.letztes("karten_gemischt").daten["stapel"] != gemischt  # the next round has its own


@regel("S-130")
def test_empty_deck_takes_the_discarded_cards():
    p = Partie(nachtruhe=None).suchen()
    gefragt(p)
    z = p.z.runde.ziehungen_zahl
    while p.arten().count("karten_gemischt") == 1:
        p.tue("karten_waehlen", "a1", nr=z, karten=[])
        gefragt(p)
        z += 1
    gemischt = p.letztes("karten_gemischt").daten["stapel"]
    assert len(gemischt) == len(set(gemischt)) == sum(k.anzahl for k in karten.ALLE)
    assert p.neu_aufgebaut() == p.z


@regel("S-130")
def test_short_games_have_no_large_time_bonus():
    kurz = {karten.art(k) for k in karten.stapel(regeln(versteckzeit_min=15), ohne_treppen=False)}
    lang = {karten.art(k) for k in karten.stapel(regeln(versteckzeit_min=20), ohne_treppen=False)}
    assert lang - kurz == {"zeit15", "zeit20"} and lang == set(karten.KARTEN)


# --- draw, choose, hand ---


@regel("S-131")
def test_cards_only_for_an_answer():
    p = Partie().suchen()
    ziehung = gefragt(p)
    assert (len(ziehung.karten), ziehung.behalten) == (2, 1)
    p.tue("frage_stellen", "b1", art="foto")
    assert p.warte(minutes=10) == ["antwort_gesendet"]  # no photo came
    p.tue("frage_stellen", "b1", art="foto")
    assert "karten_gezogen" in p.tue("antwort_senden", "a1", fuer="b", antwort=FOTO)
    assert len(p.z.runde.ziehungen) == 2


@regel("S-132")
def test_choosing():
    p = Partie(handkarten=1).suchen()
    eins, zwei = gefragt(p), gefragt(p)  # the second one costs double
    assert (len(zwei.karten), zwei.behalten) == (4, 2)
    for wahl, code in (
        ({"nr": 9, "karten": []}, "keine_ziehung"),
        ({"nr": eins.nr, "karten": eins.karten}, "zu_viele_karten"),
        ({"nr": eins.nr, "karten": zwei.karten[:1]}, "karte_fehlt"),
        ({"nr": zwei.nr, "karten": zwei.karten[:1] * 2}, "karte_fehlt"),
        ({"nr": zwei.nr, "karten": zwei.karten[:2]}, "hand_voll"),
        ({"nr": zwei.nr, "karten": [], "abwerfen": ["veto-9"]}, "karte_fehlt"),
    ):
        with abgelehnt(code):
            p.tue("karten_waehlen", "a1", **wahl)
    p.tue("karten_waehlen", "a1", nr=zwei.nr, karten=zwei.karten[:1])
    assert p.z.runde.hand == zwei.karten[:1] and list(p.z.runde.ziehungen) == [eins.nr]
    p.tue("karten_waehlen", "a1", nr=eins.nr, karten=eins.karten[1:], abwerfen=zwei.karten[:1])
    assert p.z.runde.hand == eins.karten[1:]
    assert set(p.z.runde.abgelegt) == {eins.karten[0], *zwei.karten}
    with abgelehnt("keine_ziehung"):
        p.tue("karten_waehlen", "a1", nr=eins.nr, karten=[])


@regel("S-133")
def test_nothing_moves_while_a_claim_is_open():
    p = Partie().suchen()
    ziehung = gefragt(p)
    p.gib("umzug-1")
    p.tue("fund_melden", "b1")
    for art, daten in (
        ("karten_waehlen", {"nr": ziehung.nr, "karten": ziehung.karten[:1]}),
        ("karte_spielen", {"karte": "umzug-1"}),
        ("karte_abwerfen", {"karte": "umzug-1"}),
    ):
        with abgelehnt("fund_offen"):
            p.tue(art, "a1", **daten)
    p.tue("fund_zurueckziehen", "b1")
    p.tue("karte_spielen", "a1", karte="umzug-1")


@regel("S-134")
def test_time_bonus():
    p = Partie().suchen()
    p.gib("zeit5-1", "zeit10-1", "zeit10-2", "zeit15-1", "zeit20-1", "veto-1")
    with abgelehnt("karte_bleibt"):
        p.tue("karte_spielen", "a1", karte="zeit10-1")
    p.tue("karte_abwerfen", "a1", karte="zeit10-2")
    gefragt(p)  # drawn, never chosen
    p.finden()
    assert ergebnis(p)["zeitbonus_min"] == 50
    assert sichtbar.sicht(p.z, "b")["ergebnisse"][-1]["zeitbonus_min"] == 50
    p.suchen()
    p.finden("a")
    assert ergebnis(p)["zeitbonus_min"] == 0


# --- power-ups ---


@regel("S-135")
def test_veto():
    p = Partie("abc").suchen()
    with abgelehnt("keine_frage"):
        p.spiele("veto-1", fuer="b")
    p.tue("frage_stellen", "b1", art="radar")
    nr = p.z.runde.fragen["b"].nr
    with abgelehnt("keine_frage"):
        p.tue("karte_spielen", "a1", karte="veto-1", fuer="b", nr=nr + 1)
    with abgelehnt("keine_frage"):
        p.tue("karte_spielen", "a1", karte="veto-1", fuer="c")
    assert p.tue("karte_spielen", "a1", karte="veto-1", fuer="b", nr=nr) == [
        "karte_gespielt",
        "frage_vetiert",
    ]
    assert p.warte(minutes=10) == [] and p.z.runde.hand == []
    [antwort] = sicht(p, "b")["antworten"]
    assert (antwort["veto"], antwort["antwort"]) == (True, None)
    assert p.spiel.faktor("b", "radar", {"radius_m": 1000}) == 2
    p.tue("frage_stellen", "b1", art="radar")
    assert p.z.runde.fragen["b"].daten["ziehen"] == 2  # one card with two seeking teams, now double


@regel("S-136")
def test_roll_the_question():
    gewuerfelt = Counter()
    for seed in range(30):
        p = mit_karte()
        p.spiel.zufall = random.Random(seed)
        p.tue("frage_stellen", "b1", art="radar", parameter={"radius_m": 500}, ort=HIER)
        p.warte(minutes=4)
        p.gib("wuerfel-1")
        arten = p.tue("karte_spielen", "a1", karte="wuerfel-1", fuer="b")
        assert arten == ["karte_gespielt", "frage_verfallen", "frage_gestellt"]
        neu = p.z.runde.fragen["b"]
        assert (neu.art, neu.daten["parameter"]) != ("radar", {"radius_m": 500})
        assert neu.daten["faktor"] == 1 and neu.nr == 2
        assert p.letztes("frage_gestellt").spieler == "b1"  # deleted with the places of this person
        assert neu.faellig - p.z.spielzeit() == minuten(neu.daten["minuten"]) > zs.NULL
        gewuerfelt[neu.art] += 1
        assert p.neu_aufgebaut() == p.z
        assert p.spiel.faktor("b", "radar", {"radius_m": 500}) == 1  # the old one does not count
    assert len(gewuerfelt) >= 3 and not {"thermometer", "reichweite"} & set(gewuerfelt)


@regel("S-136")
def test_roll_without_another_question(monkeypatch):
    p = Partie().suchen()
    p.tue("frage_stellen", "b1", art="radar")
    p.gib("wuerfel-1")
    monkeypatch.setattr("schnapp.spiel.fragen.alle", lambda: ())
    with abgelehnt("keine_andere_frage"):
        p.tue("karte_spielen", "a1", karte="wuerfel-1", fuer="b")
    assert p.z.runde.hand == ["wuerfel-1"] and "b" in p.z.runde.fragen


@regel("S-137")
def test_swap_cards():
    p = Partie().suchen()
    p.gib("tausch-1", "zeit5-1", "zeit5-2", "zeit5-3", "zeit5-4")
    for andere, code in (
        ([], "karten_waehlen"),
        (["zeit5-1", "zeit5-2", "zeit5-3", "zeit5-4"], "karten_waehlen"),
        (["tausch-1"], "karte_fehlt"),
        (["veto-1"], "karte_fehlt"),
    ):
        with abgelehnt(code):
            p.tue("karte_spielen", "a1", karte="tausch-1", karten=andere)
    p.tue("karte_spielen", "a1", karte="tausch-1", karten=["zeit5-1", "zeit5-2"])
    [ziehung] = p.z.runde.ziehungen.values()
    assert p.z.runde.hand == ["zeit5-3", "zeit5-4"]
    assert (len(ziehung.karten), ziehung.behalten) == (2, 2)


@regel("S-137")
def test_larger_hand():
    p = Partie(handkarten=1).suchen()
    p.gib("tasche-1")
    p.tue("karte_spielen", "a1", karte="tasche-1")
    p.gib("tasche-2")
    p.tue("karte_spielen", "a1", karte="tasche-2")
    assert sicht(p, "a")["handlimit"] == 3
    p.finden()
    p.suchen()
    assert sicht(p, "b")["handlimit"] == 1


@regel("S-137")
def test_double_a_card():
    p = Partie().suchen()
    p.gib("doppelt-1", "doppelt-2", "zeit10-3")
    with abgelehnt("karten_waehlen"):
        p.tue("karte_spielen", "a1", karte="doppelt-1")
    p.tue("karte_spielen", "a1", karte="doppelt-1", karten=["zeit10-3"])
    p.tue("karte_spielen", "a1", karte="doppelt-2", karten=["zeit10-k1"])
    assert p.z.runde.hand == ["zeit10-3", "zeit10-k1", "zeit10-k2"]
    p.tue("karte_abwerfen", "a1", karte="zeit10-k1")
    assert "zeit10-k1" not in p.z.runde.abgelegt
    p.finden()
    assert ergebnis(p)["zeitbonus_min"] == 20


# --- „Umzug“ ---


@regel("S-138")
def test_move():
    p = Partie("abc", versteckzeit_min=30).suchen()
    p.warte(minutes=10)
    ziehung = gefragt(p)
    p.tue("frage_stellen", "b1", art="foto")
    p.gib("umzug-1", "zeit20-1")
    assert p.tue("karte_spielen", "a1", karte="umzug-1") == ["karte_gespielt", "umzug_begonnen"]
    r = p.z.runde
    assert (r.hand, r.ziehungen, r.fragen, r.mitte) == ([], {}, {}, None)
    assert {"umzug-1", "zeit20-1", *ziehung.karten} <= set(r.abgelegt)
    for team in "abc":
        s = sicht(p, team)
        assert (s["umzug"], s["alte_zonen"]) == (True, [HIER])
    assert p.letztes("umzug_begonnen").daten == {"minuten": 15}
    for art, wer in (("frage_stellen", "b1"), ("fund_melden", "b1"), ("karte_abwerfen", "a1")):
        with abgelehnt("falsche_phase"):
            p.tue(art, wer, **({"art": "radar"} if art == "frage_stellen" else {"karte": "x"}))
    p.warte(minutes=5)
    p.tue("hier_verstecken", "a1", ort=DORT)
    p.lage("a", False)
    assert p.warte(minutes=9, seconds=59) == []
    assert p.warte(seconds=1) == ["suche_begonnen"]
    assert p.versteckt() == minuten(10)  # stood meanwhile
    assert p.z.runde.mitte == DORT and "mitte" not in sicht(p, "b")
    assert sicht(p, "b")["umzug_dauer_s"] == 15 * 60  # else their clock of the hiders would be wrong
    assert p.warte(minutes=2) == ["versteckzeit_steht"]  # outside counts from the search on
    p.lage("a", True)
    p.warte(minutes=8)
    p.finden("b")
    assert ergebnis(p)["versteckt_s"] == 20 * 60
    assert ergebnis(p)["gestanden_s"] == 15 * 60
    assert p.neu_aufgebaut() == p.z


@regel("S-138")
def test_move_without_a_new_centre():
    p = Partie(versteckzeit_min=5).suchen()
    p.spiele("umzug-1")
    assert p.letztes("umzug_begonnen").daten == {"minuten": 3}  # half, in whole minutes
    p.warte(minutes=2)
    p.tue("standort", "a1", ort=DORT)
    assert p.warte(minutes=1) == ["mitte_gesetzt", "suche_begonnen"]
    assert p.z.runde.mitte == DORT


@regel("S-138", "S-94")
def test_what_happened_before_the_move_no_longer_counts():
    p = Partie(versteckzeit_min=10).suchen()
    p.warte(minutes=20)
    p.spiele("umzug-1")
    p.tue("hier_verstecken", "a1", ort=DORT)
    p.warte(minutes=6)
    with abgelehnt("veraltet"):
        p.tue("fund_melden", "b1", vor=10 * 60)
    p.tue("fund_melden", "b1")


@regel("S-138")
def test_game_ends_during_the_move():
    p = Partie(versteckzeit_min=30, dauer_stunden=2).suchen()
    p.warte(minutes=80)
    p.spiele("umzug-1")
    p.warte(minutes=30)
    assert ergebnis(p)["versteckt_s"] == 80 * 60 and p.z.phase == zs.ENDE


@regel("S-138")
def test_move_twice():
    p = Partie(versteckzeit_min=10).suchen()
    for nr, ort in ((1, DORT), (2, HIER)):
        p.warte(minutes=5)
        p.spiele(f"umzug-{nr}")
        p.tue("hier_verstecken", "a1", ort=ort)
        p.warte(minutes=5)
    assert sicht(p, "b")["alte_zonen"] == [HIER, DORT]
    assert p.versteckt() == minuten(10)


# --- curses ---


@pytest.mark.parametrize("karte", FLUECHE, ids=lambda k: k.art)
@regel("S-139", "S-141", "S-142")
def test_every_curse(karte):
    p = Partie("abc").suchen()
    arten = p.spiele(f"{karte.art}-1")
    assert arten == ["karte_gespielt", "fluch_verhaengt", "fluch_verhaengt"]
    [fluch] = sicht(p, "b")["flueche"]
    assert (fluch["art"], fluch["fuer"], fluch["bis_s"] is None) == (karte.art, "b", karte.foto)
    assert len(sicht(p, "a")["flueche"]) == 2
    if karte.sperrt:
        with abgelehnt("fluch_foto" if karte.foto else "fluch_sperrt"):
            p.tue("frage_stellen", "b1", art="radar")
        assert all(v["grund"] for k in p.spiel.fragenkatalog("b") for v in k["varianten"])
    else:
        p.tue("frage_stellen", "b1", art="radar")
        p.tue("antwort_senden", "a1", fuer="b")
    if karte.foto:
        assert p.warte(minutes=60) == []
        assert p.tue("fluch_loesen", "b1", nr=fluch["nr"], foto=FOTO) == ["fluch_beendet"]
        assert sichtbar.foto(p.z, "a", FOTO["foto"]) and sichtbar.foto(p.z, "b", FOTO["foto"])
        assert sicht(p, "c")["flueche"]  # every team sends its own
        beweis = {"nr": fluch["nr"], "art": karte.art, "fuer": "b", "foto": FOTO["foto"]}
        assert (sicht(p, "a")["beweise"], sicht(p, "c")["beweise"]) == ([beweis], [])
    else:
        with abgelehnt("kein_fluch"):
            p.tue("fluch_loesen", "b1", nr=fluch["nr"], foto=FOTO)
        p.warte(minutes=karte.dauer_min, seconds=-1)
        assert sicht(p, "b")["flueche"]
        assert p.warte(seconds=1) == ["fluch_beendet"] * 2
    assert sicht(p, "b")["flueche"] == []
    p.tue("frage_stellen", "b1", art="radar", parameter={"radius_m": 500})


@regel("S-139")
def test_one_team_in_versus():
    p = Partie("abc", "versus").suchen()
    p.gib("schweigefluch-1")
    for falsch in ({}, {"fuer": "a"}, {"fuer": "x"}):
        with abgelehnt("team_waehlen"):
            p.tue("karte_spielen", "a1", karte="schweigefluch-1", **falsch)
    p.tue("karte_spielen", "a1", karte="schweigefluch-1", fuer="c")
    assert sicht(p, "b")["flueche"] == [] and len(sicht(p, "c")["flueche"]) == 1
    p.tue("frage_stellen", "b1", art="radar")
    with abgelehnt("fluch_sperrt"):
        p.tue("frage_stellen", "c1", art="radar")


@regel("S-139", "S-142")
def test_several_curses_side_by_side():
    p = Partie(nachtruhe=None).suchen()
    p.spiele("schweigefluch-1")
    p.spiele("schweigefluch-2")
    p.spiele("fluesterfluch-1")
    p.spiele("baumfluch-1")
    assert p.warte(minutes=14, seconds=59) == []
    assert p.warte(seconds=1) == ["fluch_beendet"]
    with abgelehnt("fluch_sperrt"):  # the second one began only now; it is named before the photo
        p.tue("frage_stellen", "b1", art="radar")
    assert p.warte(minutes=5) == ["fluch_beendet"]
    assert p.warte(minutes=10) == ["fluch_beendet"]
    assert [f["art"] for f in sicht(p, "b")["flueche"]] == ["baumfluch"]


@pytest.mark.parametrize("stopp", ["pause", "nachtruhe"])
@regel("S-142")
def test_pause_and_night_rest_end_every_curse(stopp):
    p = Partie("abc", nachtruhe={"beginn": "13:00", "ende": "15:00"}).suchen()  # 10:30 in Berlin
    p.bis(p.jetzt.replace(hour=10, minute=50))  # 12:50 in Berlin
    p.spiele("schweigefluch-1")
    p.spiele("baumfluch-1")
    if stopp == "pause":
        assert p.tue("pausieren", "a1") == ["pause_begonnen"] + ["fluch_beendet"] * 4
    else:
        assert p.warte(minutes=10) == ["nachtruhe_begonnen"] + ["fluch_beendet"] * 4
    assert p.letztes("fluch_beendet").daten["grund"] == stopp
    assert [sicht(p, t)["flueche"] for t in "abc"] == [[], [], []]
    if stopp == "pause":
        p.warte(minutes=5)
        p.tue("fortsetzen", "a1")
    else:
        assert p.warte(hours=2) == ["nachtruhe_beendet"]
    p.tue("frage_stellen", "b1", art="radar")
    assert p.neu_aufgebaut() == p.z


@pytest.mark.parametrize("stopp", ["pause", "nachtruhe"])
@regel("S-142")
def test_curse_in_a_game_stopped_before_the_rule(stopp):
    """Older versions kept a photo curse during the stop: it is gone before anybody asks again."""
    p = Partie("abc", nachtruhe={"beginn": "13:00", "ende": "15:00"}).suchen()
    p.bis(p.jetzt.replace(hour=10, minute=50))
    p.spiele("baumfluch-1")
    if stopp == "pause":
        p.tue("pausieren", "a1")
    else:
        p.warte(minutes=10)
    alt = [e for e in p.verlauf if e.art != "fluch_beendet"]
    assert alt[-1].art == f"{stopp}_begonnen"
    p.verlauf[:] = alt
    p.spiel = Spiel.aus_verlauf(alt)
    assert len(p.z.runde.flueche) == 2
    if stopp == "pause":
        assert p.tue("fortsetzen", "a1") == ["fluch_beendet"] * 2 + ["pause_beendet"]
    else:
        assert p.warte(hours=2) == ["fluch_beendet"] * 2 + ["nachtruhe_beendet"]
    assert p.letztes("fluch_beendet").daten["grund"] == stopp
    p.tue("frage_stellen", "b1", art="radar")
    assert p.neu_aufgebaut() == p.z


@regel("S-142")
def test_curse_goes_on_during_a_move_and_ends_with_the_round():
    p = Partie(versteckzeit_min=20).suchen()
    p.spiele("baumfluch-1")
    p.spiele("wurzelfluch-1")
    p.spiele("umzug-1")
    p.tue("fluch_loesen", "b1", nr=1, foto=FOTO)
    p.tue("hier_verstecken", "a1", ort=DORT)
    assert p.warte(minutes=10) == ["suche_begonnen"]
    assert p.warte(minutes=5) == ["fluch_beendet"]
    p.spiele("reimfluch-1")
    p.finden()
    p.suchen()
    assert p.z.runde.flueche == {} and p.warte(minutes=20) == []


@regel("S-141")
def test_hiders_lift_a_curse():
    p = Partie().suchen()
    p.spiele("farbenfluch-1")
    with abgelehnt("nur_verstecker"):
        p.tue("fluch_aufheben", "b1", nr=1)
    p.tue("fluch_aufheben", "a1", nr=1)
    with abgelehnt("kein_fluch"):
        p.tue("fluch_aufheben", "a1", nr=1)
    p.tue("frage_stellen", "b1", art="radar")


@regel("S-141")
def test_photo_only_for_the_own_curse():
    p = Partie("abc", "versus").suchen()
    p.spiele("baumfluch-1", fuer="b")
    for wer, daten in (("c1", {"nr": 1}), ("b1", {"nr": 2}), ("b1", {"nr": 1, "runde": 2})):
        with abgelehnt("kein_fluch"):
            p.tue("fluch_loesen", wer, foto=FOTO, **daten)
    p.tue("fluch_loesen", "b1", nr=1, runde=1, foto=FOTO)
    assert not sichtbar.foto(p.z, "c", FOTO["foto"])


@regel("S-140")
def test_stairs():
    p = Partie("abc")
    p.tue("treppen_waehlen", "b1", ohne=True)
    assert p.tue("treppen_waehlen", "b1", ohne=True) == []
    p.suchen()
    assert [sichtbar.sicht(p.z, t)["ohne_treppen"] for t in "abc"] == [False, True, False]
    p.gib("treppenfluch-1", "treppenfluch-2")
    p.tue("karte_spielen", "a1", karte="treppenfluch-1")
    assert [f.fuer for f in p.z.runde.flueche.values()] == ["c"]
    # Too much on the way: ends at once, and only the team knows
    vorher = sicht(p, "a")["flueche"]
    assert p.tue("treppen_waehlen", "c1", ohne=True) == ["treppen_gewaehlt", "fluch_beendet"]
    ende = p.letztes("fluch_beendet")
    assert sichtbar.nachricht(p.z, ende, "c")["daten"]["grund"] == "ausgeschlossen"
    assert sichtbar.nachricht(p.z, ende, "a") is None and sichtbar.nachricht(p.z, ende, "b") is None
    assert sicht(p, "a")["flueche"] == vorher and sicht(p, "c")["flueche"] == []
    with abgelehnt("fluch_trifft_nicht"):
        p.tue("karte_spielen", "a1", karte="treppenfluch-2")
    assert p.z.runde.hand == ["treppenfluch-2"]
    p.finden()
    p.tue("treppen_waehlen", "a1", ohne=True)
    p.suchen()
    gefragt(p, "a1")
    assert not any("treppen" in k for k in p.letztes("karten_gemischt").daten["stapel"])


@regel("S-140")
def test_stairs_opt_out_in_an_older_history():
    p = Partie("abc", nachtruhe=None).suchen()
    p.spiele("treppenfluch-1")
    p.tue("treppen_waehlen", "c1", ohne=True)
    ende = p.letztes("fluch_beendet")
    assert ende.daten["privat"] and "privat" not in sichtbar.nachricht(p.z, ende, "c")["daten"]
    p.warte(minutes=20)
    for e in p.verlauf:
        e.daten.pop("privat", None)
    bis = p.verlauf.index(ende) + 1
    # Before `privat` the curse was over for the hiders too, without the reason
    z = Spiel.aus_verlauf(p.verlauf[:bis]).z
    assert [f.fuer for f in z.runde.flueche.values()] == ["b"]
    gesehen = sichtbar.nachricht(z, ende, "a")
    assert gesehen["art"] == "fluch_beendet" and "grund" not in gesehen["daten"]
    # A short-lived version wrote a second end after it
    assert p.verlauf[-1].daten["grund"] == "zeit"
    assert p.neu_aufgebaut().runde.flueche == {}


# --- what others see, number of cards, switching off ---


@pytest.mark.parametrize("ende", ["zeit", "aufgehoben", "pause"])
@regel("S-140")
def test_hiders_cannot_tell_that_stairs_were_excluded(ende):
    def gesehen(ausschliessen):
        p, bild = Partie("abc", "versus", nachtruhe=None).suchen(), []
        p.spiele("treppenfluch-1", fuer="b")
        ab = len(p.verlauf)
        p.warte(minutes=5)
        if ausschliessen:
            p.tue("treppen_waehlen", "b1", ohne=True)
            assert sicht(p, "b")["flueche"] == []
        frei = len(p.verlauf)
        bild.append(sicht(p, "a")["flueche"])
        if ende == "zeit":
            p.warte(minutes=15)
        elif ende == "pause":
            p.tue("pausieren", "a1")
        else:
            p.tue("fluch_aufheben", "a1", nr=1)
        bild.append(sicht(p, "a")["flueche"])
        nachrichten = [sichtbar.nachricht(p.z, e, "a") for e in p.verlauf[ab:]]
        bild.append([(n["art"], n["zeit"], n["daten"]) for n in nachrichten if n])
        spaeter = [sichtbar.nachricht(p.z, e, "b") for e in p.verlauf[frei:]]
        assert any(n and n["art"] == "fluch_beendet" for n in spaeter) != ausschliessen
        assert p.neu_aufgebaut() == p.z
        return bild

    assert gesehen(True) == gesehen(False)


@regel("S-143")
def test_seekers_learn_nothing_about_the_hand():
    p = Partie("abc").suchen()
    gefragt(p)
    p.gib("tausch-1", "zeit10-1", "tasche-1", "umzug-1", "gaensefluch-1")
    p.tue("karte_spielen", "a1", karte="tausch-1", karten=["zeit10-1"])
    p.tue("karte_spielen", "a1", karte="tasche-1")
    p.tue("karte_spielen", "a1", karte="gaensefluch-1")
    text = json.dumps([sichtbar.sicht(p.z, "b"), *(sichtbar.nachricht(p.z, e, "b") for e in p.verlauf)])
    assert "gaensefluch" in text
    for geheim in ('hand"', 'handlimit"', 'ziehungen"', "stapel", "zeit10", "tasche", "umzug-", "karte_ge"):
        assert f'"{geheim}' not in text, geheim


@regel("S-144")
@pytest.mark.parametrize(
    ("teams", "modus", "tentakel", "vergleich", "radar"),
    [
        ("ab", "klassisch", (4, 2), (3, 1), (2, 1)),
        ("abc", "klassisch", (3, 1), (2, 1), (1, 1)),
        ("abcde", "klassisch", (1, 1), (1, 1), (1, 1)),
        ("abc", "versus", (3, 1), (2, 1), (1, 1)),
        ("abcd", "versus", (2, 1), (1, 1), (1, 1)),
        ("abcde", "versus", (1, 1), (1, 1), (1, 1)),
    ],
)
def test_fewer_cards_with_more_teams(teams, modus, tentakel, vergleich, radar):
    p = Partie(teams, modus).suchen()
    katalog = {k["art"]: k["varianten"][0] for k in p.spiel.fragenkatalog("b")}
    for art, zahlen in (("tentakel", tentakel), ("vergleich", vergleich), ("radar", radar)):
        assert (katalog[art]["ziehen"], katalog[art]["behalten"]) == zahlen, art
    ziehung = gefragt(p)
    assert (len(ziehung.karten), ziehung.behalten) == radar
    ziehung = gefragt(p)  # again: double
    assert (len(ziehung.karten), ziehung.behalten) == (2 * radar[0], 2 * radar[1])


@regel("S-145")
def test_switched_off_cards():
    p = Partie().suchen()
    p.gib("umzug-1")
    p.spiel.karten_aus = frozenset({"umzug"})
    with abgelehnt("karte_aus"):
        p.tue("karte_spielen", "a1", karte="umzug-1")
    p.tue("karte_abwerfen", "a1", karte="umzug-1")
    p.finden()
    p.suchen()
    gefragt(p, "a1")
    assert "umzug-1" not in p.letztes("karten_gemischt").daten["stapel"]


@regel("S-145")
def test_switched_off_in_a_running_game():
    p = Partie(nachtruhe=None).suchen()
    gefragt(p)
    p.tue("karten_waehlen", "a1", nr=1, karten=[])
    p.gib("zeit10-1", "zeit5-1")
    # The server starts again with another configuration: deck and hand are from before
    p.spiel = Spiel.aus_verlauf(p.verlauf)
    p.spiel.karten_aus = frozenset(karten.KARTEN) - {"zeit5", "veto"}
    assert any(karten.art(k) in p.spiel.karten_aus for k in p.z.runde.stapel)
    for _ in range(20):  # also across the shuffling of the discarded cards
        ziehung = gefragt(p)
        assert ziehung.karten and {karten.art(k) for k in ziehung.karten} <= {"zeit5", "veto"}
        p.tue("karten_waehlen", "a1", nr=ziehung.nr, karten=[])
    assert p.arten().count("karten_gemischt") > 1
    assert p.z.runde.hand == ["zeit10-1", "zeit5-1"]
    strom = Strom(p.spiel.karten_aus)
    for e in p.verlauf:
        strom.anwenden(e)
    assert strom.sicht("a1")["runde"]["zeitbonus_min"] == 5
    assert "zeitbonus_min" not in strom.sicht("b1")["runde"]
    p.finden()
    assert ergebnis(p)["zeitbonus_min"] == 5
    assert p.neu_aufgebaut() == p.z


@regel("S-145")
def test_setting_to_switch_off():
    env = {"SCHNAPP_DATABASE_URL": "x", "SCHNAPP_PHOTO_DIR": "/x"}
    assert Settings.from_env(env).cards_off == frozenset()
    an = Settings.from_env(env | {"SCHNAPP_CARDS_OFF": "umzug, reimfluch"})
    assert an.cards_off == {"umzug", "reimfluch"}
    for falsch in ("umzugg", "zeit5,zeit10,zeit15,zeit20"):
        with pytest.raises(SettingsError):
            Settings.from_env(env | {"SCHNAPP_CARDS_OFF": falsch})


@regel("S-144")
def test_balance():
    """Far from exact: a time bonus must matter and never decide alone (all rows: `karten_simulation.py`)."""
    for fall, hoechstens in (("klein, 1 sucht", 0.35), ("Versus, 4 suchen", 0.5), ("sehr klein", 0.35)):
        runden = simulieren(fall, 25)
        bonus, versteckt = (sum(r[k] for r in runden) for k in ("bonus", "versteckt"))
        assert 0.1 < bonus / (bonus + versteckt) < hoechstens, fall


def test_card_that_has_left_the_deck_since():
    p = Partie().suchen()
    p.gib("altekarte-1", "zeit5-1")
    with abgelehnt("karte_aus"):
        p.tue("karte_spielen", "a1", karte="altekarte-1")
    p.warte(minutes=1)
    p.finden(vorher={"minutes": 1})
    assert ergebnis(p)["zeitbonus_min"] == 5 and p.versteckt() == timedelta()
