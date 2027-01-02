"""Rule set of a game: values, limits, defaults per size (S-10 to S-13)."""

from __future__ import annotations

import math
from datetime import time, timedelta
from typing import Annotated, Any, Literal, Self

from pydantic import BaseModel, ConfigDict, Field, ValidationError, model_validator

from schnapp.spiel.fehler import Abgelehnt

Groesse = Literal["klein", "mittel", "gross"]
Verkehrsmittel = Literal["bus", "tram", "ubahn", "sbahn", "regionalzug", "fernzug", "faehre", "rad", "auto"]
Minuten = Annotated[int, Field(strict=True)]


class _Werte(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")


class Nachtruhe(_Werte):
    beginn: time
    ende: time

    @model_validator(mode="after")
    def _laenge(self) -> Self:
        if self.beginn.tzinfo or self.ende.tzinfo:
            raise ValueError("local times only")
        minuten = (self.ende.hour - self.beginn.hour) * 60 + self.ende.minute - self.beginn.minute
        if not 60 <= minuten % 1440 <= 16 * 60:
            raise ValueError("night rest lasts 1 to 16 hours")
        return self


class Regeln(_Werte):
    groesse: Groesse
    dauer_stunden: Annotated[int, Field(strict=True, ge=1, le=24)] | None = None
    dauer_tage: Annotated[int, Field(strict=True, ge=1, le=14)] | None = None
    durchgaenge: Annotated[int, Field(strict=True, ge=1, le=20)] = 1
    versteckzeit_min: Minuten = Field(ge=5, le=360)
    verlaengerung_min: Minuten = Field(default=10, ge=0, le=10)
    zonenradius_m: Annotated[int, Field(strict=True, ge=50, le=5000)]
    mitte: Literal["ueberall", "haltestelle", "bahnhof"] = "ueberall"
    versteckort: Literal["draussen", "oeffentlich", "ueberall"] = "oeffentlich"
    verkehrsmittel: tuple[Verkehrsmittel, ...] = ("bus", "tram", "ubahn", "sbahn", "regionalzug", "faehre")
    antwortzeit_min: Minuten = Field(ge=1, le=60)
    foto_antwort_min: Minuten = Field(ge=1, le=120)
    handkarten: Annotated[int, Field(strict=True, ge=1, le=12)] = 6
    nachtruhe: Nachtruhe | None = None
    endphase_fuer_sucher: bool = True
    rundenstart: Literal["sofort", "absetzen"] = "sofort"  # games from before it have no value (S-165)

    @model_validator(mode="after")
    def _dauer(self) -> Self:
        if (self.dauer_stunden is None) == (self.dauer_tage is None):
            raise ValueError("duration either in hours or in days")
        if self.dauer_stunden and self.dauer_stunden * 60 < self.versteckzeit_min + 60:
            raise ValueError("duration too short for the hiding time")
        if len(set(self.verkehrsmittel)) != len(self.verkehrsmittel):
            raise ValueError("transport named twice")
        return self

    @property
    def versteckzeit(self) -> timedelta:
        return timedelta(minutes=self.versteckzeit_min)

    def als_json(self) -> dict[str, Any]:
        return self.model_dump(mode="json")


_NACHT = Nachtruhe(beginn=time(22), ende=time(8))
_STANDARD: dict[str, dict[str, Any]] = {
    "klein": {"dauer_stunden": 6, "versteckzeit_min": 30, "zonenradius_m": 400, "foto_antwort_min": 10},
    "mittel": {"dauer_tage": 1, "versteckzeit_min": 60, "zonenradius_m": 400, "foto_antwort_min": 10}
    | {"nachtruhe": _NACHT},
    "gross": {"dauer_tage": 3, "versteckzeit_min": 180, "zonenradius_m": 800, "foto_antwort_min": 20}
    | {"nachtruhe": _NACHT},
}
_KLEINES_GEBIET_M2 = 3_000_000
_STADTTEIL_M2 = 15_000_000


def lies_regeln(werte: dict[str, Any]) -> Regeln:
    try:
        return Regeln.model_validate(werte)
    except ValidationError as fehler:
        raise Abgelehnt("regeln_ungueltig") from fehler


def standardregeln(groesse: Groesse, flaeche_m2: float | None = None) -> Regeln:
    werte = {"groesse": groesse, "antwortzeit_min": 5} | _STANDARD[groesse]
    if flaeche_m2 is not None:
        radius = int(math.sqrt(0.05 * flaeche_m2 / math.pi) // 10 * 10)
        werte["zonenradius_m"] = min(werte["zonenradius_m"], max(50, radius))
        fussweg = math.ceil(2 * math.sqrt(flaeche_m2 / math.pi) / (4000 / 60) / 5) * 5
        werte["versteckzeit_min"] = min(werte["versteckzeit_min"], max(5, fussweg))
        if groesse == "klein":
            stunden = 2 if flaeche_m2 < _KLEINES_GEBIET_M2 else 4 if flaeche_m2 < _STADTTEIL_M2 else 6
            werte["dauer_stunden"] = min(werte["dauer_stunden"], stunden)
        if flaeche_m2 < _KLEINES_GEBIET_M2:
            werte["antwortzeit_min"], werte["foto_antwort_min"] = 3, 5
    return Regeln.model_validate(werte)


def vorlagen(flaeche_m2: float) -> dict[str, dict[str, Any]]:
    """„Standard“ and „Kurz“ for every size, fitted to the area (S-10, S-12, S-15). A choice, not a limit."""
    ergebnis: dict[str, dict[str, Any]] = {}
    for groesse in _STANDARD:
        standard = standardregeln(groesse, flaeche_m2)
        ergebnis[groesse] = {"standard": standard.als_json(), "kurz": _kurz(standard).als_json()}
    return ergebnis


def _kurz(r: Regeln) -> Regeln:
    return r.model_copy(
        update={
            "versteckzeit_min": max(5, r.versteckzeit_min // 10 * 5),
            "antwortzeit_min": min(r.antwortzeit_min, 3),
            "foto_antwort_min": min(r.foto_antwort_min, 5),
            "handkarten": min(r.handkarten, 4),
        }
    )


def pruefe_gebiet(regeln: Regeln, flaeche_m2: float) -> None:
    if math.pi * regeln.zonenradius_m**2 > flaeche_m2 / 2:
        raise Abgelehnt("zone_zu_gross")
