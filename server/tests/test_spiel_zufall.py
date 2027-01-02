"""Random actions of random people: never an invalid state, and the history always gives the same state."""

import json
import random
from collections import Counter
from copy import deepcopy
from dataclasses import replace
from datetime import timedelta

import pytest
from spielhilfe import DORT, FARBEN, FOTO, HIER, START, Partie, hat_ort, regeln

from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import aktionsarten

LAEUFE, SCHRITTE = 150, 150
SELTEN = {"spiel_abbrechen", "verlassen", "spieler_entfernen", "notfall_ausloesen"}


def zufaellige_aktion(w, p):
    z = p.z
    if z.phase == zs.LOBBY and w.random() < 0.3:
        return "spiel_starten", z.gastgeber, {"ort": HIER, "zufall": w.random()}
    if zs.PAUSE in z.stopps and w.random() < 0.3:
        return "fortsetzen", z.gastgeber, {}
    if zs.NOTFALL in z.stopps and w.random() < 0.15:
        return "notfall_standort", w.choice([s for s in z.spieler if z.dabei(s)]), {"ort": DORT}
    if zs.NOTFALL in z.stopps and w.random() < 0.5:
        wie = w.choice(["weiter"] * 6 + ["wiederholen"] * 3 + ["beenden"])
        return "notfall_zustimmen", w.choice(z.mitglieder(w.choice(z.aktive_teams()))), {"wie": wie}
    if z.ohne_standort and w.random() < 0.5:
        return "standort", z.teams[w.choice(sorted(z.ohne_standort))].ortungshandy, {"ort": DORT}
    if z.phase == zs.ENDPHASE and z.runde.vom_platz and w.random() < 0.3:  # back at the place
        wo = z.runde.platz | {"genauigkeit_m": 10}
        return "standort", z.teams[z.runde.team].ortungshandy, {"ort": wo}
    if z.phase == zs.WECHSEL and w.random() < 0.3:
        return "runde_starten", z.gastgeber, {"ort": HIER}
    if z.phase in (*zs.SUCHPHASEN, zs.GEFUNDEN) and z.runde.offene_funde() and w.random() < 0.3:
        von = w.choice(list(z.runde.offene_funde()))
        verstecker = w.choice(z.mitglieder(z.runde.team))
        return w.choice(
            [
                ("fund_bestaetigen", verstecker, {"von": von}),
                ("fund_bestreiten", verstecker, {"von": von}),
                ("fund_zurueckziehen", w.choice(z.mitglieder(von)), {}),
                ("fund_entscheiden", z.gastgeber, {"von": von, "gefunden": w.random() < 0.5}),
            ]
        )
    if z.phase in zs.SUCHPHASEN and w.random() < 0.35 and (karte := _karten(w, z.runde, z.aktive_teams())):
        return karte[0], w.choice(z.mitglieder(karte[2] if len(karte) > 2 else z.runde.team)), karte[1]
    if z.phase == zs.WECHSEL and w.random() < (0.1 if len(z.aktive_teams()) > 2 else 0.03):
        return "verlassen", w.choice(z.mitglieder(z.naechstes_team)), {}
    if z.phase == zs.ANFAHRT and w.random() < 0.3:
        return "hier_absetzen", w.choice(z.mitglieder(z.runde.team)), {"ort": w.choice([HIER, DORT])}
    if z.runde and z.runde.zuruecknehmen_bis() and w.random() < 0.15:
        return "absetzen_zuruecknehmen", w.choice(z.mitglieder(z.runde.team)), {}
    # Without the rule nobody rides; left out, so that the other games stay as they were
    fahrt = {"hier_absetzen", "absetzen_zuruecknehmen"} if z.regeln.rundenstart == "sofort" else set()
    art, wer = w.choice([(a, wer) for a, wer in aktionsarten().items() if a not in fahrt])
    if art in SELTEN and w.random() < 0.97:
        art, wer = "standort", "team"
    leute = [*z.spieler, f"n{w.randrange(5)}"]
    spieler = None if wer == "system" else z.gastgeber if wer == "gastgeber" else w.choice(leute)
    if wer == "verstecker" and z.runde and w.random() < 0.8:
        spieler = w.choice(z.mitglieder(z.runde.team))
    if art == "standort" and z.runde and w.random() < 0.8:
        spieler = z.teams[w.choice(z.aktive_teams())].ortungshandy
    teams = [*z.teams, "gibtsnicht"]
    offen = list(z.runde.fragen) if z.runde else []
    hand = z.runde.hand if z.runde else []
    neue_regeln = regeln(
        w.choice(["klein", "gross"]),
        handkarten=w.randint(1, 6),
        durchgaenge=w.randint(1, 3),
        rundenstart=z.regeln.rundenstart,
    ).als_json()
    daten = {
        "team": w.choice([*teams, None]) if art == "beitreten" else f"t{w.randrange(8)}",
        "name": f"N{w.randrange(8)}",
        "farbe": w.choice(FARBEN),
        "symbol": "stern",
        "spieler": w.choice(leute),
        "da": w.random() < 0.3,
        "bereit": w.random() < 0.5,
        "fehlt": w.choice([[], ["standort"]]),
        "drin": w.random() < 0.5,
        "regeln": neue_regeln,
        "antwort": FOTO if offen and w.random() < 0.7 else None,
        "fuer": w.choice(offen or teams),
        "von": w.choice(teams),
        "gefunden": w.random() < 0.5,
        "karte": w.choice(hand or ["veto-1"]),
        "karten": w.sample(hand, min(len(hand), w.randrange(3))),
        "nr": w.randrange(1, 9),
        "ohne": w.random() < 0.3,
        "foto": FOTO,
        "von_team": w.choice(teams) if wer == "system" else None,
        "ort": w.choice([HIER, DORT, None]),
        "akku": w.choice([None, 80, 9]),
        "vor": w.choice([0, 0, 0, 5, 400, -30]),
    }
    if art == "antwort_senden":
        del daten["nr"]
    if art == "frage_stellen":
        daten |= {"art": w.choice(["radar", "thermometer", "foto"])}
        daten = {k: daten[k] for k in ("art", "ort", "vor")}
    return art, spieler, daten


def _karten(w, r, teams):
    """Something sensible with cards: action, data and who does it, if it is not the hiders."""
    moeglich = [("karten_waehlen", x) for x in r.ziehungen.values()]
    moeglich += [("karte_spielen", k) for k in r.hand if not k.startswith("zeit")]
    moeglich += [("fluch", f) for f in r.flueche.values()]
    if not moeglich:
        return None
    was, x = w.choice(moeglich)
    if was == "karten_waehlen":
        behalten = w.sample(x.karten, w.randint(0, x.behalten))
        weg = w.sample(r.hand, min(len(r.hand), w.choice([0, len(behalten)])))
        return was, {"nr": x.nr, "karten": behalten, "abwerfen": weg}
    if was == "karte_spielen":
        andere = [k for k in r.hand if k != x]
        fuer = w.choice(list(r.fragen) or [t for t in teams if t != r.team])
        return was, {"karte": x, "fuer": fuer, "karten": w.sample(andere, min(len(andere), 1))}
    if x.bis is None and w.random() < 0.7:
        return "fluch_loesen", {"nr": x.nr, "foto": FOTO}, x.fuer
    if x.treppen and w.random() < 0.5:
        return "treppen_waehlen", {"ohne": True}, x.fuer
    return "fluch_aufheben", {"nr": x.nr}


def ein_lauf(seed, gelungen):
    """Every sixth game with rides (S-165)."""
    w = random.Random(seed)
    werte = {"groesse": w.choice(["klein", "gross"]), "versteckzeit_min": w.choice([5, 60])}
    if seed % 6 == 5:
        werte["rundenstart"] = "absetzen"
    modus = w.choice(["klassisch", "versus"])
    start = START + timedelta(hours=w.randrange(6))
    p = Partie("abcd"[: w.randint(3, 4)], modus, start=start, durchgaenge=w.choice([1, 1, 2, 3]), **werte)
    p.spiel.ortung_ueberwachen, p.spiel.zufall = w.random() < 0.25, random.Random(seed)
    for _ in range(SCHRITTE):
        if w.random() < 0.4:
            p.warte(seconds=w.choice([1, 30, 60, 121, 300, 900, 900, 5400 if w.random() < 0.3 else 60]))
        r = p.z.runde
        if (
            seed % 5 == 0 and r and r.offene_funde() and w.random() < 0.1
        ):  # else hardly a game ends with an open claim
            p.warte(hours=12)
            r = p.z.runde
        platz = p.z.phase in zs.SUCHPHASEN and p.z.laeuft() and len(r.hand) < p.z.regeln.handkarten
        if platz and w.random() < 0.1:  # rare cards as often as the others
            selten = w.choice(["umzug", "wuerfel", "veto", "doppelt", "tausch", "tasche", "treppenfluch"])
            p.gib(*[k for k in r.stapel if k.startswith(selten)][:1])
        art, spieler, daten = zufaellige_aktion(w, p)
        p.warte(seconds=0)
        vorher, seq = deepcopy(p.z), p.z.seq
        try:
            p.tue(art, spieler, **daten)
            gelungen[art] += 1
            # Phones stay where they are: the zone needs two locations in a row that agree (S-54)
            if art == "standort" and p.z.im_spiel():
                p.warte(seconds=1)
                vorher, seq = deepcopy(p.z), p.z.seq
                p.tue(art, spieler, **daten)
        except Abgelehnt:
            assert (p.z, p.z.seq) == (vorher, seq), art
        if w.random() < 0.05:
            assert p.neu_aufgebaut() == p.z
        if p.z.phase == zs.ENDE:
            break
    p.warte(days=30)
    return p


def test_random_sequences():
    gelungen, arten, enden, runden = Counter(), Counter(), Counter(), Counter()
    for seed in range(LAEUFE):
        p = ein_lauf(seed, gelungen)
        assert p.neu_aufgebaut() == p.z, seed
        # Also through JSON, as in the database
        durch_json = [
            replace(e, daten=json.loads(json.dumps(e.daten)), ort=e.ort and json.loads(json.dumps(e.ort)))
            for e in p.verlauf
        ]
        assert type(p.spiel).aus_verlauf(durch_json).z == p.z, seed
        assert not any(hat_ort(e.daten) for e in p.verlauf)
        zeiten = [e.empfangen for e in p.verlauf]
        assert zeiten == sorted(zeiten)
        for r in p.z.runden:
            assert r["versteckt_s"] >= 0 and r["gestanden_s"] >= 0
            assert (r["ende"] == "gefunden") == bool(r["finder"])
        arten.update(e.art for e in p.verlauf)
        enden[p.z.ende_grund] += 1
        runden[min(3, len(p.z.runden))] += 1
    # The random games really reach everything
    assert set(aktionsarten()) - set(gelungen) == set()
    assert set(zs.ereignisarten()) - set(arten) == set()
    assert runden[3] >= 10  # enough games with three rounds or more
    assert {"zeit", "alle_dran", "abgebrochen", "zu_wenige_teams"} <= set(enden)


@pytest.mark.parametrize("seed", range(20))
def test_rebuilt_after_places_were_deleted(seed):
    """A player deletes the own ways: phases, clocks and results stay the same."""
    p = ein_lauf(seed, Counter())
    ohne = type(p.spiel).aus_verlauf(replace(e, ort=None) for e in p.verlauf).z
    assert (ohne.phase, ohne.runden, ohne.spielzeit()) == (p.z.phase, p.z.runden, p.z.spielzeit())
