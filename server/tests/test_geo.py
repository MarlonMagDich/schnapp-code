"""Distances, circles, half planes and cells, checked against plain distances all over the world."""

import math
import random

import numpy as np
import pytest
import shapely
from shapely.geometry import Point

from schnapp.geo.ebene import Ebene, ZuWeit, als_geojson, ebenen, vereinigt
from schnapp.geo.kugel import entfernung_m, entfernungen_m
from schnapp.karte import flaeche

# Konstanz, Nairobi, Quito, Sydney, Longyearbyen, Taveuni (date line), Ushuaia, Reykjavik
ORTE = [(9.17, 47.66), (36.82, -1.29), (-78.47, -0.18), (151.21, -33.87), (15.63, 78.22), (180.0, -16.85)]
ORTE += [(-68.3, -54.8), (-21.9, 64.1)]


def ort(lon, lat):
    return {"lon": lon, "lat": lat}


def ziel(von, winkel, meter):
    """Place in a direction and distance, by the formula of spherical trigonometry."""
    phi, bogen = math.radians(von["lat"]), meter / flaeche.ERDRADIUS
    b = math.asin(math.sin(phi) * math.cos(bogen) + math.cos(phi) * math.sin(bogen) * math.cos(winkel))
    dl = math.atan2(
        math.sin(winkel) * math.sin(bogen) * math.cos(phi), math.cos(bogen) - math.sin(phi) * math.sin(b)
    )
    return ort((von["lon"] + math.degrees(dl) + 180) % 360 - 180, math.degrees(b))


def irgendwo(w, mitte, umkreis):
    return ziel(mitte, w.uniform(0, 2 * math.pi), umkreis * math.sqrt(w.random()))


def drin(ebene, form, p):
    return form.contains(Point(ebene.hin(np.array([[p["lon"], p["lat"]]]))[0]))


# WGS84 distances between airports (geodesic on the ellipsoid)
@pytest.mark.parametrize(
    ("a", "b", "km"),
    [
        (ort(8.5706, 50.0333), ort(-73.7789, 40.6397), 6205),  # FRA to JFK
        (ort(151.1772, -33.9461), ort(-70.7858, -33.3930), 11_340),  # SYD to SCL, across the date line
        (ort(0, 0), ort(1, 0), 111.32),  # degree of longitude at the equator
        (ort(0, 60), ort(0, 61), 111.42),  # degree of latitude in the north
    ],
)
def test_real_distances(a, b, km):
    assert entfernung_m(a, b) == pytest.approx(km * 1000, rel=0.006)
    assert entfernungen_m(a, np.array([[b["lon"], b["lat"]]]))[0] == pytest.approx(entfernung_m(a, b))


@pytest.mark.parametrize("wo", ORTE)
@pytest.mark.parametrize("umkreis", [500, 20_000, 700_000])
def test_shapes_agree_with_distances(wo, umkreis):
    if abs(wo[1]) + umkreis / 111_000 > 84:
        pytest.skip("no map there")
    w, mitte = random.Random(umkreis), ort(*wo)
    e = Ebene(flaeche.aus_umkreis(*wo, umkreis))
    a, b = irgendwo(w, mitte, umkreis), irgendwo(w, mitte, umkreis)
    radius = umkreis * 0.6
    innen, aussen = (e.kreis(a, radius, aussen=x) for x in (False, True))
    vorsprung = entfernung_m(a, b) * 0.2
    halb, kurve = e.naeher_an(a, b), e.naeher_an(a, b, vorsprung)
    punkte = [irgendwo(w, mitte, umkreis) for _ in range(300)]
    lagen = np.array([[p["lon"], p["lat"]] for p in punkte])
    zelle = e.zelle(punkte[0], lagen[1:])
    genau = umkreis * 1e-6
    ungenau = 0
    for _ in range(1500):
        p = irgendwo(w, mitte, umkreis * 0.999)
        da, db = entfernung_m(a, p), entfernung_m(b, p)
        # Never on the wrong side …
        assert not drin(e, innen, p) or da <= radius + genau
        assert drin(e, aussen, p) or da >= radius - genau
        assert not drin(e, kurve, p) or da < db - vorsprung + genau
        # … and hardly anything given away
        if abs(da - radius) > radius * 0.001:
            assert drin(e, innen, p) == drin(e, aussen, p) == (da < radius)
        if abs(da - db) > genau:
            assert drin(e, halb, p) == (da < db)
        ungenau += drin(e, kurve, p) != (da < db - vorsprung)
        alle = entfernungen_m(p, lagen)
        if abs(alle[0] - alle[1:].min()) > genau:
            assert drin(e, zelle, p) == (alle.argmin() == 0)
    assert ungenau < 8


@pytest.mark.parametrize("wo", ORTE)
def test_there_and_back(wo):
    form = flaeche.aus_umkreis(*wo, 300_000)
    e = Ebene(form)
    zurueck = flaeche.aus_eigenem(e.als_geojson(e.gebiet))
    assert zurueck.symmetric_difference(form).area < form.area * 1e-5
    assert flaeche.grenzen(zurueck) == pytest.approx(flaeche.grenzen(form), abs=1e-4)


def test_margin_and_few_corners_stay_on_the_safe_side():
    w, mitte = random.Random(1), ort(9.17, 47.66)
    e = Ebene(flaeche.aus_umkreis(9.17, 47.66, 30_000))
    kreise = [e.kreis(irgendwo(w, mitte, 30_000), 700, aussen=False, ecken=12) for _ in range(900)]
    form = vereinigt(kreise)
    for ecken, bleibt in ((12_000, 0.99), (6000, 0.3), (1500, 0.05)):
        knapp = e.als_geojson(form, ecken)
        klein = shapely.transform(flaeche.aus_eigenem(knapp), lambda p: e.hin(flaeche.in_grad(p)))
        assert shapely.get_num_coordinates(klein) <= ecken * 1.1
        assert klein.difference(form.buffer(1)).area == 0
        assert klein.area > form.area * bleibt
    assert e.weiter(form, 10).buffer(-9.9).covers(form)
    assert form.buffer(-9.9).covers(e.weiter(form, -10))


def test_too_large_for_one_plane():
    with pytest.raises(ZuWeit):
        Ebene(flaeche.aus_punkten([(0, 0), (60, 0), (60, 1), (0, 1)]))
    e = Ebene(flaeche.aus_umkreis(9.17, 47.66, 3000))
    fern = ort(-170, -47)
    assert e.kreis(fern, 500, aussen=True).is_empty and e.naeher_an(fern, ort(-171, -47)).is_empty
    assert drin(e, e.kreis(fern, 19_900_000, aussen=True), ort(9.17, 47.66))


# Along the equator, across the date line, from south to north
@pytest.mark.parametrize(
    "ecken",
    [
        [(0, 0), (60, 0), (60, 1), (0, 1)],
        [(150, 10), (215, 10), (215, 11), (150, 11)],
        [(20, -45), (21, -45), (21, 45), (20, 45)],
    ],
)
def test_long_area_in_pieces(ecken):
    form = flaeche.aus_punkten(ecken)
    planes = ebenen(form)
    assert len(planes) > 1
    ganz = flaeche.aus_eigenem(als_geojson([(e, e.gebiet) for e in planes]))
    assert ganz.symmetric_difference(form).area < form.area * 1e-3
    assert len(ganz.geoms) == 1  # no seams
    w = random.Random(1)
    (west, sued), (ost, nord) = ecken[0], ecken[2]
    wo = lambda: ort(w.uniform(west, ost), w.uniform(sued, nord))  # noqa: E731
    for _ in range(40):
        a, b, radius = wo(), wo(), w.choice([5000, 300_000, 4_000_000])
        andere = np.array([[b["lon"], b["lat"]], *[[p["lon"], p["lat"]] for p in (wo() for _ in range(20))]])
        for e in planes:
            innen, aussen = (e.kreis(a, radius, aussen=x) for x in (False, True))
            halb, zelle = e.naeher_an(a, b, 1000), e.zelle(a, andere)
            for p in [a, *(wo() for _ in range(8))]:
                if not drin(e, e.gebiet, p):
                    continue
                da, db = entfernung_m(a, p), entfernung_m(b, p)
                assert not drin(e, innen, p) or da < radius + 1
                assert drin(e, aussen, p) or da > radius - 1
                assert not drin(e, halb, p) or da < db - 999
                rest = entfernungen_m(p, andere).min()
                assert abs(da - rest) < 1 or drin(e, zelle, p) == (da < rest)
