"""Register of what each event does to the state."""

from __future__ import annotations

from collections.abc import Callable
from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import Ereignis

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand

ANWENDEN: dict[str, Callable[[Zustand, Ereignis], None]] = {}


def _bei(*arten: str):
    def merken(f):
        for art in arten:
            ANWENDEN[art] = f
        return f

    return merken
