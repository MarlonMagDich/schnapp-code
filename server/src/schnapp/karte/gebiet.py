"""The game area: what the app sends, what the server makes of it, what the engine asks (R-01).

The app only names a place, a circle or drawn points. The server alone turns that into the form that counts,
so no phone can bring an area of its own.
"""

from __future__ import annotations

import math
from collections.abc import Iterator, Sequence
from typing import Annotated, Any, Literal

import shapely
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
from shapely.geometry import MultiPolygon

from schnapp.errors import ApiError
from schnapp.geo.ebene import Ebene, ebenen
from schnapp.geo.kugel import entfernung_m
from schnapp.karte import flaeche
from schnapp.karte.suche import Ortssuche
from schnapp.spiel.fragen import Orte
from schnapp.spiel.regeln import Regeln, standardregeln
from schnapp.spiel.zustand import Ort

KLEINSTES_M2 = 20_000  # below this not even the smallest zone (50 m) fits, see S-13
GROESSTES_M2 = 2e12  # two million km², the largest countries stay out
ZONE_MAX_M = 5000  # limit of `Regeln.zonenradius_m`
HALT_NAHE_M = 150  # stops are single points, platforms and entrances lie around them

# Area up to km² → what it suits (draft „Gebiet“: 9 km² „Passt für 2 bis 4 Stunden“), size of the rules
STUFEN = (
    (3, "stunden_1_2", "klein"),
    (15, "stunden_2_4", "klein"),
    (150, "stunden_4_8", "klein"),
    (3000, "ein_tag", "mittel"),
    (float("inf"), "mehrere_tage", "gross"),
)

Koordinate = Annotated[float, Field(allow_inf_nan=False)]
Punkt = tuple[
    Annotated[Koordinate, Field(ge=-540, le=540)],  # the map counts on when it is turned past 180
    Annotated[Koordinate, Field(ge=-90, le=90)],
]
Name = Annotated[str, StringConstraints(strip_whitespace=True, max_length=100)]
Flaeche = Annotated[list[Punkt], Field(min_length=3, max_length=200)]


class _Eingabe(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: Name | None = None
    ohne: Annotated[list[Flaeche], Field(max_length=10)] = []


class PerOrt(_Eingabe):
    art: Literal["ort"]
    osm: Annotated[str, StringConstraints(pattern=r"^[RW][0-9]{1,12}$")]


class PerUmkreis(_Eingabe):
    art: Literal["umkreis"]
    mitte: Punkt
    radius_m: Annotated[int, Field(ge=50, le=800_000)]


class PerZeichnung(_Eingabe):
    art: Literal["zeichnung"]
    punkte: Flaeche


GebietEingabe = Annotated[PerOrt | PerUmkreis | PerZeichnung, Field(discriminator="art")]


async def bauen(eingabe: PerOrt | PerUmkreis | PerZeichnung, suche: Ortssuche) -> dict[str, Any]:
    """The area as it is stored with the game (`games.area`) and shown by the app."""
    weggelassen = False
    try:
        if isinstance(eingabe, PerOrt):
            form, weggelassen = await suche.grenze(eingabe.osm)
        elif isinstance(eingabe, PerUmkreis):
            form = flaeche.aus_umkreis(*eingabe.mitte, eingabe.radius_m)
        else:
            form = flaeche.aus_punkten(eingabe.punkte)
        bereiche = [flaeche.aus_punkten(b) for b in eingabe.ohne]
        ausgenommen = flaeche.gemeinsam(form, bereiche)
        form = flaeche.ohne(form, bereiche)
    except flaeche.Unmoeglich as grund:
        raise ApiError(grund.code) from None
    groesse = flaeche.groesse_m2(form)
    if groesse < KLEINSTES_M2:
        raise ApiError("gebiet_zu_klein")
    if groesse > GROESSTES_M2:
        raise ApiError("gebiet_zu_gross")
    passt, stufe = next((p, s) for bis, p, s in STUFEN if groesse < bis * 1e6)
    return {
        "art": eingabe.art,
        "name": eingabe.name,
        "form": flaeche.als_geojson(form),
        # Nobody hides there, but seekers may be dropped there (S-167)
        "ausgenommen": None if ausgenommen.is_empty else flaeche.als_geojson(ausgenommen),
        "grenzen": [round(g, 6) for g in flaeche.grenzen(form)],
        "flaeche_m2": round(groesse),
        "groesse": stufe,
        "passt": passt,
        "teile_weggelassen": weggelassen,
        "zone": {
            "standard": standardregeln(stufe, groesse).zonenradius_m,
            "hoechstens": min(ZONE_MAX_M, int(math.sqrt(groesse / 2 / math.pi))),
        },
    }


class Spielgebiet:
    """`halte`: stops of the game; None: not loaded yet, a centre at a stop has to wait.

    `unerreichbar`: no source delivered them so far, they are asked for again.
    `orte`: places for the questions; None: not there yet.
    """

    def __init__(
        self,
        area: dict[str, Any],
        halte: Sequence[dict[str, Any]] | None = None,
        unerreichbar: bool = False,
        orte: Sequence[dict[str, Any]] | None = None,
    ):
        self.form: MultiPolygon = flaeche.aus_eigenem(area["form"])
        shapely.prepare(self.form)
        # Games from before the ride never stored what was cut off, and at the edge nobody can tell any more
        self._ausgenommen_bekannt = "ausgenommen" in area
        ausgenommen = area.get("ausgenommen")
        self._ausgenommen = ausgenommen and flaeche.aus_eigenem(ausgenommen)
        self.flaeche_m2 = float(area["flaeche_m2"])
        self._halte, self._unerreichbar = halte, unerreichbar
        self._orte: dict[str, Orte] | None = None
        if orte is not None:
            je_art: dict[str, list[tuple[int, str, float, float]]] = {}
            for nr, o in enumerate(orte):
                je_art.setdefault(o["art"], []).append((nr, o["name"], *o["ort"]))
            self._orte = {art: Orte(liste) for art, liste in je_art.items()}
        self._ebenen: list[Ebene] | None = None

    def enthaelt(self, ort: Ort) -> bool:
        return bool(self.form.intersects(flaeche.punkt(ort["lon"], ort["lat"], self.form)))

    def erlaubt(self, ort: Ort, regeln: Regeln) -> bool:
        if not self.enthaelt(ort):
            return False
        return regeln.mitte == "ueberall" or any(
            entfernung_m(ort, {"lon": h["ort"][0], "lat": h["ort"][1]}) <= HALT_NAHE_M
            for h in self._passende(regeln)
        )

    def absetzen_erlaubt(self, ort: Ort) -> bool:
        """Without knowing the excluded areas no drop is refused; the hiding place is checked all the same."""
        if not self._ausgenommen_bekannt or self.enthaelt(ort):
            return True
        weg = self._ausgenommen
        return bool(weg and weg.intersects(flaeche.punkt(ort["lon"], ort["lat"], weg)))

    def mitte_fehlt(self, regeln: Regeln) -> str | None:
        if regeln.mitte == "ueberall":
            return None
        if self._unerreichbar:
            return "halte_unerreichbar"
        if self._halte is None:
            return "halte_laden"
        return None if any(True for _ in self._passende(regeln)) else "halte_fehlen"

    def halt_nahe(self, ort: Ort) -> bool | None:
        if self._halte is None or self._unerreichbar:
            return None
        return any(
            entfernung_m(ort, {"lon": h["ort"][0], "lat": h["ort"][1]}) <= HALT_NAHE_M for h in self._halte
        )

    def halt_im_umkreis(self, ort: Ort, radius_m: float) -> bool | None:
        if self._halte is None or self._unerreichbar:
            return None
        return any(
            entfernung_m(ort, {"lon": h["ort"][0], "lat": h["ort"][1]}) <= radius_m for h in self._halte
        )

    def grenzen(self) -> tuple[float, float, float, float]:
        return flaeche.grenzen(self.form)

    def orte(self, art: str) -> Orte:
        return (self._orte or {}).get(art) or Orte()

    def orte_grund(self) -> str | None:
        return "orte_laden" if self._orte is None else None

    def ebenen(self) -> list[Ebene]:
        if self._ebenen is None:
            self._ebenen = ebenen(self.form)
        return self._ebenen

    def _passende(self, regeln: Regeln) -> Iterator[dict[str, Any]]:
        for h in self._halte or ():
            if regeln.mitte == "haltestelle" or {"bahn", "ubahn"} & set(h["arten"]):
                yield h
