"""The clocks: what is due next, and what happens then."""

from __future__ import annotations

from collections.abc import Callable
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

from schnapp.spiel import zustand as zs
from schnapp.spiel.regeln import Regeln
from schnapp.spiel.uhr import nacht, tagesende

ZONE_FRIST = timedelta(minutes=2)
STANDORT_HOECHSTALTER = timedelta(minutes=10)
STILL_FRIST = timedelta(minutes=3)  # without a location until the team is asked to use another phone
ORTUNG_FRIST = timedelta(minutes=10)  # until the game stands still


class Uhren:
    def _naechstes(self) -> tuple[datetime, int, Callable[[], None]] | None:
        """The next due thing; at the same moment the smaller number first."""
        z = self.z
        if not z.im_spiel():
            return None
        r = z.runde
        faellig: list[tuple[datetime, int, Callable[[], None]]] = []

        def bei(spielzeit: timedelta, rang: int, tun: Callable[[], None]) -> None:
            if z.laeuft_seit is not None:
                faellig.append((max(z.zeit, z.laeuft_seit + spielzeit - z.uhr_stand), rang, tun))

        if r and r.flueche and z.stopps & {zs.PAUSE, zs.NACHTRUHE}:
            faellig.append((z.zeit, 0, self._flueche_vorbei))
        if zs.SCHLUSS in z.stopps:
            if zs.NOTFALL not in z.stopps and not (r and r.offene_funde()):
                faellig.append((z.zeit, 0, self._spielende))
        elif not z.stopps & {zs.NOTFALL, zs.STREIT}:
            if z.regeln.dauer_stunden:
                bei(timedelta(hours=z.regeln.dauer_stunden), 0, self._spielende)
            else:
                faellig.append((max(z.zeit, self._tagesende(z.regeln, z.gestartet)), 0, self._spielende))
        if (wechsel := self._nachtwechsel()) is not None:
            faellig.append(wechsel)
        if r is None:
            return min(faellig, key=lambda f: f[:2], default=None)

        if (seit := r.faehrt_seit()) is not None:
            faellig.append((max(z.zeit, seit + zs.FAHRT_HOECHSTENS - r.fahrt), 2, self._fahrt_zu_lang))
        if z.phase == zs.VERSTECKEN:
            frueher = r.verlaengert and (r.mitte_gesetzt or not r.im_verkehrsmittel)
            bei(z.spielzeit() if frueher else r.versteck_ende, 2, self._versteckzeit_vorbei)
        draussen = r.ausserhalb_seit is not None and r.uhr_steht_seit() is None
        if r.suche_ab is not None and draussen:
            bei(max(r.ausserhalb_seit, r.suche_ab) + ZONE_FRIST, 3, self._versteckzeit_steht)
        if self.ortung_ueberwachen:
            for team in z.aktive_teams():
                self._stille(team, bei)
        for team, frage in r.fragen.items():
            bei(frage.faellig, 4, lambda team=team: self._antworten(team, frueh=False))
        for fluch in r.flueche.values():
            if fluch.bis is not None:
                bei(fluch.bis, 8, lambda nr=fluch.nr: self._fluch_vorbei(nr, "zeit"))
        if z.phase == zs.GEFUNDEN and not r.offene_funde():
            erster = min(f.eingang for f in r.bestaetigt().values())
            bei(erster + self.modus.fund_fenster, 5, self._runde_beenden)
        return min(faellig, key=lambda f: f[:2], default=None)

    def _stille(self, team: str, bei: Callable[[timedelta, int, Callable[[], None]], None]) -> None:
        """The location phone says nothing any more: first its team may choose another one, then the game
        stands still (S-84, S-87). While hiding, only the end asks for a location."""
        t, r = self.z.teams[team], self.z.runde
        gehoert = zs.NULL if t.gehoert is None else t.gehoert
        if not t.still:
            bei(max(gehoert, r.beginn) + STILL_FRIST, 6, lambda: self._melde("ortung_still", team=team))
        if self.z.phase in zs.SUCHPHASEN and team not in self.z.ohne_standort:
            weg = lambda: self._melde("standort_fehlt", team=team)  # noqa: E731
            bei(max(gehoert, r.suche_ab) + ORTUNG_FRIST, 7, weg)

    def _nachtwechsel(self) -> tuple[datetime, int, Callable[[], None]] | None:
        z, ruhe = self.z, self.z.regeln.nachtruhe
        in_ruhe = zs.NACHTRUHE in z.stopps
        aufwachen = lambda: self._melde("nachtruhe_beendet")  # noqa: E731
        if ruhe is None:
            return (z.zeit, 1, aufwachen) if in_ruhe else None
        von, bis = nacht(z.zeit, ruhe.beginn, ruhe.ende, ZoneInfo(z.zeitzone))
        if in_ruhe:
            return (bis if von <= z.zeit else z.zeit), 1, aufwachen
        return max(von, z.zeit), 1, self._nacht_beginnt

    def _nacht_beginnt(self) -> None:
        self._melde("nachtruhe_begonnen")

    def _tagesende(self, regeln: Regeln, start: datetime) -> datetime:
        zone, ruhe = ZoneInfo(self.z.zeitzone), regeln.nachtruhe
        von, bis = (ruhe.beginn, ruhe.ende) if ruhe else (None, None)
        return tagesende(start.astimezone(zone).date(), regeln.dauer_tage, von, bis, zone)

    def _versteckzeit_vorbei(self) -> None:
        z, r = self.z, self.z.runde
        # Seekers would see from a standstill that no centre was set: both ways need a location (S-23)
        ohne_ort = self._zu_alt(z.teams[r.team].ort_zeit)
        ueberwacht = self.modus.mit_zone and self.ortung_ueberwachen
        if ueberwacht and r.mitte_gesetzt and ohne_ort and not r.mitte_statt_ort:
            self._melde("standort_fehlt", team=r.team)
            return
        if self.modus.mit_zone and not r.mitte_gesetzt:
            if r.im_verkehrsmittel and not r.verlaengert and z.regeln.verlaengerung_min:
                self._melde("versteckzeit_verlaengert", daten={"minuten": z.regeln.verlaengerung_min})
                return
            team = z.teams[r.team]
            if ohne_ort:
                self._melde("standort_fehlt", team=r.team)
                return
            self._melde("mitte_gesetzt", team=r.team, daten={"automatisch": True}, ort=team.ort)
        self._melde("suche_begonnen", team=r.team)
        self._endphase_pruefen()

    def _zu_alt(self, ort_zeit: datetime | None) -> bool:
        return ort_zeit is None or self._zeit() - ort_zeit > STANDORT_HOECHSTALTER

    def _versteckzeit_steht(self) -> None:
        self._melde("versteckzeit_steht", team=self.z.runde.team)

    def _spielende(self) -> None:
        r = self.z.runde
        if r is not None and r.offene_funde():
            self._melde("schluss_erreicht")
            return
        if r is not None:
            self._runde_beenden(ende="spielende", letzte=True)
        self._melde("spiel_beendet", daten={"grund": "zeit"})
