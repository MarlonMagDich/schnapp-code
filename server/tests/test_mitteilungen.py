"""Who is notified of what, with which text, and that neither app nor document disagrees with it."""

import json
import re
from collections import Counter, defaultdict
from dataclasses import replace
from datetime import UTC, datetime, timedelta, timezone
from functools import cache
from itertools import groupby
from pathlib import Path
from uuid import uuid4

import pytest
from spielhilfe import HIER, Partie
from test_spiel_zufall import ein_lauf

from schnapp import mitteilungen as m
from schnapp.live.sichtbar import EREIGNISSE
from schnapp.spiel import fragen
from schnapp.spiel import zustand as zs
from schnapp.spiel.karten import KARTEN

CODE = Path(__file__).parents[2]
ALLE_ARTEN = m.ARTEN | m.HANDY_ARTEN

# Written down a second time on purpose, as in `test_sichtbar.py`
NUR_VERSTECKER = {
    *("frage", "frage_foto", "karten", "zone_verlassen", "versteckzeit_steht", "platz_verlassen"),
    *("sucher_da", "gefunden_frage", "zone_automatisch"),
}
NUR_SUCHER = {"antwort", "frage_anders", "fluch", "fluch_vorbei", "endphase", "fund_gemeldet"}


def nach(p, seit, selbst=None):
    """What each player gets of everything since event number `seit`."""
    neu = [replace(e, aktion_id=uuid4()) if e.spieler == selbst else e for e in p.verlauf if e.seq > seit]
    return {wer: (set(post.arten.values()), post) for wer, post in m.verteilen(p.z, neu).items()}


def arten(p, seit, selbst=None):
    return {wer: a for wer, (a, _) in nach(p, seit, selbst).items() if a}


def test_every_event_has_been_decided_about():
    assert set(m.FOLGEN) | m.OHNE == set(EREIGNISSE) and not set(m.FOLGEN) & m.OHNE
    for folge in m.FOLGEN.values():
        assert set(folge.weg) <= m.THEMEN.keys()
    for a in ALLE_ARTEN.values():
        assert a.schalter in m.SCHALTER and a.thema in m.THEMEN and a.aktion in m.AKTIONEN


@pytest.mark.parametrize("name", ALLE_ARTEN)
def test_no_text_gives_anything_away(name):
    """No place, no distance, no card, no centre."""
    a = ALLE_ARTEN[name]
    text = f"{a.titel} {a.text} {m.AKTIONEN[a.aktion].knopf}"
    assert name in m.HANDY_ARTEN or not re.search(r"\d", text)
    assert "{" not in text and len(a.titel) <= 40 and len(a.text) <= 80
    verboten = {"mitte", "meter", "km", "haltestelle", "bahnhof", "entfernung", "radius", "nord", "süd"}
    verboten |= {k.titel.lower() for k in KARTEN.values()} | set(KARTEN)
    verboten |= {str(o).lower() for o in fragen.ORTSARTEN}
    woerter = set(re.findall(r"[a-zäöüß]+", text.lower()))
    assert not woerter & verboten
    assert not any(" " in v and v in text.lower() for v in verboten)


@cache
def spiele():
    return [ein_lauf(3000 + seed, Counter()).verlauf for seed in range(60)]


def test_nobody_is_told_about_the_other_side():
    gesehen = defaultdict(set)
    for verlauf in spiele():
        z = zs.Zustand()
        for _, gruppe in groupby(verlauf, key=lambda e: e.empfangen):
            schritt = list(gruppe)
            for e in schritt:
                z.anwenden(e)
            for wer, post in m.verteilen(z, schritt).items():
                team = z.spieler[wer].team
                versteckt = z.runde is not None and team == z.runde.team
                for art in post.arten.values():
                    gesehen[art].add(versteckt)
                if post.leise:
                    assert versteckt
                # The subjects of a message never contradict each other
                assert not post.weg & post.arten.keys()
    for art, seiten in gesehen.items():
        if art in NUR_VERSTECKER:
            assert seiten == {True}, art
        if art in NUR_SUCHER:
            assert seiten == {False}, art
    fehlt = set(m.ARTEN) - set(gesehen) - {"chat_team", "chat_alle"}
    assert fehlt <= {"verlaengert", "anfahrt_pausiert", "platz_verlassen", "schluss"}, fehlt


def test_question_answer_and_the_own_action():
    p = Partie("abc", "versus").suchen()
    vor = p.z.seq
    p.tue("frage_stellen", "b1", art="radar")
    assert arten(p, vor, "b1") == {"a1": {"frage"}}  # not the other seekers, not who asked
    vor = p.z.seq
    p.tue("antwort_senden", "a1", fuer="b")
    alle = nach(p, vor, "a1")
    assert alle["b1"][0] == {"antwort"} and "c1" not in alle
    assert alle["a1"][0] == set()
    # The reminder of this question goes, those of others stay
    assert alle["a1"][1].weg == {m.fragennummer(None, 1, "b", 1)}


def test_ride_drop_and_undo():
    p = Partie("ab", rundenstart="absetzen")
    vor = p.z.seq
    p.ohne_start()
    assert arten(p, vor, "a1") == {"b1": {"anfahrt"}}
    vor = p.z.seq
    p.tue("hier_absetzen", "a1", ort=HIER)
    assert arten(p, vor, "a1") == {"b1": {"abgesetzt"}}
    vor = p.z.seq
    p.tue("absetzen_zuruecknehmen", "a1")
    assert arten(p, vor) == {"a1": {"absetzen_zurueck"}, "b1": {"absetzen_zurueck"}}
    vor = p.z.seq
    p.warte(hours=3, minutes=1)
    assert arten(p, vor) == {"a1": {"anfahrt_pausiert"}, "b1": {"anfahrt_pausiert"}}


def test_silent_from_the_hiding_place_on():
    p = Partie("ab")
    p.starten()
    assert not m.leise(p.z, "a") and not m.leise(p.z, "b")
    p.tue("hier_verstecken", "a1", ort=HIER)
    assert m.leise(p.z, "a") and not m.leise(p.z, "b")
    p.warte(minutes=p.z.regeln.versteckzeit_min)
    assert m.leise(p.z, "a") and not m.leise(p.z, "b") and not m.leise(p.z, None)
    p.tue("notfall_ausloesen", "b1", ort=HIER)
    assert m.leise(p.z, "a")  # only the alarm itself sounds


def test_zone_reaches_the_rest_of_the_team_and_is_taken_back():
    p = Partie("ab")
    p.tue("beitreten", "a2", team="a")
    p.suchen()
    vor = p.z.seq
    p.lage("a", drin=False)
    handy = p.z.teams["a"].ortungshandy
    andere = ({"a1", "a2"} - {handy}).pop()
    assert arten(p, vor)[andere] == {"zone_verlassen"} and handy not in arten(p, vor)
    p.warte(minutes=1)
    vor = p.z.seq
    p.lage("a", drin=True)
    post = nach(p, vor)
    assert all("zone" in post[w][1].weg for w in ("a1", "a2")) and "b1" not in post


def test_pause_takes_reminders_away():
    p = Partie("ab")
    p.starten()
    vor = p.z.seq
    p.tue("pausieren", "a1")
    post = nach(p, vor, "a1")
    assert post["b1"][0] == {"pause"} and set(m.VOM_HANDY) <= post["b1"][1].weg
    assert post["a1"][0] == set() and set(m.VOM_HANDY) <= post["a1"][1].weg


def test_document_is_up_to_date():
    text = (CODE.parent / "docs/benachrichtigungen.md").read_text()
    assert m.eintragen(text) == text, "run: python -m schnapp.mitteilungen"


def test_app_knows_the_same():
    dart = (CODE / "app/lib/mitteilung/mitteilung.dart").read_text()
    schalter = re.findall(r"^  (\w+)\(Signal\.(\w+), Dringlichkeit\.(\w+)\)", dart, re.M)
    assert {n: (s, d) for n, s, d in schalter} == m.SCHALTER
    assert re.search(r"enum MitteilungsAktion \{ (.*?) \}", dart)[1].split(", ") == list(m.AKTIONEN)
    nummern = dict(re.findall(r"static const (\w+) = (\d+);", dart))
    namen = {"zone": "zone", "chatTeam": "chat_team", "chatAlle": "chat_alle"}
    namen |= {"zeitVersteck": "zeit_versteck", "zeitFrage": "zeit_frage"}
    namen |= {n: n for n in m.THEMEN if "_" not in n}
    assert {namen[n]: int(z) for n, z in nummern.items()}.items() <= m.THEMEN.items()
    texte = json.loads((CODE / "app/lib/l10n/app_de.arb").read_text())
    for name, a in (m.HANDY_ARTEN | {"zone_verlassen": m.ARTEN["zone_verlassen"]}).items():
        teile = name.split("_")
        vorn = teile[0] + "".join(t.title() for t in teile[1:])
        assert (texte[f"{vorn}Titel"], texte[f"{vorn}Text"]) == (a.titel, a.text)
    for knopf in m.AKTIONEN:
        if knopf != "oeffnen":
            assert f"{knopf}{{{m.AKTIONEN[knopf].knopf}}}" in texte["mitteilungKnopf"]


def test_question_has_its_own_number():
    """For its reminder and its camera; only the hiders get it. The app works out the same."""
    p = Partie("abc", "versus").suchen()
    vor = p.z.seq
    p.tue("frage_stellen", "b1", art="radar")
    p.tue("frage_stellen", "c1", art="radar")
    neu = [e for e in p.verlauf if e.seq > vor and e.art == "frage_gestellt"]
    zahlen = [m.verteilen(p.z, [e], "s1")["a1"].zusatz("frage").frage for e in neu]
    assert zahlen == [m.fragennummer("s1", 1, "b", 1), m.fragennummer("s1", 1, "c", 2)]
    assert len(set(zahlen)) == 2 and min(zahlen) > max(m.THEMEN.values())
    vor = p.z.seq
    p.tue("antwort_senden", "a1", fuer="b")
    alle = m.verteilen(p.z, [e for e in p.verlauf if e.seq > vor], "s1")
    assert zahlen[0] in alle["a1"].weg and zahlen[1] not in alle["a1"].weg
    assert not any(isinstance(w, int) for w in alle["b1"].weg)
    assert m.fragennummer("s1", 1, "t2", 3) == 321788492


def test_app_knows_the_subject_of_every_event():
    dart = (CODE / "app/lib/mitteilung/mitteilung.dart").read_text()
    tabelle = re.search(r"jeEreignis = \{(.*?)\};", dart, re.S)[1]
    nummern = dict(re.findall(r"static const (\w+) = (\d+);", dart))
    app = {a: int(nummern[t]) for a, t in re.findall(r"'(\w+)': (\w+),", tabelle)}
    gesehen = {}
    for verlauf in spiele():
        z = zs.Zustand()
        for e in verlauf:
            z.anwenden(e)
            for post in m.verteilen(z, [replace(e, aktion_id=None)]).values():
                for thema in post.arten:
                    if e.art != "ortungshandy_gewechselt":  # the app says nothing itself
                        gesehen.setdefault(e.art, set()).add(m.THEMEN[thema])
    assert all(len(t) == 1 and app[a] in t for a, t in gesehen.items())
    assert set(app) == {a for a, f in m.FOLGEN.items() if f.art is not m.Folge.art}


def test_one_message_names_every_event_it_tells():
    """Only those of the kind it shows: the app still has to tell the others."""
    jetzt = datetime(2027, 6, 1, tzinfo=UTC)
    eins, zwei, drei = (
        zs.Ereignis(seq=n, art="x", zeit=jetzt, empfangen=jetzt + timedelta(seconds=n), wirksam=jetzt)
        for n in (1, 2, 3)
    )
    p = m.Post()
    p.dazu("frage", eins)
    p.dazu("frage", zwei)
    assert p.zusatz("frage").marke == f"{m.marke(eins)},{m.marke(zwei)}"
    neu = m.Post()
    neu.dazu("frage_foto", drei)
    p.danach(neu)
    assert p.zusatz("frage_foto").marke == m.marke(drei)
    # A weaker kind does not take the place, so nobody has told it
    p = m.Post()
    p.dazu("notfall", eins)
    p.dazu("notfall_vorbei", zwei)
    assert p.zusatz("notfall").marke == m.marke(eins)


def test_names_and_order_outlive_a_restart(monkeypatch):
    jetzt = datetime(2027, 6, 1, 10, tzinfo=UTC)
    e = zs.Ereignis(seq=7, art="x", zeit=jetzt, empfangen=jetzt)
    monkeypatch.setattr(m, "_schluessel", b"random")
    zufall = m.marke(e)
    m.marken_ableiten("secret")
    vorher = m.marke(e), m.folge(e)
    monkeypatch.setattr(m, "_schluessel", b"another start")
    m.marken_ableiten("secret")
    # As read from the database: the same moment in another time zone
    gelesen = replace(e, empfangen=jetzt.astimezone(timezone(timedelta(hours=2))))
    assert (m.marke(gelesen), m.folge(gelesen)) == vorher
    m.marken_ableiten("other secret")
    assert len({zufall, vorher[0], m.marke(e)}) == 3
