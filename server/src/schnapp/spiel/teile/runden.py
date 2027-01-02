"""Rules, start of the game, start and end of a round."""

from __future__ import annotations

import random
from datetime import timedelta
from zoneinfo import ZoneInfo

from schnapp.spiel import karten
from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import _IM_SPIEL, Aktion, _aktion
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.regeln import lies_regeln
from schnapp.spiel.uhr import nacht

MINDESTREST = timedelta(hours=1)


class Runden:
    @_aktion("gastgeber", (zs.LOBBY, *_IM_SPIEL), abschnitt=True)
    def _regeln_aendern(self, a: Aktion, _: str | None) -> None:
        z = self.z
        if z.phase not in (zs.LOBBY, zs.WECHSEL):
            raise Abgelehnt("regeln_gesperrt")
        neu = lies_regeln(a.daten["regeln"])
        self._gebiet_pruefen(neu)
        neue_fahrt = neu.rundenstart == "absetzen" != z.regeln.rundenstart
        if neue_fahrt and self.gebiet is not None and not self.gebiet.absetzen_moeglich:
            raise Abgelehnt("absetzen_gebiet_alt")
        if z.phase == zs.WECHSEL:
            zeit = self._zeit()
            if neu.dauer_stunden:
                vorbei = timedelta(hours=neu.dauer_stunden) <= z.spielzeit_um(zeit)
            else:
                vorbei = self._tagesende(neu, z.gestartet) <= zeit
            if vorbei:
                raise Abgelehnt("zu_spaet")
        alt, werte = z.regeln.als_json(), neu.als_json()
        daten = {
            "regeln": werte,
            "version": z.regeln_version + 1,
            "geaendert": sorted(k for k in werte if werte[k] != alt[k]),
        }
        self._melde("regeln_geaendert", spieler=a.spieler, daten=daten)

    @_aktion("gastgeber", (zs.LOBBY,))
    def _spiel_starten(self, a: Aktion, _: str | None) -> None:
        """`ort`: start point, without a ride; `daten.reihenfolge` (host) or `daten.zufall` (server)."""
        z, zeit = self.z, self._zeit()
        dabei = [t for t in z.aktive_teams() if z.mitglieder(t)]
        if len(dabei) < self.modus.mindest_teams:
            raise Abgelehnt("zu_wenige_teams")
        self._startpunkt_da(a)
        self._mitte_moeglich()
        reihenfolge = a.daten.get("reihenfolge")
        if reihenfolge is None:
            reihenfolge = list(dabei)
            random.Random(a.daten.get("zufall")).shuffle(reihenfolge)  # noqa: S311  (no secret)
        elif sorted(reihenfolge) != sorted(dabei):
            raise Abgelehnt("reihenfolge_ungueltig")
        ruhe = z.regeln.nachtruhe
        if ruhe is not None and nacht(zeit, ruhe.beginn, ruhe.ende, ZoneInfo(z.zeitzone))[0] <= zeit:
            raise Abgelehnt("nachtruhe")
        if z.regeln.dauer_tage and (
            self._tagesende(z.regeln, zeit) - zeit < z.regeln.versteckzeit + MINDESTREST
        ):
            raise Abgelehnt("zu_spaet")
        for team in z.aktive_teams():
            if team not in dabei:
                self._melde("team_ausgeschieden", team=team)
        self._melde("spiel_gestartet", spieler=a.spieler, daten={"reihenfolge": list(reihenfolge)})
        self._runde_beginnen(a)

    @_aktion("spieler", (zs.WECHSEL,), laufend=True, abschnitt=True)
    def _runde_starten(self, a: Aktion, team: str | None) -> None:
        if a.spieler != self.z.gastgeber and team != self.z.naechstes_team:
            raise Abgelehnt("nur_gastgeber")
        self._startpunkt_da(a)
        self._mitte_moeglich()  # the rules may have changed since the last round
        self._runde_beginnen(a)

    def _mit_anfahrt(self) -> bool:
        return self.z.regeln.rundenstart == "absetzen"

    def _startpunkt_da(self, a: Aktion) -> None:
        if a.ort is None and not self._mit_anfahrt():
            raise Abgelehnt("ort_fehlt")

    def _mitte_moeglich(self) -> None:
        if self.gebiet is None or not self.modus.mit_zone:
            return
        grund = self.gebiet.mitte_fehlt(self.z.regeln)
        if grund == "halte_laden":
            raise Abgelehnt("halte_laden")
        if grund == "halte_unerreichbar":
            raise Abgelehnt("halte_unerreichbar")
        if grund:
            raise Abgelehnt("halte_fehlen")

    def _runde_beginnen(self, a: Aktion) -> None:
        daten = {"nr": len(self.z.runden) + 1, "regeln_version": self.z.regeln_version}
        ort = a.ort
        if self._mit_anfahrt():  # the start point comes with the drop (S-167)
            daten, ort = daten | {"anfahrt": True}, None
        self._melde("runde_begonnen", team=self.z.naechstes_team, spieler=a.spieler, daten=daten, ort=ort)

    @_aktion("gastgeber", (zs.LOBBY, *_IM_SPIEL))
    def _spiel_abbrechen(self, a: Aktion, _: str | None) -> None:
        self._abbrechen("abgebrochen")

    def _runde_beenden(self, ende: str = "gefunden", *, letzte: bool = False) -> None:
        """`ende`: gefunden, spielende, abgebrochen or wiederholt; a confirmed find always wins, except over
        a repetition all have agreed on. `letzte`: the caller ends the game."""
        z, r = self.z, self.z.runde
        nochmal = ende == zs.WIEDERHOLT
        funde = {} if nochmal else r.bestaetigt()
        zeit = self._zeit()
        versteckt, finder, in_zone = z.versteckt(zeit), [], r.in_zone
        if funde:
            ende = "gefunden"
            erster = min(funde.values(), key=lambda f: (f.spielzeit, f.eingang))
            versteckt = erster.versteckt
            # Whoever comes while a find is being settled was not there before (S-153)
            in_zone = r.in_zone_um(r.fund_ab[1])
            # Versus refused later claims on arrival; Klassisch ends with the first confirmation (S-63)
            finder = sorted(funde)
        gestanden = r.gestanden + (
            zs.NULL if (seit := r.uhr_steht_seit()) is None else z.spielzeit_um(zeit) - seit
        )
        ergebnis = {
            "nr": r.nr,
            "team": r.team,
            "ende": ende,
            "versteckt_s": round(versteckt.total_seconds(), 3),
            "gestanden_s": round(gestanden.total_seconds(), 3),
            "finder": finder,
            "sucher": sorted(t for t in z.aktive_teams() if t != r.team),
            "in_zone": sorted(in_zone),
            "gesucht": r.suche_ab is not None,
            "fragen": dict(r.gefragt),
            "gespielt": list(r.gespielt),
            "hand": list(r.hand),
            "zeitbonus_min": karten.zeitbonus_min(r.hand, self.karten_aus),
            "regeln_version": r.regeln_version,
        }
        # The running round still counts for its team here
        naechstes = None if letzte else r.team if nochmal else self.modus.naechstes_team(z)
        self._melde("runde_beendet", team=r.team, daten={"ergebnis": ergebnis, "naechstes": naechstes})
        if naechstes is None and not letzte:
            self._melde("spiel_beendet", daten={"grund": "alle_dran"})
