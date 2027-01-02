"""Cards and curses."""

from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import VERSTECKEN, Ereignis, Fluch, Ziehung
from schnapp.spiel.ereignisse.anmeldung import _bei
from schnapp.spiel.ereignisse.orte import _zone_betreten

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("karten_gemischt")
def _karten_gemischt(z: Zustand, e: Ereignis) -> None:
    """The whole order stands in the history, so a changed deck never changes a running game."""
    z.runde.gemischt, z.runde.stapel, z.runde.abgelegt = True, list(e.daten["stapel"]), []


@_bei("karten_gezogen")
def _karten_gezogen(z: Zustand, e: Ereignis) -> None:
    r, gezogen = z.runde, e.daten["karten"]
    r.stapel = [k for k in r.stapel if k not in gezogen]
    r.ziehungen_zahl = e.daten["nr"]
    r.ziehungen[e.daten["nr"]] = Ziehung(e.daten["nr"], list(gezogen), e.daten["behalten"])


@_bei("karten_gewaehlt")
def _karten_gewaehlt(z: Zustand, e: Ereignis) -> None:
    r = z.runde
    ziehung, behalten, weg = r.ziehungen.pop(e.daten["nr"]), e.daten["karten"], e.daten["abgeworfen"]
    r.ablegen([k for k in ziehung.karten if k not in behalten] + weg)
    r.hand = [k for k in r.hand if k not in weg] + behalten


@_bei("karte_gespielt")
def _karte_gespielt(z: Zustand, e: Ereignis) -> None:
    """`weg`: other cards handed in with it, `neu`: a copy, `platz`: more room on the hand."""
    r, weg = z.runde, [e.daten["karte"], *e.daten.get("weg", ())]
    r.gespielt.append(e.daten["karte"])
    r.ablegen(weg)
    r.hand = [k for k in r.hand if k not in weg] + list(e.daten.get("neu", ()))
    r.kopien += len(e.daten.get("neu", ()))
    r.hand_extra += e.daten.get("platz", 0)


@_bei("karte_abgeworfen")
def _karte_abgeworfen(z: Zustand, e: Ereignis) -> None:
    z.runde.hand.remove(e.daten["karte"])
    z.runde.ablegen([e.daten["karte"]])


@_bei("umzug_begonnen")
def _umzug_begonnen(z: Zustand, e: Ereignis) -> None:
    """Hiding time once more, but the hiding clock stands. What was answered or asked is about the old zone
    (S-113, S-138)."""
    r, jetzt = z.runde, z.spielzeit()
    _zone_betreten(z, e)
    if e.ort is not None:
        r.alte_zonen.append(e.ort)
    r.umgezogen, r.umzug_seit = True, jetzt
    r.versteck_ende = jetzt + timedelta(minutes=e.daten["minuten"])
    r.mitte, r.mitte_gesetzt, r.mitte_statt_ort = None, False, False
    r.verlaengert, r.im_verkehrsmittel, r.gefahren, r.tempo = False, False, False, None
    r.zone_setzen(e.zeit, set())
    r.lagen.clear()
    r.platz, r.platz_lage, r.vom_platz = None, None, False
    r.fragen.clear()
    for antwort in r.antworten:
        antwort.gueltig = False
    for ziehung in r.ziehungen.values():
        r.ablegen(ziehung.karten)
    r.ziehungen.clear()
    z.phase = VERSTECKEN
    z.abschnitt_ab = z.zeit  # what happened before is about the old zone (S-94)


@_bei("fluch_verhaengt")
def _fluch_verhaengt(z: Zustand, e: Ereignis) -> None:
    """The same curse again begins when the first one is over (S-139)."""
    r, d = z.runde, e.daten
    r.flueche_zahl, bis = d["nr"], None
    if d.get("minuten") is not None:
        gleiche = [f.bis for f in r.flueche.values() if (f.fuer, f.art) == (d["fuer"], d["art"]) and f.bis]
        bis = max(gleiche, default=z.spielzeit()) + timedelta(minutes=d["minuten"])
    r.flueche[d["nr"]] = Fluch(d["nr"], d["art"], d["fuer"], bis, d["sperrt"], d["treppen"])


@_bei("fluch_beendet")
def _fluch_beendet(z: Zustand, e: Ereignis) -> None:
    """Without `privat` an opt-out is from an older version, which ended the curse for the hiders too.
    One that was private without saying so gets `privat` when the history is read (`ablage.lesen`)."""
    if e.daten.get("privat"):
        z.runde.flueche[e.daten["nr"]].erlassen = True
        return
    fluch = z.runde.flueche.pop(e.daten["nr"])
    if (foto := e.daten.get("foto")) is not None:
        z.fotos[foto["foto"]] = (z.runde.team, fluch.fuer)
        beweis = {"nr": fluch.nr, "art": fluch.art, "fuer": fluch.fuer, "foto": foto["foto"]}
        z.runde.beweise.append(beweis)


@_bei("treppen_gewaehlt")
def _treppen_gewaehlt(z: Zustand, e: Ereignis) -> None:
    z.teams[e.team].ohne_treppen = e.daten["ohne"]
