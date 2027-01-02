"""What stops all clocks: end of the time, pause, night rest and emergency."""

from __future__ import annotations

from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import ANFAHRT, NACHTRUHE, NOTFALL, PAUSE, SCHLUSS, WEITER, Ereignis, Notfall
from schnapp.spiel.ereignisse.anmeldung import _bei

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("schluss_erreicht")
def _schluss_erreicht(z: Zustand, e: Ereignis) -> None:
    z._stoppen(SCHLUSS)


@_bei("pause_begonnen")
def _pause_begonnen(z: Zustand, e: Ereignis) -> None:
    z._stoppen(PAUSE)
    if e.daten.get("grund") == ANFAHRT:
        z.runde.fahrt_pause = True


@_bei("pause_beendet")
def _pause_beendet(z: Zustand, e: Ereignis) -> None:
    z._loesen(PAUSE)
    if z.runde is not None:
        z.runde.fahrt_pause = False


@_bei("nachtruhe_begonnen")
def _nachtruhe_begonnen(z: Zustand, e: Ereignis) -> None:
    z._stoppen(NACHTRUHE)


@_bei("nachtruhe_beendet")
def _nachtruhe_beendet(z: Zustand, e: Ereignis) -> None:
    z._loesen(NACHTRUHE)


@_bei("notfall_ausgeloest")
def _notfall_ausgeloest(z: Zustand, e: Ereignis) -> None:
    z._stoppen(NOTFALL)
    if z.notfall is None:
        z.notfall = Notfall(z.zeit)
    z.notfall.seit = z.zeit
    z.notfall.wahl.clear()
    z.notfall.rufe[e.spieler] = e.zeit
    z.notfall.ort_merken(e.spieler, e.ort, e.zeit)


@_bei("notfall_standort")
def _notfall_standort(z: Zustand, e: Ereignis) -> None:
    z.notfall.ort_merken(e.spieler, e.ort, e.zeit)


@_bei("notfall_zugestimmt")
def _notfall_zugestimmt(z: Zustand, e: Ereignis) -> None:
    z.notfall.wahl[e.team] = e.daten.get("wie", WEITER)


@_bei("notfall_beendet")
def _notfall_beendet(z: Zustand, e: Ereignis) -> None:
    z.notfall = None
    z._loesen(NOTFALL)
