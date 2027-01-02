"""Start and end of game, round and search."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import (
    ANFAHRT,
    ENDE,
    KEIN_STANDORT,
    STREIT,
    SUCHEN,
    VERSTECKEN,
    WECHSEL,
    Ereignis,
    Runde,
)
from schnapp.spiel.ereignisse.anmeldung import _bei

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("spiel_gestartet")
def _spiel_gestartet(z: Zustand, e: Ereignis) -> None:
    z.reihenfolge = list(e.daten["reihenfolge"])
    z.naechstes_team = z.reihenfolge[0]
    z.gestartet = z.laeuft_seit = z.abschnitt_ab = z.zeit
    z.uhr_verlauf.append((z.zeit, z.uhr_stand, True))
    z.phase = WECHSEL
    for team in z.reihenfolge:
        z.handy_waehlen(team)


@_bei("naechstes_team")
def _naechstes_team(z: Zustand, e: Ereignis) -> None:
    z.naechstes_team = e.team


@_bei("runde_begonnen")
def _runde_begonnen(z: Zustand, e: Ereignis) -> None:
    jetzt = z.spielzeit()
    ende = jetzt + z.regeln.versteckzeit
    z.runde = Runde(e.daten["nr"], e.team, z.regeln_version, jetzt, ende, startpunkt=e.ort, begonnen=z.zeit)
    z.naechstes_team = None
    z.phase = VERSTECKEN
    z.abschnitt_ab = z.zeit
    del z.uhr_verlauf[:-1]  # nothing counts from before the round
    if e.daten.get("anfahrt"):
        z.phase = ANFAHRT
        z._stoppen(ANFAHRT)


@_bei("versteckzeit_verlaengert")
def _versteckzeit_verlaengert(z: Zustand, e: Ereignis) -> None:
    z.runde.verlaengert = True
    z.runde.versteck_ende = z.spielzeit() + timedelta(minutes=e.daten["minuten"])


@_bei("suche_begonnen")
def _suche_begonnen(z: Zustand, e: Ereignis) -> None:
    r, jetzt = z.runde, z.spielzeit()
    z.phase = SUCHEN
    if r.umzug_seit is None:
        r.suche_ab, r.suche_seit = jetzt, z.zeit
        return
    r.gestanden += jetzt - r.umzug_seit
    r.umzug_dauer += jetzt - r.umzug_seit
    r.standzeiten.append((r.umzug_seit, jetzt))
    r.umzug_seit = None
    if r.ausserhalb_seit is not None:  # leaving counts from the search on (S-52)
        r.ausserhalb_seit = jetzt


@_bei("runde_beendet")
def _runde_beendet(z: Zustand, e: Ereignis) -> None:
    # Histories from before the scoring name neither seekers nor questions; the round itself still knows them
    r = z.runde
    frueher = {
        "sucher": sorted(t for t in z.aktive_teams() if t != e.team),
        "gesucht": r.suche_ab is not None,
        "fragen": dict(r.gefragt),
        "gespielt": list(r.gespielt),
    }
    z.runden.append(frueher | e.daten["ergebnis"])
    z.regeln_letzte = z.regeln  # locked during the round
    z.runde = None
    z.abschnitt_ab = z.zeit
    z.naechstes_team = e.daten["naechstes"]
    z.phase = WECHSEL
    z.stopps -= {STREIT, ANFAHRT}
    z.ohne_standort.clear()
    z._loesen(KEIN_STANDORT)


@_bei("spiel_beendet")
def _spiel_beendet(z: Zustand, e: Ereignis) -> None:
    z.uhr_stand, z.laeuft_seit = z.spielzeit(), None
    z.phase, z.ende_grund, z.naechstes_team = ENDE, e.daten["grund"], None
    z.stopps.clear()
    z.ohne_standort.clear()
    z.notfall = None
