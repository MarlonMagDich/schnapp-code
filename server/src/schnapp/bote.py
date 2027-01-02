"""Takes the notifications from the events of a game and the chat to the phones; nobody waits for it.

One messenger per game: what happened first leaves first, and what piles up meanwhile is put together. In
memory: a restart of the server loses what has not left yet; the app shows everything when it is opened."""

from __future__ import annotations

import asyncio
import logging
import time
from collections import defaultdict
from collections.abc import Coroutine
from typing import Any
from uuid import UUID

from schnapp import chat
from schnapp.ablage import Ablage
from schnapp.logs import describe
from schnapp.mitteilungen import Post, Zusatz, leise_konten, verteilen
from schnapp.push import Push
from schnapp.spiel.zustand import Ereignis, Zustand

log = logging.getLogger(__name__)

CHAT_ABSTAND = 30.0  # seconds between two notifications about the same chat
ABSCHIED = 3.0  # seconds the end of the server waits for messages under way


class Bote:
    def __init__(self, ablage: Ablage, push: Push):
        self._ablage, self._pool, self._push = ablage, ablage.pool, push
        ablage.melder = self.neue_ereignisse
        self._post: dict[UUID, dict[str, Post]] = {}  # by game and account; a game in here has a messenger
        self._aufgaben: set[asyncio.Task] = set()
        self._spaeter: set[asyncio.Task] = set()  # only sleeping
        # By game, account and chat: when its last notification left. Only the last CHAT_ABSTAND seconds
        self._chat_um: dict[tuple[UUID, UUID, str], float] = {}
        self._chat_spaeter: dict[tuple[UUID, UUID, str], str] = {}  # with the newest message
        self._folge = 0

    def neue_ereignisse(self, spiel: UUID, z: Zustand, ereignisse: list[Ereignis]) -> None:
        """Called under the lock of the game, after the events were stored. Never fails: the game goes on."""
        try:
            neu = verteilen(z, ereignisse, spiel)
            folge = self._naechste_folge()
            for p in neu.values():
                p.folge = folge
            self._einwerfen(spiel, neu)
        except Exception as fehler:
            log.error("notifications of game %s: %s", spiel, describe(fehler))

    def _naechste_folge(self) -> int:
        """Microseconds, so that it also grows over a restart."""
        self._folge = max(self._folge + 1, time.time_ns() // 1000)
        return self._folge

    def _einwerfen(self, spiel: UUID, neu: dict[str, Post]) -> None:
        if not neu:
            return
        unterwegs = spiel in self._post
        post = self._post.setdefault(spiel, {})
        for konto, p in neu.items():
            if konto in post:
                post[konto].danach(p)
            else:
                post[konto] = p
        if not unterwegs:
            self._starten(self._austragen(spiel))

    def _starten(self, tun: Coroutine[Any, Any, None], *, spaeter: bool = False) -> None:
        aufgabe, wo = asyncio.create_task(tun), self._spaeter if spaeter else self._aufgaben
        wo.add(aufgabe)
        aufgabe.add_done_callback(wo.discard)

    async def _austragen(self, spiel: UUID) -> None:
        while post := self._post[spiel]:
            self._post[spiel] = {}
            gleiche: dict[tuple, list[UUID]] = defaultdict(list)
            for konto, p in post.items():
                weg = tuple(sorted(p.weg, key=str))
                for art in p.arten.values() or [None]:
                    gleiche[art, weg, p.leise, p.zusatz(art)].append(UUID(konto))
                    weg = ()
            await asyncio.gather(
                *(self._senden(konten, art, spiel, *rest) for (art, *rest), konten in gleiche.items())
            )
        del self._post[spiel]

    async def _senden(
        self,
        konten: list[UUID],
        art: str | None,
        spiel: UUID,
        weg: tuple[str | int, ...],
        leise: bool,
        zusatz: Zusatz,
    ) -> None:
        try:
            await self._push.senden(konten, art, spiel, weg, leise, zusatz)
        except Exception as fehler:  # e.g. the database is away
            log.warning("notification not sent: %s", type(fehler).__name__)

    def neue_nachricht(self, spiel: UUID, konto: str, kennung: UUID, *, team: bool) -> None:
        self._starten(self._chat(spiel, konto, str(kennung), team))

    async def _chat(self, spiel: UUID, konto: str, kennung: str, team: bool) -> None:
        """At once, but not for every line of a lively chat: what follows within CHAT_ABSTAND is one more."""
        art = "chat_team" if team else "chat_alle"
        try:
            async with self._pool.connection() as conn:
                wer = await chat.empfaenger(conn, spiel, konto, team=team)
        except Exception as fehler:
            log.warning("notification not sent: %s", type(fehler).__name__)
            return
        jetzt = time.monotonic()
        self._chat_um = {k: um for k, um in self._chat_um.items() if jetzt - um < CHAT_ABSTAND}
        sofort = [k for k in wer if (spiel, k, art) not in self._chat_um]
        for k in wer:
            if k not in sofort:
                wartet = (spiel, k, art) in self._chat_spaeter
                self._chat_spaeter[spiel, k, art] = kennung
                if not wartet:
                    self._starten(self._chat_nachholen(spiel, k, art), spaeter=True)
        await self._chat_senden(spiel, sofort, art, kennung)

    async def _chat_nachholen(self, spiel: UUID, konto: UUID, art: str) -> None:
        frei = self._chat_um.get((spiel, konto, art), 0.0) + CHAT_ABSTAND
        await asyncio.sleep(max(0.0, frei - time.monotonic()))
        kennung = self._chat_spaeter.pop((spiel, konto, art))
        await self._chat_senden(spiel, [konto], art, kennung)

    async def _chat_senden(self, spiel: UUID, konten: list[UUID], art: str, kennung: str) -> None:
        if not konten:
            return
        zusatz = Zusatz(self._naechste_folge(), kennung)
        for k in konten:
            self._chat_um[spiel, k, art] = time.monotonic()
        try:
            still = await self._ablage.ansehen(spiel, lambda s: leise_konten(s.z))
        except Exception as fehler:
            log.warning("notification not sent: %s", type(fehler).__name__)
            return
        laut = [k for k in konten if str(k) not in still]
        for gruppe, leise in ((laut, False), ([k for k in konten if str(k) in still], True)):
            if gruppe:
                await self._senden(gruppe, art, spiel, (), leise, zusatz)

    async def schliessen(self) -> None:
        if self._aufgaben:
            await asyncio.wait(self._aufgaben, timeout=ABSCHIED)
        for aufgabe in [*self._aufgaben, *self._spaeter]:
            aufgabe.cancel()
