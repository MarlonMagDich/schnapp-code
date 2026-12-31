"""State of a game. Changed only by `anwenden` from events, so it can be rebuilt from the history."""

from __future__ import annotations

from collections.abc import Callable
from copy import deepcopy
from dataclasses import dataclass, field, replace
from datetime import datetime, timedelta
from typing import Any
from uuid import UUID

from schnapp.spiel import karten
from schnapp.spiel.regeln import Regeln

Ort = dict[str, Any]
NULL = timedelta()

LOBBY, VERSTECKEN, SUCHEN, ENDPHASE = "lobby", "verstecken", "suchen", "endphase"
GEFUNDEN, WECHSEL, ENDE = "gefunden", "wechsel", "ende"
WEITER, WIEDERHOLEN, BEENDEN = "weiter", "wiederholen", "beenden"  # after an emergency
WIEDERHOLT = "wiederholt"  # such a round counts for nobody
SUCHPHASEN = (SUCHEN, ENDPHASE)
ENTSCHEID_FRIST = timedelta(minutes=5)  # after a claim, until the host may decide it (S-62)
RUNDENPHASEN = (VERSTECKEN, SUCHEN, ENDPHASE, GEFUNDEN)

# Reasons why all clocks stand still
PAUSE, NACHTRUHE, STREIT = "pause", "nachtruhe", "streit"
ORTUNG_FEHLT = {"ortung_aus", "standort", "genauer_standort"}  # permissions without which nothing is located
DRIN, DRAUSSEN = "drin", "draussen"
SCHNELL, LANGSAM = "schnell", "langsam"
FUND_NACHLAUF = timedelta(minutes=1)  # after a claim fell away: still the same find (S-153)
DA, WEG = "da", "weg"  # at the hiding place during the final phase
PLATZ_GENAU_M, PLATZ_ALTER = 100, timedelta(minutes=3)  # a rougher or older location is no place to stay at
NOTFALL, KEIN_STANDORT, SCHLUSS = "notfall", "kein_standort", "schluss"


@dataclass(frozen=True)
class Ereignis:
    """One entry of the history. `daten` holds only JSON values and never a place (S-91)."""

    seq: int
    art: str
    zeit: datetime  # real time
    empfangen: datetime
    runde: int | None = None
    team: str | None = None
    spieler: str | None = None
    daten: dict[str, Any] = field(default_factory=dict)
    ort: Ort | None = None
    aktion_id: UUID | None = None
    wirksam: datetime | None = None  # from when it counts for the state; None: from `zeit`

    @property
    def gilt_ab(self) -> datetime:
        return self.wirksam or self.zeit


@dataclass
class Team:
    name: str
    farbe: str = ""
    symbol: str = ""
    aktiv: bool = True
    ort: Ort | None = None
    ort_zeit: datetime | None = None
    ort_von: str | None = None  # player whose phone sent it
    ortungshandy: str | None = None  # player whose phone locates the team (S-86)
    akku: int | None = None  # of this phone in percent; None: unknown or charging
    gehoert: timedelta | None = None  # last sign of life of this phone, on the game clock
    still: bool = False
    ohne_treppen: bool = False  # no curses that need stairs; nobody asks why (S-140)


@dataclass
class Spieler:
    team: str | None = None
    aktiv: bool = True
    bereit: bool = False  # only asked for in the lobby (S-06)
    fehlt: list[str] = field(default_factory=list)  # permissions the phone still lacks


@dataclass
class Frage:
    nr: int
    art: str
    faellig: timedelta  # on the game clock
    daten: dict[str, Any]
    seit: datetime
    ort: Ort | None = None  # of the asking team; None also when it has been deleted
    start: Ort | None = None  # of the thermometer
    von: str | None = None  # player whose place `ort` is


@dataclass
class Antwort:
    """An answered question of this round. `antwort` None: no photo came in time."""

    team: str  # that asked
    art: str
    daten: dict[str, Any]  # of the question
    antwort: Any
    ort: Ort | None = None
    start: Ort | None = None
    gueltig: bool = True  # False: the zone has been changed since
    veto: bool = False


@dataclass
class Ziehung:
    """Cards the hiders have drawn and not yet chosen from."""

    nr: int
    karten: list[str]
    behalten: int  # at most


@dataclass
class Fluch:
    nr: int
    art: str
    fuer: str  # team
    bis: timedelta | None  # on the game clock; None: until the photo is there
    sperrt: bool  # no questions meanwhile
    treppen: bool
    erlassen: bool = False  # over for the team, but the hiders still see it until its usual end (S-140)


@dataclass
class Fund:
    zeit: datetime  # when the server received it
    spielzeit: timedelta  # game clock at the real time, for scoring (S-95)
    eingang: timedelta  # game clock when the server received it, for the window (S-63)
    versteckt: timedelta
    stand: str = "offen"  # offen, streit, bestaetigt


@dataclass
class Notfall:
    """Somebody needs help: until all teams agree how to go on, everybody sees everybody (S-85)."""

    seit: datetime  # last call; votes and places from before do not count
    rufe: dict[str, datetime] = field(default_factory=dict)  # who called, and when it really happened
    orte: dict[str, tuple[Ort, datetime]] = field(default_factory=dict)  # of single players
    wahl: dict[str, str] = field(default_factory=dict)  # team: weiter, wiederholen, beenden

    def einig(self, teams: list[str]) -> str | None:
        """What all of them have chosen."""
        gewaehlt = {self.wahl.get(t) for t in teams}
        return gewaehlt.pop() if len(gewaehlt) == 1 else None

    def ort_merken(self, spieler: str, ort: Ort | None, zeit: datetime) -> None:
        if ort is not None and (spieler not in self.orte or zeit >= self.orte[spieler][1]):
            self.orte[spieler] = (ort, zeit)


@dataclass
class Runde:
    nr: int
    team: str
    regeln_version: int
    beginn: timedelta  # on the game clock, like all moments without a date
    versteck_ende: timedelta
    startpunkt: Ort | None = None
    verlaengert: bool = False
    im_verkehrsmittel: bool = False
    tempo: str | None = None  # last one judged: schnell, langsam
    gefahren: bool = False  # fast since somebody said that the team sits in a vehicle
    mitte_gesetzt: bool = False  # stays true when the place has been deleted
    mitte: Ort | None = None
    mitte_statt_ort: bool = False  # „Hier verstecken“ ended the standstill for a missing location (S-96)
    begonnen: datetime | None = None
    suche_ab: timedelta | None = None
    suche_seit: datetime | None = None  # the same by the clock on the wall: trains run on in a pause
    umgezogen: bool = False  # the zone has been changed during the search
    umzug_seit: timedelta | None = None  # looking for the new zone: the hiding clock stands (S-138)
    umzug_dauer: timedelta = NULL  # of all that are over; everybody knows it, unlike `gestanden`
    alte_zonen: list[Ort] = field(default_factory=list)  # centres given away by „Umzug“
    ausserhalb_seit: timedelta | None = None
    steht_seit: timedelta | None = None
    gestanden: timedelta = NULL
    standzeiten: list[tuple[timedelta, timedelta]] = field(default_factory=list)  # adds up to `gestanden`
    in_zone: set[str] = field(default_factory=set)
    zone_verlauf: dict[str, list[tuple[datetime, bool]]] = field(default_factory=dict)  # from when, inside
    platz: Ort | None = None  # where the hiders have to stay during the final phase (S-150)
    platz_lage: str | None = None  # last one judged: da, weg
    vom_platz: bool = False
    lagen: dict[str, str] = field(default_factory=dict)  # last judged location of a team: drin, draussen
    fragen: dict[str, Frage] = field(default_factory=dict)
    fragen_zahl: int = 0
    gefragt: dict[str, int] = field(default_factory=dict)  # questions that count, per team
    antworten: list[Antwort] = field(default_factory=list)
    thermometer: dict[str, Ort | None] = field(default_factory=dict)  # running ones: team and start
    funde: dict[str, Fund] = field(default_factory=dict)
    verworfen: dict[str, tuple[timedelta, datetime]] = field(default_factory=dict)  # last fallen claim
    fund_ab: tuple[timedelta, datetime] | None = None  # first claim of the find: clock, real time
    hand: list[str] = field(default_factory=list)
    hand_extra: int = 0
    gemischt: bool = False  # the deck of this round exists
    stapel: list[str] = field(default_factory=list)  # the next card first
    abgelegt: list[str] = field(default_factory=list)
    ziehungen: dict[int, Ziehung] = field(default_factory=dict)
    ziehungen_zahl: int = 0
    kopien: int = 0
    gespielt: list[str] = field(default_factory=list)
    flueche: dict[int, Fluch] = field(default_factory=dict)
    flueche_zahl: int = 0
    beweise: list[dict[str, Any]] = field(default_factory=list)  # photos against curses: nr, art, fuer, foto

    def bestaetigt(self) -> dict[str, Fund]:
        return {t: f for t, f in self.funde.items() if f.stand == "bestaetigt"}

    def fluch_sperrt(self, team: str) -> Fluch | None:
        """A curse that forbids this team to ask; one that lasts for a time first."""
        sperren = [f for f in self.flueche.values() if f.fuer == team and f.sperrt and not f.erlassen]
        return min(sperren, key=lambda f: f.bis is None, default=None)

    def uhr_steht_seit(self) -> timedelta | None:
        """Since when the hiding clock stands."""
        return self.steht_seit if self.umzug_seit is None else self.umzug_seit

    def platz_merken(self, phase: str, ort: Ort | None) -> None:
        """Where the hiders are when the final phase begins, or their first good location after it (S-150)."""
        if phase != ENDPHASE or self.platz is not None or ort is None:
            return
        if (ort.get("genauigkeit_m") or 0) <= PLATZ_GENAU_M:
            self.platz = ort

    def ablegen(self, karten_: list[str]) -> None:
        self.abgelegt += [k for k in karten_ if not karten.ist_kopie(k)]

    def zone_setzen(self, zeit: datetime, teams: set[str]) -> None:
        """Seekers in the zone from `zeit` on, as measured: claims may arrive much later (S-153)."""
        for team in sorted(self.in_zone ^ teams):  # each with its own times: phones report in any order
            verlauf = self.zone_verlauf.setdefault(team, [])
            verlauf.append((max(zeit, verlauf[-1][0]) if verlauf else zeit, team in teams))
        self.in_zone = teams

    def in_zone_um(self, zeit: datetime) -> tuple[str, ...]:
        return tuple(
            team
            for team, verlauf in sorted(self.zone_verlauf.items())
            if next((drin for ab, drin in reversed(verlauf) if ab <= zeit), False)
        )

    def offene_funde(self) -> dict[str, Fund]:
        return {t: f for t, f in self.funde.items() if f.stand != "bestaetigt"}


@dataclass
class Zustand:
    modus: str = ""
    zeitzone: str = ""
    gastgeber: str = ""
    regeln: Regeln = None  # type: ignore[assignment]  # set by the first event
    regeln_version: int = 1
    regeln_letzte: Regeln | None = None  # of the last finished round
    seq: int = 0
    zeit: datetime = None  # type: ignore[assignment]  # never goes back
    phase: str = LOBBY
    teams: dict[str, Team] = field(default_factory=dict)
    spieler: dict[str, Spieler] = field(default_factory=dict)  # in the order of joining
    reihenfolge: list[str] = field(default_factory=list)
    naechstes_team: str | None = None
    runde: Runde | None = None
    runden: list[dict[str, Any]] = field(default_factory=list)  # results
    gestartet: datetime | None = None
    ende_grund: str | None = None
    stopps: set[str] = field(default_factory=set)
    ohne_standort: set[str] = field(default_factory=set)
    notfall: Notfall | None = None
    gastgeber_weg_seit: datetime | None = None
    uhr_stand: timedelta = NULL
    laeuft_seit: datetime | None = None
    uhr_verlauf: list[tuple[datetime, timedelta, bool]] = field(
        default_factory=list
    )  # from when, clock, runs
    abschnitt_ab: datetime | None = None  # start of the running round or change
    fotos: dict[str, tuple[str, str]] = field(default_factory=dict)  # id: hiding team, asking team

    # --- questions to the state ---

    def spielzeit(self) -> timedelta:
        return self.spielzeit_um(self.zeit)

    def spielzeit_um(self, zeit: datetime) -> timedelta:
        return self.uhr_stand + (zeit - self.laeuft_seit if self.laeuft_seit else NULL)

    def spielzeit_damals(self, zeit: datetime) -> timedelta:
        """Game clock at a moment of the running round that is already over."""
        for ab, stand, lief in reversed(self.uhr_verlauf):
            if ab <= zeit:
                return stand + (zeit - ab if lief else NULL)
        return NULL

    def versteckt_damals(self, spielzeit: timedelta) -> timedelta:
        """Hiding clock when the game clock showed `spielzeit`."""
        r = self.runde
        offen = [] if r.uhr_steht_seit() is None else [(r.uhr_steht_seit(), self.spielzeit())]
        stand = sum((max(NULL, min(bis, spielzeit) - ab) for ab, bis in r.standzeiten + offen), NULL)
        return max(NULL, spielzeit - r.suche_ab - stand)

    def versteckt(self, zeit: datetime | None = None) -> timedelta:
        """Hiding clock, at `zeit` or at the last event."""
        r = self.runde
        if r is None or r.suche_ab is None:
            return NULL
        bis = self.spielzeit_um(zeit or self.zeit) if r.uhr_steht_seit() is None else r.uhr_steht_seit()
        return bis - r.suche_ab - r.gestanden

    def runden_von(self, team: str) -> int:
        laufend = self.runde is not None and self.runde.team == team
        return sum(r["team"] == team and r["ende"] != WIEDERHOLT for r in self.runden) + laufend

    def aktive_teams(self) -> list[str]:
        return [t for t, team in self.teams.items() if team.aktiv]

    def mitglieder(self, team: str) -> list[str]:
        return [s for s, spieler in self.spieler.items() if spieler.aktiv and spieler.team == team]

    def dabei(self, spieler: str | None) -> bool:
        return spieler in self.spieler and self.spieler[spieler].aktiv

    def handy_waehlen(self, team: str) -> None:
        """The first member whose phone may be located, else the first one (S-86)."""
        alle = self.mitglieder(team)
        kann = [s for s in alle if not ORTUNG_FEHLT & set(self.spieler[s].fehlt)]
        self.handy_setzen(team, next(iter(kann or alle), None))

    def handy_setzen(self, team: str, spieler: str | None) -> None:
        t = self.teams[team]
        t.ortungshandy, t.akku, t.still = spieler, None, False
        t.gehoert = self.spielzeit()
        if self.runde is not None:  # another phone starts anew
            self.runde.lagen.pop(team, None)
            if team == self.runde.team:
                self.runde.tempo = self.runde.platz_lage = None

    def gestoppt_um(self, zeit: datetime) -> bool:
        """Whether the clock stood at a moment that is over, or it is from before what is still known."""
        if not self.uhr_verlauf or zeit >= self.uhr_verlauf[-1][0]:
            return False
        return next((not lief for ab, _, lief in reversed(self.uhr_verlauf) if ab <= zeit), True)

    def steht_ab(self) -> datetime:
        """Since when the clock stands where it stands now; an old location may have released it."""
        return min(ab for ab, stand, lief in self.uhr_verlauf if not lief and stand == self.uhr_stand)

    def laeuft(self) -> bool:
        return self.laeuft_seit is not None

    def im_spiel(self) -> bool:
        return self.phase not in (LOBBY, ENDE)

    # --- changes ---

    def anwenden(self, e: Ereignis) -> None:
        # The caller keeps the event: the state must not share its dictionaries
        e = replace(e, daten=deepcopy(e.daten), ort=deepcopy(e.ort))
        self.seq = e.seq
        self.zeit = e.gilt_ab if self.zeit is None else max(self.zeit, e.gilt_ab)
        _ANWENDEN[e.art](self, e)

    def _stoppen(self, grund: str) -> None:
        if self.laeuft_seit is not None:
            self.uhr_stand = self.spielzeit()
            self.laeuft_seit = None
            self.uhr_verlauf.append((self.zeit, self.uhr_stand, False))
        self.stopps.add(grund)

    def _loesen(self, grund: str) -> None:
        self.stopps.discard(grund)
        if not self.stopps and self.im_spiel() and self.laeuft_seit is None:
            self.laeuft_seit = self.zeit
            self.uhr_verlauf.append((self.zeit, self.uhr_stand, True))

    def _streit_pruefen(self) -> None:
        if STREIT in self.stopps and not any(f.stand == "streit" for f in self.runde.funde.values()):
            self._loesen(STREIT)


_ANWENDEN: dict[str, Callable[[Zustand, Ereignis], None]] = {}


def _bei(*arten: str):
    def merken(f):
        for art in arten:
            _ANWENDEN[art] = f
        return f

    return merken


def ereignisarten() -> tuple[str, ...]:
    return tuple(_ANWENDEN)


@_bei("versteck_gewechselt")
def _versteck_gewechselt(z: Zustand, e: Ereignis) -> None:
    """The centre stays; in the final phase this is the new place to stay at (S-26, S-150)."""
    if z.phase == ENDPHASE:
        z.runde.platz, z.runde.platz_lage, z.runde.vom_platz = e.ort, None, False


@_bei("spiel_angelegt")
def _spiel_angelegt(z: Zustand, e: Ereignis) -> None:
    z.modus, z.zeitzone, z.gastgeber = e.daten["modus"], e.daten["zeitzone"], e.spieler
    z.regeln = Regeln.model_validate(e.daten["regeln"])
    z.spieler[e.spieler] = Spieler()


@_bei("team_angelegt")
def _team_angelegt(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team] = Team(e.daten["name"], e.daten["farbe"], e.daten["symbol"])
    if z.phase != LOBBY:
        z.reihenfolge.append(e.team)


@_bei("spieler_beigetreten")
def _spieler_beigetreten(z: Zustand, e: Ereignis) -> None:
    alt = z.spieler.get(e.spieler)
    if alt is not None and not alt.aktiv:
        del z.spieler[e.spieler]  # back again: now the latest to have joined
    z.spieler[e.spieler] = Spieler(e.team) if alt is None or not alt.aktiv else alt
    z.spieler[e.spieler].team = e.team
    if z.im_spiel() and e.team is not None and z.teams[e.team].ortungshandy is None:
        z.handy_waehlen(e.team)


@_bei("spieler_bereit")
def _spieler_bereit(z: Zustand, e: Ereignis) -> None:
    wer = z.spieler[e.spieler]
    wer.bereit, wer.fehlt = e.daten["bereit"], list(e.daten["fehlt"])


@_bei("spieler_gegangen")
def _spieler_gegangen(z: Zustand, e: Ereignis) -> None:
    z.spieler[e.spieler].aktiv = False
    if z.notfall is not None:
        z.notfall.orte.pop(e.spieler, None)
    if z.im_spiel() and e.team is not None and z.teams[e.team].ortungshandy == e.spieler:
        z.handy_waehlen(e.team)


@_bei("team_ausgeschieden")
def _team_ausgeschieden(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team].aktiv = False
    if z.notfall is not None:
        z.notfall.wahl.pop(e.team, None)
    z.ohne_standort.discard(e.team)
    if not z.ohne_standort:
        z._loesen(KEIN_STANDORT)
    if z.runde is not None:
        z.runde.fragen.pop(e.team, None)
        z.runde.thermometer.pop(e.team, None)
        z.runde.zone_setzen(e.zeit, z.runde.in_zone - {e.team})
        z.runde.flueche = {nr: f for nr, f in z.runde.flueche.items() if f.fuer != e.team}
        if e.team in z.runde.offene_funde():
            del z.runde.funde[e.team]
        z._streit_pruefen()


@_bei("gastgeber_gewechselt")
def _gastgeber_gewechselt(z: Zustand, e: Ereignis) -> None:
    z.gastgeber, z.gastgeber_weg_seit = e.spieler, None


@_bei("gastgeber_weg")
def _gastgeber_weg(z: Zustand, e: Ereignis) -> None:
    z.gastgeber_weg_seit = z.zeit


@_bei("gastgeber_da")
def _gastgeber_da(z: Zustand, e: Ereignis) -> None:
    z.gastgeber_weg_seit = None


@_bei("regeln_geaendert")
def _regeln_geaendert(z: Zustand, e: Ereignis) -> None:
    z.regeln, z.regeln_version = Regeln.model_validate(e.daten["regeln"]), e.daten["version"]


@_bei("spiel_gestartet")
def _spiel_gestartet(z: Zustand, e: Ereignis) -> None:
    z.reihenfolge = list(e.daten["reihenfolge"])
    z.naechstes_team = z.reihenfolge[0]
    z.gestartet = z.laeuft_seit = z.abschnitt_ab = z.zeit
    z.uhr_verlauf.append((z.zeit, z.uhr_stand, True))
    z.phase = WECHSEL
    for team in z.reihenfolge:
        z.handy_waehlen(team)


@_bei("naechstes_team")
def _naechstes_team(z: Zustand, e: Ereignis) -> None:
    z.naechstes_team = e.team


@_bei("runde_begonnen")
def _runde_begonnen(z: Zustand, e: Ereignis) -> None:
    jetzt = z.spielzeit()
    ende = jetzt + z.regeln.versteckzeit
    z.runde = Runde(e.daten["nr"], e.team, z.regeln_version, jetzt, ende, startpunkt=e.ort, begonnen=z.zeit)
    z.naechstes_team = None
    z.phase = VERSTECKEN
    z.abschnitt_ab = z.zeit
    del z.uhr_verlauf[:-1]  # nothing counts from before the round


@_bei("standort")
def _standort(z: Zustand, e: Ereignis) -> None:
    team = z.teams[e.team]
    neuer = team.ort_zeit is None or e.zeit >= team.ort_zeit
    if neuer:  # a late one never replaces a newer one
        team.ort, team.ort_zeit, team.ort_von = e.ort, e.zeit, e.spieler
    if z.notfall is not None and e.zeit >= z.notfall.seit:
        z.notfall.ort_merken(e.spieler, e.ort, e.zeit)
    team.akku, team.gehoert, team.still = e.daten.get("akku"), z.spielzeit(), False
    if z.runde is not None and neuer:  # one that says nothing clears the one before (S-54)
        z.runde.lagen.pop(e.team, None)
        if (lage := e.daten.get("lage")) is not None:
            z.runde.lagen[e.team] = lage
        if e.team == z.runde.team:
            tempo = e.daten.get("tempo")
            z.runde.gefahren |= tempo == z.runde.tempo == SCHNELL
            z.runde.tempo = tempo
            z.runde.platz_lage = e.daten.get("platz")
            z.runde.platz_merken(z.phase, e.ort)
    z.ohne_standort.discard(e.team)
    if not z.ohne_standort:
        z._loesen(KEIN_STANDORT)


@_bei("standort_fehlt")
def _standort_fehlt(z: Zustand, e: Ereignis) -> None:
    z.ohne_standort.add(e.team)
    z._stoppen(KEIN_STANDORT)


@_bei("ortung_still")
def _ortung_still(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team].still = True


@_bei("ortungshandy_gewechselt")
def _ortungshandy_gewechselt(z: Zustand, e: Ereignis) -> None:
    z.handy_setzen(e.team, e.spieler)


@_bei("verkehrsmittel")
def _verkehrsmittel(z: Zustand, e: Ereignis) -> None:
    z.runde.im_verkehrsmittel = z.runde.gefahren = e.daten["drin"]
    if e.spieler is not None:  # said by hand, perhaps before the departure: only a drive ends it (S-24)
        z.runde.tempo, z.runde.gefahren = None, False


@_bei("mitte_gesetzt")
def _mitte_gesetzt(z: Zustand, e: Ereignis) -> None:
    z.runde.mitte_gesetzt, z.runde.mitte = True, e.ort
    z.runde.ausserhalb_seit = None  # measured anew from the new centre
    z.runde.zone_setzen(e.zeit, set())
    z.runde.lagen.clear()
    # Pressed during the standstill it names the missing place, before that it is only a centre (S-23, S-96)
    if e.team in z.ohne_standort and e.zeit >= z.steht_ab():
        z.runde.mitte_statt_ort = True
        z.ohne_standort.discard(e.team)
        if not z.ohne_standort:
            z._loesen(KEIN_STANDORT)


@_bei("versteckzeit_verlaengert")
def _versteckzeit_verlaengert(z: Zustand, e: Ereignis) -> None:
    z.runde.verlaengert = True
    z.runde.versteck_ende = z.spielzeit() + timedelta(minutes=e.daten["minuten"])


@_bei("suche_begonnen")
def _suche_begonnen(z: Zustand, e: Ereignis) -> None:
    r, jetzt = z.runde, z.spielzeit()
    z.phase = SUCHEN
    if r.umzug_seit is None:
        r.suche_ab, r.suche_seit = jetzt, z.zeit
        return
    r.gestanden += jetzt - r.umzug_seit
    r.umzug_dauer += jetzt - r.umzug_seit
    r.standzeiten.append((r.umzug_seit, jetzt))
    r.umzug_seit = None
    if r.ausserhalb_seit is not None:  # leaving counts from the search on (S-52)
        r.ausserhalb_seit = jetzt


@_bei("zone_verlassen")
def _zone_verlassen(z: Zustand, e: Ereignis) -> None:
    z.runde.ausserhalb_seit = z.spielzeit()


@_bei("versteckzeit_steht")
def _versteckzeit_steht(z: Zustand, e: Ereignis) -> None:
    z.runde.steht_seit = z.spielzeit()


@_bei("zone_betreten")
def _zone_betreten(z: Zustand, e: Ereignis) -> None:
    r = z.runde
    if r.steht_seit is not None:
        r.gestanden += z.spielzeit() - r.steht_seit
        r.standzeiten.append((r.steht_seit, z.spielzeit()))
    r.ausserhalb_seit = r.steht_seit = None


@_bei("sucher_in_zone")
def _sucher_in_zone(z: Zustand, e: Ereignis) -> None:
    z.runde.zone_setzen(e.zeit, z.runde.in_zone | {e.team})


@_bei("sucher_aus_zone")
def _sucher_aus_zone(z: Zustand, e: Ereignis) -> None:
    z.runde.zone_setzen(e.zeit, z.runde.in_zone - {e.team})


@_bei("endphase_begonnen")
def _endphase_begonnen(z: Zustand, e: Ereignis) -> None:
    z.phase = ENDPHASE
    team = z.teams[z.runde.team]
    if team.ort_zeit is not None and z.zeit - team.ort_zeit <= PLATZ_ALTER:
        z.runde.platz_merken(z.phase, team.ort)


@_bei("endphase_vorbei")
def _endphase_vorbei(z: Zustand, e: Ereignis) -> None:
    z.phase = SUCHEN
    z.runde.platz, z.runde.platz_lage, z.runde.vom_platz = None, None, False


@_bei("platz_verlassen")
def _platz_verlassen(z: Zustand, e: Ereignis) -> None:
    z.runde.vom_platz = True


@_bei("platz_betreten")
def _platz_betreten(z: Zustand, e: Ereignis) -> None:
    z.runde.vom_platz = False


@_bei("thermometer_begonnen")
def _thermometer_begonnen(z: Zustand, e: Ereignis) -> None:
    z.runde.thermometer[e.team] = e.ort


@_bei("frage_gestellt")
def _frage_gestellt(z: Zustand, e: Ereignis) -> None:
    faellig = z.spielzeit() + timedelta(minutes=e.daten["minuten"])
    # Older events do not say whether it is a photo question: without a fixed answer the hiders deliver it
    daten = {"foto": e.daten.get("antwort") is None, **e.daten}
    z.runde.fragen_zahl = e.daten["nr"]
    z.runde.gefragt[e.team] = z.runde.gefragt.get(e.team, 0) + 1
    start = z.runde.thermometer.pop(e.team, None) if e.daten["art"] == "thermometer" else None
    z.runde.fragen[e.team] = Frage(
        e.daten["nr"], e.daten["art"], faellig, daten, z.zeit, e.ort, start, e.spieler
    )


@_bei("antwort_gesendet")
def _antwort_gesendet(z: Zustand, e: Ereignis) -> None:
    f, antwort = z.runde.fragen.pop(e.daten["fuer"]), e.daten["antwort"]
    z.runde.antworten.append(Antwort(e.daten["fuer"], f.art, f.daten, antwort, f.ort, f.start))
    if isinstance(antwort, dict) and "foto" in antwort:
        z.fotos[antwort["foto"]] = (z.runde.team, e.daten["fuer"])


@_bei("frage_vetiert")
def _frage_vetiert(z: Zustand, e: Ereignis) -> None:
    f = z.runde.fragen.pop(e.daten["fuer"])
    z.runde.antworten.append(Antwort(e.daten["fuer"], f.art, f.daten, None, f.ort, f.start, veto=True))


@_bei("frage_verfallen")
def _frage_verfallen(z: Zustand, e: Ereignis) -> None:
    """Another one takes its place, so it does not count (S-136)."""
    del z.runde.fragen[e.daten["fuer"]]
    z.runde.gefragt[e.daten["fuer"]] -= 1


@_bei("karten_gemischt")
def _karten_gemischt(z: Zustand, e: Ereignis) -> None:
    """The whole order stands in the history, so a changed deck never changes a running game."""
    z.runde.gemischt, z.runde.stapel, z.runde.abgelegt = True, list(e.daten["stapel"]), []


@_bei("karten_gezogen")
def _karten_gezogen(z: Zustand, e: Ereignis) -> None:
    r, gezogen = z.runde, e.daten["karten"]
    r.stapel = [k for k in r.stapel if k not in gezogen]
    r.ziehungen_zahl = e.daten["nr"]
    r.ziehungen[e.daten["nr"]] = Ziehung(e.daten["nr"], list(gezogen), e.daten["behalten"])


@_bei("karten_gewaehlt")
def _karten_gewaehlt(z: Zustand, e: Ereignis) -> None:
    r = z.runde
    ziehung, behalten, weg = r.ziehungen.pop(e.daten["nr"]), e.daten["karten"], e.daten["abgeworfen"]
    r.ablegen([k for k in ziehung.karten if k not in behalten] + weg)
    r.hand = [k for k in r.hand if k not in weg] + behalten


@_bei("karte_gespielt")
def _karte_gespielt(z: Zustand, e: Ereignis) -> None:
    """`weg`: other cards handed in with it, `neu`: a copy, `platz`: more room on the hand."""
    r, weg = z.runde, [e.daten["karte"], *e.daten.get("weg", ())]
    r.gespielt.append(e.daten["karte"])
    r.ablegen(weg)
    r.hand = [k for k in r.hand if k not in weg] + list(e.daten.get("neu", ()))
    r.kopien += len(e.daten.get("neu", ()))
    r.hand_extra += e.daten.get("platz", 0)


@_bei("karte_abgeworfen")
def _karte_abgeworfen(z: Zustand, e: Ereignis) -> None:
    z.runde.hand.remove(e.daten["karte"])
    z.runde.ablegen([e.daten["karte"]])


@_bei("umzug_begonnen")
def _umzug_begonnen(z: Zustand, e: Ereignis) -> None:
    """Hiding time once more, but the hiding clock stands. What was answered or asked is about the old zone
    (S-113, S-138)."""
    r, jetzt = z.runde, z.spielzeit()
    _zone_betreten(z, e)
    if e.ort is not None:
        r.alte_zonen.append(e.ort)
    r.umgezogen, r.umzug_seit = True, jetzt
    r.versteck_ende = jetzt + timedelta(minutes=e.daten["minuten"])
    r.mitte, r.mitte_gesetzt, r.mitte_statt_ort = None, False, False
    r.verlaengert, r.im_verkehrsmittel, r.gefahren, r.tempo = False, False, False, None
    r.zone_setzen(e.zeit, set())
    r.lagen.clear()
    r.platz, r.platz_lage, r.vom_platz = None, None, False
    r.fragen.clear()
    for antwort in r.antworten:
        antwort.gueltig = False
    for ziehung in r.ziehungen.values():
        r.ablegen(ziehung.karten)
    r.ziehungen.clear()
    z.phase = VERSTECKEN
    z.abschnitt_ab = z.zeit  # what happened before is about the old zone (S-94)


@_bei("fluch_verhaengt")
def _fluch_verhaengt(z: Zustand, e: Ereignis) -> None:
    """The same curse again begins when the first one is over (S-139)."""
    r, d = z.runde, e.daten
    r.flueche_zahl, bis = d["nr"], None
    if d.get("minuten") is not None:
        gleiche = [f.bis for f in r.flueche.values() if (f.fuer, f.art) == (d["fuer"], d["art"]) and f.bis]
        bis = max(gleiche, default=z.spielzeit()) + timedelta(minutes=d["minuten"])
    r.flueche[d["nr"]] = Fluch(d["nr"], d["art"], d["fuer"], bis, d["sperrt"], d["treppen"])


@_bei("fluch_beendet")
def _fluch_beendet(z: Zustand, e: Ereignis) -> None:
    """Without `privat` an opt-out is from an older version, which ended the curse for the hiders too.
    One that was private without saying so gets `privat` when the history is read (`ablage.lesen`)."""
    if e.daten.get("privat"):
        z.runde.flueche[e.daten["nr"]].erlassen = True
        return
    fluch = z.runde.flueche.pop(e.daten["nr"])
    if (foto := e.daten.get("foto")) is not None:
        z.fotos[foto["foto"]] = (z.runde.team, fluch.fuer)
        beweis = {"nr": fluch.nr, "art": fluch.art, "fuer": fluch.fuer, "foto": foto["foto"]}
        z.runde.beweise.append(beweis)


@_bei("treppen_gewaehlt")
def _treppen_gewaehlt(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team].ohne_treppen = e.daten["ohne"]


@_bei("fund_gemeldet")
def _fund_gemeldet(z: Zustand, e: Ereignis) -> None:
    r, jetzt = z.runde, z.spielzeit()
    weg, weg_um = r.verworfen.get(e.team, (NULL, e.zeit))
    damals = min(max(z.spielzeit_damals(e.zeit), r.suche_ab, weg), jetzt)
    # Whoever came while an earlier claim was being settled gains nothing, also if that one fell away. A claim
    # that arrives late may still be the earlier one (S-153)
    dasselbe = r.funde or any(damals - w <= FUND_NACHLAUF for w, _ in r.verworfen.values())
    if not dasselbe or damals < r.fund_ab[0]:
        r.fund_ab = damals, max(e.zeit, weg_um)
    r.funde[e.team] = Fund(z.zeit, damals, jetzt, z.versteckt_damals(damals))


@_bei("fund_bestritten")
def _fund_bestritten(z: Zustand, e: Ereignis) -> None:
    z.runde.funde[e.daten["von"]].stand = "streit"
    z._stoppen(STREIT)


@_bei("fund_verworfen")
def _fund_verworfen(z: Zustand, e: Ereignis) -> None:
    del z.runde.funde[e.daten["von"]]
    z.runde.verworfen[e.daten["von"]] = z.spielzeit(), z.zeit
    z._streit_pruefen()


@_bei("fund_bestaetigt")
def _fund_bestaetigt(z: Zustand, e: Ereignis) -> None:
    z.runde.funde[e.daten["von"]].stand = "bestaetigt"
    z.runde.fragen.clear()
    z.phase = GEFUNDEN
    z._streit_pruefen()


@_bei("schluss_erreicht")
def _schluss_erreicht(z: Zustand, e: Ereignis) -> None:
    z._stoppen(SCHLUSS)


@_bei("runde_beendet")
def _runde_beendet(z: Zustand, e: Ereignis) -> None:
    # Histories from before the scoring name neither seekers nor questions; the round itself still knows them
    r = z.runde
    frueher = {
        "sucher": sorted(t for t in z.aktive_teams() if t != e.team),
        "gesucht": r.suche_ab is not None,
        "fragen": dict(r.gefragt),
        "gespielt": list(r.gespielt),
    }
    z.runden.append(frueher | e.daten["ergebnis"])
    z.regeln_letzte = z.regeln  # locked during the round
    z.runde = None
    z.abschnitt_ab = z.zeit
    z.naechstes_team = e.daten["naechstes"]
    z.phase = WECHSEL
    z.stopps.discard(STREIT)
    z.ohne_standort.clear()
    z._loesen(KEIN_STANDORT)


@_bei("spiel_beendet")
def _spiel_beendet(z: Zustand, e: Ereignis) -> None:
    z.uhr_stand, z.laeuft_seit = z.spielzeit(), None
    z.phase, z.ende_grund, z.naechstes_team = ENDE, e.daten["grund"], None
    z.stopps.clear()
    z.ohne_standort.clear()
    z.notfall = None


@_bei("pause_begonnen")
def _pause_begonnen(z: Zustand, e: Ereignis) -> None:
    z._stoppen(PAUSE)


@_bei("pause_beendet")
def _pause_beendet(z: Zustand, e: Ereignis) -> None:
    z._loesen(PAUSE)


@_bei("nachtruhe_begonnen")
def _nachtruhe_begonnen(z: Zustand, e: Ereignis) -> None:
    z._stoppen(NACHTRUHE)


@_bei("nachtruhe_beendet")
def _nachtruhe_beendet(z: Zustand, e: Ereignis) -> None:
    z._loesen(NACHTRUHE)


@_bei("notfall_ausgeloest")
def _notfall_ausgeloest(z: Zustand, e: Ereignis) -> None:
    z._stoppen(NOTFALL)
    if z.notfall is None:
        z.notfall = Notfall(z.zeit)
    z.notfall.seit = z.zeit
    z.notfall.wahl.clear()
    z.notfall.rufe[e.spieler] = e.zeit
    z.notfall.ort_merken(e.spieler, e.ort, e.zeit)


@_bei("notfall_standort")
def _notfall_standort(z: Zustand, e: Ereignis) -> None:
    z.notfall.ort_merken(e.spieler, e.ort, e.zeit)


@_bei("notfall_zugestimmt")
def _notfall_zugestimmt(z: Zustand, e: Ereignis) -> None:
    z.notfall.wahl[e.team] = e.daten.get("wie", WEITER)


@_bei("notfall_beendet")
def _notfall_beendet(z: Zustand, e: Ereignis) -> None:
    z.notfall = None
    z._loesen(NOTFALL)
