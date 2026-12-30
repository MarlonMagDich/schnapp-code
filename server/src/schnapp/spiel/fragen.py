"""The questions of the seekers: what may be asked, the answer and the area it rules out (S-100 to S-119).

A question is a class behind the interface `Frage`; a new one registers itself. Two things are kept apart:
- `antwort` is the only place that gets the centre of the zone. It never sees a location of the hiders.
- `ausgeschlossen` works only with what the asking team knows anyway: its own locations, the places on the map
  and the answer. So a ruled-out area cannot give away more than the answer itself.
"""

from __future__ import annotations

import math
from collections.abc import Callable, Iterator, Mapping, Sequence
from dataclasses import dataclass
from typing import Any, ClassVar

import numpy as np
from shapely.geometry.base import BaseGeometry

from schnapp.geo.ebene import Ebene, vereinigt
from schnapp.geo.kugel import entfernung_m, entfernungen_m
from schnapp.reichweite.erreichbar import Erreichbar
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.zustand import Ort

RAND_M = 10  # added to every border: rounding, and lines that are not quite straight on the map
OHNE_ANGABE_M = 100  # accuracy of a location whose phone does not name one
UNGENAU_M = 1000  # with a worse location nothing can be asked
GLEICHER_ORT_M = 300  # the same name this close is one place, mapped twice

RADIEN = (100, 250, 500, 1000, 2000, 5000, 10_000, 25_000, 50_000, 100_000, 250_000, 500_000)
STRECKEN = (100, 500, 2000, 5000, 15_000, 75_000)
REICHWEITEN = (2000, 10_000, 25_000)
ORTSARTEN = {
    "museum": "Museum",
    "kino": "Kino",
    "bibliothek": "Bibliothek",
    "krankenhaus": "Krankenhaus",
    "park": "Park",
    "zoo": "Zoo",
    "aquarium": "Aquarium",
    "freizeitpark": "Freizeitpark",
    "schloss": "Schloss oder Burg",
    "aussichtspunkt": "Aussichtspunkt",
    "golfplatz": "Golfplatz",
    "berg": "Berg",
    "flughafen": "Flughafen",
}
# Possible everywhere, harmless and without people
MOTIVE = {
    "himmel": "Der Himmel direkt über euch",
    "boden": "Der Boden direkt vor euren Füßen",
    "baum": "Der nächste Baum oder Strauch",
    "gebaeude": "Das höchste Gebäude, das ihr seht",
    "weg": "Die nächste Straße oder der nächste Weg",
    "aussicht": "Die Aussicht geradeaus",
}

Parameter = Mapping[str, Any]


class Orte:
    """Places of one kind in the game area. `nr` is the position in the stored list and never changes."""

    def __init__(self, orte: Sequence[tuple[int, str, float, float]] = ()):
        """`orte`: number, name, longitude, latitude."""
        behalten: list[tuple[int, str, float, float]] = []
        gleiche: dict[str, list[Ort]] = {}
        for nr, name, lon, lat in orte:
            ort, andere = {"lon": lon, "lat": lat}, gleiche.setdefault(name, [])
            if all(entfernung_m(ort, a) > GLEICHER_ORT_M for a in andere):
                andere.append(ort)
                behalten.append((nr, name, lon, lat))
        self.nr = [o[0] for o in behalten]
        self.namen = [o[1] for o in behalten]
        self.punkte = np.array([o[2:] for o in behalten], dtype=float).reshape(-1, 2)

    def __len__(self) -> int:
        return len(self.nr)

    def ort(self, stelle: int) -> Ort:
        lon, lat = self.punkte[stelle]
        return {"lon": float(lon), "lat": float(lat)}

    def naechster(self, ort: Ort) -> tuple[int, float]:
        """Position and distance; of two equally far ones always the same."""
        abstaende = entfernungen_m(ort, self.punkte)
        stelle = int(abstaende.argmin())
        return stelle, float(abstaende[stelle])

    def umkreis(self, ort: Ort, radius_m: float) -> Orte:
        teil = Orte()
        drin = np.flatnonzero(entfernungen_m(ort, self.punkte) <= radius_m)
        teil.nr, teil.namen = [self.nr[i] for i in drin], [self.namen[i] for i in drin]
        teil.punkte = self.punkte[drin]
        return teil


@dataclass(frozen=True)
class Lage:
    """What a question depends on besides its parameters. All of it is known to the seekers."""

    groesse: str
    flaeche_m2: float | None = None
    orte: Callable[[str], Orte] = lambda art: Orte()
    orte_grund: str | None = None  # error code while the places are not there
    start: Ort | None = None  # of the thermometer
    reichweite: Erreichbar | None = None  # what the hiders could reach, once the timetables were read
    reichweite_grund: str | None = None  # error code if that is not possible in this round

    @property
    def durchmesser_m(self) -> float:
        return math.inf if self.flaeche_m2 is None else 2 * math.sqrt(self.flaeche_m2 / math.pi)


def _ungenau_m(ort: Ort) -> float:
    genau = ort.get("genauigkeit_m")
    return OHNE_ANGABE_M if genau is None else genau


def _stufen(werte: Sequence[int], bis_m: float) -> list[int]:
    """The two smallest are always there."""
    return [w for i, w in enumerate(werte) if i < 2 or w <= bis_m]


class Frage:
    """Interface. `ziehen` and `behalten`: cards for the hiders (S-102)."""

    art: ClassVar[str]
    titel: ClassVar[str]
    ziehen: ClassVar[int]
    behalten: ClassVar[int]
    foto: ClassVar[bool] = False
    einmal: ClassVar[bool] = False  # only once per round
    sofort: ClassVar[bool] = False  # answered at once, there is nothing the hiders could do
    mit_ort: ClassVar[bool] = True  # the area depends on where it was asked
    # Error codes that only the location sent with the question decides; `varianten` cannot know them
    vorbehalt: ClassVar[tuple[str, ...]] = ("ort_ungenau",)

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        """Every choice of parameters, with the error code if it is not possible right now, wherever the
        team is. What depends on the place is named in `vorbehalt`."""
        raise NotImplementedError

    def hoechstens_ungenau(self, parameter: Parameter) -> float:
        return UNGENAU_M

    def pruefen(self, lage: Lage, parameter: Parameter) -> None:
        for moeglich, grund in self.varianten(lage):
            if moeglich == parameter:
                if grund:
                    raise Abgelehnt(grund)
                return
        raise Abgelehnt("frage_unbekannt")

    def vorbereiten(self, lage: Lage, parameter: Parameter, ort: Ort | None) -> Ort | None:
        """The place of the question as it is stored, with everything that says where the asking team is."""
        if ort is None:
            raise Abgelehnt("ort_fehlt")
        if _ungenau_m(ort) > self.hoechstens_ungenau(parameter):
            raise Abgelehnt("ort_ungenau")
        return ort

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> Any:
        """None: the hiders deliver it."""
        raise NotImplementedError

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort, antwort: Any
    ) -> BaseGeometry | None:
        """Where the centre cannot be. Every inaccuracy makes it smaller, never larger."""
        return None


_FRAGEN: dict[str, Frage] = {}


def anmelden(frage: type[Frage]) -> type[Frage]:
    _FRAGEN[frage.art] = frage()
    return frage


def frage(art: str) -> Frage:
    if art not in _FRAGEN:
        raise Abgelehnt("frage_unbekannt")
    return _FRAGEN[art]


def alle() -> tuple[Frage, ...]:
    return tuple(_FRAGEN.values())


class _MitOrten(Frage):
    mindestens = 1

    def _grund(self, lage: Lage, ortsart: str) -> str | None:
        return lage.orte_grund or ("orte_fehlen" if len(lage.orte(ortsart)) < self.mindestens else None)

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        for ortsart in ORTSARTEN:
            yield {"ortsart": ortsart}, self._grund(lage, ortsart)


@anmelden
class Vergleich(_MitOrten):
    """Is the place nearest to us also the one nearest to your centre?"""

    art, titel, ziehen, behalten = "vergleich", "Vergleich", 3, 1
    mindestens = 2

    def vorbereiten(self, lage: Lage, parameter: Parameter, ort: Ort | None) -> Ort | None:
        ort = super().vorbereiten(lage, parameter, ort)
        orte = lage.orte(parameter["ortsart"])
        stelle, _ = orte.naechster(ort)
        # Named with the question, so an inaccurate location cannot make the answer ambiguous
        return {**ort, "ziel": {"nr": orte.nr[stelle], "name": orte.namen[stelle]}}

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> str:
        orte = lage.orte(parameter["ortsart"])
        return "ja" if orte.nr[orte.naechster(mitte)[0]] == ort["ziel"]["nr"] else "nein"

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort, antwort: Any
    ) -> BaseGeometry | None:
        orte = lage.orte(parameter["ortsart"])
        if "ziel" not in ort or ort["ziel"]["nr"] not in orte.nr:
            return None
        zelle = ebene.zelle(orte.ort(orte.nr.index(ort["ziel"]["nr"])), orte.punkte)
        if antwort == "ja":
            return ebene.ausserhalb(ebene.weiter(zelle, RAND_M))
        return ebene.weiter(zelle, -RAND_M)


@anmelden
class Entfernung(_MitOrten):
    """Is your centre closer to its nearest place of a kind than we are to ours?"""

    art, titel, ziehen, behalten = "entfernung", "Entfernung", 3, 1

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> str:
        orte = lage.orte(parameter["ortsart"])
        return "naeher" if orte.naechster(mitte)[1] < orte.naechster(ort)[1] else "weiter"

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort, antwort: Any
    ) -> BaseGeometry | None:
        orte = lage.orte(parameter["ortsart"])
        if not len(orte):
            return None
        abstand, spiel = orte.naechster(ort)[1], _ungenau_m(ort) + RAND_M
        ecken = 96 if len(orte) <= 100 else 32 if len(orte) <= 400 else 12
        naeher = antwort == "naeher"
        radius = abstand + spiel if naeher else abstand - spiel
        kreise = [ebene.kreis(orte.ort(i), radius, aussen=naeher, ecken=ecken) for i in range(len(orte))]
        return ebene.ausserhalb(vereinigt(kreise)) if naeher else vereinigt(kreise)


@anmelden
class Radar(Frage):
    """Is your centre within this radius around us?"""

    art, titel, ziehen, behalten = "radar", "Radar", 2, 1

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        for radius in _stufen(RADIEN, lage.durchmesser_m):
            yield {"radius_m": radius}, None

    def hoechstens_ungenau(self, parameter: Parameter) -> float:
        return min(UNGENAU_M, parameter["radius_m"] / 2)

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> str:
        return "ja" if entfernung_m(ort, mitte) <= parameter["radius_m"] else "nein"

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort, antwort: Any
    ) -> BaseGeometry | None:
        spiel = _ungenau_m(ort) + RAND_M
        if antwort == "ja":
            return ebene.ausserhalb(ebene.kreis(ort, parameter["radius_m"] + spiel, aussen=True))
        return ebene.kreis(ort, parameter["radius_m"] - spiel, aussen=False)


@anmelden
class Thermometer(Frage):
    """We have moved at least this far. Are we closer to your centre now than at the start?"""

    art, titel, ziehen, behalten = "thermometer", "Thermometer", 2, 1
    vorbehalt = ("ort_ungenau", "thermometer_kurz")

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        grund = None if lage.start else "thermometer_start"
        for strecke in _stufen(STRECKEN, lage.durchmesser_m / 2):
            yield {"strecke_m": strecke}, grund

    def hoechstens_ungenau(self, parameter: Parameter) -> float:
        return min(UNGENAU_M, parameter["strecke_m"] / 4)  # both ends together at most half the distance

    def vorbereiten(self, lage: Lage, parameter: Parameter, ort: Ort | None) -> Ort | None:
        ort = super().vorbereiten(lage, parameter, ort)
        super().vorbereiten(lage, parameter, lage.start)
        if entfernung_m(lage.start, ort) < parameter["strecke_m"]:
            raise Abgelehnt("thermometer_kurz")
        return ort

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> str:
        return "waermer" if entfernung_m(ort, mitte) < entfernung_m(lage.start, mitte) else "kaelter"

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort, antwort: Any
    ) -> BaseGeometry | None:
        if lage.start is None:
            return None
        spiel = _ungenau_m(ort) + _ungenau_m(lage.start) + 2 * RAND_M
        von, nach = (lage.start, ort) if antwort == "waermer" else (ort, lage.start)
        return ebene.naeher_an(von, nach, spiel)


@anmelden
class Tentakel(_MitOrten):
    """Of all places of a kind within reach of us: which one is nearest to your centre? Or is it too far?"""

    art, titel, ziehen, behalten = "tentakel", "Tentakel", 4, 2
    vorbehalt = ("ort_ungenau", "orte_zu_weit")
    mindestens = 2

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        for ortsart in ORTSARTEN:
            grund = "nicht_im_kleinen" if lage.groesse == "klein" else self._grund(lage, ortsart)
            for reichweite in _stufen(REICHWEITEN, lage.durchmesser_m):
                yield {"ortsart": ortsart, "reichweite_m": reichweite}, grund

    def hoechstens_ungenau(self, parameter: Parameter) -> float:
        return min(UNGENAU_M, parameter["reichweite_m"] / 2)

    def _in_reichweite(self, lage: Lage, parameter: Parameter, ort: Ort) -> Orte:
        return lage.orte(parameter["ortsart"]).umkreis(ort, parameter["reichweite_m"])

    def vorbereiten(self, lage: Lage, parameter: Parameter, ort: Ort | None) -> Ort | None:
        ort = super().vorbereiten(lage, parameter, ort)
        if len(self._in_reichweite(lage, parameter, ort)) < self.mindestens:
            raise Abgelehnt("orte_zu_weit")
        return ort

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> str | dict[str, Any]:
        if entfernung_m(ort, mitte) > parameter["reichweite_m"]:
            return "ausserhalb"
        orte = self._in_reichweite(lage, parameter, ort)
        stelle, _ = orte.naechster(mitte)
        return {"nr": orte.nr[stelle], "ort": orte.namen[stelle]}

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort, antwort: Any
    ) -> BaseGeometry | None:
        reichweite, spiel = parameter["reichweite_m"], _ungenau_m(ort) + RAND_M
        if antwort == "ausserhalb":
            return ebene.kreis(ort, reichweite - spiel, aussen=False)
        orte = self._in_reichweite(lage, parameter, ort)
        if antwort["nr"] not in orte.nr:
            return None
        zelle = ebene.zelle(orte.ort(orte.nr.index(antwort["nr"])), orte.punkte)
        kreis = ebene.kreis(ort, reichweite + spiel, aussen=True)
        return ebene.ausserhalb(ebene.weiter(zelle, RAND_M).intersection(kreis))


@anmelden
class Foto(Frage):
    """Send us a photo from where you really are."""

    art, titel, ziehen, behalten, foto = "foto", "Foto", 1, 1, True
    vorbehalt = ()

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        for motiv in MOTIVE:
            yield {"motiv": motiv}, None

    def vorbereiten(self, lage: Lage, parameter: Parameter, ort: Ort | None) -> Ort | None:
        return None  # says nothing about places, so none is stored

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort, mitte: Ort) -> None:
        return None


@anmelden
class Reichweite(Frage):
    """What could you not reach in the hiding time? The area is the answer, the same wherever it is asked."""

    art, titel, ziehen, behalten = "reichweite", "Reichweite", 4, 2
    einmal, sofort, mit_ort = True, True, False
    vorbehalt = ()

    def varianten(self, lage: Lage) -> Iterator[tuple[dict[str, Any], str | None]]:
        yield {}, lage.reichweite_grund

    def vorbereiten(self, lage: Lage, parameter: Parameter, ort: Ort | None) -> Ort | None:
        if lage.reichweite is None:
            raise Abgelehnt("fahrplan_fehlt")
        return None  # says nothing about where the team is, so nothing is stored

    def antwort(self, lage: Lage, parameter: Parameter, ort: Ort | None, mitte: Ort) -> str:
        """The centre decides only whether there is an answer: if it was out of reach by the timetables, they
        have gaps, and nothing false may be said (S-119)."""
        if not lage.reichweite.enthaelt(mitte):
            raise Abgelehnt("fahrplan_unvollstaendig")
        return "gezeigt"

    def ausgeschlossen(
        self, ebene: Ebene, lage: Lage, parameter: Parameter, ort: Ort | None, antwort: Any
    ) -> BaseGeometry | None:
        return None if lage.reichweite is None else ebene.ausserhalb(lage.reichweite.form(ebene, RAND_M))
