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

    def karten(self, z: Zustand, ziehen: int, behalten: int) -> tuple[int, int]:
        """Every team asks for itself, so more teams mean more questions: one card less to choose from per
        further team, and never more than one to keep."""
        weitere = len(z.aktive_teams()) - 2
        return max(1, ziehen - weitere), 1 if weitere else behalten
