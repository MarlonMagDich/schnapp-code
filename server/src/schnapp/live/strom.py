"""The messages of one game, numbered separately for every player without gaps."""

from __future__ import annotations

from typing import Any

from schnapp.live import sichtbar
from schnapp.mitteilungen import folge, marke
from schnapp.spiel.zustand import Ereignis, Zustand


class Luecke(Exception):
    """An event is missing: the stream must be read from the database again."""


class Strom:
    """Follows the history with an own state. The numbers come only from the history and the filter, so they
    are the same after a restart. Whoever joins later gets messages from then on."""

    def __init__(self, karten_aus: frozenset[str] = frozenset()) -> None:
        self.z, self._karten_aus = Zustand(), karten_aus
        self._nachrichten: dict[str, list[dict[str, Any]]] = {}
        self._folgen: dict[str, int] = {}
        self._sichten: dict[str | None, dict[str, Any]] = {}

    def anwenden(self, e: Ereignis) -> None:
        if e.seq != self.z.seq + 1:
            raise Luecke
        self.z.anwenden(e)
        self._sichten.clear()
        gefiltert: dict[str | None, dict[str, Any] | None] = {}
        for wer, spieler in self.z.spieler.items():
            if not spieler.aktiv and not (e.art == "spieler_gegangen" and e.spieler == wer):
                continue
            if spieler.team not in gefiltert:
                n = sichtbar.nachricht(self.z, e, spieler.team)
                # The same name as in the notification, so that the phone tells it only once
                gefiltert[spieler.team] = None if n is None else {**n, "marke": marke(e)}
            if (n := gefiltert[spieler.team]) is not None:
                self._nachrichten.setdefault(wer, []).append(n)
                self._folgen[wer] = folge(e)

    def dabei(self, wer: str) -> bool:
        return self.z.dabei(wer)

    def zahl(self, wer: str) -> int:
        return len(self._nachrichten.get(wer, ()))

    def folge(self, wer: str) -> int:
        """How new the view is, by the last event this person may see: a later hidden one must not show."""
        return self._folgen.get(wer, 0)

    def ab(self, wer: str, nr: int, hoechstens: int) -> list[dict[str, Any]]:
        """Messages after number `nr`."""
        teil = self._nachrichten.get(wer, [])[nr : nr + hoechstens]
        return [{"nr": nr + i, **n} for i, n in enumerate(teil, 1)]

    def sicht(self, wer: str) -> dict[str, Any]:
        team = self.z.spieler[wer].team
        if team not in self._sichten:
            self._sichten[team] = sichtbar.sicht(self.z, team, self._karten_aus)
        return self._sichten[team]
