"""The engine: checks actions, runs the clocks and turns both into events. No network, no database.

`Spiel.ausfuehren` takes an action, `Spiel.fortschreiben` everything that has become due. Both append to
`Spiel.neu`; the caller stores these events. Rule numbers (S-xx): docs/spielregeln.md.
"""

from __future__ import annotations

import math
import random
from collections.abc import Callable, Iterable
from copy import deepcopy
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any, Protocol
from uuid import UUID
from zoneinfo import ZoneInfo

from schnapp.geo.ebene import Ebene
from schnapp.geo.kugel import entfernung_m
from schnapp.reichweite.erreichbar import Erreichbar
from schnapp.spiel import fragen, karten, modi
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import TEXTE, Abgelehnt
from schnapp.spiel.regeln import Regeln, lies_regeln, pruefe_gebiet
from schnapp.spiel.uhr import nacht, tagesende
from schnapp.spiel.zustand import Ereignis, Ort, Zustand

ZONE_FRIST = timedelta(minutes=2)
STANDORT_HOECHSTALTER = timedelta(minutes=10)
STILL_FRIST = timedelta(minutes=3)  # without a location until the team is asked to use another phone
ORTUNG_FRIST = timedelta(minutes=10)  # until the game stands still
UNBRAUCHBAR_M = 1000  # a location this rough is none
OHNE_ANGABE_M = 100  # accuracy of a phone that names none
SUCHER_GENAU_M = 100  # rougher ones never bring seekers into the zone
FRISCH = timedelta(minutes=1)  # older on arrival: says nothing about the zone now
SPRUNG_M, SPRUNG_M_S, SPRUNG_FRIST = 500, 100, timedelta(minutes=2)  # farther and faster: a wrong fix
FAHRT_M_S, HALT_M_S = 7, 3  # faster: in a vehicle; slower: it stands or they walk
TEMPO_GENAU_M, TEMPO_ABSTAND = 50, (timedelta(seconds=10), timedelta(minutes=2))
PLATZ_WEG_M, PLATZ_DA_M = 50, 25  # left beyond the accuracy of both; back as measured (S-150)
GASTGEBER_FRIST = timedelta(minutes=10)
MINDESTREST = timedelta(hours=1)
# A colour always brings its symbol (D-29); the app draws the same pairs (`teams.dart`)
SYMBOL_ZU_FARBE = {"rot": "kreis", "blau": "quadrat", "gruen": "dreieck", "gelb": "stern", "lila": "kreuz"}


class Gebiet(Protocol):
    """Game area as far as the engine needs it (built in BA-08)."""

    flaeche_m2: float

    def erlaubt(self, ort: Ort, regeln: Regeln) -> bool: ...

    def mitte_fehlt(self, regeln: Regeln) -> str | None:
        """Error code if no centre is possible with these rules (stops loading, unavailable or none)."""
        ...

    def halt_nahe(self, ort: Ort) -> bool | None:
        """Whether a stop is here; None: the stops are not known."""
        ...

    def orte(self, art: str) -> fragen.Orte: ...

    def orte_grund(self) -> str | None:
        """Error code while the places of the questions are not there."""
        ...

    def ebenen(self) -> list[Ebene]:
        """The planes ruled-out areas are worked out in; several for a very long area."""
        ...

    def grenzen(self) -> tuple[float, float, float, float]:
        """West, south, east, north."""
        ...

    def halt_im_umkreis(self, ort: Ort, radius_m: float) -> bool | None:
        """None: the stops are not known."""
        ...


class Fahrplan(Protocol):
    """Reachable areas of one game (`reichweite/runden.py`)."""

    def holen(self, nr: int) -> Erreichbar | None:
        """Of round `nr`; None: not asked for yet, or no timetables."""
        ...

    def grund(self, nr: int) -> str | None:
        """Error code if there will be none in this round."""
        ...


@dataclass(frozen=True)
class Abfrage:
    """What the reachable area is worked out from. All players know it; no place of the hiders is in it."""

    runde: int
    start: Ort
    ab: datetime
    minuten: int
    mittel: tuple[str, ...]
    grenzen: tuple[float, float, float, float] | None
    ebenen: list[Ebene]
    halte_nahe: Callable[[float], bool | None]  # whether the map shows a stop this close to the start


@dataclass(frozen=True)
class Aktion:
    """`spieler` None: the server itself (evaluated location, connection), then `team` names the team."""

    art: str
    zeit: datetime  # real time
    empfangen: datetime
    spieler: str | None = None
    team: str | None = None
    daten: dict[str, Any] = field(default_factory=dict)
    ort: Ort | None = None
    id: UUID | None = None


@dataclass(frozen=True)
class _Regelung:
    wer: str
    phasen: tuple[str, ...]
    laufend: bool
    abschnitt: bool
    standort_fehlt: bool
    tun: Callable[[Spiel, Aktion, str | None], None]


_AKTIONEN: dict[str, _Regelung] = {}
_IM_SPIEL = (*zs.RUNDENPHASEN, zs.WECHSEL)
_MIT_FLUCH = (zs.VERSTECKEN, *zs.SUCHPHASEN)  # curses go on during an „Umzug“
# Possible while the clock stands, but not in an emergency: there everything stops (S-85)
_NICHT_IM_NOTFALL = {
    "fund_bestaetigen",
    "fund_bestreiten",
    "fund_zurueckziehen",
    "fund_entscheiden",
    "verkehrsmittel",
    "versteck_wechseln",
    "regeln_aendern",
}


def _aktion(
    wer: str,
    phasen: tuple[str, ...],
    *,
    laufend: bool = False,
    abschnitt: bool = False,
    standort_fehlt: bool = False,
):
    """`wer`: system, spieler, team, gastgeber, verstecker or sucher; `laufend`: only while the clock runs,
    or with `standort_fehlt` also while only a location is missing; `abschnitt`: only in the round or change
    in which it happened (S-94)."""

    def merken(f):
        _AKTIONEN[f.__name__.strip("_")] = _Regelung(wer, phasen, laufend, abschnitt, standort_fehlt, f)
        return f

    return merken


def aktionsarten() -> dict[str, str]:
    return {art: r.wer for art, r in _AKTIONEN.items()}


def _genau_m(ort: Ort) -> float:
    genau = ort.get("genauigkeit_m")
    return OHNE_ANGABE_M if genau is None else genau


class Spiel:
    ortung_ueberwachen = True  # tests about other things play without locations

    def __init__(self, zustand: Zustand | None = None, gebiet: Gebiet | None = None):
        self.z = zustand or Zustand()
        self.gebiet = gebiet
        self.fahrplan: Fahrplan | None = None
        self.karten_aus: frozenset[str] = frozenset()  # switched off in the configuration
        # Whatever chance decides stands in the history afterwards; tests put in one they can repeat
        self.zufall: random.Random = random.SystemRandom()
        self.neu: list[Ereignis] = []
        self._jetzt: tuple[datetime, datetime, datetime] | None = None  # happened, received, takes effect
        self._aktion_id: UUID | None = None

    @classmethod
    def anlegen(
        cls,
        gastgeber: str,
        modus: str,
        regeln: Regeln,
        zeitzone: str,
        zeit: datetime,
        gebiet: Gebiet | None = None,
    ) -> Spiel:
        if modus not in modi.alle():
            raise Abgelehnt("regeln_ungueltig")
        ZoneInfo(zeitzone)
        spiel = cls(gebiet=gebiet)
        spiel._gebiet_pruefen(regeln)
        spiel._jetzt = (zeit, zeit, zeit)
        daten = {"modus": modus, "zeitzone": zeitzone, "regeln": regeln.als_json()}
        spiel._melde("spiel_angelegt", spieler=gastgeber, daten=daten)
        return spiel

    @classmethod
    def aus_verlauf(cls, ereignisse: Iterable[Ereignis], gebiet: Gebiet | None = None) -> Spiel:
        spiel = cls(gebiet=gebiet)
        for e in ereignisse:
            spiel.z.anwenden(e)
        return spiel

    @property
    def modus(self) -> modi.Modus:
        return modi.modus(self.z.modus)

    # --- entry points ---

    def ausfuehren(self, a: Aktion) -> None:
        """Raises `Abgelehnt` without changing anything, except that due events before it stay in `neu`.
        Clocks and permission follow the server time, whether or not the scheduler came first (S-40)."""
        zeit = min(a.zeit, a.empfangen)
        self.fortschreiben(a.empfangen)
        regelung = _AKTIONEN.get(a.art)
        if regelung is None or (regelung.wer == "system") != (a.spieler is None):
            raise Abgelehnt("aktion_unbekannt")
        team = self._berechtigt(regelung.wer, a)
        if self.z.phase not in regelung.phasen:
            raise Abgelehnt("falsche_phase")
        if regelung.abschnitt and self.z.abschnitt_ab is not None and zeit < self.z.abschnitt_ab:
            raise Abgelehnt("veraltet")
        nur_standort = regelung.standort_fehlt and self.z.stopps == {zs.KEIN_STANDORT}
        im_notfall = self.z.notfall is not None and a.art in _NICHT_IM_NOTFALL
        if im_notfall or (regelung.laufend and not self.z.laeuft() and not nur_standort):
            raise Abgelehnt("uhr_steht")
        self._jetzt, self._aktion_id = (zeit, a.empfangen, a.empfangen), a.id
        try:
            regelung.tun(self, a, team)
        finally:
            self._aktion_id = None
        self.fortschreiben(a.empfangen)

    def fortschreiben(self, bis: datetime) -> None:
        """Makes up for everything due until `bis`, each at its due time (S-41)."""
        while (naechstes := self._naechstes()) is not None and naechstes[0] <= bis:
            self._jetzt = (naechstes[0], bis, naechstes[0])
            naechstes[2]()

    def faellig(self) -> datetime | None:
        """When `fortschreiben` has to be called next; to be stored."""
        naechstes = self._naechstes()
        return naechstes[0] if naechstes else None

    # --- helpers ---

    def _melde(
        self,
        art: str,
        team: str | None = None,
        spieler: str | None = None,
        daten: dict[str, Any] | None = None,
        ort: Ort | None = None,
    ) -> None:
        zeit, empfangen, wirksam = self._jetzt
        daten, ort = deepcopy(daten or {}), deepcopy(ort)  # the sender may still change its own
        runde = self.z.runde.nr if self.z.runde else daten.get("nr") if art == "runde_begonnen" else None
        e = Ereignis(
            seq=self.z.seq + 1,
            art=art,
            zeit=zeit,
            empfangen=empfangen,
            runde=runde,
            team=team,
            spieler=spieler,
            daten=daten,
            ort=ort,
            aktion_id=self._aktion_id,
            wirksam=wirksam,
        )
        self._aktion_id = None  # one action, one id: the first event carries it
        self.z.anwenden(e)
        self.neu.append(e)

    def _berechtigt(self, wer: str, a: Aktion) -> str | None:
        z = self.z
        if wer == "system":
            if a.team is not None and (a.team not in z.teams or not z.teams[a.team].aktiv):
                raise Abgelehnt("team_unbekannt")
            return a.team
        spieler = z.spieler.get(a.spieler)
        if a.art == "beitreten":
            return None
        if spieler is None or not spieler.aktiv:
            raise Abgelehnt("nicht_dabei")
        if wer == "gastgeber" and a.spieler != z.gastgeber:
            raise Abgelehnt("nur_gastgeber")
        if wer in ("team", "verstecker", "sucher"):
            if spieler.team is None:
                raise Abgelehnt("kein_team")
            versteckt = z.runde is not None and z.runde.team == spieler.team
            if wer == "verstecker" and not versteckt:
                raise Abgelehnt("nur_verstecker")
            if wer == "sucher" and versteckt:
                raise Abgelehnt("nur_sucher")
        return spieler.team

    def _gebiet_pruefen(self, regeln: Regeln) -> None:
        if self.gebiet is not None:
            pruefe_gebiet(regeln, self.gebiet.flaeche_m2)

    # --- clocks ---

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

    def _antworten(self, fuer: str, *, frueh: bool, spieler: str | None = None, antwort: Any = None) -> None:
        frage = self.z.runde.fragen[fuer]
        antwort = frage.daten.get("antwort") if antwort is None else antwort
        daten = {"fuer": fuer, "nr": frage.nr, "antwort": antwort, "frueh": frueh}
        self._melde("antwort_gesendet", team=self.z.runde.team, spieler=spieler, daten=daten)
        if antwort is not None:
            self._ziehen(frage.daten["ziehen"], frage.daten["behalten"])

    def _endphase_pruefen(self) -> None:
        z = self.z
        if z.phase == zs.SUCHEN and z.runde.in_zone:
            self._melde("endphase_begonnen", team=z.runde.team)
        elif z.phase == zs.ENDPHASE and not z.runde.in_zone:
            self._melde("endphase_vorbei", team=z.runde.team)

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
            erster = min(funde.values(), key=lambda f: f.spielzeit)
            versteckt = erster.versteckt
            # Whoever comes while a find is being settled was not there before (S-153)
            in_zone = min(funde.values(), key=lambda f: f.eingang).in_zone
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

    # --- lobby and people ---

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

    def _zeit(self) -> datetime:
        """When the running action takes effect, never before what has already happened (S-40)."""
        return max(self._jetzt[2], self.z.zeit)

    def _nach(self, anlass: datetime) -> None:
        """An answer to something counts only if it was given after it: an old one may arrive late (S-94)."""
        if self._jetzt[0] < anlass:
            raise Abgelehnt("veraltet")

    # --- rules, start, rounds ---

    @_aktion("gastgeber", (zs.LOBBY, *_IM_SPIEL), abschnitt=True)
    def _regeln_aendern(self, a: Aktion, _: str | None) -> None:
        z = self.z
        if z.phase not in (zs.LOBBY, zs.WECHSEL):
            raise Abgelehnt("regeln_gesperrt")
        neu = lies_regeln(a.daten["regeln"])
        self._gebiet_pruefen(neu)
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
        """`ort`: start point; `daten.reihenfolge` (host) or `daten.zufall` (seed from the server)."""
        z, zeit = self.z, self._zeit()
        dabei = [t for t in z.aktive_teams() if z.mitglieder(t)]
        if len(dabei) < self.modus.mindest_teams:
            raise Abgelehnt("zu_wenige_teams")
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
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
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
        self._mitte_moeglich()  # the rules may have changed since the last round
        self._runde_beginnen(a)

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
        self._melde("runde_begonnen", team=self.z.naechstes_team, spieler=a.spieler, daten=daten, ort=a.ort)

    @_aktion("gastgeber", (zs.LOBBY, *_IM_SPIEL))
    def _spiel_abbrechen(self, a: Aktion, _: str | None) -> None:
        self._abbrechen("abgebrochen")

    # --- place and zone ---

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

    # --- questions and cards ---

    @_aktion("sucher", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _frage_stellen(self, a: Aktion, team: str) -> None:
        """`daten`: art and parameter (S-100). The answer is worked out here, only from the centre (S-31)."""
        self._zone_noetig()
        r, lage = self.z.runde, self.lage(team)
        if team in r.fragen:
            raise Abgelehnt("frage_offen")
        frage, parameter = fragen.frage(a.daten["art"]), dict(a.daten.get("parameter") or {})
        frage.pruefen(lage, parameter)
        if (fluch := r.fluch_sperrt(team)) is not None:
            raise Abgelehnt("fluch_foto" if fluch.bis is None else "fluch_sperrt")
        if self._verbraucht(frage):
            raise Abgelehnt("schon_gefragt")
        ort = frage.vorbereiten(lage, parameter, a.ort)
        if r.mitte is None:  # somebody who left the game deleted the own places
            raise Abgelehnt("frage_unmoeglich")
        self._stellen(team, a.spieler, frage, parameter, ort, frage.antwort(lage, parameter, ort, r.mitte))

    def _stellen(
        self,
        team: str,
        spieler: str | None,
        frage: fragen.Frage,
        parameter: dict[str, Any],
        ort: Ort | None,
        antwort: Any,
    ) -> None:
        regeln, kosten = self.z.regeln, self._kosten(team, frage, parameter)
        daten = {
            "nr": self.z.runde.fragen_zahl + 1,
            "art": frage.art,
            "parameter": parameter,
            "minuten": 0
            if frage.sofort
            else regeln.foto_antwort_min
            if frage.foto
            else regeln.antwortzeit_min,
            "foto": frage.foto,
            **kosten,
            "antwort": antwort,
        }
        self._melde("frage_gestellt", team=team, spieler=spieler, daten=daten, ort=ort)

    def _kosten(self, team: str | None, frage: fragen.Frage, parameter: dict[str, Any]) -> dict[str, int]:
        """What the hiders draw and keep for it (S-102, S-103, S-144)."""
        r = self.z.runde
        faktor = self.faktor(team, frage.art, parameter) if r and team and not self._verbraucht(frage) else 1
        ziehen, behalten = self.modus.karten(self.z, frage.ziehen, frage.behalten)
        return {"faktor": faktor, "ziehen": ziehen * faktor, "behalten": behalten * faktor}

    def lage(self, team: str | None = None, start: Ort | None = None) -> fragen.Lage:
        """What questions depend on; `start` of a thermometer that is over, else that of `team`."""
        r, g = self.z.runde, self.gebiet
        start = start or (r.thermometer.get(team) if r and team else None)
        grund = self._reichweite_grund() if r else None
        erreichbar = self.fahrplan.holen(r.nr) if r and self.fahrplan and grund is None else None
        reichweite = {"reichweite": erreichbar, "reichweite_grund": grund}
        if g is None:
            return fragen.Lage(self.z.regeln.groesse, start=start, **reichweite)
        return fragen.Lage(self.z.regeln.groesse, g.flaeche_m2, g.orte, g.orte_grund(), start, **reichweite)

    def _reichweite_grund(self) -> str | None:
        r = self.z.runde
        if self.fahrplan is None:
            return "reichweite_aus"
        if "auto" in self.z.regeln.verkehrsmittel:
            return "reichweite_auto"
        if r.umgezogen:
            return "reichweite_umzug"
        if r.startpunkt is None:  # somebody who left the game deleted the own places
            return "frage_unmoeglich"
        return self.fahrplan.grund(r.nr)

    def reichweite_abfrage(self) -> Abfrage:
        """From the start of the round to the start of the search by the clock on the wall: that contains the
        extension and every standstill, and everybody has seen both (S-116)."""
        r, g = self.z.runde, self.gebiet
        return Abfrage(
            runde=r.nr,
            start=dict(r.startpunkt),
            ab=r.begonnen,
            minuten=math.ceil((r.suche_seit - r.begonnen) / timedelta(minutes=1)),
            mittel=self.z.regeln.verkehrsmittel,
            grenzen=g.grenzen() if g else None,
            ebenen=g.ebenen() if g else [],
            halte_nahe=lambda radius_m: g.halt_im_umkreis(r.startpunkt, radius_m) if g else None,
        )

    def fragbar(self, team: str | None, art: str, parameter: dict[str, Any]) -> None:
        """Raises the reason why this team cannot ask it now, wherever it is."""
        [katalog] = [k for k in self.fragenkatalog(team) if k["art"] == art]
        for v in katalog["varianten"]:
            if v["parameter"] == parameter and v["grund"]:
                raise Abgelehnt(v["grund"])

    def faktor(self, team: str, art: str, parameter: dict[str, Any]) -> int:
        """1, 2, 3 …: how often the same question counts already for those who share its answer (S-103)."""
        gestellt = self._gestellt()
        return 1 + sum(
            a == art and d.get("parameter") == parameter and self.modus.sieht_antwort(self.z, team, t)
            for t, a, d in gestellt
        )

    def _gestellt(self) -> list[tuple[str, str, dict[str, Any]]]:
        """Team, kind and data of every question of this round that is open, was answered or met a veto."""
        r = self.z.runde
        offen = [(t, f.art, f.daten) for t, f in r.fragen.items()]
        zaehlt = [x for x in r.antworten if x.gueltig and (x.antwort is not None or x.veto)]
        return offen + [(x.team, x.art, x.daten) for x in zaehlt]

    def _verbraucht(self, frage: fragen.Frage) -> bool:
        """Only once per round, whichever team asked, also where teams do not share answers (S-115)."""
        return (
            frage.einmal and self.z.runde is not None and any(a == frage.art for _, a, _ in self._gestellt())
        )

    def fragenkatalog(self, team: str | None) -> list[dict[str, Any]]:
        """Every question with its cards now, and with the reason if it is not possible (S-101). `vorbehalt`:
        what may still stand against it once the location of the team is known."""
        z, r = self.z, self.z.runde
        allgemein = None
        if r is None or z.phase not in zs.SUCHPHASEN:
            allgemein = "falsche_phase"
        elif team is None or team == r.team:
            allgemein = "nur_sucher"
        elif not z.laeuft():
            allgemein = "uhr_steht"
        elif team in r.fragen:
            allgemein = "frage_offen"
        elif (fluch := r.fluch_sperrt(team)) is not None:
            allgemein = "fluch_foto" if fluch.bis is None else "fluch_sperrt"
        lage, katalog = self.lage(team), []
        for frage in fragen.alle():
            varianten = []
            for parameter, grund in frage.varianten(lage):
                grund = allgemein or grund
                if self._verbraucht(frage):
                    grund = allgemein or "schon_gefragt"
                varianten.append(
                    {
                        "parameter": parameter,
                        **self._kosten(team, frage, parameter),
                        "grund": grund,
                        "meldung": grund and TEXTE[grund],
                    }
                )
            katalog.append(
                {
                    "art": frage.art,
                    "titel": frage.titel,
                    "foto": frage.foto,
                    "vorbehalt": [{"grund": g, "meldung": TEXTE[g]} for g in frage.vorbehalt],
                    "varianten": varianten,
                }
            )
        return katalog

    @_aktion("sucher", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _thermometer_beginnen(self, a: Aktion, team: str) -> None:
        """`ort`: start. Beginning again replaces it (S-105)."""
        self._zone_noetig()
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
        self._melde("thermometer_begonnen", team=team, spieler=a.spieler, ort=a.ort)

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _antwort_senden(self, a: Aktion, _: str) -> None:
        """`daten.fuer`: asking team; `daten.antwort` only where the hiders deliver it (photo, S-31).
        `daten.runde` and `daten.nr` of the question, if given: no other one of this team is answered."""
        r, antwort = self.z.runde, a.daten.get("antwort")
        frage = r.fragen.get(a.daten["fuer"])
        if frage is None or a.daten.get("runde", r.nr) != r.nr or a.daten.get("nr", frage.nr) != frage.nr:
            raise Abgelehnt("keine_frage")
        self._nach(frage.seit)
        if antwort is not None and not frage.daten["foto"]:
            raise Abgelehnt("antwort_fest")
        if antwort is None and frage.daten["foto"]:
            raise Abgelehnt("foto_fehlt")
        self._antworten(a.daten["fuer"], frueh=True, spieler=a.spieler, antwort=antwort)

    # --- cards ---

    def handlimit(self) -> int:
        return self.z.regeln.handkarten + self.z.runde.hand_extra

    def _ziehen(self, zahl: int, behalten: int) -> None:
        """The hiders draw; what they keep they choose afterwards (S-131, S-132)."""
        r = self.z.runde
        if not r.gemischt or (len(self._eingeschaltet(r.stapel)) < zahl and self._eingeschaltet(r.abgelegt)):
            self._mischen()
        gezogen = self._eingeschaltet(r.stapel)[:zahl]
        if gezogen:
            daten = {"nr": r.ziehungen_zahl + 1, "karten": gezogen, "behalten": min(behalten, len(gezogen))}
            self._melde("karten_gezogen", team=r.team, daten=daten)

    def _eingeschaltet(self, namen: list[str]) -> list[str]:
        """Without the cards switched off meanwhile, also in a deck shuffled before (S-145)."""
        return [k for k in namen if karten.art(k) not in self.karten_aus]

    def _mischen(self) -> None:
        """A new deck with the first draw of the round, later the discarded cards below the rest."""
        r, neu = self.z.runde, list(self.z.runde.abgelegt)
        if not r.gemischt:
            sucher = [t for t in self.z.aktive_teams() if t != r.team]
            ohne_treppen = all(self.z.teams[t].ohne_treppen for t in sucher)
            neu = karten.stapel(self.z.regeln, ohne_treppen=ohne_treppen, aus=self.karten_aus)
        self.zufall.shuffle(neu)
        self._melde("karten_gemischt", team=r.team, daten={"stapel": [*r.stapel, *neu]})

    def _karten_frei(self) -> None:
        """Whoever has been claimed as found neither plays nor chooses until that is settled (S-133)."""
        if self.z.runde.offene_funde():
            raise Abgelehnt("fund_offen")

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _karten_waehlen(self, a: Aktion, team: str) -> None:
        """`daten`: nr of the draw, `karten` to keep, `abwerfen` from the hand to make room."""
        self._karten_frei()
        r, nehmen, weg = self.z.runde, list(a.daten["karten"]), list(a.daten.get("abwerfen") or ())
        ziehung = r.ziehungen.get(a.daten["nr"])
        if ziehung is None:
            raise Abgelehnt("keine_ziehung")
        if len(set(nehmen)) != len(nehmen) or not set(nehmen) <= set(ziehung.karten):
            raise Abgelehnt("karte_fehlt")
        if len(set(weg)) != len(weg) or not set(weg) <= set(r.hand):
            raise Abgelehnt("karte_fehlt")
        if len(nehmen) > ziehung.behalten:
            raise Abgelehnt("zu_viele_karten")
        if len(r.hand) - len(weg) + len(nehmen) > self.handlimit():
            raise Abgelehnt("hand_voll")
        daten = {"nr": ziehung.nr, "karten": nehmen, "abgeworfen": weg}
        self._melde("karten_gewaehlt", team=team, spieler=a.spieler, daten=daten)

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _karte_abwerfen(self, a: Aktion, team: str) -> None:
        self._karten_frei()
        if a.daten["karte"] not in self.z.runde.hand:
            raise Abgelehnt("karte_fehlt")
        self._melde("karte_abgeworfen", team=team, spieler=a.spieler, daten={"karte": a.daten["karte"]})

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _karte_spielen(self, a: Aktion, team: str) -> None:
        """`daten`: karte, and what the card needs: `fuer` (asking or cursed team), `karten` (others from the
        hand)."""
        self._karten_frei()
        name = a.daten["karte"]
        if name not in self.z.runde.hand:
            raise Abgelehnt("karte_fehlt")
        karte = karten.karte(name)
        if karte is None or karte.art in self.karten_aus:
            raise Abgelehnt("karte_aus")
        if karte.sorte == karten.ZEIT:
            raise Abgelehnt("karte_bleibt")
        tun = self._fluch if karte.sorte == karten.FLUCH else getattr(self, f"_spiele_{karte.art}")
        tun(a, team, karte)

    def _gespielt(self, a: Aktion, team: str, **daten: Any) -> None:
        daten = {"karte": a.daten["karte"], **daten}
        self._melde("karte_gespielt", team=team, spieler=a.spieler, daten=daten)

    def _offene_frage(self, a: Aktion) -> tuple[str, zs.Frage]:
        fuer = a.daten.get("fuer")
        frage = self.z.runde.fragen.get(fuer)
        if frage is None or a.daten.get("nr") not in (None, frage.nr):
            raise Abgelehnt("keine_frage")
        self._nach(frage.seit)
        return fuer, frage

    def _andere_karten(self, a: Aktion, hoechstens: int) -> list[str]:
        andere = list(a.daten.get("karten") or ())
        if not 1 <= len(andere) <= hoechstens or len(set(andere)) != len(andere):
            raise Abgelehnt("karten_waehlen")
        if a.daten["karte"] in andere or not set(andere) <= set(self.z.runde.hand):
            raise Abgelehnt("karte_fehlt")
        return andere

    def _spiele_veto(self, a: Aktion, team: str, _: karten.Karte) -> None:
        fuer, frage = self._offene_frage(a)
        self._gespielt(a, team)
        self._melde("frage_vetiert", team=team, daten={"fuer": fuer, "nr": frage.nr})

    def _spiele_wuerfel(self, a: Aktion, team: str, _: karten.Karte) -> None:
        fuer, alt = self._offene_frage(a)
        andere = self._andere_frage(fuer, alt)
        self._gespielt(a, team)
        self._melde("frage_verfallen", team=team, daten={"fuer": fuer, "nr": alt.nr})
        frage, parameter, ort, antwort = andere
        # Under the name of who asked: the place is still theirs and is deleted with their places
        self._stellen(fuer, alt.von, frage, parameter, ort, antwort)

    def _andere_frage(self, fuer: str, alt: zs.Frage) -> tuple[fragen.Frage, dict[str, Any], Ort | None, Any]:
        """By chance another kind, or another choice of the same one, asked from the same place (S-136)."""
        lage, mitte, moeglich = self.lage(fuer), self.z.runde.mitte, {}
        ort = alt.ort and {k: w for k, w in alt.ort.items() if k != "ziel"}
        for frage in fragen.alle():
            if frage.einmal or frage.art == "thermometer" or mitte is None:
                continue  # one only counts once, the other one needs a way that was chosen for it
            for parameter, grund in frage.varianten(lage):
                if grund or (frage.art, parameter) == (alt.art, alt.daten["parameter"]):
                    continue
                try:
                    wo = frage.vorbereiten(lage, parameter, ort)
                    antwort = frage.antwort(lage, parameter, wo, mitte)
                except Abgelehnt:
                    continue
                moeglich.setdefault(frage.art, []).append((frage, parameter, wo, antwort))
        if not moeglich:
            raise Abgelehnt("keine_andere_frage")
        return self.zufall.choice(moeglich[self.zufall.choice(sorted(moeglich))])

    def _spiele_tausch(self, a: Aktion, team: str, _: karten.Karte) -> None:
        weg = self._andere_karten(a, karten.TAUSCH_HOECHSTENS)
        self._gespielt(a, team, weg=weg)
        self._ziehen(len(weg), len(weg))

    def _spiele_tasche(self, a: Aktion, team: str, _: karten.Karte) -> None:
        self._gespielt(a, team, platz=1)

    def _spiele_doppelt(self, a: Aktion, team: str, _: karten.Karte) -> None:
        [vorlage] = self._andere_karten(a, 1)
        self._gespielt(a, team, neu=[f"{karten.art(vorlage)}-k{self.z.runde.kopien + 1}"])

    def _spiele_umzug(self, a: Aktion, team: str, _: karten.Karte) -> None:
        self._zone_noetig()
        r = self.z.runde
        self._gespielt(a, team, weg=[k for k in r.hand if k != a.daten["karte"]])
        minuten = math.ceil(self.z.regeln.versteckzeit_min / 2)
        self._melde("umzug_begonnen", team=team, daten={"minuten": minuten}, ort=r.mitte)

    def _fluch(self, a: Aktion, team: str, karte: karten.Karte) -> None:
        """Klassisch: every seeking team, Versus: the one the hiders have chosen (S-139)."""
        z, fuer = self.z, a.daten.get("fuer")
        teams = [t for t in z.aktive_teams() if t != team]
        if not self.modus.fluch_trifft_alle:
            if fuer not in teams:
                raise Abgelehnt("team_waehlen")
            teams = [fuer]
        treffen = [t for t in teams if not (karte.treppen and z.teams[t].ohne_treppen)]
        if not treffen:
            raise Abgelehnt("fluch_trifft_nicht")
        self._gespielt(a, team)
        for t in treffen:
            daten = {
                "nr": z.runde.flueche_zahl + 1,
                "art": karte.art,
                "fuer": t,
                "minuten": karte.dauer_min,
                "sperrt": karte.sperrt,
                "treppen": karte.treppen,
            }
            self._melde("fluch_verhaengt", team=team, daten=daten)

    def _fluch_vorbei(self, nr: int, grund: str, spieler: str | None = None, **daten: Any) -> None:
        fluch = self.z.runde.flueche[nr]
        daten = {"nr": nr, "art": fluch.art, "fuer": fluch.fuer, "grund": grund, **daten}
        if fluch.erlassen:
            daten["erlassen"] = True  # the team knows already
        self._melde("fluch_beendet", team=self.z.runde.team, spieler=spieler, daten=daten)

    def _flueche_vorbei(self) -> None:
        """Pause and night rest end every curse, also one that waits for a photo (S-142). Due as long as the
        game stands, so also in one that was stopped before this rule existed."""
        grund = "pause" if zs.PAUSE in self.z.stopps else "nachtruhe"
        for nr in list(self.z.runde.flueche):
            self._fluch_vorbei(nr, grund)

    @_aktion("sucher", _MIT_FLUCH, laufend=True, abschnitt=True)
    def _fluch_loesen(self, a: Aktion, team: str) -> None:
        """`daten`: nr and runde of the curse, `foto`: the proof. Any photo counts (S-141)."""
        r = self.z.runde
        fluch = r.flueche.get(a.daten["nr"])
        if fluch is None or fluch.fuer != team or a.daten.get("runde", r.nr) != r.nr or fluch.bis is not None:
            raise Abgelehnt("kein_fluch")
        self._fluch_vorbei(fluch.nr, "foto", a.spieler, foto=a.daten["foto"])

    @_aktion("verstecker", _MIT_FLUCH, laufend=True, abschnitt=True)
    def _fluch_aufheben(self, a: Aktion, _: str) -> None:
        """The hiders let the seekers off (S-141)."""
        if a.daten["nr"] not in self.z.runde.flueche:
            raise Abgelehnt("kein_fluch")
        self._fluch_vorbei(a.daten["nr"], "aufgehoben", a.spieler)

    @_aktion("team", (zs.LOBBY, *_IM_SPIEL))
    def _treppen_waehlen(self, a: Aktion, team: str) -> None:
        """`daten.ohne`: no curses with stairs for this team, at once and without a reason (S-140)."""
        if self.z.teams[team].ohne_treppen == a.daten["ohne"]:
            return
        self._melde("treppen_gewaehlt", team=team, spieler=a.spieler, daten={"ohne": a.daten["ohne"]})
        if a.daten["ohne"] and self.z.runde is not None:
            for fluch in [
                f for f in self.z.runde.flueche.values() if f.fuer == team and f.treppen and not f.erlassen
            ]:
                self._fluch_vorbei(fluch.nr, "ausgeschlossen", privat=True)

    # --- find ---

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

    # --- pause and emergency ---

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
