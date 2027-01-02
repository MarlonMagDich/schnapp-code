"""Locations, zone, hiding place and final phase."""

from __future__ import annotations

from datetime import datetime, timedelta

from schnapp.geo.kugel import entfernung_m
from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import _IM_SPIEL, OHNE_ANGABE_M, UNBRAUCHBAR_M, Aktion, _aktion, _genau_m
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.teile.uhren import STILL_FRIST
from schnapp.spiel.zustand import Ort

SUCHER_GENAU_M = 100  # rougher ones never bring seekers into the zone
FRISCH = timedelta(minutes=1)  # older on arrival: says nothing about the zone now
SPRUNG_M, SPRUNG_M_S, SPRUNG_FRIST = 500, 100, timedelta(minutes=2)  # farther and faster: a wrong fix
FAHRT_M_S, HALT_M_S = 7, 3  # faster: in a vehicle; slower: it stands or they walk
TEMPO_GENAU_M, TEMPO_ABSTAND = 50, (timedelta(seconds=10), timedelta(minutes=2))
PLATZ_WEG_M, PLATZ_DA_M = 50, 25  # left beyond the accuracy of both; back as measured (S-150)


class Orte:
    @_aktion("team", _IM_SPIEL)
    def _standort(self, a: Aktion, team: str) -> None:
        stopps = self.z.stopps
        if zs.NOTFALL not in stopps and stopps & {zs.PAUSE, zs.NACHTRUHE}:
            raise Abgelehnt("uhr_steht")
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
        t, zeit = self.z.teams[team], self._jetzt[0]
        if a.spieler != t.ortungshandy:
            raise Abgelehnt("anderes_handy")
        if self.z.gestoppt_um(zeit):  # nobody is located in a pause, also not afterwards
            raise Abgelehnt("veraltet")
        if _genau_m(a.ort) > UNBRAUCHBAR_M:
            raise Abgelehnt("ort_ungenau")
        if team not in self.z.ohne_standort and self._sprung(t, a.spieler, a.ort, zeit):
            raise Abgelehnt("standort_sprung")
        daten = {}
        if a.daten.get("akku") is not None and not a.daten.get("laedt"):
            daten["akku"] = a.daten["akku"]
        r, neuer = self.z.runde, t.ort_zeit is None or zeit >= t.ort_zeit
        # In an emergency everybody goes where help is needed: that decides nothing about zone or final phase
        frisch = neuer and self._zeit() - zeit <= FRISCH and self.z.notfall is None
        lage = self._lage(team, a.ort) if frisch and self.modus.mit_zone else None
        tempo = self._tempo(t, a.spieler, a.ort, zeit) if frisch and r and r.team == team else None
        platz = self._am_platz(a.ort) if frisch and r and r.team == team else None
        daten |= {k: w for k, w in (("lage", lage), ("tempo", tempo), ("platz", platz)) if w is not None}
        # Only the location right before confirms: same phone, no gap; an unclear one has cleared it (S-54)
        folgt = (
            t.ort_zeit is not None
            and t.ort_von == a.spieler
            and timedelta() < zeit - t.ort_zeit <= STILL_FRIST
        )
        lage_vorher = r.lagen.get(team) if r and folgt else None
        tempo_vorher = r.tempo if r else None
        platz_vorher = r.platz_lage if r and folgt else None
        self._melde("standort", team=team, spieler=a.spieler, daten=daten, ort=a.ort)
        # Two in a row have to agree: a single wrong fix changes nothing (S-54)
        if lage is not None and lage == lage_vorher:
            self._lage_gilt(team, drin=lage == zs.DRIN)
        if tempo is not None and tempo == tempo_vorher:
            self._tempo_gilt(team, tempo, ort=a.ort)
        if platz is not None and platz == platz_vorher and (platz == zs.WEG) != r.vom_platz:
            self._melde("platz_verlassen" if platz == zs.WEG else "platz_betreten", team=team)

    @staticmethod
    def _sprung(t: zs.Team, spieler: str, ort: Ort, zeit: datetime) -> bool:
        """Farther from the last place of the same phone than anybody travels (S-56)."""
        if t.ort is None or t.ort_von != spieler or not timedelta() <= zeit - t.ort_zeit <= SPRUNG_FRIST:
            return False
        weg = entfernung_m(t.ort, ort) - _genau_m(t.ort) - _genau_m(ort)
        return weg > SPRUNG_M + SPRUNG_M_S * (zeit - t.ort_zeit).total_seconds()

    def _lage(self, team: str, ort: Ort) -> str | None:
        """In or out of the zone; None: too inaccurate to say, or nobody asks yet (S-54, S-55)."""
        r = self.z.runde
        if r is None or r.mitte is None:
            return None
        sucher = team != r.team
        # Not before the search: a final phase right at its start would show that the centre was set early
        if sucher and self.z.phase == zs.VERSTECKEN:
            return None
        weg, genau, radius = entfernung_m(r.mitte, ort), _genau_m(ort), self.z.regeln.zonenradius_m
        if weg - genau > radius:
            return zs.DRAUSSEN
        return zs.DRIN if weg <= radius and not (sucher and genau > SUCHER_GENAU_M) else None

    def _lage_gilt(self, team: str, *, drin: bool) -> None:
        r = self.z.runde
        if team == r.team:
            if drin == (r.ausserhalb_seit is not None):
                self._melde("zone_betreten" if drin else "zone_verlassen", team=team)
        elif drin != (team in r.in_zone):
            self._melde("sucher_in_zone" if drin else "sucher_aus_zone", team=team)
            self._endphase_pruefen()

    def _am_platz(self, ort: Ort) -> str | None:
        """Whether the hiders are still where the final phase met them; None: cannot be said (S-150)."""
        platz = self.z.runde.platz
        if platz is None or self.z.phase != zs.ENDPHASE:
            return None
        weg, genau = entfernung_m(platz, ort), _genau_m(ort)
        if weg - _genau_m(platz) - genau > PLATZ_WEG_M:
            return zs.WEG
        # The accuracy excuses nobody here: a rough location does not show that they are back
        return zs.DA if weg <= PLATZ_DA_M and genau <= PLATZ_WEG_M else None

    def _tempo(self, t: zs.Team, spieler: str, ort: Ort, zeit: datetime) -> str | None:
        """Fast only if it is certain in spite of the accuracy (S-24)."""
        if self.z.phase != zs.VERSTECKEN or t.ort is None or t.ort_von != spieler:
            return None
        dauer = zeit - t.ort_zeit
        if not TEMPO_ABSTAND[0] <= dauer <= TEMPO_ABSTAND[1] or _genau_m(ort) > TEMPO_GENAU_M:
            return None
        weg, sekunden = entfernung_m(t.ort, ort), dauer.total_seconds()
        if weg - _genau_m(t.ort) - _genau_m(ort) > FAHRT_M_S * sekunden:
            return zs.SCHNELL
        return zs.LANGSAM if weg < HALT_M_S * sekunden else None

    def _tempo_gilt(self, team: str, tempo: str, *, ort: Ort) -> None:
        """Two estimates in a row agree. Traffic lights are no stop: standing counts only at a known stop,
        elsewhere only if the stops are not known (S-24)."""
        r = self.z.runde
        if tempo == zs.SCHNELL:
            if not r.im_verkehrsmittel:
                self._melde("verkehrsmittel", team=team, daten={"drin": True})
        elif r.im_verkehrsmittel and r.gefahren:
            halt = self.gebiet.halt_nahe(ort) if self.gebiet is not None else None
            if halt is not False:
                self._melde("verkehrsmittel", team=team, daten={"drin": False})

    @_aktion("team", _IM_SPIEL)
    def _ortung_uebernehmen(self, a: Aktion, team: str) -> None:
        """`daten.spieler`: whose phone locates the team from now on; any member decides (S-86)."""
        wer = self._mitspieler(a.daten["spieler"])
        if self.z.spieler[wer].team != team:
            raise Abgelehnt("nicht_im_team")
        if wer != self.z.teams[team].ortungshandy:
            self._melde("ortungshandy_gewechselt", team=team, spieler=wer)

    def _zone_noetig(self) -> None:
        if not self.modus.mit_zone:
            raise Abgelehnt("aktion_unbekannt")

    def _ort_erlaubt(self, ort: Ort | None) -> None:
        if ort is None:
            raise Abgelehnt("ort_fehlt")
        if self.gebiet is not None and not self.gebiet.erlaubt(ort, self.z.regeln):
            raise Abgelehnt("ort_nicht_erlaubt")

    def _ort_genau(self, ort: Ort) -> None:
        """The real place may be anywhere within the accuracy: that must stay far inside the zone."""
        if _genau_m(ort) > max(OHNE_ANGABE_M, self.z.regeln.zonenradius_m / 2):
            raise Abgelehnt("ort_ungenau")

    @_aktion("verstecker", (zs.VERSTECKEN,), laufend=True, abschnitt=True, standort_fehlt=True)
    def _hier_verstecken(self, a: Aktion, team: str) -> None:
        self._zone_noetig()
        self._ort_erlaubt(a.ort)
        self._ort_genau(a.ort)
        self._melde("mitte_gesetzt", team=team, spieler=a.spieler, daten={"automatisch": False}, ort=a.ort)

    @_aktion("verstecker", (zs.VERSTECKEN,), abschnitt=True)
    def _verkehrsmittel(self, a: Aktion, team: str) -> None:
        """`daten.drin`: the team sits in a vehicle; false at the next stop."""
        self._melde("verkehrsmittel", team=team, spieler=a.spieler, daten={"drin": bool(a.daten["drin"])})

    @_aktion("verstecker", zs.SUCHPHASEN, abschnitt=True)
    def _versteck_wechseln(self, a: Aktion, team: str) -> None:
        """The place has become inaccessible; `ort`: the new one, the centre stays (S-26)."""
        self._zone_noetig()
        self._ort_erlaubt(a.ort)
        self._ort_genau(a.ort)
        mitte = self.z.runde.mitte
        if mitte is None or entfernung_m(mitte, a.ort) > self.z.regeln.zonenradius_m:
            raise Abgelehnt("ausserhalb_zone")
        self._melde("versteck_gewechselt", team=team, spieler=a.spieler, ort=a.ort)

    def _endphase_pruefen(self) -> None:
        z = self.z
        if z.phase == zs.SUCHEN and z.runde.in_zone:
            self._melde("endphase_begonnen", team=z.runde.team)
        elif z.phase == zs.ENDPHASE and not z.runde.in_zone:
            self._melde("endphase_vorbei", team=z.runde.team)
