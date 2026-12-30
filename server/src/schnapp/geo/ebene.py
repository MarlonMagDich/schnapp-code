"""Circles, half planes and cells in a local plane, always on the safe side.

The plane is the gnomonic projection around the game area: every great circle is a straight line there, so
the line between „closer to A“ and „closer to B“ is exact and only its end points have to be converted.
Circles are polygons completely inside the real circle or completely around it, whichever cannot rule out
too much. Coordinates are metres near the middle and grow outwards.
"""

from __future__ import annotations

import math
from collections.abc import Sequence
from typing import Any

import numpy as np
import shapely
from shapely.geometry import MultiPolygon, Polygon
from shapely.geometry.base import BaseGeometry

from schnapp.geo.kugel import Ort
from schnapp.karte import flaeche
from schnapp.karte.flaeche import ERDRADIUS

HALBMESSER_MAX = math.radians(25)  # of the area of one plane; `ebenen` cuts larger ones into pieces
HALBKUGEL = math.radians(88)  # as far as shapes reach around their own middle
RASTER = 0.01  # metres: on a grid the overlay of thousands of edges never fails
SCHRITT = 0.05  # degrees: a straight line of the map this long is bent by a few metres in the plane


class ZuWeit(ValueError):
    """The area is too large for one plane."""


def _achsen(laenge: float, breite: float) -> np.ndarray:
    """East, north and up at a place, as rows."""
    lon, lat = math.radians(laenge), math.radians(breite)
    return np.array(
        [
            [-math.sin(lon), math.cos(lon), 0],
            [-math.sin(lat) * math.cos(lon), -math.sin(lat) * math.sin(lon), math.cos(lat)],
            [math.cos(lat) * math.cos(lon), math.cos(lat) * math.sin(lon), math.sin(lat)],
        ]
    )


def _richtung(punkte: np.ndarray) -> np.ndarray:
    lon, lat = np.radians(punkte[:, 0]), np.radians(punkte[:, 1])
    return np.column_stack([np.cos(lat) * np.cos(lon), np.cos(lat) * np.sin(lon), np.sin(lat)])


def _beschnitten(ecken: np.ndarray, seite: np.ndarray) -> np.ndarray:
    """The part of a convex shape with `ecken · seite >= 0`. Corners are directions from the middle of the
    earth, so this also works for those the plane cannot show."""
    hoehe = ecken @ seite
    if hoehe.min() >= 0:
        return ecken
    drin, naechste, danach = hoehe > 0, np.roll(ecken, -1, axis=0), np.roll(hoehe, -1)
    schnitt = drin != (danach > 0)
    anteil = hoehe / np.where(schnitt, hoehe - danach, 1)
    beide = np.stack([ecken, ecken + anteil[:, None] * (naechste - ecken)], axis=1)
    return beide[np.stack([drin, schnitt], axis=1)]


class Ebene:
    def __init__(self, gebiet: BaseGeometry):
        """`gebiet`: game area in the plane of the map (`karte/flaeche.py`)."""
        mitte = gebiet.centroid
        self.laenge = mitte.x
        self._achsen = _achsen(mitte.x, float(flaeche.in_grad(np.array([[mitte.x, mitte.y]]))[0, 1]))
        grad = shapely.transform(shapely.segmentize(gebiet, SCHRITT), flaeche.in_grad)
        hoehe = _richtung(shapely.get_coordinates(grad)) @ self._achsen[2]
        self.halbmesser = math.acos(min(1.0, max(-1.0, float(hoehe.min()))))
        if self.halbmesser > HALBMESSER_MAX:
            raise ZuWeit
        self.gebiet = shapely.make_valid(shapely.transform(grad, self.hin))
        # Shapes are cut off at this square; from any place inside the area everything of it is closer
        w = math.tan(2 * self.halbmesser + math.radians(1))
        self._quadrat = np.array([[-w, -w, 1], [w, -w, 1], [w, w, 1], [-w, w, 1]])
        self._seiten = np.array([[1, 0, w], [-1, 0, w], [0, 1, w], [0, -1, w]])
        # A metre on the ground is at most this much in the plane, anywhere in the area
        self._dehnung = 1 / math.cos(self.halbmesser) ** 2

    def hin(self, punkte: np.ndarray) -> np.ndarray:
        return self._ab(_richtung(punkte))

    def _ab(self, richtung: np.ndarray) -> np.ndarray:
        """Only for places on the near half of the globe."""
        x, y, hoehe = (richtung @ self._achsen.T).T
        return ERDRADIUS * np.column_stack([x / hoehe, y / hoehe])

    def zurueck(self, ebene: np.ndarray) -> np.ndarray:
        """Longitudes run on across the date line like those of the area."""
        flach = np.column_stack([ebene / ERDRADIUS, np.ones(len(ebene))]) @ self._achsen
        lon = np.degrees(np.arctan2(flach[:, 1], flach[:, 0]))
        lat = np.degrees(np.arctan2(flach[:, 2], np.hypot(flach[:, 0], flach[:, 1])))
        return np.column_stack([self.laenge + (lon - self.laenge + 180) % 360 - 180, lat])

    def _flaeche(self, ecken: np.ndarray) -> Polygon:
        """Corners as directions along the axes of this plane."""
        return Polygon(ERDRADIUS * ecken[:, :2] / ecken[:, 2:]) if len(ecken) >= 3 else Polygon()

    def _um(self, ort: Ort, xy: np.ndarray) -> Polygon:
        """Corners of a convex shape in the plane around `ort` (in earth radii), converted to this plane."""
        ecken = np.column_stack([xy, np.ones(len(xy))]) @ _achsen(ort["lon"], ort["lat"]) @ self._achsen.T
        for seite in self._seiten:
            ecken = _beschnitten(ecken, seite)
            if not len(ecken):
                break
        return self._flaeche(ecken)

    def kreis(self, ort: Ort, radius_m: float, *, aussen: bool, ecken: int = 96) -> Polygon:
        """`aussen`: contains the whole circle, otherwise lies completely in it."""
        if radius_m <= 0:
            return Polygon()
        bogen = radius_m / ERDRADIUS
        if aussen and bogen > HALBKUGEL:
            return self._flaeche(self._quadrat)
        r = math.tan(min(bogen, HALBKUGEL)) / (math.cos(math.pi / ecken) if aussen else 1)
        winkel = np.linspace(0, 2 * math.pi, ecken, endpoint=False)
        return self._um(ort, r * np.column_stack([np.cos(winkel), np.sin(winkel)]))

    def naeher_an(self, a: Ort, b: Ort, vorsprung_m: float = 0, ecken: int = 360) -> Polygon:
        """Where `a` is closer than `b` by more than `vorsprung_m`, as far as the area reaches; never
        more than that. Without a lead a half plane, with one it is bounded by a hyperbola."""
        achsen = _achsen(a["lon"], a["lat"])
        ost, nord, hoch = achsen @ _richtung(np.array([[b["lon"], b["lat"]]]))[0]
        abstand, w = math.atan2(math.hypot(ost, nord), hoch), vorsprung_m / ERDRADIUS
        if w >= abstand:
            return Polygon()
        # As far as the area reaches from `a`, wherever `a` is
        fern = math.acos(min(1.0, max(-1.0, float(achsen[2] @ self._achsen[2])))) + self.halbmesser
        weite = math.tan(min(fern + math.radians(1), HALBKUGEL))
        winkel = np.linspace(0, 2 * math.pi, ecken, endpoint=False)
        nenner = math.sin(abstand) * np.cos(winkel) + math.sin(w)
        zaehler = math.cos(w) - math.cos(abstand)
        r = np.full(ecken, weite)
        r[nenner > zaehler / weite] = zaehler / nenner[nenner > zaehler / weite]
        winkel += math.atan2(nord, ost)
        return self._um(a, r[:, None] * np.column_stack([np.cos(winkel), np.sin(winkel)]))

    def zelle(self, ort: Ort, andere: np.ndarray) -> Polygon:
        """Where `ort` is closer than each of `andere` (longitude, latitude), as far as the plane reaches.
        Only places at exactly the same coordinates do not compete: between them `Orte.naechster` always takes
        the first one."""
        selbst = np.array([[ort["lon"], ort["lat"]]])
        andere = andere[(andere != selbst).any(axis=1)]
        # Closer to a than to b: on the side of a of the plane through the middle of the earth
        seiten = (_richtung(selbst) - _richtung(andere)) @ self._achsen.T
        seiten /= np.linalg.norm(seiten, axis=1)[:, None]
        ecken = self._quadrat
        while len(ecken) and len(seiten):
            tiefe = (seiten @ ecken.T).min(axis=1)
            tiefste = int(tiefe.argmin())
            if tiefe[tiefste] > -1e-12:
                break
            ecken = _beschnitten(ecken, seiten[tiefste])
        return self._flaeche(ecken)

    def weiter(self, form: BaseGeometry, meter: float) -> BaseGeometry:
        """Grown by at least `meter` within the area; negative: shrunk by at least that."""
        return shapely.buffer(form, meter * self._dehnung, join_style="mitre")

    def umkreis(self, form: BaseGeometry, meter: float, ecken: int = 4000) -> BaseGeometry:
        """Everything within `meter` of `form`, with rounded corners. Never less than that, a little more to
        save corners."""
        toleranz = max(1.0, meter / 100)
        while True:
            grob = shapely.simplify(form, toleranz)
            weit = shapely.buffer(grob, (meter + toleranz) * self._dehnung * 1.005, quad_segs=16)
            if shapely.get_num_coordinates(weit) <= ecken:
                return weit
            toleranz *= 2

    def ausserhalb(self, moeglich: BaseGeometry) -> BaseGeometry:
        return shapely.difference(self.gebiet, moeglich, grid_size=RASTER)

    def stellen(self, form: BaseGeometry, hoechstens: int) -> list[list[float]]:
        """A place inside each separate part, [lon, lat], the largest parts first."""
        teile = sorted(flaeche.nur_flaechen(form).geoms, key=lambda t: -t.area)[:hoechstens]
        if not teile:
            return []
        innen = shapely.get_coordinates(shapely.point_on_surface(teile))
        return np.round(self.zurueck(innen), 6).tolist()

    def _weniger_ecken(self, form: MultiPolygon, ecken: int) -> MultiPolygon:
        if (
            shapely.get_num_coordinates(form) > 3 * ecken
        ):  # thousands of circles: the exact way takes too long
            form = max(_groesste_teile(form, 3 * ecken), _kacheln(form, ecken), key=lambda f: f.area)
        genau, toleranz = form, max(1.0, self.halbmesser * ERDRADIUS / 20_000)
        while shapely.get_num_coordinates(form) > ecken:
            kleiner = shapely.buffer(genau, -toleranz, join_style="mitre")
            # Simplifying may still cut across a narrow hole, therefore the comparison with the original
            grob = shapely.make_valid(shapely.simplify(kleiner, toleranz * 0.9))
            form = flaeche.nur_flaechen(shapely.intersection(grob, genau, grid_size=RASTER))
            toleranz *= 1.4
        return form

    def als_geojson(self, form: BaseGeometry, ecken: int = 12_000) -> dict[str, Any]:
        """With at most about `ecken` corners. It may lose something at its edge but never grows."""
        form = self._weniger_ecken(flaeche.nur_flaechen(form), ecken)
        # The app draws straight lines on its map, which are not the straight lines here
        fein = shapely.segmentize(form, SCHRITT * math.radians(1) * ERDRADIUS)
        grad = shapely.transform(fein, self.zurueck)
        return {
            "type": "MultiPolygon",
            "coordinates": [
                [np.round(np.asarray(r.coords), 6).tolist() for r in (t.exterior, *t.interiors)]
                for t in flaeche.nur_flaechen(grad).geoms
            ],
        }


def _groesste_teile(form: MultiPolygon, ecken: int) -> MultiPolygon:
    teile = shapely.get_parts(form)
    teile = teile[np.argsort(-shapely.area(teile))]
    return MultiPolygon(list(teile[np.cumsum(shapely.get_num_coordinates(teile)) <= ecken]))


def _kacheln(form: MultiPolygon, ecken: int) -> MultiPolygon:
    """The squares of a grid that lie completely inside `form`."""
    west, sued, ost, nord = form.bounds
    shapely.prepare(form)
    for zahl in (128, 64, 32, 16):
        x, y = np.linspace(west, ost, zahl + 1), np.linspace(sued, nord, zahl + 1)
        links, unten = np.meshgrid(x[:-1], y[:-1])
        rechts, oben = np.meshgrid(x[1:], y[1:])
        quadrate = shapely.box(links.ravel(), unten.ravel(), rechts.ravel(), oben.ravel())
        innen = quadrate[shapely.contains_properly(form, quadrate)]
        grob = flaeche.nur_flaechen(shapely.simplify(shapely.unary_union(innen), 0))
        if shapely.get_num_coordinates(grob) <= ecken:
            return grob
    return MultiPolygon()


def vereinigt(formen: list[BaseGeometry]) -> MultiPolygon:
    return flaeche.nur_flaechen(shapely.unary_union(formen, grid_size=RASTER)) if formen else MultiPolygon()


def ebenen(gebiet: BaseGeometry) -> list[Ebene]:
    """The planes that show a game area, whatever its size: usually one, for a very long one one per piece."""
    try:
        return [Ebene(gebiet)]
    except ZuWeit:
        west, sued, ost, nord = gebiet.bounds
        if ost - west > nord - sued:
            mitte = (west + ost) / 2
            haelften = shapely.box(west, sued, mitte, nord), shapely.box(mitte, sued, ost, nord)
        else:
            mitte = (sued + nord) / 2
            haelften = shapely.box(west, sued, ost, mitte), shapely.box(west, mitte, ost, nord)
        teile = [flaeche.nur_flaechen(shapely.intersection(gebiet, h)) for h in haelften]
        return [e for teil in teile if not teil.is_empty for e in ebenen(teil)]


def als_geojson(flaechen: Sequence[tuple[Ebene, BaseGeometry]], ecken: int = 12_000) -> dict[str, Any]:
    """One area out of its shapes in several planes."""
    teile = [e.als_geojson(form, ecken // len(flaechen)) for e, form in flaechen]
    if len(teile) == 1:
        return teile[0]
    # Without a grid: an area may be narrower than any that would be worth it
    ganz = shapely.unary_union([shapely.make_valid(flaeche.aus_eigenem(t)) for t in teile])
    return flaeche.als_geojson(flaeche.nur_flaechen(ganz))
