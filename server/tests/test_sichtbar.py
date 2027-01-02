"""Nobody receives anything they must not know: every kind of event for every role, every field decided."""

import json
import re
from collections import Counter, defaultdict
from dataclasses import fields, replace
from datetime import timedelta
from functools import cache

import pytest
from spielhilfe import DORT, HIER, Partie
from test_spiel_zufall import ein_lauf

from schnapp.live import sichtbar as s
from schnapp.live.strom import Luecke, Strom
from schnapp.spiel import fragen
from schnapp.spiel import zustand as zs

LAEUFE = 100
ROLLEN = ("verstecker", "sucher", "ohne_team")

# Written down a second time on purpose: a change of the filter has to be made here as well
NIEMAND = {"standort", "notfall_standort", "standort_fehlt", "gastgeber_weg", "gastgeber_da"}
NIEMAND |= {"karten_gemischt"}
NUR_VERSTECKER = {
    *("verkehrsmittel", "mitte_gesetzt", "versteck_gewechselt"),
    *("zone_verlassen", "zone_betreten", "versteckzeit_steht", "sucher_in_zone", "sucher_aus_zone"),
    *("platz_verlassen", "platz_betreten"),
    *("karten_gezogen", "karten_gewaehlt", "karte_gespielt", "karte_abgeworfen"),
}
EIGENES_TEAM = {"ortung_still", "ortungshandy_gewechselt", "treppen_gewaehlt"}
NACH_REGEL = {"endphase_begonnen", "endphase_vorbei"}
FRAGEN = {"frage_gestellt", "antwort_gesendet", "frage_vetiert", "frage_verfallen"}
FLUECHE = {"fluch_verhaengt", "fluch_beendet"}
FELDER_DER_SUCHER = {
    "versteckzeit_verlaengert": set(),
    "endphase_begonnen": set(),
    "endphase_vorbei": set(),
    "suche_begonnen": {"team"},
    "umzug_begonnen": {"team", "minuten"},
    "frage_vetiert": {"fuer"},
    "frage_verfallen": {"fuer"},
    "fluch_verhaengt": {"nr", "art", "fuer", "minuten"},
    "fluch_beendet": {"nr", "art", "fuer", "grund", "foto", "spieler"},
    "frage_gestellt": {"team", "spieler", "art", "minuten", "foto", "parameter", *s.KARTEN},
    "antwort_gesendet": {"fuer", "antwort"},
    "fund_gemeldet": {"team", "spieler"},
    "runde_beendet": {"team", "ergebnis", "naechstes"},
}


@pytest.fixture(autouse=True)
def ohne_marken(monkeypatch):
    """Names of events are random (`mitteilungen.marke`); all the rest must be the same to the letter."""
    monkeypatch.setattr("schnapp.live.strom.marke", lambda e: "")


@cache
def spiele():
    """Histories of random games in which every place can be recognised by its event."""
    verlaeufe = []
    for seed in range(LAEUFE):
        verlauf = ein_lauf(1000 + seed, Counter()).verlauf
        verlaeufe.append([replace(e, ort=e.ort and marke(e.seq)) for e in verlauf])
    return verlaeufe


def marke(seq):
    return {"lat": round(50 + seq / 10_000, 4), "lon": 8.0}


def rolle(z, spieler):
    team = z.spieler[spieler].team
    if team is None:
        return "ohne_team"
    return "verstecker" if z.runde and z.runde.team == team else "sucher"


def test_every_event_and_field_is_decided():
    assert set(s.EREIGNISSE) == set(zs.ereignisarten())
    gesehen, ergebnis, antworten = defaultdict(set), set(), []
    for verlauf in spiele():
        for e in verlauf:
            gesehen[e.art] |= set(e.daten) | ({"team"} if e.team else set())
            gesehen[e.art] |= {"spieler"} if e.spieler else set()
            ergebnis |= set(e.daten.get("ergebnis", ()))
            antworten.append(e.daten.get("antwort"))
    assert set(gesehen) == set(zs.ereignisarten())
    for art, namen in gesehen.items():
        assert namen <= set(s.EREIGNISSE[art].felder), f"no rule for a field of {art}"
    assert ergebnis == {*s.ERGEBNIS, "in_zone"}  # the latter: points of the seekers instead
    for antwort in antworten:
        assert _antwort_entschieden(antwort), f"no rule for a field of the answer {antwort}"


def _antwort_entschieden(antwort):
    """Nothing of the answer is lost in the filter, so somebody has decided about all of it."""
    return antwort is None or s._antwort_teil(antwort) == antwort


def test_every_field_of_an_answer_is_decided(monkeypatch):
    monkeypatch.setattr(s, "ANTWORT", ("treffer", "tief"))
    assert _antwort_entschieden("ja") and _antwort_entschieden({"treffer": "ja"})
    for neu in ({"treffer": "ja", "ort": HIER}, {"tief": {"ort": HIER}}, {"tief": [HIER]}, [HIER]):
        assert not _antwort_entschieden(neu)
        p = Partie().suchen()
        monkeypatch.setattr(fragen.Radar, "antwort", lambda *_, neu=neu: neu)
        p.tue("frage_stellen", "b1", art="radar")
        gestellt = [s.nachricht(p.z, p.letztes("frage_gestellt"), t) for t in "ab"]
        sichten = [s.sicht(p.z, t) for t in "ab"]
        p.warte(minutes=5)
        gesendet = [s.nachricht(p.z, p.letztes("antwort_gesendet"), t) for t in "ab"]
        assert all(gesendet)
        assert str(HIER["lat"]) not in json.dumps([gestellt, sichten[1]["runde"]["fragen"], gesendet])
        assert gesendet[1]["daten"].get("antwort") == ({"treffer": "ja"} if "treffer" in neu else None)


def test_every_field_of_the_state_is_decided():
    klassen = (
        zs.Zustand,
        zs.Team,
        zs.Spieler,
        zs.Runde,
        zs.Frage,
        zs.Antwort,
        zs.Fund,
        zs.Notfall,
        zs.Ziehung,
        zs.Fluch,
    )
    assert {f"{k.__name__}.{f.name}" for k in klassen for f in fields(k)} == set(s.ZUSTAND)
    namen = {*s.SICHT, *(f"runde.{n}" for n in s.RUNDE)}
    berechnet = {"runde.zeitbonus_min"}  # from `runde.hand`
    berechnet |= {"runde.fund_bis_s", "wertung", "sieger"}  # from the claims and from the results
    assert {n for n in s.ZUSTAND.values() if n} | berechnet == namen


def test_unknown_things_stay_on_the_server(monkeypatch):
    p = Partie().suchen()
    e = replace(p.letztes("suche_begonnen"), daten={"mitte": HIER, "neu": 1})
    assert s.nachricht(p.z, e, "b")["daten"] == {"team": "a"}
    monkeypatch.delitem(s.EREIGNISSE, "suche_begonnen")
    assert s.nachricht(p.z, e, "b") is None is s.nachricht(p.z, e, "a")
    p.z.runde.neues_feld = p.z.neues_feld = "geheim"
    assert "geheim" not in json.dumps([s.sicht(p.z, t) for t in "ab"])


def test_every_event_for_every_role():
    gesehen = set()
    for verlauf in spiele():
        strom = Strom()
        for e in verlauf:
            vorher = {w: strom.zahl(w) for w in strom.z.spieler}
            strom.anwenden(e)
            for wer, spieler in strom.z.spieler.items():
                if not spieler.aktiv:
                    continue
                r = rolle(strom.z, wer)
                neu = strom.ab(wer, vorher.get(wer, 0), 10)
                assert len(neu) <= 1
                gesehen.add((e.art, r))
                _pruefe(strom.z, e, r, spieler.team, neu[0] if neu else None)
            # Rare in the random games, therefore asked for every event
            n = s.nachricht(strom.z, e, None)
            gesehen.add((e.art, "ohne_team"))
            _pruefe(strom.z, e, "ohne_team", None, n and {"nr": 1, "marke": "", **n})
    fehlen = {(a, r) for a in zs.ereignisarten() for r in ROLLEN} - gesehen
    # Between two rounds nobody hides
    zwischen = {"spiel_angelegt", "team_angelegt", "naechstes_team", "spiel_gestartet", "runde_beendet"}
    zwischen |= {"regeln_geaendert", "spiel_beendet", "spieler_bereit"}
    assert fehlen <= {(a, "verstecker") for a in zwischen} | {("spiel_angelegt", "sucher")}


def _pruefe(z, e, r, team, n):
    ort = (e.art, r)
    if e.art in NIEMAND or (e.art in NUR_VERSTECKER and r != "verstecker"):
        assert n is None, ort
        return
    if e.art in EIGENES_TEAM:
        assert (n is not None) == (team is not None and team == e.team), ort
        assert n is None or set(n["daten"]) <= {"spieler", "ohne"}
    elif e.art in NACH_REGEL and r != "verstecker":
        assert (n is not None) == z.regeln.endphase_fuer_sucher, ort
    elif e.art in FRAGEN and r != "verstecker":
        von = e.team if e.art == "frage_gestellt" else e.daten["fuer"]
        darf = team is not None and (z.modus == "klassisch" or team == von)
        assert (n is not None) == darf, ort
    elif e.art in FLUECHE:
        # Never to the hiders that somebody cannot climb stairs
        still = e.daten.get("grund") == "ausgeschlossen" if r == "verstecker" else e.daten.get("erlassen")
        assert (n is not None) == ((r == "verstecker" or team == e.daten["fuer"]) and not still), ort
        assert n is None or "erlassen" not in n["daten"]
        assert n is None or r != "verstecker" or "spieler" not in n["daten"]
    elif e.art == "thermometer_begonnen" and r != "verstecker":
        assert (n is not None) == (team == e.team), ort
    else:
        assert n is not None, ort
    if n is None:
        return
    assert set(n) == {"nr", "art", "zeit", "daten", "marke"}
    if r != "verstecker" and e.art in FELDER_DER_SUCHER:
        assert set(n["daten"]) <= FELDER_DER_SUCHER[e.art], ort


def test_no_place_of_the_hiders_reaches_a_seeker():
    """Every place is unique, so everything that leaves the server can be searched for it."""
    zahlen = Counter()
    for verlauf in spiele():
        strom, geheim, startpunkte = Strom(), {}, set()
        for e in verlauf:
            strom.anwenden(e)
            z = strom.z
            if e.ort and e.art == "abgesetzt":  # the only place of the hiders that seekers get
                abgesetzt = e.ort["lat"]
            elif e.art == "absetzen_zurueckgenommen":  # from then on it is a secret again
                geheim[abgesetzt] = e.team
            elif e.ort and e.art in ("runde_begonnen", "umzug_begonnen"):
                startpunkte.add(e.ort["lat"])
            elif e.ort and e.team:
                geheim[e.ort["lat"]] = e.team
            for wer, spieler in z.spieler.items():
                if not spieler.aktiv:
                    continue
                nachrichten = json.dumps(strom.ab(wer, 0, 10_000)[-3:])
                assert '"lat"' not in nachrichten
                r, sicht = rolle(z, wer), strom.sicht(wer)
                orte = {o["ort"]["lat"] for o in sicht["orte"].values()}
                runde = sicht["runde"] or {}
                starts = {o["lat"] for o in runde.get("thermometer", {}).values() if o}
                assert (sicht["notfall"] is None) == (zs.NOTFALL not in z.stopps)
                rest = json.dumps(
                    sicht | {"orte": None, "notfall": None, "runde": runde | {"thermometer": None}}
                )
                fremd = {lat for lat, team in geheim.items() if team != spieler.team}
                if zs.NOTFALL in z.stopps:
                    zahlen["emergency shows others"] += bool(orte & fremd)
                elif r == "verstecker":
                    zahlen["hiders see seekers"] += bool(orte & fremd)
                else:
                    assert not orte & fremd
                if r != "verstecker":
                    assert not starts & fremd
                    zahlen["own start of a thermometer"] += bool(starts)
                if r != "verstecker":
                    lats = {float(x) for x in re.findall(r'"lat": ([\d.]+)', rest)} & set(geheim)
                    assert not lats, "place outside the list of locations"
                    assert not {"mitte", "mitte_gesetzt", "gestanden_s", "steht_seit_s"} & set(
                        sicht["runde"] or {}
                    )
    assert len(zahlen) == 3 and min(zahlen.values()) > 50


def test_gap_in_the_history_is_noticed():
    p = Partie()
    strom = Strom()
    strom.anwenden(p.verlauf[0])
    with pytest.raises(Luecke):
        strom.anwenden(p.verlauf[2])


# --- no hint through time, number or size (T04) ---


class Mitschnitt:
    """What the server sends to one person, with the moment, exactly as the sender puts it together."""

    def __init__(self, p, wer="b1"):
        self.p, self.wer, self.strom, self.gesendet = p, wer, Strom(), []
        self.gelesen, self.nr, self.sicht = 0, 0, {}
        self.lesen()

    def lesen(self):
        for e in self.p.verlauf[self.gelesen :]:
            self.strom.anwenden(e)
        self.gelesen = len(self.p.verlauf)
        neu = self.strom.ab(self.wer, self.nr, 1000)
        sicht = self.strom.sicht(self.wer)
        teile = {k: w for k, w in sicht.items() if k not in self.sicht or self.sicht[k] != w}
        self.nr, self.sicht = self.nr + len(neu), sicht
        if neu or teile:
            self.gesendet.append((self.p.jetzt, json.dumps([neu, teile])))


def gespielt(heimlich=None, bis_ende=True, **werte):
    """The same visible game; `heimlich(p, minute)` is what the hiders do besides."""
    p = Partie("abc", nachtruhe=None, **werte)
    m = Mitschnitt(p)

    def warte(minuten):
        for _ in range(minuten):
            p.warte(minutes=1)
            m.lesen()
            if heimlich:
                heimlich(p, int((p.jetzt - anfang) / timedelta(minutes=1)))
                m.lesen()

    p.starten()
    m.lesen()
    anfang = p.jetzt
    warte(29)
    if not p.z.runde.mitte_gesetzt:
        p.tue("standort", "a1", ort=DORT)
    m.lesen()
    warte(11)
    # Reaches both HIER and DORT: the same answer wherever the centre is
    p.tue("frage_stellen", "b1", parameter={"radius_m": 2000})
    m.lesen()
    warte(20)
    if bis_ende:
        p.finden("b")
        m.lesen()
    return p, m.gesendet


def um(minute, was, wer="a1", /, **daten):
    return lambda p, m: p.tue(was, wer, **daten) if m == minute else None


def gib_um(minute, *karten):
    return lambda p, m: p.gib(*karten) if m == minute else None


def lage_um(minute, team, drin):
    return lambda p, m: p.lage(team, drin) if m == minute else None


def alles(*taten):
    return lambda p, m: [t(p, m) for t in taten]


@pytest.mark.parametrize("modus", ["klassisch", "versus"])
@pytest.mark.parametrize(
    "heimlich",
    [
        um(1, "hier_verstecken", ort=HIER),
        um(28, "hier_verstecken", ort=HIER),
        alles(um(3, "hier_verstecken", ort=HIER), um(20, "hier_verstecken", ort=DORT)),
        alles(um(5, "verkehrsmittel", drin=True), um(25, "verkehrsmittel", drin=False)),
        alles(um(35, "versteck_wechseln", ort=DORT), gib_um(36, "veto-1")),
        lambda p, m: p.tue("standort", "a1", ort=DORT | {"lat": DORT["lat"] + 0.001}),
        alles(gib_um(36, "tasche-1", "veto-1"), um(37, "karte_spielen", karte="tasche-1")),
        alles(gib_um(36, "zeit10-1"), um(37, "karte_abwerfen", karte="zeit10-1")),
        um(36, "treppen_waehlen", ohne=True),
        um(36, "treppen_waehlen", "c1", ohne=True),
    ],
)
def test_secret_actions_leave_no_trace(heimlich, modus):
    # Versus stays open for a minute after the find
    werte = {"modus": modus, "bis_ende": modus == "klassisch"}
    ohne, vergleich = gespielt(**werte)
    p, gesendet = gespielt(heimlich, **werte)
    assert p.arten() != ohne.arten()  # something secret did happen
    # Only the result opens the cards, when the round is over (S-157)
    karten = re.compile(r'"(hand|gespielt)": \[[^]]*\]')
    offen = [[(zeit, karten.sub("", text)) for zeit, text in g] for g in (gesendet, vergleich)]
    assert offen[0] == offen[1]
    assert modus == "versus" or gesendet[:-1] == vergleich[:-1]


def test_stopped_hiding_clock_shows_only_in_the_result():
    zone = alles(
        lage_um(33, "a", False),
        lage_um(38, "a", True),
        lage_um(45, "a", False),
    )
    p, gesendet = gespielt(zone)
    assert {"versteckzeit_steht", "zone_betreten"} <= set(p.arten())
    _, vergleich = gespielt()
    assert gesendet[:-1] == vergleich[:-1]
    assert '"gestanden_s": 0.0' in vergleich[-1][1] and '"gestanden_s": 0.0' not in gesendet[-1][1]


def test_final_phase_can_be_kept_from_the_seekers():
    drin = lage_um(45, "c", True)
    _, gesendet = gespielt(drin, endphase_fuer_sucher=False)
    assert gesendet == gespielt(endphase_fuer_sucher=False)[1]
    _, gesendet = gespielt(drin)
    assert "endphase" in "".join(t for _, t in gesendet)


def test_numbers_do_not_tell_about_questions_of_others():
    """Versus: the question of another team leaves no trace, not even in the number of the own one."""
    andere = alles(um(32, "frage_stellen", "c1", art="radar"))
    werte = {"modus": "versus", "bis_ende": False}
    p, gesendet = gespielt(andere, **werte)
    assert p.letztes("frage_gestellt").daten["nr"] == 2
    assert gesendet == gespielt(**werte)[1]


def test_missing_location_shows_only_that_the_game_stands():
    p = Partie("abc").suchen()
    p.stumm("a")
    assert s.sicht(p.z, "b")["stopps"] == ["unterbrochen"] == s.sicht(p.z, "a")["stopps"]
    assert (s.sicht(p.z, "a")["eigener_standort_fehlt"], s.sicht(p.z, "b")["eigener_standort_fehlt"]) == (
        True,
        False,
    )


def test_host_without_network_while_hiding():
    p = Partie("abc").suchen()
    p.tue("gastgeber_verbindung", da=False)
    assert "gastgeber_weg_seit" not in s.sicht(p.z, "b")
    assert s.sicht(p.z, "a")["gastgeber_weg_seit"]
    p.finden("b")
    assert s.sicht(p.z, "b")["gastgeber_weg_seit"]


def test_places_are_closed_again_after_an_emergency():
    p = Partie("abc").suchen()
    p.tue("standort", "a1", ort=DORT)
    p.tue("standort", "c1", ort=HIER)
    assert set(s.sicht(p.z, "b")["orte"]) == set() and set(s.sicht(p.z, "a")["orte"]) == {"a", "c"}
    assert s.sicht(p.z, "b")["notfall"] is None
    p.tue("beitreten", "a2", team="a")
    p.tue("notfall_ausloesen", "b1")
    p.tue("notfall_standort", "a2", ort=DORT)
    assert set(s.sicht(p.z, "b")["orte"]) == {"a", "c"}
    assert "mitte" not in s.sicht(p.z, "b")["runde"]
    for team in ("a", "b", "c", None):  # also whoever is in no team yet
        notfall = s.sicht(p.z, team)["notfall"]
        assert set(notfall["orte"]) == {"a2"} and set(notfall["rufe"]) == {"b1"}
    for t in "abc":
        p.tue("notfall_zustimmen", f"{t}1")
    assert set(s.sicht(p.z, "b")["orte"]) == set() and s.sicht(p.z, "b")["notfall"] is None
