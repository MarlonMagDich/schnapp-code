"""One result per round, asked for when somebody wants to know. Nothing of it is ever stored: after a restart
it is asked for again, and with the round it is gone."""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field
from datetime import timedelta
from typing import TYPE_CHECKING
from uuid import UUID

import numpy as np

from schnapp.reichweite.dienst import Fahrplandienst, KeinFahrplan, modi
from schnapp.reichweite.erreichbar import FUSS_M_MIN, RAD_M_MIN, Erreichbar
from schnapp.spiel import fragen
from schnapp.spiel.fehler import Abgelehnt

if TYPE_CHECKING:
    from schnapp.ablage import Ablage
    from schnapp.spiel.kern import Abfrage, Spiel

log = logging.getLogger(__name__)

NOCHMAL_NACH = 30  # seconds after a failure
FEHLT, LUECKE, ALLES = "fahrplan_fehlt", "fahrplan_unvollstaendig", "reichweite_alles"
ENDGUELTIG = (LUECKE, ALLES)  # asking again in the same round changes nothing
ZU_WENIG = 0.005  # share of the game area: ruling out less is no answer worth its cards


def puffer_min(minuten: int) -> tuple[int, int]:
    """Head start and extra time at the end. The head start helps to catch a first vehicle that was late.
    It does not help at a later change: whoever gets a late connection the timetable had already lost is
    faster than the timetable, and so is whoever walks a long way between two stops. The extra time is for
    them. What neither covers (a late bus that runs once an hour) is noticed by `_pruefen`."""
    return min(20, 5 + minuten // 10), min(15, 5 + minuten // 20)


@dataclass
class _Runde:
    nr: int
    ergebnis: Erreichbar | None = None
    grund: str | None = None
    ab: float = 0  # a reason that may pass holds until then
    sperre: asyncio.Lock = field(default_factory=asyncio.Lock)


class _Sicht:
    """What the engine sees of one game (`kern.Fahrplan`)."""

    def __init__(self, runden: Runden, spiel: UUID):
        self._runden, self._spiel = runden, spiel

    def holen(self, nr: int) -> Erreichbar | None:
        r = self._runden.laufend.get(self._spiel)
        return r.ergebnis if r is not None and r.nr == nr else None

    def grund(self, nr: int) -> str | None:
        """Why there will be nothing in this round; a service that is only silent now may answer later."""
        if self._runden.dienst is None:
            return "reichweite_aus"
        r = self._runden.laufend.get(self._spiel)
        return r.grund if r is not None and r.nr == nr and r.grund in ENDGUELTIG else None


class Runden:
    def __init__(self, ablage: Ablage, dienst: Fahrplandienst | None):
        """`dienst` None: the question is switched off."""
        self._ablage, self.dienst = ablage, dienst
        self.laufend: dict[UUID, _Runde] = {}

    def sicht(self, spiel: UUID) -> _Sicht:
        return _Sicht(self, spiel)

    def vergessen(self, spiel: UUID) -> None:
        """The round is over."""
        self.laufend.pop(spiel, None)

    async def bereitstellen(self, spiel: UUID, konto: str) -> None:
        """Before the question is asked. Raises `Abgelehnt` if it is not possible."""

        def lesen(s: Spiel) -> Abfrage:
            if not s.z.dabei(konto):
                raise Abgelehnt("nicht_dabei")
            s.fragbar(s.z.spieler[konto].team, "reichweite", {})
            return s.reichweite_abfrage()

        await self._laden(spiel, await self._ablage.ansehen(spiel, lesen))

    async def nachholen(self, spiel: UUID) -> None:
        """An answer of this round whose area is gone after a restart. Without timetables it stays away."""

        def lesen(s: Spiel) -> Abfrage | None:
            r = s.z.runde
            beantwortet = r and any(a.art == "reichweite" and a.gueltig for a in r.antworten)
            if not beantwortet or s.lage().reichweite is not None or r.startpunkt is None:
                return None
            return s.reichweite_abfrage()

        if self.dienst is not None and (abfrage := await self._ablage.ansehen(spiel, lesen)) is not None:
            try:
                await self._laden(spiel, abfrage)
            except Abgelehnt as grund:
                log.warning("area of game %s not restored: %s", spiel, grund.code)

    async def _laden(self, spiel: UUID, abfrage: Abfrage) -> None:
        r = self.laufend.get(spiel)
        if r is None or r.nr != abfrage.runde:
            r = self.laufend[spiel] = _Runde(abfrage.runde)
        async with r.sperre:  # several teams at once ask the service only once
            if r.ergebnis is not None:
                return
            if r.grund is None or (r.grund not in ENDGUELTIG and time.monotonic() >= r.ab):
                r.grund = None
                try:
                    ergebnis = await self._rechnen(abfrage)
                    await self._ablage.ansehen(spiel, lambda s: self._pruefen(s, abfrage.runde, ergebnis))
                    if await asyncio.to_thread(_anteil, abfrage, ergebnis) < ZU_WENIG:
                        raise Abgelehnt(ALLES)
                    r.ergebnis = ergebnis
                except Abgelehnt as grund:
                    r.grund, r.ab = grund.code, time.monotonic() + NOCHMAL_NACH
                except KeinFahrplan:
                    r.grund, r.ab = FEHLT, time.monotonic() + NOCHMAL_NACH
            if r.grund is not None:
                raise Abgelehnt(r.grund)

    @staticmethod
    def _pruefen(s: Spiel, nr: int, ergebnis: Erreichbar) -> None:
        """The centre was reached, whatever the timetables say: without it in the area they have gaps."""
        if s.z.runde is None or s.z.runde.nr != nr or s.z.runde.mitte is None:
            raise Abgelehnt("falsche_phase")
        fragen.frage("reichweite").antwort(
            fragen.Lage(s.z.regeln.groesse, reichweite=ergebnis), {}, s.z.runde.startpunkt, s.z.runde.mitte
        )

    async def _rechnen(self, a: Abfrage) -> Erreichbar:
        rad = "rad" in a.mittel
        m_min, wahl, halte = RAD_M_MIN if rad else FUSS_M_MIN, modi(a.mittel), None
        if wahl:
            vorher, nachher = puffer_min(a.minuten)
            gesamt = vorher + a.minuten + nachher
            zeilen = await self.dienst.fahrzeiten(
                a.start, a.ab - timedelta(minutes=vorher), gesamt, wahl, rad=rad
            )
            if not zeilen[:, 3].any() and a.halte_nahe(a.minuten * m_min) is not False:
                raise Abgelehnt(LUECKE)
            # Travel times are whole minutes
            halte = np.column_stack([zeilen[:, :2], gesamt + 1 - zeilen[:, 2]])
        return await asyncio.to_thread(Erreichbar.rechnen, a.start, a.minuten, m_min, halte, a.grenzen)


def _anteil(a: Abfrage, ergebnis: Erreichbar) -> float:
    """How much of the game area would get dark."""
    ganz = sum(e.gebiet.area for e in a.ebenen)
    dunkel = sum(e.ausserhalb(ergebnis.form(e, fragen.RAND_M)).area for e in a.ebenen)
    return dunkel / ganz if ganz else 1.0
