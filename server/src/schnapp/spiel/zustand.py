"""State of a game. Changed only by `anwenden` from events, so it can be rebuilt from the history.
Its parts stand in `bausteine.py`, what each event does in `ereignisse/`."""

from __future__ import annotations

from copy import deepcopy
from dataclasses import dataclass, field, replace
from datetime import datetime, timedelta
from typing import Any

from schnapp.spiel.bausteine import (
    ANFAHRT,
    BEENDEN,
    DA,
    DRAUSSEN,
    DRIN,
    ENDE,
    ENDPHASE,
    ENTSCHEID_FRIST,
    FAHRT_HOECHSTENS,
    FUND_NACHLAUF,
    GEFUNDEN,
    KEIN_STANDORT,
    LANGSAM,
    LOBBY,
    NACHTRUHE,
    NOTFALL,
    NULL,
    ORTUNG_FEHLT,
    PAUSE,
    PLATZ_ALTER,
    PLATZ_GENAU_M,
    RUNDENPHASEN,
    SCHLUSS,
    SCHNELL,
    STREIT,
    SUCHEN,
    SUCHPHASEN,
    VERSTECKEN,
    WECHSEL,
    WEG,
    WEITER,
    WIEDERHOLEN,
    WIEDERHOLT,
    Antwort,
    Ereignis,
    Fluch,
    Frage,
    Fund,
    Notfall,
    Ort,
    Runde,
    Spieler,
    Team,
    Ziehung,
)
from schnapp.spiel.ereignisse import ANWENDEN
from schnapp.spiel.regeln import Regeln

__all__ = [
    "ANFAHRT",
    "BEENDEN",
    "DA",
    "DRAUSSEN",
    "DRIN",
    "ENDE",
    "ENDPHASE",
    "ENTSCHEID_FRIST",
    "FAHRT_HOECHSTENS",
    "FUND_NACHLAUF",
    "GEFUNDEN",
    "KEIN_STANDORT",
    "LANGSAM",
    "LOBBY",
    "NACHTRUHE",
    "NOTFALL",
    "NULL",
    "ORTUNG_FEHLT",
    "PAUSE",
    "PLATZ_ALTER",
    "PLATZ_GENAU_M",
    "RUNDENPHASEN",
    "SCHLUSS",
    "SCHNELL",
    "STREIT",
    "SUCHEN",
    "SUCHPHASEN",
    "VERSTECKEN",
    "WECHSEL",
    "WEG",
    "WEITER",
    "WIEDERHOLEN",
    "WIEDERHOLT",
    "Antwort",
    "Ereignis",
    "Fluch",
    "Frage",
    "Fund",
    "Notfall",
    "Ort",
    "Runde",
    "Spieler",
    "Team",
    "Ziehung",
    "Zustand",
    "ereignisarten",
]


@dataclass
class Zustand:
    modus: str = ""
    zeitzone: str = ""
    gastgeber: str = ""
    regeln: Regeln = None  # type: ignore[assignment]  # set by the first event
    regeln_version: int = 1
    regeln_letzte: Regeln | None = None  # of the last finished round
    seq: int = 0
    folge: int = 0  # `Ereignis.reihe` of the last event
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
        fahrt = self.runde.fahrt_verlauf if self.runde else []
        if not self.uhr_verlauf or zeit >= max(v[-1][0] for v in (self.uhr_verlauf, fahrt) if v):
            return False
        if next((faehrt for ab, faehrt in reversed(fahrt) if ab <= zeit), False):
            return False  # the ride stops the clock, but the phones go on telling where they are (S-166)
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
        self.folge = max(self.folge, e.reihe)
        self.zeit = e.gilt_ab if self.zeit is None else max(self.zeit, e.gilt_ab)
        ANWENDEN[e.art](self, e)
        self._fahrt_pruefen()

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

    def _fahrt_pruefen(self) -> None:
        """The ride itself stands still as soon as anything else stops the game (S-169)."""
        r = self.runde
        faehrt = self.stopps == {ANFAHRT}
        if r is not None and faehrt != (r.faehrt_seit() is not None):
            if not faehrt:
                r.fahrt += self.zeit - r.faehrt_seit()
                if r.fahrt >= FAHRT_HOECHSTENS:
                    r.fahrt = NULL
            r.fahrt_verlauf.append((self.zeit, faehrt))

    def _streit_pruefen(self) -> None:
        if STREIT in self.stopps and not any(f.stand == "streit" for f in self.runde.funde.values()):
            self._loesen(STREIT)


def ereignisarten() -> tuple[str, ...]:
    return tuple(ANWENDEN)
