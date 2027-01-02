"""The shared ride before the hiding time and how it ends: „Sucher absetzen“ (D-46)."""

from __future__ import annotations

from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import Aktion, _aktion
from schnapp.spiel.fehler import Abgelehnt


class Anfahrt:
    @_aktion("verstecker", (zs.ANFAHRT,), abschnitt=True)
    def _hier_absetzen(self, a: Aktion, team: str) -> None:
        """`ort`: where the seekers get off, the start point of the round (S-167)."""
        if self.z.stopps != {zs.ANFAHRT}:
            raise Abgelehnt("uhr_steht")
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
        if self.gebiet is not None and not self.gebiet.absetzen_erlaubt(a.ort):
            raise Abgelehnt("absetzen_ausserhalb")
        self._ort_genau(a.ort)
        self._melde("abgesetzt", team=team, spieler=a.spieler, ort=a.ort)

    @_aktion("verstecker", (zs.VERSTECKEN,), abschnitt=True)
    def _absetzen_zuruecknehmen(self, a: Aktion, team: str) -> None:
        """Dropped by mistake: the ride goes on, and the next drop starts the full hiding time (S-168).
        A pause does not forbid it and stays: the ride goes on with it."""
        if self.z.stopps - {zs.PAUSE}:
            raise Abgelehnt("uhr_steht")
        bis = self.z.runde.zuruecknehmen_bis()
        if bis is None or self._zeit() > bis:
            raise Abgelehnt("absetzen_fest")
        self._melde("absetzen_zurueckgenommen", team=team, spieler=a.spieler)

    def _fahrt_zu_lang(self) -> None:
        """A forgotten round must not go on for days (S-169)."""
        self._melde("pause_begonnen", daten={"grund": zs.ANFAHRT})
