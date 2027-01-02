"""What the state is made of: phases, reasons for a standstill, teams, round, questions, cards, finds."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from secrets import randbelow
from typing import Any
from uuid import UUID

from schnapp.spiel import karten

Ort = dict[str, Any]
NULL = timedelta()

LOBBY, VERSTECKEN, SUCHEN, ENDPHASE = "lobby", "verstecken", "suchen", "endphase"
GEFUNDEN, WECHSEL, ENDE = "gefunden", "wechsel", "ende"
ANFAHRT = "anfahrt"  # everybody rides along until the hiders drop the seekers; also stops the clocks (D-46)
WEITER, WIEDERHOLEN, BEENDEN = "weiter", "wiederholen", "beenden"  # after an emergency
WIEDERHOLT = "wiederholt"  # such a round counts for nobody
SUCHPHASEN = (SUCHEN, ENDPHASE)
RUECKNAHME_FRIST = timedelta(minutes=2)  # after the server received the drop (S-168)
FAHRT_HOECHSTENS = timedelta(hours=3)  # of riding, then the game pauses by itself (S-169)
ENTSCHEID_FRIST = timedelta(minutes=5)  # after a claim, until the host may decide it (S-62)
RUNDENPHASEN = (ANFAHRT, VERSTECKEN, SUCHEN, ENDPHASE, GEFUNDEN)

# Reasons why all clocks stand still
PAUSE, NACHTRUHE, STREIT = "pause", "nachtruhe", "streit"
ORTUNG_FEHLT = {"ortung_aus", "standort", "genauer_standort"}  # permissions without which nothing is located
DRIN, DRAUSSEN = "drin", "draussen"
SCHNELL, LANGSAM = "schnell", "langsam"
_ANFANG, SCHRITT = datetime(1970, 1, 1, tzinfo=UTC), 1000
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
    folge: int | None = None  # see `reihe`; None: stored before there was one

    @property
    def gilt_ab(self) -> datetime:
        return self.wirksam or self.zeit

    @property
    def reihe(self) -> int:
        """Order within the game, for the phones: near the microseconds when the server received it, but
        every event has a higher one than the one before, whatever the clock does."""
        return mikrosekunden(self.empfangen) if self.folge is None else self.folge


def mikrosekunden(zeit: datetime) -> int:
    return (zeit - _ANFANG) // timedelta(microseconds=1)


def naechste_reihe(letzte: int, empfangen: datetime) -> int:
    """The step after a tie is random: an even one would tell how many hidden events lie between."""
    return max(mikrosekunden(empfangen), letzte + 1 + randbelow(SCHRITT))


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
    startpunkt: Ort | None = None  # None during the ride: nobody has been dropped yet
    abgesetzt_um: datetime | None = None  # when the server received the drop
    fahrt: timedelta = NULL  # ridden up to the last standstill; begins anew after the limit (S-169)
    fahrt_pause: bool = False  # the game paused by itself after that limit
    fahrt_verlauf: list[tuple[datetime, bool]] = field(default_factory=list)  # from when, rides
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

    def faehrt_seit(self) -> datetime | None:
        """Since when everybody rides along without another standstill."""
        return self.fahrt_verlauf[-1][0] if self.fahrt_verlauf and self.fahrt_verlauf[-1][1] else None

    def zuruecknehmen_bis(self) -> datetime | None:
        """Until when the drop can be taken back; None: not at all (S-168)."""
        return (
            None if self.abgesetzt_um is None or self.mitte_gesetzt else self.abgesetzt_um + RUECKNAHME_FRIST
        )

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
