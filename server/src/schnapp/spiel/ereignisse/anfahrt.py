"""The ride before the hiding time and its end. It begins with the round (`runden.py`)."""

from __future__ import annotations

from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import ANFAHRT, VERSTECKEN, Ereignis
from schnapp.spiel.ereignisse.anmeldung import _bei

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("abgesetzt")
def _abgesetzt(z: Zustand, e: Ereignis) -> None:
    """The hiding time begins on receipt, for „Reichweite“ the real time counts: what could be reached
    must never come out too small (S-116, S-167)."""
    r = z.runde
    r.startpunkt, r.begonnen = e.ort, e.zeit
    r.abgesetzt_um, r.beginn = z.zeit, z.spielzeit()
    r.versteck_ende = r.beginn + z.regeln.versteckzeit
    z.phase = VERSTECKEN
    z.abschnitt_ab = max(z.abschnitt_ab, e.zeit)
    z._loesen(ANFAHRT)


@_bei("absetzen_zurueckgenommen")
def _absetzen_zurueckgenommen(z: Zustand, e: Ereignis) -> None:
    r = z.runde
    r.startpunkt = r.abgesetzt_um = None
    r.im_verkehrsmittel, r.gefahren, r.tempo = False, False, None
    z.phase = ANFAHRT
    z.abschnitt_ab = max(z.abschnitt_ab, e.zeit)
    z._stoppen(ANFAHRT)
