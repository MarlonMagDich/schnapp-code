"""Claims and what becomes of them."""

from __future__ import annotations

from typing import TYPE_CHECKING

from schnapp.spiel.bausteine import FUND_NACHLAUF, GEFUNDEN, NULL, STREIT, Ereignis, Fund
from schnapp.spiel.ereignisse.anmeldung import _bei

if TYPE_CHECKING:
    from schnapp.spiel.zustand import Zustand


@_bei("fund_gemeldet")
def _fund_gemeldet(z: Zustand, e: Ereignis) -> None:
    r, jetzt = z.runde, z.spielzeit()
    weg, weg_um = r.verworfen.get(e.team, (NULL, e.zeit))
    damals = min(max(z.spielzeit_damals(e.zeit), r.suche_ab, weg), jetzt)
    # Whoever came while an earlier claim was being settled gains nothing, also if that one fell away. A claim
    # that arrives late may still be the earlier one (S-153)
    dasselbe = r.funde or any(damals - w <= FUND_NACHLAUF for w, _ in r.verworfen.values())
    if not dasselbe or damals < r.fund_ab[0]:
        r.fund_ab = damals, max(e.zeit, weg_um)
    r.funde[e.team] = Fund(z.zeit, damals, jetzt, z.versteckt_damals(damals))


@_bei("fund_bestritten")
def _fund_bestritten(z: Zustand, e: Ereignis) -> None:
    z.runde.funde[e.daten["von"]].stand = "streit"
    z._stoppen(STREIT)


@_bei("fund_verworfen")
def _fund_verworfen(z: Zustand, e: Ereignis) -> None:
    del z.runde.funde[e.daten["von"]]
    z.runde.verworfen[e.daten["von"]] = z.spielzeit(), z.zeit
    z._streit_pruefen()


@_bei("fund_bestaetigt")
def _fund_bestaetigt(z: Zustand, e: Ereignis) -> None:
    z.runde.funde[e.daten["von"]].stand = "bestaetigt"
    z.runde.fragen.clear()
    z.phase = GEFUNDEN
    z._streit_pruefen()
