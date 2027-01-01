"""What a simulated player does next.

It knows only what a phone in its place would know: the filtered view, the questions it may ask, the game area
and the areas ruled out for its team. It neither reads nor changes the game itself; `betrieb.py` hands its
moves in like those of a phone.
"""

from __future__ import annotations

import math
import random
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any

from schnapp.geo.kugel import Ort, entfernung_m
from schnapp.karte.flaeche import ERDRADIUS
from schnapp.spiel import karten
from schnapp.spiel import zustand as zs

TEMPO_M_S = 1.4  # on foot
GENAU_M = 8  # accuracy of the simulated phone
AM_ZIEL_M = 5
LAENGSTER_SCHRITT = timedelta(minutes=2)  # after a break nobody has walked on unseen
UMHER_M = 25  # strolling while there is nothing to do
VERSUCHE = 60


@dataclass(frozen=True)
class Zug:
    """An action as a phone sends it; `foto`: a picture for this question or curse instead."""

    was: str
    daten: dict[str, Any] = field(default_factory=dict)
    ort: Ort | None = None
    foto: bool = False


@dataclass(frozen=True)
class Umfeld:
    sicht: dict[str, Any]
    jetzt: datetime  # by the clock of the game
    im_gebiet: Callable[[Ort], bool]
    fragen: list[dict[str, Any]]  # the catalogue for the own team
    moeglich: Callable[[Ort], bool]  # not ruled out by the answers so far
    stellen: list[Ort] = field(default_factory=list)  # one place in each part that is left


def verschoben(ort: Ort, richtung: float, weg_m: float) -> Ort:
    """`richtung` in radians, clockwise from the north; for the short ways of a walk."""
    lat = ort["lat"] + math.degrees(weg_m * math.cos(richtung) / ERDRADIUS)
    lon = ort["lon"] + math.degrees(
        weg_m * math.sin(richtung) / (ERDRADIUS * math.cos(math.radians(ort["lat"])))
    )
    return {"lat": lat, "lon": lon}


def richtung(von: Ort, nach: Ort) -> float:
    ost = (nach["lon"] - von["lon"]) * math.cos(math.radians(von["lat"]))
    return math.atan2(ost, nach["lat"] - von["lat"])


def spielzeit_s(sicht: dict[str, Any], jetzt: datetime) -> float:
    uhr = sicht["spieluhr"]
    if uhr["seit"] is None:
        return uhr["stand_s"]
    return uhr["stand_s"] + max(0.0, (jetzt - datetime.fromisoformat(uhr["seit"])).total_seconds())


class Mitspieler:
    """One simulated player in one game. What it remembers here is only its way and its patience: after a
    restart of the server it goes on from the last place its team has sent."""

    def __init__(self, konto: str, zufall: random.Random | None = None):
        self.konto = konto
        self.zufall = zufall or random.Random()  # noqa: S311  (no secret)
        self.ort: Ort | None = None
        self.ziel: Ort | None = None
        self._bewegt: datetime | None = None
        self._runde: tuple[int, int] | None = None  # number and zones given away: a new place to hide
        self._aufgebrochen = False  # to a place to hide
        self._geduld: dict[tuple, datetime] = {}
        self._nicht: set[str] = set()  # cards the game has refused in this round

    def schritt(self, u: Umfeld) -> list[Zug]:
        s = u.sicht
        self.team = s["spieler"].get(self.konto, {}).get("team")
        if self.team is None or s["phase"] in (zs.LOBBY, zs.ENDE):
            return []
        if s["notfall"] is not None:
            return self._notfall(u)
        r = s["runde"]
        if self.ort is None:
            eigener = s["orte"].get(self.team)
            self.ort = (eigener and eigener["ort"]) or (r and r["startpunkt"])
        kennung = r and (r["nr"], len(r["alte_zonen"]))
        if kennung != self._runde:
            self._runde, self.ziel, self._aufgebrochen = kennung, None, False
            self._geduld.clear()
            self._nicht.clear()
        if self.ort is None or set(s["stopps"]) - {"unterbrochen"}:
            self._bewegt = u.jetzt
            return self._streit(u) if s["stopps"] == [zs.STREIT] else []
        versteckt = r is not None and r["team"] == self.team
        if r is not None:
            self._wohin(u, r, versteckt)
        self._gehen(u)
        zuege = [self._standort()] if (s["ortung"] or {}).get("handy") == self.konto else []
        if r is None or not zuege:  # only the one whose phone locates the team acts for it
            return zuege
        return zuege + (self._verstecker(u, r) if versteckt else self._sucher(u, r))

    def abgelehnt(self, zug: Zug) -> None:
        if zug.was == "karte_spielen":
            self._nicht.add(zug.daten["karte"])

    # --- time and ways ---

    def _reif(self, u: Umfeld, was: tuple, von_s: float, bis_s: float) -> bool:
        """Nobody reacts at once: true some time after it was asked for the first time."""
        if was not in self._geduld:
            self._geduld[was] = u.jetzt + timedelta(seconds=self.zufall.uniform(von_s, bis_s))
        return u.jetzt >= self._geduld[was]

    def _standort(self) -> Zug:
        return Zug("standort", {"akku": 80, "laedt": False}, self._hier())

    def _hier(self) -> Ort:
        return {"lat": self.ort["lat"], "lon": self.ort["lon"], "genauigkeit_m": GENAU_M}

    def _gehen(self, u: Umfeld) -> None:
        dauer = min(u.jetzt - (self._bewegt or u.jetzt), LAENGSTER_SCHRITT)
        self._bewegt = u.jetzt
        if self.ziel is None or dauer <= timedelta():
            return
        rest = entfernung_m(self.ort, self.ziel)
        weg = min(rest, TEMPO_M_S * self.zufall.uniform(0.8, 1.1) * dauer.total_seconds())
        if rest - weg < AM_ZIEL_M:
            self.ort, self.ziel = self.ziel, None
            return
        # Not along a ruler; the closer, the straighter
        schraeg = self.zufall.uniform(-0.5, 0.5) if rest > 4 * weg else 0
        neu = verschoben(self.ort, richtung(self.ort, self.ziel) + schraeg, weg)
        if not u.im_gebiet(neu):
            neu = verschoben(self.ort, richtung(self.ort, self.ziel), weg)
        self.ort = neu

    def _punkt(self, um: Ort, von_m: float, bis_m: float, gut: Callable[[Ort], bool]) -> Ort | None:
        """Some place at this distance; evenly over the ring, not crowded in its middle."""
        for _ in range(VERSUCHE):
            weg = math.sqrt(self.zufall.uniform(von_m**2, bis_m**2))
            ort = verschoben(um, self.zufall.uniform(0, 2 * math.pi), weg)
            if gut(ort):
                return ort
        return None

    def _wohin(self, u: Umfeld, r: dict[str, Any], versteckt: bool) -> None:
        phase, zone = u.sicht["phase"], u.sicht["regeln"]["zonenradius_m"]
        if versteckt:
            if phase == zs.VERSTECKEN and r["mitte"] is None:
                if not self._aufgebrochen and self._reif(u, ("los",), 0, 20):
                    self._aufgebrochen = True
                    rest = r["versteck_ende_s"] - spielzeit_s(u.sicht, u.jetzt)
                    weit = max(zone / 2, TEMPO_M_S * rest * 0.75)
                    self.ziel = self._punkt(self.ort, weit / 2, weit, u.im_gebiet)
            elif phase == zs.ENDPHASE:
                self.ziel = None  # stays where it is (S-150)
            elif self.ziel is None and self._reif(u, ("bummeln", int(self.ort["lat"] * 1e5)), 120, 600):
                nah = lambda o: u.im_gebiet(o) and entfernung_m(o, r["mitte"]) < zone / 3  # noqa: E731
                self.ziel = self._punkt(self.ort, 0, UMHER_M, nah) if r["mitte"] else None
        elif phase == zs.VERSTECKEN:
            if self.ziel is None and self._reif(u, ("warten", int(self.ort["lat"] * 1e5)), 60, 180):
                self.ziel = self._punkt(r["startpunkt"] or self.ort, 0, UMHER_M, u.im_gebiet)
        elif phase == zs.ENDPHASE:
            # Looks around right here instead of walking out of the zone again
            if self.ziel is None or entfernung_m(self.ort, self.ziel) > UMHER_M:
                self.ziel = self._punkt(self.ort, 0, UMHER_M, u.im_gebiet)
        elif phase == zs.SUCHEN and (self.ziel is None or not u.moeglich(self.ziel)):
            self.ziel = self._suchziel(u)

    def _suchziel(self, u: Umfeld) -> Ort | None:
        """The nearest of a few places where the centre can still be."""
        gut = lambda o: u.im_gebiet(o) and u.moeglich(o)  # noqa: E731
        orte = [self._punkt(self.ort, 100, weit, gut) for weit in (400, 900, 1800, 3600)]
        orte = [o for o in orte if o is not None] or u.stellen  # too little is left to hit it by chance
        return min(orte, key=lambda o: entfernung_m(self.ort, o), default=None)

    # --- hiding ---

    def _verstecker(self, u: Umfeld, r: dict[str, Any]) -> list[Zug]:
        phase = u.sicht["phase"]
        if phase == zs.VERSTECKEN:
            knapp = r["versteck_ende_s"] - spielzeit_s(u.sicht, u.jetzt) < 60
            da = self._aufgebrochen and self.ziel is None
            if r["mitte"] is None and (da or knapp) and u.im_gebiet(self.ort):
                self.ziel = None
                return [Zug("hier_verstecken", ort=self._hier())]
            return []
        offen = {t: f for t, f in r["funde"].items() if f["stand"] != "bestaetigt"}
        if offen:
            return self._funde(u, r, offen)
        if phase not in zs.SUCHPHASEN:
            return []
        for ziehung in r["ziehungen"]:
            if self._reif(u, ("ziehung", ziehung["nr"]), 20, 60):
                return [self._waehlen(r, ziehung)]
        for team, f in r["fragen"].items():
            if f["foto"]:
                if self._reif(u, ("frage", f["nr"]), 40, 100):
                    return [Zug("antwort_senden", {"fuer": team, "runde": r["nr"], "nr": f["nr"]}, foto=True)]
            elif self._reif(u, ("frage", f["nr"]), 60, 400):
                return [Zug("antwort_senden", {"fuer": team})]
        if r["hand"] and self._reif(u, ("spielen", len(r["hand"]), len(self._nicht)), 60, 240):
            return self._spielen(r)
        return []

    def _funde(self, u: Umfeld, r: dict[str, Any], offen: dict[str, Any]) -> list[Zug]:
        """Whoever stands in the zone has found them; it has no eyes to see more."""
        for team, fund in offen.items():
            ort = u.sicht["orte"].get(team)
            nah = team in r["sucher_in_zone"] or (
                ort is not None
                and r["mitte"] is not None
                and entfernung_m(ort["ort"], r["mitte"]) <= u.sicht["regeln"]["zonenradius_m"]
            )
            if self._reif(u, ("fund", team, fund["eingang_s"]), 15, 40):
                if nah:
                    return [Zug("fund_bestaetigen", {"von": team})]
                if fund["stand"] == "offen":
                    return [Zug("fund_bestreiten", {"von": team})]
        return []

    @staticmethod
    def _wert(name: str) -> int:
        """What it keeps first."""
        k = karten.karte(name)
        if k is None:
            return 0
        if k.sorte == karten.ZEIT:
            return k.bonus_min
        return {"veto": 11, "doppelt": 12, "tasche": 13, "tausch": 6, "wuerfel": 6, "umzug": 4}.get(k.art, 9)

    def _waehlen(self, r: dict[str, Any], ziehung: dict[str, Any]) -> Zug:
        nehmen = sorted(ziehung["karten"], key=self._wert, reverse=True)[: ziehung["behalten"]]
        bleibt = sorted([*r["hand"], *nehmen], key=self._wert, reverse=True)[: r["handlimit"]]
        return Zug(
            "karten_waehlen",
            {
                "nr": ziehung["nr"],
                "karten": [k for k in nehmen if k in bleibt],
                "abwerfen": [k for k in r["hand"] if k not in bleibt],
            },
        )

    def _spielen(self, r: dict[str, Any]) -> list[Zug]:
        """One card; a time bonus stays on the hand."""
        zeit = [k for k in r["hand"] if (art := karten.karte(k)) and art.sorte == karten.ZEIT]
        for name in r["hand"]:
            k = karten.karte(name)
            if k is None or name in self._nicht or name in zeit:
                continue
            daten: dict[str, Any] = {"karte": name}
            if k.braucht == "frage":
                if not r["fragen"]:
                    continue
                fuer, frage = self.zufall.choice(list(r["fragen"].items()))
                daten |= {"fuer": fuer, "nr": frage["nr"]}
            elif k.art == "doppelt":
                if not zeit:
                    continue
                daten["karten"] = [max(zeit, key=self._wert)]
            elif k.art == "tausch":
                schwach = [x for x in r["hand"] if x != name and self._wert(x) <= 5]
                if not schwach:
                    continue
                daten["karten"] = schwach[: karten.TAUSCH_HOECHSTENS]
            elif k.art == "umzug" and (zeit or self.zufall.random() < 0.7):
                continue  # all cards are gone: only when there is little to lose
            return [Zug("karte_spielen", daten)]
        return []

    # --- seeking ---

    def _sucher(self, u: Umfeld, r: dict[str, Any]) -> list[Zug]:
        phase = u.sicht["phase"]
        for fluch in r["flueche"]:
            if fluch["bis_s"] is None and self._reif(u, ("fluch", fluch["nr"]), 120, 300):
                return [Zug("fluch_loesen", {"runde": r["nr"], "nr": fluch["nr"]}, foto=True)]
        if phase not in zs.SUCHPHASEN or self.team in r["funde"]:
            return []
        if phase == zs.ENDPHASE and self._reif(u, ("suchen", self._versuche()), 150, 360):
            return [Zug("fund_melden")]
        if self.team in r["fragen"] or phase == zs.ENDPHASE:
            return []
        if self._reif(u, ("fragen", len(r["antworten"]), len(self._nicht)), 45, 200):
            del self._geduld[("fragen", len(r["antworten"]), len(self._nicht))]  # refused: again later
            return self._fragen(u, r)
        return []

    def _versuche(self) -> int:
        return sum(k[0] == "zurueck" for k in self._geduld)

    def _fragen(self, u: Umfeld, r: dict[str, Any]) -> list[Zug]:
        start = r["thermometer"].get(self.team)
        weg = entfernung_m(start, self.ort) if start else 0
        moeglich: dict[str, list[dict[str, Any]]] = {}
        for art in u.fragen:
            for v in art["varianten"]:
                # The timetables belong to somebody else: they are not asked for a simulated player
                if v["grund"] is None and art["art"] != "reichweite" and v["faktor"] <= 2:
                    if art["art"] == "thermometer" and v["parameter"]["strecke_m"] > weg:
                        continue
                    moeglich.setdefault(art["art"], []).append(v["parameter"])
        if not start and self.zufall.random() < 0.25:
            return [Zug("thermometer_beginnen", ort=self._hier())]
        if not moeglich:
            return []
        gewicht = {"radar": 4, "thermometer": 6, "foto": 1}
        arten = list(moeglich)
        art = self.zufall.choices(arten, [gewicht.get(a, 2) for a in arten])[0]
        parameter = self.zufall.choice(moeglich[art])
        return [Zug("frage_stellen", {"art": art, "parameter": parameter}, self._hier())]

    # --- everybody ---

    def _streit(self, u: Umfeld) -> list[Zug]:
        """The clock stands because the hiders object: the seekers give in, the hiders look once more."""
        r = u.sicht["runde"]
        if (u.sicht["ortung"] or {}).get("handy") != self.konto or r is None:
            return []
        if r["team"] == self.team:
            return self._funde(u, r, {t: f for t, f in r["funde"].items() if f["stand"] != "bestaetigt"})
        fund = r["funde"].get(self.team)
        if fund and fund["stand"] == "streit" and self._reif(u, ("zurueck", fund["eingang_s"]), 60, 150):
            return [Zug("fund_zurueckziehen")]
        return []

    def _notfall(self, u: Umfeld) -> list[Zug]:
        """Shows where it is and joins whatever the people have chosen."""
        self._bewegt = u.jetzt
        n, zuege = u.sicht["notfall"], []
        if self.konto not in n["orte"] and self.ort is not None:
            zuege.append(Zug("notfall_standort", ort=self._hier()))
        andere = {wie for team, wie in n["wahl"].items() if team != self.team}
        if len(andere) == 1 and n["wahl"].get(self.team) not in andere:
            zuege.append(Zug("notfall_zustimmen", {"wie": andere.pop()}))
        return zuege
