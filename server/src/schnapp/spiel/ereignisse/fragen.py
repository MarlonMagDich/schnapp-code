"""Questions and answers."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import Antwort, Ereignis, Frage
from schnapp.spiel.ereignisse.anmeldung import _bei

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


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
