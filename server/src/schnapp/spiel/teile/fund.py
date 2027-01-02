"""Claiming, confirming and contesting a find."""

from __future__ import annotations

from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import Aktion, _aktion
from schnapp.spiel.fehler import Abgelehnt


class Funde:
    @_aktion("sucher", (*zs.SUCHPHASEN, zs.GEFUNDEN), laufend=True, abschnitt=True)
    def _fund_melden(self, a: Aktion, team: str) -> None:
        z = self.z
        if team in z.runde.funde:
            raise Abgelehnt("schon_gemeldet")
        # The window starts with the first claim still standing, confirmed or not (S-63)
        fenster, jetzt = self.modus.fund_fenster, z.spielzeit_um(a.empfangen)
        erster = min((f.eingang for f in z.runde.funde.values()), default=jetzt)
        if fenster is not None and jetzt - erster > fenster:
            raise Abgelehnt("fund_zu_spaet")
        self._melde("fund_gemeldet", team=team, spieler=a.spieler)

    def _offener_fund(self, von: str, *, eigener: bool = False) -> zs.Fund:
        fund = self.z.runde.offene_funde().get(von)
        if fund is None:
            raise Abgelehnt("kein_fund")
        if not eigener:  # claim and withdrawal of the seekers may arrive together after a dead zone
            self._nach(fund.zeit)
        return fund

    @_aktion("verstecker", (*zs.SUCHPHASEN, zs.GEFUNDEN), abschnitt=True)
    def _fund_bestaetigen(self, a: Aktion, team: str) -> None:
        self._offener_fund(a.daten["von"])
        self._bestaetigt(a, team)

    def _bestaetigt(self, a: Aktion, team: str | None) -> None:
        self._melde("fund_bestaetigt", team=team, spieler=a.spieler, daten={"von": a.daten["von"]})
        if self.modus.fund_fenster is None:
            self._runde_beenden()

    @_aktion("verstecker", (*zs.SUCHPHASEN, zs.GEFUNDEN), abschnitt=True)
    def _fund_bestreiten(self, a: Aktion, team: str) -> None:
        if self._offener_fund(a.daten["von"]).stand == "streit":
            raise Abgelehnt("schon_gemeldet")
        self._melde("fund_bestritten", team=team, spieler=a.spieler, daten={"von": a.daten["von"]})

    @_aktion("sucher", (*zs.SUCHPHASEN, zs.GEFUNDEN), abschnitt=True)
    def _fund_zurueckziehen(self, a: Aktion, team: str) -> None:
        self._offener_fund(team, eigener=True)
        self._melde("fund_verworfen", team=team, spieler=a.spieler, daten={"von": team})

    @_aktion("gastgeber", (*zs.SUCHPHASEN, zs.GEFUNDEN), abschnitt=True)
    def _fund_entscheiden(self, a: Aktion, team: str | None) -> None:
        """`daten`: von, gefunden."""
        if self._zeit() - self._offener_fund(a.daten["von"]).zeit < zs.ENTSCHEID_FRIST:
            raise Abgelehnt("noch_warten")
        if a.daten["gefunden"]:
            self._bestaetigt(a, team)
        else:
            self._melde("fund_verworfen", team=team, spieler=a.spieler, daten={"von": a.daten["von"]})
