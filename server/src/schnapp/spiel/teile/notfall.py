"""Pause and emergency."""

from __future__ import annotations

from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import _IM_SPIEL, UNBRAUCHBAR_M, Aktion, _aktion, _genau_m
from schnapp.spiel.fehler import Abgelehnt


class Notfaelle:
    @_aktion("gastgeber", _IM_SPIEL, abschnitt=True)
    def _pausieren(self, a: Aktion, _: str | None) -> None:
        if zs.PAUSE in self.z.stopps:
            raise Abgelehnt("uhr_steht")
        self._melde("pause_begonnen", spieler=a.spieler)

    @_aktion("gastgeber", _IM_SPIEL, abschnitt=True)
    def _fortsetzen(self, a: Aktion, _: str | None) -> None:
        if zs.PAUSE not in self.z.stopps:
            raise Abgelehnt("falsche_phase")
        self._melde("pause_beendet", spieler=a.spieler)

    @_aktion("spieler", _IM_SPIEL)
    def _notfall_ausloesen(self, a: Aktion, team: str | None) -> None:
        self._melde("notfall_ausgeloest", team=team, spieler=a.spieler, ort=a.ort)

    @_aktion("spieler", _IM_SPIEL)
    def _notfall_standort(self, a: Aktion, team: str | None) -> None:
        """Every phone shows where it is, not only the one that locates its team."""
        notfall = self._notfall()
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
        if _genau_m(a.ort) > UNBRAUCHBAR_M:
            raise Abgelehnt("ort_ungenau")
        self._nach(notfall.seit)
        self._melde("notfall_standort", team=team, spieler=a.spieler, ort=a.ort)

    @_aktion("team", _IM_SPIEL)
    def _notfall_zustimmen(self, a: Aktion, team: str) -> None:
        """`daten.wie`: weiter, wiederholen or beenden. It ends when all teams have chosen the same."""
        wie = a.daten.get("wie", zs.WEITER)
        self._nach(self._notfall().seit)
        if wie == zs.WIEDERHOLEN and self.z.runde is None:
            raise Abgelehnt("falsche_phase")
        self._melde("notfall_zugestimmt", team=team, spieler=a.spieler, daten={"wie": wie})
        self._einigkeit_pruefen()

    def _notfall(self) -> zs.Notfall:
        if self.z.notfall is None:
            raise Abgelehnt("kein_notfall")
        return self.z.notfall

    def _einigkeit_pruefen(self) -> None:
        wie = self.z.notfall.einig(self.z.aktive_teams()) if self.z.notfall else None
        if wie is None:
            return
        self._melde("notfall_beendet", daten={"wie": wie})
        if wie == zs.BEENDEN:
            self._abbrechen("notfall")
        elif wie == zs.WIEDERHOLEN and self.z.runde is not None:  # else the hiding team has left meanwhile
            self._runde_beenden(ende=zs.WIEDERHOLT)
