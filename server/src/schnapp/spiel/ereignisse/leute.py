"""Game, people, teams, host and rules."""

from __future__ import annotations

from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import KEIN_STANDORT, LOBBY, Ereignis, Spieler, Team
from schnapp.spiel.ereignisse.anmeldung import _bei
from schnapp.spiel.regeln import Regeln

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("spiel_angelegt")
def _spiel_angelegt(z: Zustand, e: Ereignis) -> None:
    z.modus, z.zeitzone, z.gastgeber = e.daten["modus"], e.daten["zeitzone"], e.spieler
    z.regeln = Regeln.model_validate(e.daten["regeln"])
    z.spieler[e.spieler] = Spieler()


@_bei("team_angelegt")
def _team_angelegt(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team] = Team(e.daten["name"], e.daten["farbe"], e.daten["symbol"])
    if z.phase != LOBBY:
        z.reihenfolge.append(e.team)


@_bei("spieler_beigetreten")
def _spieler_beigetreten(z: Zustand, e: Ereignis) -> None:
    alt = z.spieler.get(e.spieler)
    if alt is not None and not alt.aktiv:
        del z.spieler[e.spieler]  # back again: now the latest to have joined
    z.spieler[e.spieler] = Spieler(e.team) if alt is None or not alt.aktiv else alt
    z.spieler[e.spieler].team = e.team
    if z.im_spiel() and e.team is not None and z.teams[e.team].ortungshandy is None:
        z.handy_waehlen(e.team)


@_bei("spieler_bereit")
def _spieler_bereit(z: Zustand, e: Ereignis) -> None:
    wer = z.spieler[e.spieler]
    wer.bereit, wer.fehlt = e.daten["bereit"], list(e.daten["fehlt"])


@_bei("spieler_gegangen")
def _spieler_gegangen(z: Zustand, e: Ereignis) -> None:
    z.spieler[e.spieler].aktiv = False
    if z.notfall is not None:
        z.notfall.orte.pop(e.spieler, None)
    if z.im_spiel() and e.team is not None and z.teams[e.team].ortungshandy == e.spieler:
        z.handy_waehlen(e.team)


@_bei("team_ausgeschieden")
def _team_ausgeschieden(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team].aktiv = False
    if z.notfall is not None:
        z.notfall.wahl.pop(e.team, None)
    z.ohne_standort.discard(e.team)
    if not z.ohne_standort:
        z._loesen(KEIN_STANDORT)
    if z.runde is not None:
        z.runde.fragen.pop(e.team, None)
        z.runde.thermometer.pop(e.team, None)
        z.runde.zone_setzen(e.zeit, z.runde.in_zone - {e.team})
        z.runde.flueche = {nr: f for nr, f in z.runde.flueche.items() if f.fuer != e.team}
        if e.team in z.runde.offene_funde():
            del z.runde.funde[e.team]
        z._streit_pruefen()


@_bei("gastgeber_gewechselt")
def _gastgeber_gewechselt(z: Zustand, e: Ereignis) -> None:
    z.gastgeber, z.gastgeber_weg_seit = e.spieler, None


@_bei("gastgeber_weg")
def _gastgeber_weg(z: Zustand, e: Ereignis) -> None:
    z.gastgeber_weg_seit = z.zeit


@_bei("gastgeber_da")
def _gastgeber_da(z: Zustand, e: Ereignis) -> None:
    z.gastgeber_weg_seit = None


@_bei("regeln_geaendert")
def _regeln_geaendert(z: Zustand, e: Ereignis) -> None:
    z.regeln, z.regeln_version = Regeln.model_validate(e.daten["regeln"]), e.daten["version"]
