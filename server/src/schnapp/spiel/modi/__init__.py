"""Game modes. A mode answers the questions the engine asks; it never changes the state itself."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING, Any, ClassVar

from schnapp.spiel import wertung

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


class Modus:
    """Interface with the usual answers; a mode overrides what is different."""

    name: ClassVar[str]
    titel: ClassVar[str]
    mindest_teams: ClassVar[int] = 2
    # The hiding team has a zone with a centre; without it there is no zone clock and no final phase
    mit_zone: ClassVar[bool] = True
    # How long after the first claim other teams may still find; None: the first find ends the round
    fund_fenster: ClassVar[timedelta | None] = None
    # Whether a curse hits every seeking team or one the hiders choose
    fluch_trifft_alle: ClassVar[bool] = True

    def naechstes_team(self, z: Zustand) -> str | None:
        """Who hides next; None ends the game. Usual: everyone once per „Durchgang“, in order."""
        offen = [t for t in z.reihenfolge if z.teams[t].aktiv and z.runden_von(t) < z.regeln.durchgaenge]
        return min(offen, key=z.runden_von, default=None)

    def sieht_antwort(self, z: Zustand, team: str, frage_von: str) -> bool:
        """Whether a seeking team sees the answer to the question of `frage_von`."""
        return True

    def wertung(self, z: Zustand) -> list[dict[str, Any]]:
        """Teams with what they have reached so far, the best first."""
        return wertung.nach_zeit(z)

    def suchpunkte(self, ergebnis: dict[str, Any]) -> dict[str, int] | None:
        """What the seekers got for a round; None: nothing in this mode."""
        return None

    def karten(self, z: Zustand, ziehen: int, behalten: int) -> tuple[int, int]:
        """What the hiders draw and keep for one question, from the usual numbers of its kind: one card less
        to choose from per further seeking team, and with several at most one to keep (S-144)."""
        weitere = max(0, len(z.aktive_teams()) - 2)
        return max(1, ziehen - weitere), min(1, behalten) if weitere else behalten


_MODI: dict[str, Modus] = {}


def anmelden(modus: type[Modus]) -> type[Modus]:
    _MODI[modus.name] = modus()
    return modus


def modus(name: str) -> Modus:
    return _MODI[name]


def alle() -> tuple[str, ...]:
    return tuple(_MODI)


from schnapp.spiel.modi import klassisch, versus  # noqa: E402, F401  (they register themselves)
