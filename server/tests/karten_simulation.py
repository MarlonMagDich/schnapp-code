"""Balance of the deck: simulated rounds on the real engine (S-144). Not a test, prints a table.

cd code/server && uv run python tests/karten_simulation.py [rounds per row]

The model is rough: every team asks after a random break, and is done after enough answers. The hiders take
time bonuses first and play everything else when it fits. It compares settings, it does not predict a game.
"""

from __future__ import annotations

import random
import statistics
import sys
from collections import Counter
from concurrent.futures import ProcessPoolExecutor

from spielhilfe import DORT, FOTO, HIER, Partie

from schnapp.spiel import karten
from schnapp.spiel import zustand as zs

# name: teams, mode, rules, minutes between two questions of a team, answers needed to find
FAELLE = {
    "klein, 1 sucht": ("ab", "klassisch", {}, 10, 9),
    "klein, 4 suchen": ("abcde", "klassisch", {}, 10, 9),
    "Versus, 2 suchen": ("abc", "versus", {}, 10, 9),
    "Versus, 3 suchen": ("abcd", "versus", {}, 10, 9),
    "Versus, 4 suchen": ("abcde", "versus", {}, 10, 9),
    "sehr klein": (
        "ab",
        "klassisch",
        {"versteckzeit_min": 10, "antwortzeit_min": 3, "dauer_stunden": 2},
        5,
        7,
    ),
    "groß": ("ab", "klassisch", {"groesse": "gross", "versteckzeit_min": 180}, 30, 14),
}
GENAU = HIER | {"genauigkeit_m": 5}


def wert(name):
    """What the hiders keep first."""
    k = karten.karte(name)
    if k.sorte == karten.ZEIT:
        return k.bonus_min
    return {"veto": 11, "doppelt": 12, "tasche": 13, "tausch": 6, "wuerfel": 6, "umzug": 4}.get(k.art, 9)


def spielen(p, w, gespielt):
    r = p.z.runde
    for ziehung in list(r.ziehungen.values()):
        nehmen = sorted(ziehung.karten, key=wert, reverse=True)[: ziehung.behalten]
        zusammen = sorted([*r.hand, *nehmen], key=wert, reverse=True)
        bleibt = zusammen[: p.spiel.handlimit()]
        daten = {
            "karten": [k for k in nehmen if k in bleibt],
            "abwerfen": [k for k in r.hand if k not in bleibt],
        }
        p.tue("karten_waehlen", "a1", nr=ziehung.nr, **daten)
    for name in list(r.hand):
        k, r = karten.karte(name), p.z.runde
        if name not in r.hand or k.sorte == karten.ZEIT or p.z.phase not in zs.SUCHPHASEN:
            continue
        daten, zeit = {"karte": name}, [x for x in r.hand if karten.karte(x).bonus_min]
        if k.braucht == "frage":
            if not r.fragen:
                continue
            daten["fuer"] = w.choice(list(r.fragen))
        elif k.art == "doppelt":
            if not zeit:
                continue
            daten["karten"] = [max(zeit, key=wert)]
        elif k.art == "tausch":
            schwach = [x for x in r.hand if x != name and wert(x) <= 5]
            if not schwach:
                continue
            daten["karten"] = schwach[: karten.TAUSCH_HOECHSTENS]
        elif k.art == "umzug":
            if zeit or w.random() < 0.7:  # all cards are gone: only when there is little to lose
                continue
        elif k.sorte == karten.FLUCH:
            daten["fuer"] = w.choice([t for t in p.z.aktive_teams() if t != "a"])
        p.tue("karte_spielen", "a1", **daten)
        gespielt[k.art] += 1


def runde(seed, fall):
    teams, modus, regeln, pause, noetig = FAELLE[fall]
    w = random.Random(seed)
    p = Partie(teams, modus, nachtruhe=None, **regeln).suchen()
    p.spiel.zufall = random.Random(seed)
    sucher = [t for t in teams if t != "a"]
    # Klassisch: all teams together ask and learn as one, only a little faster
    abstand = pause * (len(sucher) / (1 + 0.15 * (len(sucher) - 1)) if modus == "klassisch" else 1)
    bereit = {t: w.expovariate(1 / abstand) for t in sucher}
    wissen, fluchzeit, gespielt, zahl = Counter(), 0, Counter(), 0
    while p.z.phase != zs.WECHSEL and p.z.phase != zs.ENDE:
        p.warte(minutes=1)
        r = p.z.runde
        if r is None:
            break
        if p.z.phase == zs.VERSTECKEN:
            if not r.mitte_gesetzt:
                p.tue("hier_verstecken", "a1", ort=DORT)
            wissen.clear()  # the old answers are worth nothing
            continue
        spielen(p, w, gespielt)
        fluchzeit += sum(r.fluch_sperrt(t) is not None for t in sucher)
        for t in sucher:
            for f in [f for f in r.flueche.values() if f.fuer == t and f.bis is None]:
                if w.random() < 1 / 8:  # about 8 minutes until the photo is there
                    p.tue("fluch_loesen", f"{t}1", nr=f.nr, foto=FOTO)
            bereit[t] -= 1
            if p.z.phase in zs.SUCHPHASEN and bereit[t] <= 0 and t not in r.fragen and not r.fluch_sperrt(t):
                art = w.choice(["radar", "radar", "foto"])
                varianten = next(k for k in p.spiel.fragenkatalog(t) if k["art"] == art)["varianten"]
                p.tue(
                    "frage_stellen", f"{t}1", art=art, parameter=w.choice(varianten)["parameter"], ort=GENAU
                )
                bereit[t] = w.expovariate(1 / abstand)
        for t, f in list(r.fragen.items()):
            if f.daten["foto"] and w.random() < 0.3 and p.z.phase in zs.SUCHPHASEN:
                p.tue("antwort_senden", "a1", fuer=t, antwort=FOTO)
        gueltig = [a for a in r.antworten if a.gueltig and a.antwort is not None]
        zahl = max(zahl, len(gueltig))
        wissen = Counter(a.team for a in gueltig)
        stand = sum(wissen.values()) if modus == "klassisch" else max(wissen.values(), default=0)
        if stand >= noetig and w.random() < 1 / 10:  # then about 10 minutes until they stand there
            p.finden(w.choice([t for t in sucher if modus == "klassisch" or wissen[t] == stand]))
            p.warte(minutes=2)
    e = p.z.runden[0]
    return {
        "versteckt": e["versteckt_s"] / 60,
        "bonus": e["zeitbonus_min"],
        "fragen": zahl,
        "gespielt": sum(gespielt.values()),
        "umzug": gespielt["umzug"],
        "sperre": fluchzeit / len(sucher),
    }


def block(auftrag):
    fall, ab, bis = auftrag
    return [runde(s, fall) for s in range(ab, bis)]


def simulieren(fall, runden, abbildung=map):
    teile = [(fall, i, min(i + 25, runden)) for i in range(0, runden, 25)]
    return [r for teil in abbildung(block, teile) for r in teil]


if __name__ == "__main__":
    zahl = int(sys.argv[1]) if len(sys.argv) > 1 else 150
    print(f"{zahl} rounds each; minutes: hidden, time bonus (median, 90 %), share, blocked per team")
    with ProcessPoolExecutor(3) as rechner:
        for fall in FAELLE:
            alle = simulieren(fall, zahl, rechner.map)
            m = {k: statistics.mean(r[k] for r in alle) for k in alle[0]}
            boni = sorted(r["bonus"] for r in alle)
            print(
                f"{fall:18} hidden {m['versteckt']:5.0f}  bonus {m['bonus']:4.0f} ({boni[len(boni) // 2]}, "
                f"{boni[int(len(boni) * 0.9)]})  share {m['bonus'] / (m['bonus'] + m['versteckt']):4.0%}  "
                f"blocked {m['sperre']:3.0f}  answers {m['fragen']:4.1f}  played {m['gespielt']:4.1f}  "
                f"moves {m['umzug']:4.2f}"
            )
