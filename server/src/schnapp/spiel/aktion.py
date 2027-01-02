"""What the engine is asked and what it needs from outside; the register of all actions."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import datetime
from typing import TYPE_CHECKING, Any, Protocol
from uuid import UUID

from schnapp.geo.ebene import Ebene
from schnapp.reichweite.erreichbar import Erreichbar
from schnapp.spiel import fragen
from schnapp.spiel import zustand as zs
from schnapp.spiel.regeln import Regeln
from schnapp.spiel.zustand import Ort

if TYPE_CHECKING:
    from schnapp.spiel.kern import Spiel

UNBRAUCHBAR_M = 1000  # a location this rough is none
OHNE_ANGABE_M = 100  # accuracy of a phone that names none


class Gebiet(Protocol):
    """Game area as far as the engine needs it (built in BA-08)."""

    flaeche_m2: float
    absetzen_moeglich: bool  # False: the area does not say where seekers may be dropped (S-167)

    def erlaubt(self, ort: Ort, regeln: Regeln) -> bool: ...

    def absetzen_erlaubt(self, ort: Ort) -> bool:
        """Whether the seekers may be dropped here: in the area, also where nobody may hide (S-167)."""
        ...

    def mitte_fehlt(self, regeln: Regeln) -> str | None:
        """Error code if no centre is possible with these rules (stops loading, unavailable or none)."""
        ...

    def halt_nahe(self, ort: Ort) -> bool | None:
        """Whether a stop is here; None: the stops are not known."""
        ...

    def orte(self, art: str) -> fragen.Orte: ...

    def orte_grund(self) -> str | None:
        """Error code while the places of the questions are not there."""
        ...

    def ebenen(self) -> list[Ebene]:
        """The planes ruled-out areas are worked out in; several for a very long area."""
        ...

    def grenzen(self) -> tuple[float, float, float, float]:
        """West, south, east, north."""
        ...

    def halt_im_umkreis(self, ort: Ort, radius_m: float) -> bool | None:
        """None: the stops are not known."""
        ...


class Fahrplan(Protocol):
    """Reachable areas of one game (`reichweite/runden.py`)."""

    def holen(self, nr: int) -> Erreichbar | None:
        """Of round `nr`; None: not asked for yet, or no timetables."""
        ...

    def grund(self, nr: int) -> str | None:
        """Error code if there will be none in this round."""
        ...


@dataclass(frozen=True)
class Abfrage:
    """What the reachable area is worked out from. All players know it; no place of the hiders is in it."""

    runde: int
    start: Ort
    ab: datetime
    minuten: int
    mittel: tuple[str, ...]
    grenzen: tuple[float, float, float, float] | None
    ebenen: list[Ebene]
    halte_nahe: Callable[[float], bool | None]  # whether the map shows a stop this close to the start


@dataclass(frozen=True)
class Aktion:
    """`spieler` None: the server itself (evaluated location, connection), then `team` names the team."""

    art: str
    zeit: datetime  # real time
    empfangen: datetime
    spieler: str | None = None
    team: str | None = None
    daten: dict[str, Any] = field(default_factory=dict)
    ort: Ort | None = None
    id: UUID | None = None


@dataclass(frozen=True)
class _Regelung:
    wer: str
    phasen: tuple[str, ...]
    laufend: bool
    abschnitt: bool
    standort_fehlt: bool
    tun: Callable[[Spiel, Aktion, str | None], None]


_AKTIONEN: dict[str, _Regelung] = {}
_IM_SPIEL = (*zs.RUNDENPHASEN, zs.WECHSEL)
_MIT_FLUCH = (zs.VERSTECKEN, *zs.SUCHPHASEN)  # curses go on during an „Umzug“
# Possible while the clock stands, but not in an emergency: there everything stops (S-85)
_NICHT_IM_NOTFALL = {
    "fund_bestaetigen",
    "fund_bestreiten",
    "fund_zurueckziehen",
    "fund_entscheiden",
    "verkehrsmittel",
    "versteck_wechseln",
    "regeln_aendern",
}


def _aktion(
    wer: str,
    phasen: tuple[str, ...],
    *,
    laufend: bool = False,
    abschnitt: bool = False,
    standort_fehlt: bool = False,
):
    """`wer`: system, spieler, team, gastgeber, verstecker or sucher; `laufend`: only while the clock runs,
    or with `standort_fehlt` also while only a location is missing; `abschnitt`: only in the round or change
    in which it happened (S-94)."""

    def merken(f):
        _AKTIONEN[f.__name__.strip("_")] = _Regelung(wer, phasen, laufend, abschnitt, standort_fehlt, f)
        return f

    return merken


def aktionsarten() -> dict[str, str]:
    return {art: r.wer for art, r in _AKTIONEN.items()}


def _genau_m(ort: Ort) -> float:
    genau = ort.get("genauigkeit_m")
    return OHNE_ANGABE_M if genau is None else genau
