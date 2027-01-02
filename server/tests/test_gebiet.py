"""Areas on five continents, at the date line, with holes and several parts; the service is replaced."""

import asyncio
import itertools
import math

import httpx
import numpy as np
import pytest
from pydantic import TypeAdapter, ValidationError
from shapely.geometry import MultiPolygon, Point, Polygon, box
from spielhilfe import regeln

from schnapp.errors import ApiError
from schnapp.karte import flaeche, gebiet
from schnapp.karte.suche import Ortssuche
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.regeln import pruefe_gebiet

LESEN = TypeAdapter(gebiet.GebietEingabe)
ORTE = {  # lon, lat
    "Konstanz": (9.17, 47.66),
    "Nairobi": (36.82, -1.29),
    "Tokio": (139.76, 35.68),
    "Quito": (-78.47, -0.18),
    "Reykjavik": (-21.94, 64.15),
    "Auckland": (174.76, -36.85),
    "Vancouver": (-123.12, 49.28),
    "Taveuni": (179.999, -16.85),  # on the date line
}


def suche(geojson=None, **mehr):
    def antworten(request):
        return httpx.Response(200, json=[{"geojson": geojson}] if geojson else [], **mehr)

    return Ortssuche(httpx.AsyncClient(transport=httpx.MockTransport(antworten)), "http://osm", "x", 0)


async def bauen(geojson=None, **eingabe):
    return await gebiet.bauen(LESEN.validate_python(eingabe), suche(geojson))


async def abgelehnt(geojson=None, **eingabe):
    with pytest.raises(ApiError) as fehler:
        await bauen(geojson, **eingabe)
    return fehler.value.code


def viereck(x, y, b=0.05, h=0.05):
    return [[x, y], [x + b, y], [x + b, y + h], [x, y + h]]


def ort(lon, lat):
    return {"lon": lon, "lat": lat}


@pytest.mark.parametrize("name", ORTE)
async def test_circle_has_the_same_size_everywhere(name):
    lon, lat = ORTE[name]
    for radius in (300, 5000, 100_000):
        area = await bauen(art="umkreis", mitte=[lon, lat], radius_m=radius)
        assert area["flaeche_m2"] == pytest.approx(math.pi * radius**2, rel=0.005)
        g = gebiet.Spielgebiet(area)
        grad = radius / 111_195
        for faktor, drin in ((0.99, True), (1.01, False)):
            nord = ort(lon, lat + faktor * grad)
            # The same place, however the phone counts its longitude
            ost = ort((lon + faktor * grad / math.cos(math.radians(lat)) + 180) % 360 - 180, lat)
            assert g.enthaelt(nord) is drin
            if radius < 10_000:
                assert g.enthaelt(ost) is drin


@pytest.mark.parametrize("name", ORTE)
async def test_drawing(name):
    lon, lat = ORTE[name]
    punkte = [[(x + 180) % 360 - 180, y] for x, y in viereck(lon, lat)]
    area = await bauen(art="zeichnung", punkte=punkte)
    breite = 0.05 * 111_195
    assert area["flaeche_m2"] == pytest.approx(breite**2 * math.cos(math.radians(lat + 0.025)), rel=0.005)
    west, sued, ost, nord = area["grenzen"]
    assert (ost - west, nord - sued) == (pytest.approx(0.05), pytest.approx(0.05))
    g = gebiet.Spielgebiet(area)
    assert g.enthaelt(ort((lon + 0.04 + 180) % 360 - 180, lat + 0.02))
    assert not g.enthaelt(ort((lon - 0.01 + 180) % 360 - 180, lat + 0.02))


async def test_crossing_lines_and_impossible_areas():
    a, b, c, d = viereck(9, 47)
    assert await abgelehnt(art="zeichnung", punkte=[a, c, b, d]) == "gebiet_kreuzt"
    assert await abgelehnt(art="zeichnung", punkte=[a, b, a, b]) == "gebiet_zu_klein"
    assert await abgelehnt(art="zeichnung", punkte=viereck(9, 47, 0.001, 0.001)) == "gebiet_zu_klein"
    assert await abgelehnt(art="zeichnung", punkte=[[-60, -40], [80, -40], [80, 60], [-60, 60]]) == (
        "gebiet_zu_gross"
    )
    assert await abgelehnt(art="umkreis", mitte=[0, 84.9], radius_m=50_000) == "gebiet_am_pol"
    rund = [[x, 80] for x in range(-180, 180, 60)]
    assert await abgelehnt(art="zeichnung", punkte=rund) == "gebiet_am_pol"
    for falsch in ([[9, 91], *viereck(9, 47)], [[float("nan"), 47], *viereck(9, 47)], [a, b]):
        with pytest.raises(ValidationError):
            LESEN.validate_python({"art": "zeichnung", "punkte": falsch})


async def test_excluded_areas():
    ganz = await bauen(art="zeichnung", punkte=viereck(9, 47))
    loch, rand = viereck(9.01, 47.01, 0.01, 0.01), viereck(9.04, 47.04)
    ohne = await bauen(art="zeichnung", punkte=viereck(9, 47), ohne=[loch, rand])
    assert len(ohne["form"]["coordinates"][0]) == 2  # outline and one hole
    assert ohne["flaeche_m2"] == pytest.approx(ganz["flaeche_m2"] * (1 - 0.04 - 0.04), rel=0.002)
    g = gebiet.Spielgebiet(ohne)
    # Seekers may be dropped where nobody may hide, in a hole as well as at the edge (S-167)
    assert ganz["ausgenommen"] is None
    for wo in (ort(9.03, 47.03), ort(9.015, 47.015), ort(9.045, 47.045)):
        assert g.absetzen_erlaubt(wo)
    assert not g.absetzen_erlaubt(ort(9.055, 47.055))  # excluded, but never part of the area
    frueher = gebiet.Spielgebiet({k: w for k, w in ohne.items() if k != "ausgenommen"})
    assert g.absetzen_moeglich and not frueher.absetzen_moeglich
    assert frueher.absetzen_erlaubt(ort(9.03, 47.03))
    for wo in (ort(9.015, 47.015), ort(9.045, 47.045), ort(10, 48)):  # hole, cut-off edge, far outside
        assert not frueher.absetzen_erlaubt(wo)
    assert not frueher.enthaelt(ort(9.015, 47.015))
    assert g.enthaelt(ort(9.03, 47.03))
    assert not g.enthaelt(ort(9.015, 47.015))
    assert not g.enthaelt(ort(9.045, 47.045))
    # Cut in two: both parts count
    streifen = await bauen(art="zeichnung", punkte=viereck(9, 47), ohne=[viereck(9.02, 46.9, 0.01, 0.3)])
    assert len(streifen["form"]["coordinates"]) == 2
    assert await abgelehnt(art="zeichnung", punkte=viereck(9, 47), ohne=[viereck(8, 46, 2, 2)]) == (
        "gebiet_zu_klein"
    )
    kreuz = [loch[0], loch[2], loch[1], loch[3]]
    assert await abgelehnt(art="zeichnung", punkte=viereck(9, 47), ohne=[kreuz]) == "gebiet_kreuzt"


def ring(x, y, b, h):
    v = viereck(x, y, b, h)
    return [*v, v[0]]


async def test_excluded_area_across_the_date_line():
    area = await bauen(
        art="umkreis", mitte=[179.99, -17], radius_m=5000, ohne=[viereck(-179.995, -17.01, 0.01, 0.02)]
    )
    g = gebiet.Spielgebiet(area)
    assert not g.enthaelt(ort(-179.99, -17))
    assert g.enthaelt(ort(-179.999, -17)) and g.enthaelt(ort(179.98, -17))


async def test_boundary_with_several_parts_and_a_hole():
    form = {
        "type": "MultiPolygon",
        "coordinates": [[ring(9, 47, 0.1, 0.1), ring(9.02, 47.02, 0.02, 0.02)], [ring(9.2, 47, 0.05, 0.05)]],
    }
    area = await bauen(form, art="ort", osm="R1", name="Musterstadt")
    assert (area["name"], area["teile_weggelassen"]) == ("Musterstadt", False)
    g = gebiet.Spielgebiet(area)
    assert g.enthaelt(ort(9.01, 47.01)) and g.enthaelt(ort(9.22, 47.02))
    assert not g.enthaelt(ort(9.03, 47.03)) and not g.enthaelt(ort(9.15, 47.02))


async def test_boundary_cut_at_the_date_line_becomes_one_piece():
    form = {
        "type": "MultiPolygon",
        "coordinates": [[ring(179.8, -17, 0.2, 0.2)], [ring(-180, -17, 0.3, 0.2)]],
    }
    area = await bauen(form, art="ort", osm="R1")
    assert len(area["form"]["coordinates"]) == 1
    west, _, ost, _ = area["grenzen"]
    assert ost - west == pytest.approx(0.5)
    g = gebiet.Spielgebiet(area)
    assert g.enthaelt(ort(179.9, -16.9)) and g.enthaelt(ort(-179.9, -16.9))


async def test_overseas_parts_are_left_out():
    form = {
        "type": "MultiPolygon",
        "coordinates": [[ring(2, 47, 3, 3)], [ring(8.6, 44, 0.5, 0.5)], [ring(-53, 4, 1, 1)]],
    }
    area = await bauen(form, art="ort", osm="R1")
    assert (len(area["form"]["coordinates"]), area["teile_weggelassen"]) == (2, True)


async def test_boundary_is_simplified_but_keeps_its_size():
    n = 30_000
    fein = [
        [
            9 + (0.1 + 0.002 * math.sin(i * 0.7)) * math.cos(2 * math.pi * i / n),
            47 + 0.07 * math.sin(2 * math.pi * i / n),
        ]
        for i in range(n)
    ]
    form = {"type": "Polygon", "coordinates": [[*fein, fein[0]]]}
    area = await bauen(form, art="ort", osm="W1")
    assert sum(len(r) for p in area["form"]["coordinates"] for r in p) <= 2000
    genau = flaeche.groesse_m2(flaeche.aus_geojson(form))
    assert area["flaeche_m2"] == pytest.approx(genau, rel=0.02)


def punkte(form):
    return sum(len(r) for p in flaeche.als_geojson(form)["coordinates"] for r in p)


def test_simplifying_ends_with_equal_parts():
    kaestchen = [box(x / 50, y / 50, x / 50 + 0.01, y / 50 + 0.01) for x in range(40) for y in range(40)]
    klein = flaeche.vereinfacht(MultiPolygon(kaestchen), 2000)
    assert klein.is_valid and not klein.is_empty
    assert punkte(klein) <= 2000
    # One outline that stays too long: an error instead of an endless loop
    with pytest.raises(flaeche.Unmoeglich):
        flaeche.vereinfacht(MultiPolygon([box(0, 0, 1, 1)]), 4)


def test_simplifying_never_opens_a_hole():
    # Round holes from tiny to large, far above the limit; an island in the largest one
    mitten = [(x / 10, y / 10, 0.0005 + 0.0004 * ((x * 7 + y) % 20)) for x in range(15) for y in range(15)]
    loecher = [Point(x, y).buffer(r) for x, y, r in mitten]
    see = Point(-1, 1).buffer(0.5)
    aussen = box(-2, -1, 3, 3).exterior.coords
    land = Polygon(aussen, [k.exterior.coords for k in (*loecher, see)])
    form = MultiPolygon([land, Point(-1, 1).buffer(0.1)])
    klein = flaeche.vereinfacht(form, 2000)
    assert klein.is_valid and punkte(klein) <= 2000 < punkte(form)
    assert klein.area == pytest.approx(form.area, rel=0.02)
    for loch in loecher:
        assert not klein.intersects(loch.buffer(-1e-9))
    assert klein.contains(Point(-1, 1)) and not klein.intersects(Point(-1, 1.3))


def test_simplifying_never_fills_the_bays_of_an_island_in_a_hole():
    winkel = np.linspace(0, 2 * np.pi, 3000, endpoint=False)
    radius = 0.3 + 0.004 * (np.arange(3000) % 2)  # a bay between every two corners
    insel = Polygon(np.column_stack([radius * np.cos(winkel), radius * np.sin(winkel)]))
    see = Point(0, 0).buffer(0.5)
    form = MultiPolygon([Polygon(box(-1, -1, 1, 1).exterior.coords, [see.exterior.coords]), insel])
    klein = flaeche.vereinfacht(form, 2000)
    assert punkte(klein) <= 2000 < punkte(form)
    assert klein.contains(Point(0, 0))  # the island is still there
    assert klein.intersection(see.buffer(-1e-9)).difference(insel.buffer(1e-9)).is_empty


def test_boundary_whose_holes_do_not_fit_is_refused():
    loecher = [
        box(x / 50, y / 50, x / 50 + 0.01, y / 50 + 0.01).exterior.coords
        for x in range(40)
        for y in range(40)
    ]
    form = MultiPolygon([Polygon(box(-0.1, -0.1, 1, 1).exterior.coords, loecher)])
    with pytest.raises(flaeche.Unmoeglich) as grund:
        flaeche.vereinfacht(form, 2000)
    assert grund.value.code == "ort_ohne_grenze"


async def test_place_without_boundary():
    assert (
        await abgelehnt({"type": "Point", "coordinates": [9, 47]}, art="ort", osm="W1") == "ort_ohne_grenze"
    )
    assert await abgelehnt(None, art="ort", osm="R1") == "ort_ohne_grenze"


async def test_what_a_size_suits():
    passt = [
        (await bauen(art="umkreis", mitte=[9, 47], radius_m=r))[k]
        for r in (500, 1700, 5000, 20_000, 200_000)
        for k in ("passt", "groesse")
    ]
    assert passt == [
        *("stunden_1_2", "klein", "stunden_2_4", "klein", "stunden_4_8", "klein"),
        *("ein_tag", "mittel", "mehrere_tage", "gross"),
    ]


async def test_zone_limits_are_those_of_the_rules():
    for radius in (90, 1000, 50_000):
        area = await bauen(art="umkreis", mitte=[9, 47], radius_m=radius)
        zone, m2 = area["zone"], area["flaeche_m2"]
        assert 50 <= zone["standard"] <= zone["hoechstens"] <= 5000
        pruefe_gebiet(regeln(zonenradius_m=zone["hoechstens"]), m2)
        if zone["hoechstens"] < 5000:
            with pytest.raises(Abgelehnt):
                pruefe_gebiet(regeln(zonenradius_m=zone["hoechstens"] + 1), m2)


async def test_centre_only_at_stops():
    area = await bauen(art="umkreis", mitte=[9, 47], radius_m=5000)
    bus, bahn = ort(9.0, 47.0), ort(9.02, 47.0)
    halte = [
        {"name": "Markt", "ort": [9.0, 47.0], "arten": ["bus"]},
        {"name": "Hbf", "ort": [9.02, 47.0], "arten": ["bahn", "bus"]},
        {"name": "Fern", "ort": [9.5, 47.0], "arten": ["bahn"]},
    ]
    g = gebiet.Spielgebiet(area, halte)

    def erlaubt(wo, mitte):
        return g.erlaubt(wo, regeln(mitte=mitte))

    assert [erlaubt(bus, m) for m in ("ueberall", "haltestelle", "bahnhof")] == [True, True, False]
    assert [erlaubt(bahn, m) for m in ("ueberall", "haltestelle", "bahnhof")] == [True, True, True]
    assert [erlaubt(ort(9.01, 47), m) for m in ("ueberall", "haltestelle")] == [True, False]
    assert not erlaubt(ort(9.5, 47), "haltestelle")  # a stop outside the area

    # Not loaded yet, loaded but none, only bus stops: no start, and no centre slips through
    def fehlt(halte):
        g = gebiet.Spielgebiet(area, halte)
        assert g.erlaubt(bus, regeln(mitte="ueberall"))
        assert not g.erlaubt(bus, regeln(mitte="bahnhof"))
        return [g.mitte_fehlt(regeln(mitte=m)) for m in ("ueberall", "haltestelle", "bahnhof")]

    nicht_da = gebiet.Spielgebiet(area, [], True)
    assert [nicht_da.mitte_fehlt(regeln(mitte=m)) for m in ("ueberall", "bahnhof")] == [
        None,
        "halte_unerreichbar",
    ]
    assert fehlt(None) == [None, "halte_laden", "halte_laden"]
    assert fehlt([]) == [None, "halte_fehlen", "halte_fehlen"]
    assert fehlt(halte[:1]) == [None, None, "halte_fehlen"]
    assert fehlt(halte) == [None, None, None]


async def test_search_one_after_the_other_and_cached():
    zeiten, fragen = [], []

    def antworten(request):
        zeiten.append(asyncio.get_running_loop().time())
        fragen.append(request)
        zeile = {
            "osm_type": "relation",
            "osm_id": 7,
            "lat": "47.1",
            "lon": "9.2",
            "name": "Ort",
            "display_name": "Ort, Kreis, Land",
            "geojson": {"type": "Polygon", "coordinates": []},
        }
        punkt = zeile | {"osm_type": "node", "geojson": {"type": "Point"}}
        return httpx.Response(200, json=[zeile, punkt, {"kaputt": 1}])

    s = Ortssuche(httpx.AsyncClient(transport=httpx.MockTransport(antworten)), "http://osm", "Kennung", 0.1)
    erste, *_ = await asyncio.gather(*(s.suchen(t) for t in ("Ort", "Stadt", "Land")))
    assert erste == [
        {"name": "Ort", "lage": "Kreis, Land", "mitte": [9.2, 47.1], "osm": "R7"},
        {"name": "Ort", "lage": "Kreis, Land", "mitte": [9.2, 47.1], "osm": None},
    ]
    assert all(b - a >= 0.09 for a, b in itertools.pairwise(zeiten))
    assert await s.suchen("  oRT ") == erste
    assert len(fragen) == 3
    assert fragen[0].headers["user-agent"] == "Kennung"


@pytest.mark.parametrize("antwort", [httpx.Response(429), httpx.Response(200, text="<html>"), None])
async def test_search_out_of_order(antwort):
    def antworten(request):
        if antwort is None:
            raise httpx.ReadTimeout("", request=request)
        return antwort

    client = httpx.AsyncClient(transport=httpx.MockTransport(antworten))
    for s in (Ortssuche(client, "http://osm", "x", 0), Ortssuche(client, None, "x", 0)):
        with pytest.raises(ApiError) as fehler:
            await s.suchen("Ort")
        assert fehler.value.code == "suche_nicht_verfuegbar"


def test_stop_nearby_or_unknown():
    form = flaeche.als_geojson(MultiPolygon([box(9.1, 47.6, 9.2, 47.7)]))
    area = {"form": form, "flaeche_m2": 8e7}
    halte = [{"name": "Bahnhof", "ort": [9.17, 47.66], "arten": ["bahn"]}]
    nah, fern = {"lat": 47.661, "lon": 9.17}, {"lat": 47.662, "lon": 9.17}  # 111 m and 222 m
    bekannt = gebiet.Spielgebiet(area, halte)
    assert bekannt.halt_nahe(nah) is True
    assert bekannt.halt_nahe(fern) is False
    assert gebiet.Spielgebiet(area).halt_nahe(nah) is None
    assert gebiet.Spielgebiet(area, halte, unerreichbar=True).halt_nahe(nah) is None
