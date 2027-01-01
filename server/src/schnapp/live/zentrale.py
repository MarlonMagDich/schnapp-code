"""Who is connected to which game, and the stream of each game with connections."""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field
from typing import Any
from uuid import UUID

from schnapp.ablage import Ablage, lesen
from schnapp.errors import ApiError
from schnapp.live.strom import Luecke, Strom
from schnapp.logs import describe
from schnapp.spiel import zustand as zs
from schnapp.spiel.kern import Aktion
from schnapp.spiel.zustand import Ereignis

log = logging.getLogger(__name__)

JE_KONTO = 3  # connections per game; a phone that changes networks leaves dead ones behind
GASTGEBER_GEDULD = 30  # seconds without a connection until the host counts as out of reach


@dataclass(eq=False)
class Verbindung:
    """One connection: what it has got so far. The sender looks at the stream whenever `neu` is set, so
    nothing piles up here, however slow the phone is."""

    spiel: UUID
    konto: str
    nr: int = 0
    gesehen: dict[str, Any] = field(default_factory=dict)
    chat: dict[str, int] = field(default_factory=dict)  # last `stand` sent of each chat
    chat_neu: bool = True  # look into the chat before waiting again
    neu: asyncio.Event = field(default_factory=asyncio.Event)
    beendet: bool = False

    def beenden(self) -> None:
        self.beendet = True
        self.neu.set()


@dataclass(eq=False)
class Tisch:
    strom: Strom
    verbindungen: list[Verbindung] = field(default_factory=list)
    gastgeber_weg: float | None = None


class Zentrale:
    def __init__(self, ablage: Ablage):
        self.ablage = ablage
        self._tische: dict[UUID, Tisch] = {}
        ablage.beobachter = self.neue_ereignisse

    async def verbinden(self, spiel: UUID, konto: str) -> tuple[Verbindung, Strom]:
        async with self.ablage.sperre(spiel):
            tisch = self._tische.get(spiel)
            if tisch is None:
                tisch = Tisch(await self._laden(spiel))
            if not tisch.strom.dabei(konto):  # also an unknown game: no difference to a foreign one
                raise ApiError("nicht_dabei")
            self._tische[spiel] = tisch
            eigene = [v for v in tisch.verbindungen if v.konto == konto]
            for alt in eigene[: max(0, len(eigene) - JE_KONTO + 1)]:
                self.trennen(alt)
            self._tische[spiel] = tisch  # `trennen` may have cleared an empty table
            verbindung = Verbindung(spiel, konto)
            tisch.verbindungen.append(verbindung)
            return verbindung, tisch.strom

    async def _laden(self, spiel: UUID) -> Strom:
        strom = Strom(self.ablage.karten_aus)
        async with self.ablage.pool.connection() as conn, conn.transaction():
            async for e in lesen(conn, spiel):
                strom.anwenden(e)
        return strom

    def trennen(self, verbindung: Verbindung) -> None:
        verbindung.beenden()
        tisch = self._tische.get(verbindung.spiel)
        if tisch is None or verbindung not in tisch.verbindungen:
            return
        tisch.verbindungen.remove(verbindung)
        if not tisch.verbindungen:
            del self._tische[verbindung.spiel]

    def neu_lesen(self, spiel: UUID) -> None:
        """The stored history was changed (places emptied): nobody goes on with the old copy. Under the lock
        of the game; the phones connect again by themselves."""
        self.ablage.vergessen(spiel)
        if (tisch := self._tische.pop(spiel, None)) is not None:
            for v in tisch.verbindungen:
                v.beenden()

    def konto_trennen(self, konto: str) -> None:
        for tisch in list(self._tische.values()):
            for v in [v for v in tisch.verbindungen if v.konto == konto]:
                self.trennen(v)

    def neue_ereignisse(self, spiel: UUID, ereignisse: list[Ereignis]) -> None:
        """Called under the lock of the game, after the events were stored."""
        tisch = self._tische.get(spiel)
        if tisch is None:
            return
        try:
            for e in ereignisse:
                tisch.strom.anwenden(e)
        except Exception as fehler:
            # Never send from a wrong state: everybody connects again and the stream is read anew
            if not isinstance(fehler, Luecke):
                log.error("stream of game %s failed: %s", spiel, describe(fehler))
            del self._tische[spiel]
            for v in tisch.verbindungen:
                v.beenden()
            return
        wechsler = {e.spieler for e in ereignisse if e.art == "spieler_beigetreten"}
        for v in tisch.verbindungen:
            v.chat_neu |= v.konto in wechsler  # another team, another chat
            v.neu.set()

    def neue_nachricht(self, spiel: UUID) -> None:
        """Something in a chat of this game changed; each connection reads what its person may see."""
        if (tisch := self._tische.get(spiel)) is not None:
            for v in tisch.verbindungen:
                v.chat_neu = True
                v.neu.set()

    async def entfernte_melden(self) -> None:
        """Texts removed by the admin's script or with an account, and accounts suspended by it."""
        if not self._tische:
            return
        async with self.ablage.pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT DISTINCT game_id FROM messages WHERE removed_at > now() - interval '1 minute'"
            )
            spiele = [z[0] for z in await cursor.fetchall()]
            cursor = await conn.execute(
                "SELECT id::text FROM accounts WHERE blocked_at > now() - interval '1 minute'"
            )
            gesperrt = [z[0] for z in await cursor.fetchall()]
        for spiel in spiele:
            self.neue_nachricht(spiel)
        for konto in gesperrt:
            self.konto_trennen(konto)

    async def gastgeber_pruefen(self) -> None:
        """Tells the engine whether the host can be reached (S-81). Only for games with a connection: without
        one nobody could take over, and after a restart everybody first has to come back."""
        for spiel, tisch in list(self._tische.items()):
            z = tisch.strom.z
            if z.phase == zs.ENDE:
                continue
            da = any(v.konto == z.gastgeber for v in tisch.verbindungen)
            if da:
                tisch.gastgeber_weg = None
            elif tisch.gastgeber_weg is None:
                tisch.gastgeber_weg = time.monotonic()
            if da == (z.gastgeber_weg_seit is None):
                continue
            if da or time.monotonic() - tisch.gastgeber_weg >= GASTGEBER_GEDULD:
                jetzt = await self.ablage.jetzt(spiel)
                await self.ablage.ausfuehren(
                    spiel, Aktion("gastgeber_verbindung", jetzt, jetzt, daten={"da": da})
                )


async def wachen(zentrale: Zentrale, abstand: float = 5.0) -> None:
    while True:
        await asyncio.sleep(abstand)
        try:
            await zentrale.gastgeber_pruefen()
        except Exception as fehler:
            log.warning("hosts not checked: %s", type(fehler).__name__)
        try:
            await zentrale.entfernte_melden()
        except Exception as fehler:
            log.warning("removed texts not checked: %s", type(fehler).__name__)
