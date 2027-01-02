"""Locations, zone, hiding place and final phase."""

from __future__ import annotations

from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import ENDPHASE, KEIN_STANDORT, PLATZ_ALTER, SCHNELL, SUCHEN, Ereignis
from schnapp.spiel.ereignisse.anmeldung import _bei

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("versteck_gewechselt")
def _versteck_gewechselt(z: Zustand, e: Ereignis) -> None:
    """The centre stays; in the final phase this is the new place to stay at (S-26, S-150)."""
    if z.phase == ENDPHASE:
        z.runde.platz, z.runde.platz_lage, z.runde.vom_platz = e.ort, None, False


@_bei("standort")
def _standort(z: Zustand, e: Ereignis) -> None:
    team = z.teams[e.team]
    neuer = team.ort_zeit is None or e.zeit >= team.ort_zeit
    if neuer:  # a late one never replaces a newer one
        team.ort, team.ort_zeit, team.ort_von = e.ort, e.zeit, e.spieler
    if z.notfall is not None and e.zeit >= z.notfall.seit:
        z.notfall.ort_merken(e.spieler, e.ort, e.zeit)
    team.akku, team.gehoert, team.still = e.daten.get("akku"), z.spielzeit(), False
    if z.runde is not None and neuer:  # one that says nothing clears the one before (S-54)
        z.runde.lagen.pop(e.team, None)
        if (lage := e.daten.get("lage")) is not None:
            z.runde.lagen[e.team] = lage
        if e.team == z.runde.team:
            tempo = e.daten.get("tempo")
            z.runde.gefahren |= tempo == z.runde.tempo == SCHNELL
            z.runde.tempo = tempo
            z.runde.platz_lage = e.daten.get("platz")
            z.runde.platz_merken(z.phase, e.ort)
    z.ohne_standort.discard(e.team)
    if not z.ohne_standort:
        z._loesen(KEIN_STANDORT)


@_bei("standort_fehlt")
def _standort_fehlt(z: Zustand, e: Ereignis) -> None:
    z.ohne_standort.add(e.team)
    z._stoppen(KEIN_STANDORT)


@_bei("ortung_still")
def _ortung_still(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team].still = True


@_bei("ortungshandy_gewechselt")
def _ortungshandy_gewechselt(z: Zustand, e: Ereignis) -> None:
    z.handy_setzen(e.team, e.spieler)


@_bei("verkehrsmittel")
def _verkehrsmittel(z: Zustand, e: Ereignis) -> None:
    z.runde.im_verkehrsmittel = z.runde.gefahren = e.daten["drin"]
    if e.spieler is not None:  # said by hand, perhaps before the departure: only a drive ends it (S-24)
        z.runde.tempo, z.runde.gefahren = None, False


@_bei("mitte_gesetzt")
def _mitte_gesetzt(z: Zustand, e: Ereignis) -> None:
    z.runde.mitte_gesetzt, z.runde.mitte = True, e.ort
    z.runde.ausserhalb_seit = None  # measured anew from the new centre
    z.runde.zone_setzen(e.zeit, set())
    z.runde.lagen.clear()
    # Pressed during the standstill it names the missing place, before that it is only a centre (S-23, S-96)
    if e.team in z.ohne_standort and e.zeit >= z.steht_ab():
        z.runde.mitte_statt_ort = True
        z.ohne_standort.discard(e.team)
        if not z.ohne_standort:
            z._loesen(KEIN_STANDORT)


@_bei("zone_verlassen")
def _zone_verlassen(z: Zustand, e: Ereignis) -> None:
    z.runde.ausserhalb_seit = z.spielzeit()


@_bei("versteckzeit_steht")
def _versteckzeit_steht(z: Zustand, e: Ereignis) -> None:
    z.runde.steht_seit = z.spielzeit()


@_bei("zone_betreten")
def _zone_betreten(z: Zustand, e: Ereignis) -> None:
    r = z.runde
    if r.steht_seit is not None:
        r.gestanden += z.spielzeit() - r.steht_seit
        r.standzeiten.append((r.steht_seit, z.spielzeit()))
    r.ausserhalb_seit = r.steht_seit = None


@_bei("sucher_in_zone")
def _sucher_in_zone(z: Zustand, e: Ereignis) -> None:
    z.runde.zone_setzen(e.zeit, z.runde.in_zone | {e.team})


@_bei("sucher_aus_zone")
def _sucher_aus_zone(z: Zustand, e: Ereignis) -> None:
    z.runde.zone_setzen(e.zeit, z.runde.in_zone - {e.team})


@_bei("endphase_begonnen")
def _endphase_begonnen(z: Zustand, e: Ereignis) -> None:
    z.phase = ENDPHASE
    team = z.teams[z.runde.team]
    if team.ort_zeit is not None and z.zeit - team.ort_zeit <= PLATZ_ALTER:
        z.runde.platz_merken(z.phase, team.ort)


@_bei("endphase_vorbei")
def _endphase_vorbei(z: Zustand, e: Ereignis) -> None:
    z.phase = SUCHEN
    z.runde.platz, z.runde.platz_lage, z.runde.vom_platz = None, None, False


@_bei("platz_verlassen")
def _platz_verlassen(z: Zustand, e: Ereignis) -> None:
    z.runde.vom_platz = True


@_bei("platz_betreten")
def _platz_betreten(z: Zustand, e: Ereignis) -> None:
    z.runde.vom_platz = False
