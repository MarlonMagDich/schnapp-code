"""Stops, lines and places of a game, map style, addresses; the services outside are replaced."""

import gc
import json
import re
import tracemalloc
import zlib
from dataclasses import replace
from itertools import count
from urllib.parse import parse_qs

import httpx
import psycopg
import pytest
from livehilfe import konto_anlegen
from pydantic import TypeAdapter
from shapely.geometry import MultiPolygon
from spielhilfe import regeln
from test_api import bearer, firebase, serve, settings  # noqa: F401  (fixtures)

from schnapp.karte import flaeche, orte
from schnapp.karte.gebiet import GROESSTES_M2, GebietEingabe, bauen
from schnapp.karte.orte import Overpass

GEBIET = flaeche.aus_umkreis(9.17, 47.66, 3000)


NUMMERN = count(1)


def knoten(lon, lat, **tags):
    return {"type": "node", "id": next(NUMMERN), "lon": lon, "lat": lat, "tags": tags}


def bus(lon, lat, name=None):
    return knoten(lon, lat, highway="bus_stop", **({"name": name} if name else {}))


def test_stops_become_one_per_name():
    halte = orte.lies_halte(
        [
            bus(9.17, 47.66, "Markt"),
            bus(9.1705, 47.6605, "Markt"),
            bus(9.17, 47.68, "Markt"),  # another place with the same name
            bus(9.175, 47.66, "Bahnhof"),
            knoten(9.1755, 47.6601, railway="station", name="Bahnhof"),
            bus(9.18, 47.66),
            bus(9.18, 47.661),
            bus(9.5, 47.66, "Weit weg"),
            {"type": "way", "center": {"lon": 9.16, "lat": 47.66}, "tags": {"amenity": "ferry_terminal"}},
        ],
        GEBIET,
    )
    assert [(h["name"], h["arten"]) for h in halte] == [
        ("Markt", ["bus"]),
        ("Markt", ["bus"]),
        ("Bahnhof", ["bahn", "bus"]),
        (None, ["bus"]),
        (None, ["bus"]),
        (None, ["faehre"]),
    ]
    assert halte[2]["ort"] == [9.1755, 47.6601]


def weg(nummer, *punkte):
    return {"type": "way", "id": nummer, "geometry": [{"lon": x, "lat": y} for x, y in punkte]}


def linie(ref, art, *wege):
    glieder = [{"type": "way", "ref": w, "role": r} for w, r in wege]
    return {
        "type": "relation",
        "id": 1,
        "tags": {"type": "route", "ref": ref, "route": art},
        "members": glieder,
    }


def test_lines_are_joined_and_cut_at_the_edge():
    linien = orte.lies_linien(
        [
            linie("1", "bus", (1, ""), (2, ""), (3, "platform")),
            linie("1", "bus", (2, ""), (1, "")),
            linie("S6", "train", (4, "")),
            linie("9", "bus", (99, "")),
            weg(1, (9.16, 47.66), (9.17, 47.66)),
            weg(2, (9.17, 47.66), (9.5, 47.66)),
            weg(3, (9.16, 47.661), (9.17, 47.661)),
            weg(4, (9.17, 47.65), (9.17, 47.67)),
        ],
        GEBIET,
    )
    assert [(li["name"], li["art"], len(li["verlauf"])) for li in linien] == [
        ("S6", "bahn", 1),
        ("1", "bus", 1),
    ]
    enden = sorted(p[0] for p in linien[1]["verlauf"][0])
    assert enden[0] == 9.16 and enden[-1] == pytest.approx(9.21, abs=0.002)


def test_places():
    gefunden = orte.lies_orte(
        [
            knoten(9.17, 47.66, tourism="museum", name="Rosgarten", **{"name:de": "Rosgartenmuseum"}),
            knoten(9.17, 47.66, amenity="hospital"),
            knoten(9.17, 47.66, aeroway="aerodrome", name="Flugplatz"),
            knoten(9.17, 47.66, aeroway="aerodrome", name="Flughafen", iata="XYZ"),
        ],
        GEBIET,
    )
    assert [(o["name"], o["art"]) for o in gefunden] == [
        ("Rosgartenmuseum", "museum"),
        ("Flughafen", "flughafen"),
    ]


def test_date_line_is_asked_in_two_boxes():
    form = flaeche.aus_umkreis(179.99, -17, 10_000)
    links, rechts = sorted(orte.kaesten(form))
    assert (links[0], rechts[2]) == (-180, 180)
    assert links[2] < -179.8 and rechts[0] > 179.8
    # Stops on both sides
    assert len(orte.lies_halte([bus(-179.99, -17, "A"), bus(179.98, -17, "B")], form)) == 2


@pytest.mark.parametrize(
    ("lon", "lat", "region"),
    [
        (9.17, 47.66, ""),
        (-73.98, 40.75, "-na"),
        (36.82, -1.29, "-af"),
        (139.76, 35.68, "-as"),
        (-46.63, -23.55, "-sa"),
        (151.2, -33.87, "-oc"),
        (37.6, 55.75, ""),
        (82.9, 55, "-as"),
        (179.99, -17, "-oc"),  # both sides of the date line
        (-179.99, 66, "-as"),
        (49.1, 55.8, "-as"),  # Kazan and the rest of Russia
        (55.1, 51.8, "-as"),
        (-64.8, 32.3, "-na"),
        (15.6, 78.2, ""),
        (144.8, 13.45, "-oc"),
        (-23.5, 14.9, "-af"),
        (-58, -51.7, "-sa"),
        (0, -75, None),  # not covered: better no answer than an empty one
    ],
)
def test_region_of_the_second_source(lon, lat, region):
    ziele, luecke = orte.adressen("https://o/api{region}/x", flaeche.aus_umkreis(lon, lat, 5000))
    assert [z[0] for z in ziele] == ([] if region is None else [f"https://o/api{region}/x"])
    assert luecke == (region is None)


async def test_second_source_at_the_date_line():
    halt = bus(-179.99, -17, "A")

    def antworten(request):
        if request.url.host == "eins":
            return httpx.Response(504)
        return httpx.Response(200, json={"elements": [halt] if b"bus_stop" in request.content else []})

    o, fragen = overpass(antworten, ("https://eins/x", "https://zwei/api{region}/x"))
    assert [h["name"] for h in (await o.laden(flaeche.aus_umkreis(179.99, -17, 10_000)))["halte"]] == ["A"]
    assert {f.url.path for f in fragen if f.url.host == "zwei"} == {"/api-oc/x"}


def test_line_across_the_date_line():
    form = flaeche.aus_umkreis(179.99, -17, 10_000)
    for punkte in ([(179.95, -17), (-179.97, -17)], [(-179.97, -17), (179.95, -17)]):
        elemente = [weg(1, *punkte), linie("F", "ferry", (1, ""))]
        (fund,) = orte.lies_linien(elemente, form)
        (verlauf,) = fund["verlauf"]
        assert sorted(p[0] % 360 for p in verlauf) == [179.95, 180.03]  # one piece, not around the earth
        assert {p[1] for p in verlauf} == {-17}


@pytest.fixture(autouse=True)
def ohne_pause(monkeypatch):
    monkeypatch.setattr(orte, "NOCHMAL_NACH", (0, 0))


async def test_a_busy_source_is_asked_again():
    zustaende = iter([504, 504, 200])
    o, fragen = overpass(lambda _: httpx.Response(next(zustaende), json=LEER))
    assert (await o.laden(GEBIET, None, ["halte"]))["umfang"] == {"halte": "alle"}
    assert [f.url.host for f in fragen] == ["eins"] * 3


def overpass(antworten, quellen=("https://eins/x", "https://zwei/x")):
    fragen = []

    def antwort(request):
        fragen.append(request)
        return antworten(request)

    client = httpx.AsyncClient(transport=httpx.MockTransport(antwort))
    return Overpass(client, quellen, "Kennung"), fragen


LEER = {"elements": []}


@pytest.mark.parametrize(
    "kaputt",
    [
        httpx.Response(429),
        httpx.Response(200, text="<html>"),
        httpx.Response(200, json=LEER | {"remark": "runtime error: Query timed out"}),
        None,
    ],
)
async def test_second_source_on_failure(kaputt):
    def antworten(request):
        if request.url.host == "zwei":
            return httpx.Response(200, json=LEER)
        if kaputt is None:
            raise httpx.ConnectTimeout("", request=request)
        return kaputt

    o, fragen = overpass(antworten)
    daten = await o.laden(GEBIET)
    assert daten["umfang"] == {"halte": "alle", "linien": "alle", "orte": "alle"}
    assert [f.url.host for f in fragen] == ["eins", "zwei"] * 3
    assert fragen[0].headers["user-agent"] == "Kennung"


async def test_no_source_left():
    o, _ = overpass(lambda _: httpx.Response(504))
    daten = await o.laden(GEBIET)
    assert set(daten["umfang"].values()) == {"fehlt"}


async def test_large_areas_get_less(monkeypatch):
    o, fragen = overpass(lambda _: httpx.Response(200, json=LEER))
    assert (await o.laden(flaeche.aus_umkreis(9, 50, 60_000)))["umfang"] == {
        "halte": "bahn",
        "linien": "bahn",
        "orte": "grosse",
    }
    assert "bus_stop" not in "".join(f.content.decode() for f in fragen)
    # Up to the largest area that is accepted
    for radius in (500_000, 790_000):
        assert (await o.laden(flaeche.aus_umkreis(9, 50, radius)))["umfang"] == {
            "halte": "fern",
            "linien": "ubahn",
            "orte": "wenige",
        }
    # Small, but full: also less
    monkeypatch.setattr(orte, "HALTE_MAX", 1)
    viele = [bus(9.17, 47.66, "A"), bus(9.18, 47.66, "B"), knoten(9.17, 47.66, railway="station", name="C")]

    def antworten(request):
        alle = b"bus_stop" in request.content
        return httpx.Response(200, json={"elements": viele if alle else viele[2:]})

    o, _ = overpass(antworten)
    daten = await o.laden(GEBIET)
    assert (daten["umfang"]["halte"], [h["name"] for h in daten["halte"]]) == ("bahn", ["C"])


ABGEBROCHEN = LEER | {"remark": "runtime error: Query timed out"}


def kaesten_in(request):
    """The boxes a query asks for, as west, south, east, north."""
    text = parse_qs(request.content.decode())["data"][0]
    zahl = r"(-?[\d.]+)"
    return {
        (float(w), float(s), float(o), float(n))
        for s, w, n, o in re.findall(rf"\({zahl},{zahl},{zahl},{zahl}\)", text)
    }


async def test_large_areas_are_asked_in_parts_and_what_arrived_is_kept():
    gross = flaeche.aus_umkreis(10.5, 50, 790_000)  # central Europe
    assert all(orte._km2(t) <= orte.TEIL_KM2 for t in orte.in_teilen(gross))
    kaputt = True

    def antworten(request):
        (w, s, o, n), *_ = kaesten_in(request)
        if o - w > 5:
            return httpx.Response(200, json=ABGEBROCHEN)  # too much at once
        if kaputt and w <= 10.5 <= o and s <= 50 <= n:
            return httpx.Response(504)
        halt = knoten((w + o) / 2, (s + n) / 2, railway="station", wikidata="Q1", name="H")
        return httpx.Response(200, json={"elements": [halt]})

    o, fragen = overpass(antworten, quellen=("https://eins/x",))
    teile = orte.Teile()
    daten = await o.laden(gross, teile, ["halte"])
    assert (daten["halte"], daten["umfang"]) == ([], {"halte": "fehlt"})
    vorher, kaputt = len(fragen), False
    erste = {f.content for f in fragen}
    daten = await o.laden(gross, teile, ["halte"])
    assert daten["umfang"] == {"halte": "fern"} and len(daten["halte"]) > 10
    nochmal = [f for f in fragen[vorher:] if f.content in erste]
    assert len(nochmal) <= orte.FEHLER_MAX  # only what had failed


async def test_the_last_step_keeps_the_best_known_stations(monkeypatch):
    monkeypatch.setattr(orte, "HALTE_MAX", 2)
    bahn = {"railway": "station", "wikidata": "Q1"}
    elemente = [
        knoten(9, 50, name="Klein", **bahn),
        knoten(10, 50, name="Groß", wikipedia="de:G", **bahn),
        knoten(60, 50, name="Draußen", wikipedia="de:D", **bahn),
        knoten(11, 50, name="Mittel", operator="DB", **bahn),
    ]
    o, _ = overpass(lambda _: httpx.Response(200, json={"elements": elemente}))
    daten = await o.laden(flaeche.aus_umkreis(10.5, 50, 790_000), None, ["halte"])
    assert daten["umfang"] == {"halte": "fern"}
    assert sorted(h["name"] for h in daten["halte"]) == ["Groß", "Mittel"]


async def test_an_aborted_query_is_unavailable_not_empty():
    o, _ = overpass(lambda _: httpx.Response(200, json=ABGEBROCHEN))
    for form in (GEBIET, flaeche.aus_umkreis(-102, 24, 780_000)):
        assert set((await o.laden(form))["umfang"].values()) == {"fehlt"}


async def test_second_source_across_its_databases():
    """Istanbul to Cairo, the first source down: each database gets only what it knows."""

    def antworten(request):
        if request.url.host == "eins":
            return httpx.Response(504)
        elemente = []
        if request.url.path == "/api/x":
            elemente = [knoten(27, 41, railway="station", name="Nord")]
        if request.url.path == "/api-af/x":
            elemente = [knoten(27, 31, railway="station", name="Süd")]
        return httpx.Response(200, json={"elements": elemente})

    quellen = ("https://eins/x", "https://zwei/api{region}/x")
    form = flaeche.nur_flaechen(
        MultiPolygon([orte._kasten(26.5, 30.5, 27.5, 31.5), orte._kasten(26.5, 40.5, 27.5, 41.5)])
    )
    o, fragen = overpass(antworten, quellen)
    daten = await o.laden(form, None, ["halte"])
    assert daten["umfang"] == {"halte": "bahn"}
    assert sorted(h["name"] for h in daten["halte"]) == ["Nord", "Süd"]
    for f in fragen:
        if f.url.host == "zwei":
            nord = f.url.path == "/api/x"
            assert all((s > 40) == nord for _, s, _, _ in kaesten_in(f))
    # One connected area across the edge between two databases
    ziele, luecke = orte.adressen(quellen[1], flaeche.aus_umkreis(49, 56, 500_000))
    assert not luecke and [z[0] for z in ziele] == ["https://zwei/api-as/x"]
    ziele, luecke = orte.adressen(quellen[1], flaeche.aus_umkreis(41, 58, 700_000))
    assert not luecke and [z[0] for z in ziele] == ["https://zwei/api/x", "https://zwei/api-as/x"]


async def test_a_gap_of_the_second_source_is_no_empty_area(monkeypatch):
    quellen = ("https://eins/x", "https://zwei/api{region}/x")
    da = False

    def antworten(request):
        return httpx.Response(200 if da or request.url.host == "zwei" else 504, json=LEER)

    o, fragen = overpass(antworten, quellen)
    # Scott Base in Antarctica: the server brings what no regional database has
    basis = flaeche.aus_umkreis(166.75, -77.85, 10_000)
    daten = await o.laden(basis)
    assert daten["umfang"] == {"halte": "alle", "linien": "alle", "orte": "alle"}
    assert "Scott Shuttle Stop" in {h["name"] for h in daten["halte"]}
    assert "museum" in {p["art"] for p in daten["orte"]}
    assert {li["art"] for li in daten["linien"]} == {"bus"}
    assert {f.url.host for f in fragen} == {"eins"}
    # Large areas get their smaller step from it as well
    gross = await o.laden(flaeche.aus_umkreis(166.75, -77.85, 700_000))
    assert gross["umfang"] == {"halte": "fern", "linien": "ubahn", "orte": "wenige"}
    assert {p["art"] for p in gross["orte"]} <= {"zoo", "aquarium", "freizeitpark", "flughafen"}
    assert gross["halte"] == gross["linien"] == []  # bus stops and bus routes do not belong to these steps
    bahnhof = knoten(166.7, -77.85, railway="station", name="Fern", wikidata="Q1")
    klein = knoten(166.7, -77.85, railway="station", name="Klein")
    wege = [weg(n, (166.7, -77.85 - n / 100), (166.8, -77.85 - n / 100)) for n in (1, 2)]
    linien = [linie("U1", "subway", (1, "")), linie("7", "bus", (2, "")) | {"id": 2}, *wege]
    luecken = {"halte": [bahnhof, klein, *orte._LUECKEN["halte"]], "linien": linien, "orte": []}
    monkeypatch.setattr(orte, "_LUECKEN", luecken)
    gross = await o.laden(flaeche.aus_umkreis(166.75, -77.85, 700_000))
    assert [h["name"] for h in gross["halte"]] == ["Fern"]
    assert [(li["name"], li["art"], len(li["verlauf"])) for li in gross["linien"]] == [("U1", "ubahn", 1)]
    ubahn = json.loads(zlib.decompress(orte._aus_luecken("linien", orte.STUFEN["linien"][-1][2])))
    assert [(e["type"], e["id"]) for e in ubahn["elements"]] == [("relation", 1), ("way", 1)]
    # The first source stays the first choice
    da = True
    assert (await o.laden(basis))["halte"] == []


async def test_second_source_in_kazan():
    def antworten(request):
        if request.url.host == "eins":
            return httpx.Response(504)
        da = request.url.path == "/api-as/x" and b"bus_stop" in request.content
        return httpx.Response(200, json={"elements": [bus(49.1, 55.8, "Kasan")] if da else []})

    o, _ = overpass(antworten, ("https://eins/x", "https://zwei/api{region}/x"))
    daten = await o.laden(flaeche.aus_umkreis(49.1, 55.8, 5000))
    assert daten["umfang"] == {"halte": "alle", "linien": "alle", "orte": "alle"}
    assert [h["name"] for h in daten["halte"]] == ["Kasan"]


async def test_answer_too_large(monkeypatch):
    monkeypatch.setattr(orte, "ANTWORT_MAX", 1000)
    o, fragen = overpass(lambda _: httpx.Response(200, content=b"x" * 2000))
    assert set((await o.laden(GEBIET))["umfang"].values()) == {"fehlt"}  # asked again later
    assert {f.url.host for f in fragen} == {"eins", "zwei"}
    # Only the first source answers with too much
    o, _ = overpass(
        lambda r: httpx.Response(200, content=b"x" * 2000 if r.url.host == "eins" else b'{"elements":[]}')
    )
    assert (await o.laden(GEBIET))["umfang"] == {"halte": "alle", "linien": "alle", "orte": "alle"}


@pytest.mark.parametrize(("art", "umfang"), [("halte", "fern"), ("orte", "wenige"), ("linien", "ubahn")])
async def test_last_step_splits_answers_that_are_too_large(monkeypatch, art, umfang):
    """Together far above the limit: everything arrives in small parts and nothing is given up."""
    monkeypatch.setattr(orte, "ANTWORT_MAX", 3000)
    raster = [(lon, lat) for lon in range(4, 18, 2) for lat in range(45, 56, 2)]
    tags = {"railway": "station", "tourism": "zoo", "name": "N"}

    def elemente(kaesten):
        for n, (lon, lat) in enumerate(raster):
            if any(w <= lon <= o and s <= lat <= nord for w, s, o, nord in kaesten):
                if art == "linien":
                    yield weg(n, (lon, lat), (lon + 0.1, lat))
                    yield linie(str(n), "subway", (n, "")) | {"id": n}
                else:
                    yield {"type": "node", "id": n, "lon": lon, "lat": lat, "tags": tags}

    o, _ = overpass(lambda r: httpx.Response(200, json={"elements": list(elemente(kaesten_in(r)))}))
    ganz = flaeche.aus_umkreis(10.5, 50, 790_000)
    daten = await o.laden(ganz, None, [art])
    drin = [p for p in raster if ganz.intersects(flaeche.punkt(*p, ganz))]
    assert daten["umfang"] == {art: umfang}
    # Stations with the same name far apart stay apart
    assert len(daten[art]) >= len(drin) > 30


def test_many_lines_get_coarser(monkeypatch):
    zacken = [(9.16 + i / 10_000, 47.66 + (i % 2) / 5000) for i in range(100)]
    elemente = [weg(1, *zacken), linie("U1", "subway", (1, ""))]
    monkeypatch.setattr(orte, "LINIEN_PUNKTE_MAX", 20)
    with pytest.raises(orte.ZuViel):
        orte.lies_linien(elemente, GEBIET)
    (fund,) = orte.lies_linien(elemente, GEBIET, orte.GROB)
    assert sum(map(len, fund["verlauf"])) <= 20


async def test_lines_of_many_answers_stay_within_the_memory_limit(monkeypatch):
    """Every answer is small enough, all together are not: coarser ways, and an end if that is not enough."""

    def antworten(request):
        w, s, _, _ = min(kaesten_in(request))
        nummer = int((w + 180) * 1000) * 1_000_000 + int((s + 90) * 1000)
        zacken = [(w + 0.5 + i / 10_000, s + 0.5 + (i % 2) / 10_000) for i in range(500)]
        teile = [weg(nummer, *zacken), linie(str(nummer), "subway", (nummer, "")) | {"id": nummer}]
        return httpx.Response(200, json={"elements": teile})

    gemessen, messen = [], orte._bytes
    monkeypatch.setattr(orte, "_bytes", lambda e: gemessen.append(messen(e)) or gemessen[-1])
    ganz = flaeche.aus_umkreis(10.5, 50, 790_000)
    o, fragen = overpass(antworten)
    alle = await o.laden(ganz, None, ["linien"])
    assert alle["umfang"] == {"linien": "ubahn"} and len(fragen) > 5
    eine = gemessen[0]
    gemessen.clear()
    monkeypatch.setattr(orte, "LINIEN_BYTES_MAX", 3 * eine)
    begrenzt = await o.laden(ganz, None, ["linien"])
    assert begrenzt["umfang"] == {"linien": "ubahn"}
    assert len(begrenzt["linien"]) == len(alle["linien"])
    assert max(gemessen) <= 4 * eine  # never more than one answer above the limit
    monkeypatch.setattr(orte, "LINIEN_BYTES_MAX", 1000)
    assert (await o.laden(ganz, None, ["linien"]))["umfang"] == {"linien": "fehlt"}


@pytest.mark.parametrize("erlaubte", [(), sorted(orte._TAGS)])
def test_the_memory_limit_counts_what_is_really_held(erlaubte):
    """Long and many tags of lines and ways, measured by Python and not by the estimate."""
    viele = {f"note:{i}": "ü" * 250 for i in range(40)} | {k: f"wert {k}" for k in erlaubte}
    teile = []
    for teil in range(8):
        elemente = []
        for n in range(teil * 50, teil * 50 + 50):
            kopf = {"ref": f"{n} " + "\U0001f68c" * 250, "name": f"{n} " + "\U0001f68c" * 250}
            glied = linie("", "subway", (n, ""))
            elemente.append(glied | {"id": n, "tags": viele | kopf | {"route": "subway"}})
            elemente.append(weg(n, (9.1, 47.6), (9.2, 47.7)) | {"tags": viele, "nodes": list(range(200))})
        teile.append(zlib.compress(json.dumps({"elements": elemente}).encode()))
    orte._auspacken(teile[0])  # whatever is only set up once
    alle = {}
    tracemalloc.start()
    try:
        for teil in teile:
            alle.update(orte._auspacken(teil)[0])
        gc.collect()
        belegt = tracemalloc.get_traced_memory()[0]
    finally:
        tracemalloc.stop()
    assert len(alle) == 800
    assert belegt <= orte._bytes(alle.values()) < 3 * belegt
    assert belegt < 800 * 3000  # not the 20 kB of tags each


async def test_many_allowed_tags_reach_the_memory_limit(monkeypatch):
    """Nothing but short tags that are kept: the limit holds for what Python really holds."""
    tags = {k: f"wert {k}" for k in sorted(orte._TAGS)}

    def antworten(request):
        w, s, _, _ = min(kaesten_in(request))
        erste = (int((w + 180) * 1000) * 1_000_000 + int((s + 90) * 1000)) * 100
        teile = [linie("", "subway") | {"id": erste + n, "tags": tags} for n in range(50)]
        return httpx.Response(200, json={"elements": teile})

    probe = zlib.compress(
        json.dumps({"elements": [linie("", "subway") | {"id": n, "tags": tags} for n in range(500)]}).encode()
    )
    orte._auspacken(probe)
    tracemalloc.start()
    try:
        alle = orte._auspacken(probe)[0]
        gc.collect()
        je_linie = tracemalloc.get_traced_memory()[0] / len(alle)
    finally:
        tracemalloc.stop()
    ganz = flaeche.aus_umkreis(10.5, 50, 790_000)
    o, fragen = overpass(antworten)
    assert (await o.laden(ganz, None, ["linien"]))["umfang"] == {"linien": "ubahn"}
    # One byte less than all lines really take
    monkeypatch.setattr(orte, "LINIEN_BYTES_MAX", int(je_linie * 50 * len(fragen)) - 1)
    assert (await o.laden(ganz, None, ["linien"]))["umfang"] == {"linien": "fehlt"}


async def test_coarser_ways_keep_their_corners_at_the_date_line(monkeypatch):
    # The corner lies on the straight line around the whole earth, but not on the short one
    knick = weg(1, (179.99, -17), (-179.98, -16.99), (-179.99, -16.99))
    voll = weg(2, *((179.5 + i / 10_000, -17.5) for i in range(2000)))
    glieder = [linie("F", "subway", (1, "")), linie("G", "subway", (2, "")) | {"id": 2}]
    o, _ = overpass(lambda _: httpx.Response(200, json={"elements": [knick, voll, *glieder]}))
    stufen, vergroebern = [], orte._vergroebern
    monkeypatch.setattr(orte, "_vergroebern", lambda e, t: stufen.append(t) or vergroebern(e, t))
    monkeypatch.setattr(orte, "LINIEN_BYTES_MAX", 20_000)
    daten = await o.laden(flaeche.aus_umkreis(180, -17, 700_000), None, ["linien"])
    assert set(stufen) == {orte.GROB[0]}
    (verlauf,) = next(li for li in daten["linien"] if li["name"] == "F")["verlauf"]
    assert sorted((round(x % 360, 5), y) for x, y in verlauf) == [
        (179.99, -17),
        (180.01, -16.99),
        (180.02, -16.99),
    ]


async def test_the_checked_size_counts_not_the_one_of_the_rounded_form():
    o, _ = overpass(lambda _: httpx.Response(200, json=LEER))
    form = flaeche.aus_umkreis(9, 50, 799_000)
    assert flaeche.groesse_m2(form) > GROESSTES_M2
    assert (await o.laden(form, flaeche_m2=GROESSTES_M2))["umfang"] == {
        "halte": "fern",
        "linien": "ubahn",
        "orte": "wenige",
    }


# --- the running server ---


class Dienste:
    """Firebase from the other tests, everything else from here."""

    def __init__(self, firebase):  # noqa: F811
        self._firebase, self.overpass_da, self.edition = firebase, True, "eins"
        self.transport = httpx.MockTransport(self._antworten)

    async def _antworten(self, request):
        if "overpass" in request.url.host:
            elemente = [bus(9.17, 47.66, "Markt")] if b"bus_stop" in request.content else []
            return httpx.Response(200 if self.overpass_da else 504, json={"elements": elemente})
        if "nominatim" in request.url.host:
            ring = [[9, 47], [9.1, 47], [9.1, 47.1], [9, 47.1], [9, 47]]
            zeile = {"osm_type": "relation", "osm_id": 7, "lat": 47, "lon": 9, "name": "Ort"}
            grenze = {"geojson": {"type": "Polygon", "coordinates": [ring]}, "display_name": "Ort, Land"}
            return httpx.Response(200, json=[zeile | grenze])
        if "openfreemap" in request.url.host:
            if self.edition is None:
                return httpx.Response(503)
            kachel = f"https://t/{self.edition}/{{z}}/{{x}}/{{y}}.pbf"
            return httpx.Response(200, json={"tiles": [kachel], "minzoom": 0, "maxzoom": 14})
        return await self._firebase.transport.handle_async_request(request)


@pytest.fixture
def dienste(firebase):  # noqa: F811
    return Dienste(firebase)


async def test_search_and_area(settings, dienste, firebase, database):  # noqa: F811
    kopf = bearer(firebase.token())
    async with serve(settings, dienste) as c:
        assert (await c.get("/v1/orte?q=Ort")).status_code == 401
        konto_anlegen(database, "u1")
        treffer = (await c.get("/v1/orte?q=Ort", headers=kopf)).json()["orte"]
        assert treffer == [{"name": "Ort", "lage": "Land", "mitte": [9.0, 47.0], "osm": "R7"}]
        for q in ("", "x", " x ", "a" * 101, "a%00b"):
            assert (await c.get(f"/v1/orte?q={q}", headers=kopf)).status_code == 422
        gebiet = {"art": "ort", "osm": treffer[0]["osm"], "name": "Ort"}
        antwort = await c.post("/v1/gebiet", json=gebiet, headers=kopf)
        assert (antwort.status_code, antwort.json()["passt"]) == (200, "stunden_4_8")
        kreuz = {"art": "zeichnung", "punkte": [[9, 47], [9.1, 47.1], [9.1, 47], [9, 47.1]]}
        antwort = await c.post("/v1/gebiet", json=kreuz, headers=kopf)
        assert (antwort.status_code, antwort.json()["fehler"]) == (422, "gebiet_kreuzt")
        for falsch in ({"art": "form"}, gebiet | {"osm": "R1,R2"}, gebiet | {"form": {}}):
            assert (await c.post("/v1/gebiet", json=falsch, headers=kopf)).status_code == 422
    async with serve(replace(settings, place_search_url=None), dienste) as c:
        antwort = await c.get("/v1/orte?q=Ort", headers=kopf)
        assert (antwort.status_code, antwort.json()["fehler"]) == (503, "suche_nicht_verfuegbar")


async def test_style_keeps_its_content(settings, dienste):  # noqa: F811
    async with serve(settings, dienste) as c:
        karte = (await c.get("/v1/karte")).json()
        assert karte["offline"] == {"kacheln": 3000, "megabyte": 50, "gleichzeitig": 4}
        assert "OpenStreetMap" in karte["nennung"]
        for modus, adresse in karte["stile"].items():
            antwort = await c.get(adresse)
            assert "immutable" in antwort.headers["cache-control"]
            stil = antwort.json()
            assert stil["name"] == f"Schnapp {modus}"
            assert stil["sources"]["karte"]["tiles"] == ["https://t/eins/{z}/{x}/{y}.pbf"]
            assert stil["sources"]["karte"]["attribution"] == karte["nennung"]
            assert "haus" in [e["id"] for e in stil["layers"]]
        assert (await c.get("/karte/stil/hell_0.json")).status_code == 404
        alt = karte["stile"]["hell"]
        app = c._transport.app
        app.state.kartenstil._bis, dienste.edition = 0, "zwei"
        neu = (await c.get("/v1/karte")).json()["stile"]["hell"]
        assert neu != alt
        assert "eins" in (await c.get(alt)).text and "zwei" in (await c.get(neu)).text
        app.state.kartenstil._bis, dienste.edition = 0, None
        assert (await c.get("/v1/karte")).json()["stile"]["hell"] == neu
    # Down from the start: the phone then asks the tile server itself
    async with serve(settings, dienste) as c:
        adresse = (await c.get("/v1/karte")).json()["stile"]["dunkel"]
        assert "url" in (await c.get(adresse)).json()["sources"]["karte"]


async def test_map_data_of_a_game(settings, dienste, firebase, database, monkeypatch):  # noqa: F811
    firebase.users["u2"] = {"localId": "u2", "validSince": "0"}
    a, _ = konto_anlegen(database, "u1"), konto_anlegen(database, "u2")
    eingabe = TypeAdapter(GebietEingabe).validate_python(
        {"art": "umkreis", "mitte": [9.17, 47.66], "radius_m": 3000}
    )
    area = await bauen(eingabe, None)

    async def nichts(_):
        pass

    monkeypatch.setattr(orte.Kartendaten, "laufen", nichts)  # the test takes the steps itself
    dienste.overpass_da = False
    async with serve(settings, dienste) as c:
        app = c._transport.app
        ablage = app.state.ablage
        spiel = await ablage.anlegen(a, "klassisch", regeln(mitte="haltestelle"), area=area)
        client = httpx.AsyncClient(transport=dienste.transport)
        quelle = Overpass(client, ["https://overpass/x"], "x")
        groessen, laden = [], quelle.laden

        async def mitschreiben(form, teile, arten, flaeche_m2):
            groessen.append(flaeche_m2)
            return await laden(form, teile, arten, flaeche_m2)

        monkeypatch.setattr(quelle, "laden", mitschreiben)
        daten = orte.Kartendaten(app.state.pool, quelle, ablage)
        adresse = f"/v1/spiele/{spiel}/karte"
        kopf = bearer(firebase.token())
        assert await daten.naechstes()
        assert groessen == [area["flaeche_m2"]]
        antwort = (await c.get(adresse, headers=kopf)).json()
        assert antwort["gebiet"] == area
        assert (antwort["daten"]["halte"], antwort["daten"]["umfang"]["halte"]) == ([], "fehlt")
        async with app.state.pool.connection() as conn:
            gebiet = (await ablage._laden(conn, spiel)).gebiet
        assert gebiet.mitte_fehlt(regeln(mitte="haltestelle")) == "halte_unerreichbar"
        assert not await daten.naechstes()  # waits before the next attempt
        with psycopg.connect(database, autocommit=True) as conn:
            conn.execute("UPDATE game_maps SET next_try_at = now()")
        dienste.overpass_da = True
        assert await daten.naechstes()
        antwort = (await c.get(adresse, headers=kopf)).json()["daten"]
        assert antwort["halte"] == [{"name": "Markt", "ort": [9.17, 47.66], "arten": ["bus"]}]
        assert antwort["umfang"]["halte"] == "alle"
        assert not await daten.naechstes()
        # A row of an older version that had given up: asked for again, the game can start
        with psycopg.connect(database, autocommit=True) as conn:
            conn.execute(
                "UPDATE game_maps SET stops = '[]', next_try_at = now(),"
                """ scope = scope || '{"halte": "keine"}'"""
            )
        ablage.vergessen(spiel)
        async with app.state.pool.connection() as conn:
            gebiet = (await ablage._laden(conn, spiel)).gebiet
        assert gebiet.mitte_fehlt(regeln(mitte="haltestelle")) == "halte_unerreichbar"
        assert await daten.naechstes()
        antwort = (await c.get(adresse, headers=kopf)).json()["daten"]
        assert (antwort["umfang"]["halte"], len(antwort["halte"])) == ("alle", 1)
        assert not await daten.naechstes()
        # The engine knows the stops from now on
        async with app.state.pool.connection() as conn:
            gebiet = (await ablage._laden(conn, spiel)).gebiet
        assert gebiet.erlaubt({"lon": 9.17, "lat": 47.66}, regeln(mitte="haltestelle"))
        assert not gebiet.erlaubt({"lon": 9.18, "lat": 47.66}, regeln(mitte="haltestelle"))
        # Nobody else
        fremd = await c.get(adresse, headers=bearer(firebase.token(sub="u2")))
        assert (fremd.status_code, fremd.json()["fehler"]) == (403, "nicht_dabei")
