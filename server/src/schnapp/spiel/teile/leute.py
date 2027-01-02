"""Lobby and people: joining, leaving, teams and host."""

from __future__ import annotations

from datetime import timedelta

from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import _IM_SPIEL, Aktion, _aktion
from schnapp.spiel.fehler import Abgelehnt

GASTGEBER_FRIST = timedelta(minutes=10)
# A colour always brings its symbol (D-29); the app draws the same pairs (`teams.dart`)
SYMBOL_ZU_FARBE = {"rot": "kreis", "blau": "quadrat", "gruen": "dreieck", "gelb": "stern", "lila": "kreuz"}


class Leute:
    @_aktion("spieler", (zs.LOBBY, *_IM_SPIEL))
    def _beitreten(self, a: Aktion, _: str | None) -> None:
        """`daten.team`: existing team or none yet."""
        z, team, alt = self.z, a.daten.get("team"), self.z.spieler.get(a.spieler)
        if team is not None and (team not in z.teams or not z.teams[team].aktiv):
            raise Abgelehnt("team_unbekannt")
        if z.phase != zs.LOBBY and alt is not None and alt.aktiv and alt.team is not None:
            raise Abgelehnt("falsche_phase")
        self._melde("spieler_beigetreten", team=team, spieler=a.spieler)

    @_aktion("spieler", (zs.LOBBY, zs.WECHSEL))
    def _team_anlegen(self, a: Aktion, eigenes: str | None) -> None:
        """`daten`: new id, name and colour, which decides the symbol. The founder joins it."""
        team = a.daten["team"]
        if team in self.z.teams:
            raise Abgelehnt("team_unbekannt")
        if self.z.phase != zs.LOBBY and eigenes is not None:
            raise Abgelehnt("falsche_phase")
        leer = []
        for t in self.z.aktive_teams():
            name = self.z.teams[t].name.casefold() == a.daten["name"].casefold()
            if not name and self.z.teams[t].farbe != a.daten["farbe"]:
                continue
            # In the lobby a team everybody has left keeps neither name nor colour
            if set(self.z.mitglieder(t)) - {a.spieler}:
                if name:
                    raise Abgelehnt("name_vergeben")
                raise Abgelehnt("farbe_vergeben")
            leer.append(t)
        farbe = a.daten["farbe"]
        daten = {"name": a.daten["name"], "farbe": farbe, "symbol": SYMBOL_ZU_FARBE[farbe]}
        self._melde("team_angelegt", team=team, spieler=a.spieler, daten=daten)
        self._melde("spieler_beigetreten", team=team, spieler=a.spieler)
        for t in leer:
            self._melde("team_ausgeschieden", team=t)

    @_aktion("spieler", (zs.LOBBY,))
    def _bereit_melden(self, a: Aktion, _: str | None) -> None:
        """`daten`: `bereit` and `fehlt`, the permissions this phone still lacks."""
        wer, bereit, fehlt = self.z.spieler[a.spieler], a.daten["bereit"], sorted(set(a.daten["fehlt"]))
        if (wer.bereit, wer.fehlt) != (bereit, fehlt):
            daten = {"bereit": bereit, "fehlt": fehlt}
            self._melde("spieler_bereit", team=wer.team, spieler=a.spieler, daten=daten)

    @_aktion("spieler", (zs.LOBBY, *_IM_SPIEL))
    def _verlassen(self, a: Aktion, _: str | None) -> None:
        self._gehen(a.spieler, entfernt=False)

    @_aktion("gastgeber", (zs.LOBBY, *_IM_SPIEL))
    def _spieler_entfernen(self, a: Aktion, _: str | None) -> None:
        self._gehen(self._mitspieler(a.daten["spieler"]), entfernt=True)

    def _mitspieler(self, spieler: str) -> str:
        if spieler not in self.z.spieler or not self.z.spieler[spieler].aktiv:
            raise Abgelehnt("nicht_dabei")
        return spieler

    def _gehen(self, spieler: str, *, entfernt: bool) -> None:
        z, team = self.z, self.z.spieler[spieler].team
        self._melde("spieler_gegangen", team=team, spieler=spieler, daten={"entfernt": entfernt})
        uebrige = [s for s, wer in z.spieler.items() if wer.aktiv]
        if not uebrige:
            self._abbrechen("niemand_da")
            return
        if spieler == z.gastgeber:
            self._melde("gastgeber_gewechselt", spieler=uebrige[0], daten={"grund": "gegangen"})
        if team is not None and not z.mitglieder(team) and z.phase != zs.LOBBY:
            self._ausscheiden(team)

    def _ausscheiden(self, team: str) -> None:
        z = self.z
        self._melde("team_ausgeschieden", team=team)
        if len(z.aktive_teams()) < 2:
            self._abbrechen("zu_wenige_teams")
            return
        if z.runde is not None and z.runde.team == team:
            self._runde_beenden(ende="abgebrochen")
        elif z.runde is not None:
            self._endphase_pruefen()
        elif z.naechstes_team == team:
            # Nobody is hiding: end the change with the next team or the game
            naechstes = self.modus.naechstes_team(z)
            if naechstes is None:
                self._melde("spiel_beendet", daten={"grund": "alle_dran"})
            else:
                self._melde("naechstes_team", team=naechstes)
        if z.phase != zs.ENDE:
            self._einigkeit_pruefen()

    def _abbrechen(self, grund: str) -> None:
        if self.z.runde is not None:
            self._runde_beenden(ende="abgebrochen", letzte=True)
        self._melde("spiel_beendet", daten={"grund": grund})

    @_aktion("gastgeber", (zs.LOBBY, *_IM_SPIEL))
    def _gastgeber_weitergeben(self, a: Aktion, _: str | None) -> None:
        neu = self._mitspieler(a.daten["spieler"])
        self._melde("gastgeber_gewechselt", spieler=neu, daten={"grund": "weitergegeben"})

    @_aktion("system", (zs.LOBBY, *_IM_SPIEL))
    def _gastgeber_verbindung(self, a: Aktion, _: str | None) -> None:
        """`daten.da`: whether the host's phone is reachable."""
        if a.daten["da"] == (self.z.gastgeber_weg_seit is not None):
            self._melde("gastgeber_da" if a.daten["da"] else "gastgeber_weg", spieler=self.z.gastgeber)

    @_aktion("spieler", (zs.LOBBY, *_IM_SPIEL))
    def _gastgeber_uebernehmen(self, a: Aktion, _: str | None) -> None:
        seit = self.z.gastgeber_weg_seit
        if seit is None or self._zeit() - seit < GASTGEBER_FRIST:
            raise Abgelehnt("gastgeber_da")
        self._melde("gastgeber_gewechselt", spieler=a.spieler, daten={"grund": "uebernommen"})
