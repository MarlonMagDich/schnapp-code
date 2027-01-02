"""Geometry of a game area anywhere on earth.

Areas live in the plane of the map (Mercator, both axes in degrees of longitude): a straight line there is the
line people see and draw. Longitudes run on across the date line (181 instead of -179), so an area is never
torn apart. Sizes are measured in an equal-area projection around the area, never in the plane of the map.
"""

from __future__ import annotations

import math
from collections.abc import Iterable, Sequence
from typing import Any

import numpy as np
import shapely
from shapely.geometry import MultiPolygon, Point, Polygon
from shapely.geometry.base import BaseGeometry

ERDRADIUS = 6_371_000  # everywhere in the game
BREITE_MAX = 85.0  # the map ends there
WEIT_WEG_M = 500_000
LOCH_ZUWACHS = 0.1  # of the area; more than that must not be lost only to make a boundary shorter


class Unmoeglich(ValueError):
    """`code` is an error code of errors.py."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


def in_ebene(punkte: np.ndarray) -> np.ndarray:
    breite = np.radians(np.clip(punkte[:, 1], -89.9, 89.9))
    return np.column_stack([punkte[:, 0], np.degrees(np.arcsinh(np.tan(breite)))])


def in_grad(punkte: np.ndarray) -> np.ndarray:
    return np.column_stack([punkte[:, 0], np.degrees(np.arctan(np.sinh(np.radians(punkte[:, 1]))))])


def _flaechentreu(laenge0: float, breite0: float):
    """Lambert azimuthal equal-area projection of the sphere, in metres."""
    sin0, cos0 = math.sin(math.radians(breite0)), math.cos(math.radians(breite0))

    def rechnen(ebene: np.ndarray) -> np.ndarray:
        grad = np.radians(in_grad(ebene))
        laenge, breite = grad[:, 0] - math.radians(laenge0), grad[:, 1]
        sin, cos = np.sin(breite), np.cos(breite)
        nenner = 1 + sin0 * sin + cos0 * cos * np.cos(laenge)
        k = ERDRADIUS * np.sqrt(2 / np.maximum(nenner, 1e-9))
        return np.column_stack([k * cos * np.sin(laenge), k * (cos0 * sin - sin0 * cos * np.cos(laenge))])

    return rechnen


def in_metern(form: BaseGeometry, um: BaseGeometry | None = None) -> BaseGeometry:
    mitte = (um or form).centroid
    breite0 = in_grad(np.array([[mitte.x, mitte.y]]))[0, 1]
    # Long edges are bent in the projection
    return shapely.transform(shapely.segmentize(form, 0.25), _flaechentreu(mitte.x, breite0))


def groesse_m2(form: BaseGeometry) -> float:
    return 0.0 if form.is_empty else float(in_metern(form).area)


def _ring(punkte: Sequence[Sequence[float]]) -> np.ndarray:
    ring = np.array([[float(p[0]), float(p[1])] for p in punkte])
    if not np.isfinite(ring).all() or (np.abs(ring[:, 1]) > BREITE_MAX).any():
        raise Unmoeglich("gebiet_am_pol")
    # Each point takes the short way from the one before it
    ring[:, 0] = np.rad2deg(np.unwrap(np.deg2rad(ring[:, 0])))
    schluss = ring[0, 0] - ring[-1, 0]
    if abs(schluss) > 180:  # once around the pole
        raise Unmoeglich("gebiet_am_pol")
    return in_ebene(ring)


def nahe(form: BaseGeometry, laenge: float) -> BaseGeometry:
    """The same form on the turn of the earth closest to `laenge`."""
    drehung = 360 * round((laenge - form.centroid.x) / 360)
    return shapely.transform(form, lambda p: p + np.array([drehung, 0])) if drehung else form


def nur_flaechen(form: BaseGeometry) -> MultiPolygon:
    teile = (p for t in shapely.get_parts(form) for p in shapely.get_parts(t))
    return MultiPolygon([p for p in teile if p.geom_type == "Polygon" and p.area > 0])


def _heimholen(form: MultiPolygon) -> MultiPolygon:
    return nur_flaechen(nahe(form, 0.0))


def aus_punkten(punkte: Sequence[Sequence[float]]) -> MultiPolygon:
    """Drawn by hand: a line that crosses or touches another one is refused, not repaired."""
    if len({(round(p[0], 7), round(p[1], 7)) for p in punkte}) < 3:
        raise Unmoeglich("gebiet_zu_klein")
    form = Polygon(_ring(punkte))
    if not form.is_valid:
        raise Unmoeglich("gebiet_kreuzt")
    return _heimholen(MultiPolygon([form]))


def aus_umkreis(laenge: float, breite: float, radius_m: float, ecken: int = 128) -> MultiPolygon:
    winkel = np.linspace(0, 2 * math.pi, ecken, endpoint=False)
    bogen, phi = radius_m / ERDRADIUS, math.radians(breite)
    if abs(breite) + math.degrees(bogen) > BREITE_MAX:
        raise Unmoeglich("gebiet_am_pol")
    b = np.arcsin(math.sin(phi) * math.cos(bogen) + math.cos(phi) * math.sin(bogen) * np.cos(winkel))
    dl = np.arctan2(
        np.sin(winkel) * math.sin(bogen) * math.cos(phi), math.cos(bogen) - math.sin(phi) * np.sin(b)
    )
    return _heimholen(
        MultiPolygon([Polygon(in_ebene(np.column_stack([laenge + np.degrees(dl), np.degrees(b)])))])
    )


def aus_geojson(geojson: dict[str, Any]) -> MultiPolygon:
    """Boundary from OpenStreetMap: several parts, holes, cut at the date line, sometimes small faults."""
    if geojson.get("type") == "Polygon":
        polygone = [geojson["coordinates"]]
    elif geojson.get("type") == "MultiPolygon":
        polygone = geojson["coordinates"]
    else:
        raise Unmoeglich("ort_ohne_grenze")
    teile = []
    for aussen, *loecher in polygone:
        ring = _ring(aussen)
        mitte = float(ring[:, 0].mean())
        innen = []
        for loch in loecher:
            innen.append(_ring(loch))
            innen[-1][:, 0] += 360 * round((mitte - float(innen[-1][:, 0].mean())) / 360)
        teile.append(shapely.make_valid(Polygon(ring, innen)))
    groesster = max(teile, key=lambda t: t.area)
    form = shapely.unary_union([nahe(t, groesster.centroid.x) for t in teile])
    return _heimholen(nur_flaechen(form))


def ohne_ferne_teile(form: MultiPolygon) -> tuple[MultiPolygon, bool]:
    """Overseas parts of a country are no part of one game. True: something was left out."""
    if len(form.geoms) == 1:
        return form, False
    meter = [in_metern(t, um=form) for t in form.geoms]
    haupt = max(meter, key=lambda t: t.area)
    nah = [t for t, m in zip(form.geoms, meter, strict=True) if m.distance(haupt) <= WEIT_WEG_M]
    return _heimholen(MultiPolygon(nah)), len(nah) < len(meter)


def _groesste_teile(form: MultiPolygon, hoechstens: int) -> MultiPolygon:
    """Parts from the largest down, each with all its holes, as many as fit."""
    teile = []
    for teil in sorted(form.geoms, key=lambda t: -t.area):
        hoechstens -= shapely.get_num_coordinates(teil)
        if hoechstens < 0:
            break
        teile.append(teil)
    return MultiPolygon(teile)


def vereinfacht(form: MultiPolygon, hoechstens: int) -> MultiPolygon:
    """Fewer corners. Small parts may go, but nothing inside a hole becomes part of the area.

    Holes therefore grow by the tolerance before they lose corners, and those close together become one.
    Islands inside a hole shrink by it for the same reason.
    """
    if shapely.get_num_coordinates(form) <= hoechstens:
        return form
    teile = shapely.get_parts(form)
    umrisse = shapely.polygons(shapely.get_exterior_ring(teile))
    ringe, von = shapely.get_rings(teile, return_index=True)
    ist_loch = np.concatenate([[False], von[1:] == von[:-1]])  # the outline comes first
    loecher, von = shapely.polygons(ringe[ist_loch]), von[ist_loch]
    inseln = np.unique(shapely.STRtree(loecher).query(umrisse, predicate="within")[0])
    verlust = LOCH_ZUWACHS * form.area
    ergebnis = MultiPolygon()
    for stufe in range(12):  # from about 2 m to about 4 km at the equator
        toleranz = 0.00002 * 2**stufe
        # Thousands of tiny islands: simplifying alone never gets there
        bleibt = shapely.area(umrisse) > (toleranz**2 if toleranz > 0.001 else 0)
        if not bleibt.any():
            break
        vorher = umrisse.copy()
        vorher[inseln] = shapely.buffer(umrisse[inseln], -toleranz, join_style="mitre")
        neu = shapely.simplify(vorher, toleranz, preserve_topology=True)
        gewachsen = shapely.simplify(
            shapely.buffer(loecher, toleranz, join_style="mitre"), toleranz, preserve_topology=True
        )
        zuwachs = 0.0
        for nummer in np.unique(von):
            if bleibt[nummer]:
                weg = shapely.unary_union(gewachsen[von == nummer])
                zuwachs += weg.area - shapely.area(loecher[von == nummer]).sum()
                neu[nummer] = shapely.difference(neu[nummer], weg)
        if zuwachs > verlust:
            raise Unmoeglich("ort_ohne_grenze")
        ergebnis = nur_flaechen(shapely.unary_union(neu[bleibt]))
        if shapely.get_num_coordinates(ergebnis) <= hoechstens and not ergebnis.is_empty:
            return ergebnis
    ergebnis = _groesste_teile(ergebnis, hoechstens)
    if ergebnis.is_empty:  # a single part with too many corners
        raise Unmoeglich("ort_ohne_grenze")
    return ergebnis


def ohne(form: MultiPolygon, bereiche: Iterable[BaseGeometry]) -> MultiPolygon:
    weg = [nahe(b, form.centroid.x) for b in bereiche]
    return nur_flaechen(shapely.difference(form, shapely.unary_union(weg))) if weg else form


def gemeinsam(form: MultiPolygon, bereiche: Iterable[BaseGeometry]) -> MultiPolygon:
    """What `ohne` takes away."""
    weg = [nahe(b, form.centroid.x) for b in bereiche]
    return nur_flaechen(shapely.intersection(form, shapely.unary_union(weg))) if weg else MultiPolygon()


def als_geojson(form: MultiPolygon) -> dict[str, Any]:
    """Longitudes may pass 180 where the area crosses the date line; the map understands that."""
    grad = shapely.transform(form, in_grad)
    return {
        "type": "MultiPolygon",
        "coordinates": [
            [np.round(np.asarray(r.coords), 6).tolist() for r in (t.exterior, *t.interiors)]
            for t in grad.geoms
        ],
    }


def aus_eigenem(geojson: dict[str, Any]) -> MultiPolygon:
    """Back from `als_geojson`, unchanged."""
    return MultiPolygon(
        [
            Polygon(in_ebene(np.array(aussen)), [in_ebene(np.array(loch)) for loch in loecher])
            for aussen, *loecher in geojson["coordinates"]
        ]
    )


def punkt(laenge: float, breite: float, bei: BaseGeometry) -> Point:
    x, y = in_ebene(np.array([[laenge, breite]]))[0]
    return nahe(Point(x, y), bei.centroid.x)


def grenzen(form: BaseGeometry) -> tuple[float, float, float, float]:
    """West, south, east, north in degrees; east may pass 180."""
    west, sued, ost, nord = form.bounds
    (_, s), (_, n) = in_grad(np.array([[west, sued], [ost, nord]]))
    return west, float(s), ost, float(n)
