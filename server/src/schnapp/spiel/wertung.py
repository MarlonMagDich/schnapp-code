"""Points and places, always worked out anew from the results of the rounds (S-151 to S-156).

Whole seconds and whole points only, so that everybody can check them with what the app shows.
"""

from __future__ import annotations

from collections.abc import Callable
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand

REGULAER = ("zeit", "alle_dran")  # other ends have no winner (S-156)
FINDER, IN_ZONE = 100, 50


def zaehlt(ergebnis: dict[str, Any]) -> bool:
    """Neither repeated nor broken off, and there was a search (S-155)."""
    return ergebnis["ende"] in ("gefunden", "spielende") and ergebnis["gesucht"]


def zeit_s(ergebnis: dict[str, Any]) -> int:
    """Hiding time with the time bonus."""
    return int(ergebnis["versteckt_s"]) + 60 * ergebnis["zeitbonus_min"]


def suchpunkte(ergebnis: dict[str, Any]) -> dict[str, int]:
    """What each seeking team of a round got for it (S-153)."""
    return {
        t: FINDER if t in ergebnis["finder"] else IN_ZONE if t in ergebnis["in_zone"] else 0
        for t in ergebnis["sucher"]
    }


def laengste(z: Zustand, team: str) -> int | None:
    """The longest hiding time of a team; None: has not hidden yet."""
    return max((zeit_s(r) for r in z.runden if r["team"] == team and zaehlt(r)), default=None)


def gerundet(zaehler: int, nenner: int) -> int:
    """Half a point counts up."""
    return (2 * zaehler + nenner) // (2 * nenner)


def nach_zeit(z: Zustand) -> list[dict[str, Any]]:
    """The longest hiding time wins (S-151)."""
    return raenge([{"team": t, "zeit_s": laengste(z, t)} for t in z.aktive_teams()], lambda w: w["zeit_s"])


def nach_punkten(z: Zustand) -> list[dict[str, Any]]:
    """Half for hiding, half for seeking (S-152 to S-154)."""
    teams = z.aktive_teams()
    zeiten = {t: laengste(z, t) for t in teams}
    beste = max((s for s in zeiten.values() if s is not None), default=0)
    gesucht = [suchpunkte(r) for r in z.runden if zaehlt(r)]
    liste = []
    for t in teams:
        zeit, runden = zeiten[t], [p[t] for p in gesucht if t in p]
        verstecken = None if zeit is None else gerundet(100 * zeit, beste) if beste else 0
        suchen = gerundet(sum(runden), len(runden)) if runden else None
        gesamt = ((verstecken or 0) + (suchen or 0)) / 2 if gesucht else None
        liste.append(
            {"team": t, "zeit_s": zeit, "verstecken": verstecken, "suchen": suchen, "gesamt": gesamt}
        )
    return raenge(liste, lambda w: w["gesamt"])


def raenge(
    liste: list[dict[str, Any]], wert: Callable[[dict[str, Any]], float | None]
) -> list[dict[str, Any]]:
    """The best first; equal ones share a place and the next one stays free. No value: no place."""
    werte = [w for w in map(wert, liste) if w is not None]
    fertig = [w | {"platz": None if wert(w) is None else 1 + sum(x > wert(w) for x in werte)} for w in liste]
    return sorted(fertig, key=lambda w: w["platz"] or len(liste) + 1)


def sieger(z: Zustand, liste: list[dict[str, Any]]) -> list[str]:
    return [w["team"] for w in liste if w["platz"] == 1] if z.ende_grund in REGULAER else []
