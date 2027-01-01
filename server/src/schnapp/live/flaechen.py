"""Questions over ordinary requests: what can be asked now, and which area the answers rule out.

The areas are worked out from what `sichtbar.antworten` lets through and from nothing else.
"""

from __future__ import annotations

import asyncio
from collections import OrderedDict
from collections.abc import Callable, Sequence
from dataclasses import replace
from typing import Any
from uuid import UUID

import shapely
from fastapi import APIRouter, Request
from shapely.geometry import Polygon
from shapely.geometry.base import BaseGeometry

from schnapp.ablage import Ablage
from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError
from schnapp.geo.ebene import RASTER, Ebene, als_geojson, vereinigt
from schnapp.geo.kugel import Ort
from schnapp.live import sichtbar
from schnapp.reichweite.runden import Runden
from schnapp.spiel import fragen
from schnapp.spiel.kern import Spiel
from schnapp.spiel.zustand import Antwort, Zustand

router = APIRouter()

GEMERKT = 200  # results; with thousands of places one takes seconds
TEILE = 1000  # the largest separate parts, for the map in words
ECKEN_JE_ANTWORT, ECKEN_GESAMT, ECKEN_RAND = 4000, 12_000, 4000


def ausgeschlossen(ebene: Ebene, lage: fragen.Lage, a: Antwort) -> BaseGeometry | None:
    """None: rules nothing out (photo, invalid, place deleted)."""
    frage = fragen.frage(a.art)
    if not a.gueltig or a.antwort is None or (frage.mit_ort and a.ort is None):
        return None
    return frage.ausgeschlossen(ebene, lage, a.daten["parameter"], a.ort, a.antwort)


class Flaechen:
    def __init__(self) -> None:
        self._gemerkt: OrderedDict[tuple, Any] = OrderedDict()
        self._sperre = asyncio.Semaphore(1)  # thousands of places need memory

    def vergessen(self, spiel_id: UUID) -> None:
        """Nothing worked out from timetables outlives its round."""
        for schluessel in [s for s in self._gemerkt if s[0] == spiel_id]:
            del self._gemerkt[schluessel]

    async def rechnen(
        self,
        spiel_id: UUID,
        ebenen: Sequence[Ebene],
        liste: Sequence[tuple[dict[str, Any], Antwort, fragen.Lage]],
        zonenradius_m: float,
    ) -> dict[str, Any]:
        async with self._sperre:
            return await asyncio.to_thread(self._rechnen, spiel_id, ebenen, liste, zonenradius_m)

    def _rechnen(self, spiel_id, ebenen, liste, zonenradius_m=0) -> dict[str, Any]:
        schluessel, formen, antworten = [], [], []
        for kennung, a, lage in liste:
            # Other planes or other places after the map data were loaded; a deleted place changes the answer
            eigen = (spiel_id, *kennung.values(), *ebenen, a.gueltig, a.ort is None, a.start is None)
            if not fragen.frage(a.art).mit_ort:
                eigen += (lage.reichweite,)
            form, geojson, anteil = self._merken(eigen, lambda a=a, lage=lage: self._einzeln(ebenen, lage, a))
            antworten.append({**kennung, "flaeche": geojson, "anteil": anteil})
            if form is not None:
                schluessel.append(eigen)
                formen.append(form)
        gesamt, anteil, rand, teile = None, 0, None, []
        if ebenen:
            # Without any answer the centre can be in the whole game area
            formen = formen or [[Polygon() for _ in ebenen]]
            gesamt, anteil, rand, teile = self._merken(
                (spiel_id, *ebenen, *schluessel, zonenradius_m),
                lambda: self._zusammen(ebenen, formen, zonenradius_m),
            )
            gesamt = gesamt if schluessel else None
        return {"gesamt": gesamt, "anteil": anteil, "rand": rand, "teile": teile, "antworten": antworten}

    @staticmethod
    def _einzeln(
        ebenen: Sequence[Ebene], lage: fragen.Lage, a: Antwort
    ) -> tuple[list[BaseGeometry] | None, Any, float]:
        """The shape in each plane, cut off at the edge of the game area, and its share of the area."""
        formen = [
            shapely.intersection(form, e.gebiet, grid_size=RASTER)
            for e in ebenen
            if (form := ausgeschlossen(e, lage, a)) is not None
        ]
        if all(form.is_empty for form in formen):
            return None, None, 0
        geojson = als_geojson(list(zip(ebenen, formen, strict=True)), ECKEN_JE_ANTWORT)
        return formen, geojson, _anteil(ebenen, formen)

    @staticmethod
    def _zusammen(ebenen: Sequence[Ebene], formen: list[list[BaseGeometry]], radius_m: float) -> tuple:
        """All answers together, their share, how far the hiders can be from any centre that is left, and a
        place in each separate part that is left."""
        zusammen = [vereinigt(list(f)) for f in zip(*formen, strict=True)]
        uebrig = [(e, e.ausserhalb(f)) for e, f in zip(ebenen, zusammen, strict=True)]
        rand = [(e, e.umkreis(form, radius_m)) for e, form in uebrig]
        return (
            als_geojson(list(zip(ebenen, zusammen, strict=True)), ECKEN_GESAMT),
            _anteil(ebenen, zusammen),
            als_geojson(rand, ECKEN_RAND),
            [ort for e, form in uebrig for ort in e.stellen(form, TEILE)],
        )

    def _merken(self, schluessel: tuple, rechnen: Callable[[], Any]) -> Any:
        if schluessel not in self._gemerkt:
            self._gemerkt[schluessel] = rechnen()
            while len(self._gemerkt) > GEMERKT:
                self._gemerkt.popitem(last=False)
        self._gemerkt.move_to_end(schluessel)
        return self._gemerkt[schluessel]


def _anteil(ebenen: Sequence[Ebene], formen: Sequence[BaseGeometry]) -> float:
    """Between 0 and 1; „all of it“ and „nothing“ only when it is true."""
    ganz, teil = sum(e.gebiet.area for e in ebenen), sum(f.area for f in formen)
    return min(0.999, max(0.001, round(teil / ganz, 3))) if 0 < teil < ganz else float(teil > 0)


def _team(spiel: Spiel, konto: str) -> str | None:
    if not spiel.z.dabei(konto):
        raise ApiError("nicht_dabei")
    return spiel.z.spieler[konto].team


def gefragt_von(z: Zustand, team: str | None, a: Antwort) -> dict[str, list[float] | None]:
    """Where the question was asked and where its thermometer began, [lon, lat]. Only for the team itself and
    the hiders: other seeking teams do not learn where a team was."""

    def wo(ort: Ort | None) -> list[float] | None:
        return [ort["lon"], ort["lat"]] if ort else None

    darf = team is not None and team in (a.team, z.runde.team)
    return {"ort": wo(a.ort) if darf else None, "start": wo(a.start) if darf else None}


@router.get("/v1/spiele/{spiel}/fragen")
async def katalog(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """All questions with parameters, cards and the reason if one is not possible now."""

    def lesen(s: Spiel) -> dict[str, Any]:
        team = _team(s, str(konto.id))
        return {"fragen": s.fragenkatalog(team), "ortsarten": fragen.ORTSARTEN, "motive": fragen.MOTIVE}

    return await request.app.state.ablage.ansehen(spiel, lesen)


@router.get("/v1/spiele/{spiel}/ausgeschlossen")
async def flaechen(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """Ruled-out areas of this round, each and together, for whoever may see the answers."""
    app = request.app.state
    return await lesen_fuer(app.ablage, app.flaechen, app.reichweiten, spiel, str(konto.id))


async def lesen_fuer(
    ablage: Ablage, rechner: Flaechen, reichweiten: Runden, spiel: UUID, konto: str
) -> dict[str, Any]:
    def lesen(s: Spiel) -> tuple:
        team, r = _team(s, konto), s.z.runde
        antworten = sichtbar.antworten(s.z, team)
        # Copies: the calculation runs beside the game
        liste = [
            ({"runde": r.nr, "team": a.team, "nummer": nummer}, replace(a), s.lage(start=a.start))
            for nummer, a in antworten
        ]
        orte = [gefragt_von(s.z, team, a) for _, a in antworten]
        ebenen = s.gebiet.ebenen() if s.gebiet and r else []
        return (r and r.nr), ebenen, liste, s.z.regeln.zonenradius_m, orte

    # Nobody from outside the game may set off a query to the timetables
    await ablage.ansehen(spiel, lambda s: _team(s, konto))
    await reichweiten.nachholen(spiel)
    nr, ebenen, liste, radius, orte = await ablage.ansehen(spiel, lesen)
    ergebnis = await rechner.rechnen(spiel, ebenen, liste, radius)
    if nr != await ablage.ansehen(spiel, lambda s: s.z.runde and s.z.runde.nr):
        rechner.vergessen(spiel)  # the round ended meanwhile
    antworten = [a | o for a, o in zip(ergebnis["antworten"], orte, strict=True)]
    return {"runde": nr, **ergebnis, "antworten": antworten}
