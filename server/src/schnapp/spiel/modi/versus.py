"""Versus: every team searches for itself."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING

from schnapp.spiel.modi import Modus, anmelden

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@anmelden
class Versus(Modus):
    name = "versus"
    titel = "Versus"
    mindest_teams = 3
    fund_fenster = timedelta(minutes=1)
    fluch_trifft_alle = False

    def sieht_antwort(self, z: Zustand, team: str, frage_von: str) -> bool:
        return team == frage_von
