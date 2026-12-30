"""Stops, lines and points of interest of a game area, asked once per game from an Overpass server and stored.

The main Overpass server excludes apps as users; the ones in the settings allow them (terms read 2026-12-30:
overpass.private.coffee „any project … including commercial use“, ovp.dresel.systems „ein freies Angebot für
alle“, at most 4 at once). Large areas get less: `scope` says how much, so the app can say it too. They are
asked for in parts; the parts that arrived are kept while the others are repeated.
"""

from __future__ import annotations

import asyncio
import json
import logging
import re
import zlib
from collections import defaultdict, deque
from collections.abc import Callable, Collection, Sequence
from dataclasses import dataclass, field
from functools import partial
from operator import itemgetter
from pathlib import Path
from sys import getsizeof
from typing import Any
from uuid import UUID

import httpx
import numpy as np
import shapely
from psycopg.types.json import Jsonb
from psycopg_pool import AsyncConnectionPool
from shapely.geometry import LineString, MultiPolygon, Polygon, box

from schnapp.ablage import Ablage
from schnapp.geo.kugel import entfernung_m
from schnapp.karte import flaeche
from schnapp.karte.suche import lies_begrenzt

log = logging.getLogger(__name__)

ANTWORT_MAX = 16 * 1024 * 1024  # bytes; the server has 1 GB of memory
HALTE_MAX, ORTE_MAX, LINIEN_PUNKTE_MAX = 6000, 6000, 80_000
GLEICHER_HALT_M = 250  # both directions and all platforms of one stop
WARTEN = 60  # seconds a source may work on one part
TEIL_KM2 = 250_000  # largest part asked for at once
KLEINSTER_TEIL_KM2 = 50_000  # an aborted query for more than this is asked again in quarters
KLEINSTER_VOLLER_TEIL_KM2 = 100  # the same for an answer above ANTWORT_MAX: less area surely helps
NOCHMAL_NACH = (3, 6)  # seconds; a busy source refuses at once (504) and often takes the next query
FEHLER_MAX = 3  # failed parts, then the rest waits for the next attempt
GEMERKTE_SPIELE = 2  # games whose parts stay in memory, each at most
TEILE_MAX = 32 * 1024 * 1024  # bytes, compressed; beyond that the oldest parts are asked for again
FEHLT = "fehlt"  # scope of a kind that no source delivered yet; it is repeated
KEINE = "keine"  # the same in rows of older versions, which gave up after a too large answer
ELEMENT_BYTES = 800  # of an unpacked way or line without its corners, members and tags
LINIEN_BYTES_MAX = 64 * 1024 * 1024  # ways and lines held at once while the parts of a query arrive
SPLITTER_M2 = 10_000  # smaller leftovers of cutting are rounding
PAUSE = 10  # seconds between two looks for games without map data


class ZuViel(Exception):
    """More than fits: ask for less."""


class Abgebrochen(ZuViel):
    """The source ran out of time or memory: too much, or only too busy just now."""


class ZuGross(Abgebrochen):
    """One answer above ANTWORT_MAX."""


class KeineQuelle(Exception):
    pass


class Besetzt(KeineQuelle):
    """Refused without trying."""


_STADTBAHN = "tram|subway|light_rail|monorail|funicular|ferry"
_BAHN = f"{_STADTBAHN}|train"
_ORTE = {
    "museum": '["tourism"="museum"]',
    "kino": '["amenity"="cinema"]',
    "bibliothek": '["amenity"="library"]',
    "krankenhaus": '["amenity"="hospital"]',
    "park": '["leisure"="park"]',
    "zoo": '["tourism"="zoo"]',
    "aquarium": '["tourism"="aquarium"]',
    "freizeitpark": '["tourism"="theme_park"]',
    "schloss": '["historic"="castle"]',
    "aussichtspunkt": '["tourism"="viewpoint"]',
    "golfplatz": '["leisure"="golf_course"]',
    "berg": '["natural"="peak"]',
    "flughafen": '["aeroway"="aerodrome"]["iata"]',
}
_GROSSE_ORTE = ("museum", "zoo", "aquarium", "freizeitpark", "schloss", "flughafen")
_WENIGE_ORTE = ("zoo", "aquarium", "freizeitpark", "flughafen")
_GROESSTES_KM2 = 2_000_000  # as GROESSTES_M2 in gebiet.py: every area that is accepted gets something


def _orte(arten: Sequence[str]) -> str:
    return "".join(f'nwr{_ORTE[a]}["name"]({{b}});' for a in arten)


_STATIONEN = 'nwr["railway"~"^(station|halt)$"]({b});nwr["amenity"="ferry_terminal"]({b});'
# Per part: area up to km², name of the scope, query. The first that suits the area and is not too much wins.
STUFEN: dict[str, tuple[tuple[float, str, str], ...]] = {
    "halte": (
        (3000, "alle", 'node["highway"="bus_stop"]({b});node["railway"="tram_stop"]({b});' + _STATIONEN),
        (400_000, "bahn", _STATIONEN),
        # Stations known beyond their town
        (_GROESSTES_KM2, "fern", 'node["railway"="station"]["wikidata"]({b});'),
    ),
    "linien": (
        (1500, "alle", f'rel["type"="route"]["route"~"^({_BAHN}|bus|trolleybus)$"]({{b}});'),
        (15_000, "bahn", f'rel["type"="route"]["route"~"^({_BAHN})$"]({{b}});'),
        # Long-distance trains bring thousands of members each: too much around a capital
        (15_000, "stadtbahn", f'rel["type"="route"]["route"~"^({_STADTBAHN})$"]({{b}});'),
        (_GROESSTES_KM2, "ubahn", 'rel["type"="route"]["route"~"^(subway|monorail)$"]({b});'),
    ),
    "orte": (
        (3000, "alle", _orte(tuple(_ORTE))),
        (400_000, "grosse", _orte(_GROSSE_ORTE)),
        (_GROESSTES_KM2, "wenige", _orte(_WENIGE_ORTE)),
    ),
}

# What the regional databases of a source with `{region}` hold, by its name in the address: outlines of the
# Geofabrik extracts they are made of (download.geofabrik.de/index-v1.json, 2026-12-30), longitude, latitude.
# Outside all of them lies only open sea and `_OHNE_DATEN` (compared with the land of Natural Earth 1:10m).
_REGIONEN: dict[str, list[list[list[float]]]] = json.loads(
    Path(__file__).with_name("regionen.json").read_text(encoding="utf-8")
)


def _in_ebene(form: Polygon) -> Polygon:
    # Straight in degrees is bent in the plane of the map
    return shapely.transform(shapely.segmentize(form, 1), flaeche.in_ebene)


def _kasten(w: float, s: float, o: float, n: float) -> Polygon:
    return box(*flaeche.in_ebene(np.array([[w, s], [o, n]], float)).ravel())


_GEBIETE = {r: shapely.unary_union([_in_ebene(Polygon(t)) for t in teile]) for r, teile in _REGIONEN.items()}
# Antarctica, Kingman Reef, Johnston Atoll: an empty answer would look like „no stops here“, so what
# OpenStreetMap has there comes with the server (luecken.json, from overpass.private.coffee, 2026-12-30, ODbL)
_OHNE_DATEN = shapely.unary_union(
    [_kasten(-180, -89, 180, -60), _kasten(-163, 6, -162, 7), _kasten(-170, 16.5, -169, 17)]
)


_LUECKEN: dict[str, list[dict[str, Any]]] = json.loads(
    Path(__file__).with_name("luecken.json").read_text(encoding="utf-8")
)


def _auswahl(vorlage: str) -> list[tuple[str, list[tuple[str, str, str]]]]:
    """The statements of a query of `STUFEN`: kind and conditions (key, `=` or `~` or nothing, value)."""
    return [
        (typ, re.findall(r'\["([^"]+)"(?:([=~])"([^"]+)")?\]', bedingungen))
        for typ, bedingungen in re.findall(r"(node|nwr|rel)((?:\[[^\]]+\])+)\(\{b\}\);", vorlage)
    ]


def _passt(e: dict[str, Any], typ: str, bedingungen: list[tuple[str, str, str]]) -> bool:
    tags = e.get("tags", {})
    return (typ == "nwr" or e["type"].startswith(typ)) and all(
        k in tags and (not wie or (tags[k] == v if wie == "=" else re.search(v, tags[k]) is not None))
        for k, wie, v in bedingungen
    )


def _aus_luecken(art: str, vorlage: str) -> bytes:
    """Like a compressed answer: what the step asks for in the areas that no regional database has."""
    auswahl = _auswahl(vorlage)
    elemente = [e for e in _LUECKEN[art] if any(_passt(e, *a) for a in auswahl)]
    if art == "linien":
        wege = {m["ref"] for e in elemente for m in e["members"] if m["type"] == "way"}
        elemente += [e for e in _LUECKEN[art] if e["type"] == "way" and e["id"] in wege]
    return zlib.compress(json.dumps({"elements": elemente}).encode(), 1)


def _teile_der_erde(form: MultiPolygon) -> MultiPolygon:
    """The form with longitudes from -180 to 180, cut at the date line."""
    welt = box(-180, -400, 180, 400)
    return flaeche.nur_flaechen(
        shapely.unary_union(
            [
                shapely.transform(form, lambda p, d=drehung: p + np.array([d, 0])).intersection(welt)
                for drehung in (-360, 0, 360)
            ]
        )
    )


def kaesten(form: MultiPolygon) -> list[tuple[float, float, float, float]]:
    """Boxes to ask for, none across the date line; parts far apart are asked for one by one."""
    teile = [box(*t.bounds) for t in form.geoms]
    zusammen = shapely.unary_union(teile)
    huelle = box(*form.bounds)
    formen = [huelle] if huelle.area < 3 * zusammen.area or len(teile) > 5 else teile
    ergebnis = []
    for f in formen:
        w, s, o, n = flaeche.grenzen(f)
        for drehung in (-360, 0, 360):
            links, rechts = max(w + drehung, -180), min(o + drehung, 180)
            if links < rechts:
                ergebnis.append((links, s, rechts, n))
    return ergebnis


def _km2(form: MultiPolygon) -> float:
    """What a query for the form covers: its boxes."""
    return sum(flaeche.groesse_m2(_kasten(*b)) for b in kaesten(form)) / 1e6


def _haelften(form: MultiPolygon) -> list[MultiPolygon]:
    w, s, o, n = form.bounds
    x, y = (w + o) / 2, (s + n) / 2
    boxen = (box(w, s, x, n), box(x, s, o, n)) if o - w > n - s else (box(w, s, o, y), box(w, y, o, n))
    teile = (flaeche.nur_flaechen(shapely.intersection(form, b)) for b in boxen)
    return [t for t in teile if not t.is_empty]


def _viertel(form: MultiPolygon) -> list[MultiPolygon]:
    return [v for h in _haelften(form) for v in _haelften(h)]


def in_teilen(form: MultiPolygon) -> list[MultiPolygon]:
    if _km2(form) <= TEIL_KM2:
        return [form]
    return [t for h in _haelften(form) for t in in_teilen(h)]


def adressen(vorlage: str, form: MultiPolygon) -> tuple[list[tuple[str, MultiPolygon]], bool]:
    """Addresses of a source, each with the part of the form it knows; True: part of the form is in none."""
    if "{region}" not in vorlage:
        return [(vorlage, form)], False
    rest = _teile_der_erde(form)
    for region, gebiet in _GEBIETE.items():
        if gebiet.covers(rest):
            return [(vorlage.replace("{region}", region), form)], False
    ergebnis = []
    for region, gebiet in _GEBIETE.items():
        teil = flaeche.nur_flaechen(rest.intersection(gebiet))
        if flaeche.groesse_m2(teil) > SPLITTER_M2:
            ergebnis.append((vorlage.replace("{region}", region), teil))
            rest = flaeche.nur_flaechen(rest.difference(gebiet))
    unbekannt = flaeche.nur_flaechen(rest.intersection(_OHNE_DATEN))
    return ergebnis, not ergebnis or flaeche.groesse_m2(unbekannt) > SPLITTER_M2


def abfrage(art: str, vorlage: str, ecken: list[tuple[float, float, float, float]]) -> str:
    was = "".join(vorlage.replace("{b}", f"{s:.5f},{w:.5f},{n:.5f},{o:.5f}") for w, s, o, n in ecken)
    kopf = f"[out:json][timeout:{WARTEN}][maxsize:{256 * 1024 * 1024}];({was})"
    if art != "linien":
        return f"{kopf};out tags center qt;"
    # Every way once, however many lines use it
    wege = "".join(f"way.w({s:.5f},{w:.5f},{n:.5f},{o:.5f});" for w, s, o, n in ecken)
    return f"{kopf}->.r;.r out body qt;way(r.r)->.w;({wege});out ids geom qt;"


@dataclass
class Teile:
    """What arrived for one game so far, so that a repetition only asks for the rest."""

    antworten: dict[tuple[str, str], bytes] = field(default_factory=dict)  # compressed, by address and query
    geteilt: set[str] = field(default_factory=set)  # queries that were too much at once


class Overpass:
    def __init__(self, client: httpx.AsyncClient, quellen: Sequence[str], kennung: str):
        self._client, self._quellen, self._kennung = client, quellen, kennung

    async def laden(
        self,
        form: MultiPolygon,
        teile: Teile | None = None,
        arten: Collection[str] = tuple(STUFEN),
        flaeche_m2: float | None = None,
    ) -> dict[str, Any]:
        """The kinds asked for and their `umfang`: a scope of `STUFEN` or `FEHLT`.

        `flaeche_m2`: size at the check of the area; the stored form is rounded and may be a little larger.
        """
        teile = teile or Teile()
        km2 = (flaeche.groesse_m2(form) if flaeche_m2 is None else flaeche_m2) / 1e6
        stuecke = await asyncio.to_thread(in_teilen, form)
        ergebnis: dict[str, Any] = {"umfang": {}}
        for art in arten:
            ergebnis[art], ergebnis["umfang"][art] = [], FEHLT
            for bis, umfang, vorlage in STUFEN[art]:
                if km2 > bis:
                    continue
                letzte, lesen = bis == _GROESSTES_KM2, _LESER[art]
                if letzte and art == "linien":
                    lesen = partial(lies_linien, stufen=GROB)
                try:
                    elemente = await self._sammeln(art, vorlage, form, stuecke, teile, letzte)
                    ergebnis[art] = await asyncio.to_thread(lesen, elemente, form)
                except ZuViel:
                    continue  # perhaps less of it works
                except KeineQuelle:
                    break
                ergebnis["umfang"][art] = umfang
                break
        return ergebnis

    async def _sammeln(
        self,
        art: str,
        vorlage: str,
        form: MultiPolygon,
        stuecke: Sequence[MultiPolygon],
        teile: Teile,
        letzte: bool,
    ) -> list[dict]:
        """All parts of one query; whatever lies in several of them once.

        There is less to ask for after a full answer, except in the `letzte` step: that one goes on in smaller
        parts and keeps of each only what is needed.
        """
        offen, elemente = deque(stuecke), {}
        bytes_, fehler = 0, []
        groeber, toleranz = iter(GROB), 0.0
        while offen and len(fehler) < FEHLER_MAX:
            stueck = offen.popleft()
            text = abfrage(art, vorlage, kaesten(stueck))
            if text in teile.geteilt:
                offen.extendleft(_viertel(stueck))
                continue
            try:
                antworten = await self._fragen(art, vorlage, stueck, teile)
            except Abgebrochen as grund:
                voll = isinstance(grund, ZuGross)
                if voll and not letzte:
                    raise
                if _km2(stueck) > (KLEINSTER_VOLLER_TEIL_KM2 if voll else KLEINSTER_TEIL_KM2):
                    teile.geteilt.add(text)
                    offen.extendleft(_viertel(stueck))
                else:
                    fehler.append(grund)
                continue
            except KeineQuelle as grund:
                fehler.append(grund)
                continue
            for antwort in antworten:
                neu, laenge = await asyncio.to_thread(_auspacken, antwort)
                bytes_ += laenge
                if bytes_ > ANTWORT_MAX and not letzte:
                    raise ZuViel
                elemente.update(neu)
                if letzte and art != "linien" and len(elemente) > 2 * min(HALTE_MAX, ORTE_MAX):
                    beste = await asyncio.to_thread(bekannteste, list(elemente.values()), form)
                    elemente = {(e["type"], e["id"]): e for e in beste}
                if letzte and art == "linien":
                    if toleranz:
                        await asyncio.to_thread(_vergroebern, neu.values(), toleranz)
                    while await asyncio.to_thread(_bytes, elemente.values()) > LINIEN_BYTES_MAX:
                        if not (toleranz := next(groeber, 0.0)):
                            raise ZuViel
                        await asyncio.to_thread(_vergroebern, elemente.values(), toleranz)
            while sum(map(len, teile.antworten.values())) > TEILE_MAX:
                del teile.antworten[next(iter(teile.antworten))]
        if fehler:
            raise fehler[0]
        alle = list(elemente.values())
        return await asyncio.to_thread(bekannteste, alle, form) if letzte and art != "linien" else alle

    async def _fragen(self, art: str, vorlage: str, stueck: MultiPolygon, teile: Teile) -> list[bytes]:
        """The compressed answers of the first source that has all of the part; the rest stays in `teile`."""
        plaene = []
        for quelle in self._quellen:
            ziele, luecke = adressen(quelle, stueck)
            plaene.append(([(url, abfrage(art, vorlage, kaesten(f))) for url, f in ziele], luecke))
        da = teile.antworten
        for ziele, luecke in plaene:
            if all(z in da for z in ziele) and (ziele or not luecke):
                return [da[z] for z in ziele] + ([_aus_luecken(art, vorlage)] if luecke else [])
        gruende = set()
        for ziele, luecke in plaene:
            for ziel in ziele:
                if ziel in da:
                    continue
                try:
                    da[ziel] = await asyncio.to_thread(zlib.compress, await self._geduldig(*ziel), 1)
                except Abgebrochen as grund:
                    gruende.add(type(grund))
                except KeineQuelle:
                    pass
            if all(z in da for z in ziele):
                return [da[z] for z in ziele] + ([_aus_luecken(art, vorlage)] if luecke else [])
        raise next((g for g in (ZuGross, Abgebrochen) if g in gruende), KeineQuelle)

    async def _geduldig(self, url: str, text: str) -> bytes:
        for pause in NOCHMAL_NACH:
            try:
                return await self._eine(url, text)
            except Besetzt:
                await asyncio.sleep(pause)
        return await self._eine(url, text)

    async def _eine(self, url: str, text: str) -> bytes:
        try:
            antwort = await lies_begrenzt(
                self._client,
                ANTWORT_MAX,
                "POST",
                url,
                data={"data": text},
                headers={"User-Agent": self._kennung},
                timeout=httpx.Timeout(WARTEN + 30, connect=10),
            )
        except httpx.HTTPError as fehler:
            log.warning("overpass: %s", type(fehler).__name__)
            raise KeineQuelle from None
        except ValueError:
            log.warning("overpass: answer too large")
            raise ZuGross from None
        if antwort.status_code != 200:
            log.warning("overpass: status %s", antwort.status_code)
            raise Besetzt if antwort.status_code == 504 else KeineQuelle
        try:
            daten = await asyncio.to_thread(antwort.json)
            brauchbar = isinstance(daten["elements"], list)
        except (ValueError, KeyError, TypeError):
            brauchbar = False
        if not brauchbar:
            log.warning("overpass: unreadable answer")
            raise KeineQuelle
        # Aborted queries also come with status 200
        if re.search("runtime error|timed out|out of memory", str(daten.get("remark", ""))):
            log.warning("overpass: query aborted")
            raise Abgebrochen
        return antwort.content


def _stelle(e: dict[str, Any]) -> tuple[float, float] | None:
    ort = e if "lat" in e else e.get("center")
    return (float(ort["lon"]), float(ort["lat"])) if ort else None


# The tags that anything here reads; mappers may add any number of others, of any length
_TAGS = {"name", "name:de", "ref", "route", "highway", "amenity", "railway", "station", "subway"} | {
    k for bedingung in _ORTE.values() for k in re.findall(r'\["([^"]+)"', bedingung)
}


def _knapp(e: dict[str, Any]) -> dict[str, Any]:
    """Only what is used later, texts cut, geometry in short form."""
    tags = e.get("tags") or {}
    kurz = {k: e[k] for k in ("type", "id", "lat", "lon", "center") if k in e}
    kurz["tags"] = {k: str(v).strip()[:100] for k, v in tags.items() if k in _TAGS}
    kurz["rang"] = ("wikipedia" not in tags, -len(tags))
    if "geometry" in e:
        kurz["geometry"] = _ecken(e["geometry"])
    if "members" in e:
        kurz["members"] = _strecken(e["members"])
    return kurz


def _auspacken(antwort: bytes) -> tuple[dict[tuple[str, int], dict[str, Any]], int]:
    """The elements of a compressed answer by kind and number, in short form; its full length."""
    text = zlib.decompress(antwort)
    return {(e["type"], e["id"]): _knapp(e) for e in json.loads(text)["elements"]}, len(text)


def _bytes(elemente: Collection[dict[str, Any]]) -> int:
    """What unpacked ways and lines take in memory, rather too much than too little."""
    return sum(
        ELEMENT_BYTES
        + sum(e[k].nbytes for k in ("geometry", "members") if k in e)
        + getsizeof(e["tags"])
        + sum(getsizeof(k) + getsizeof(v) for k, v in e["tags"].items())
        for e in elemente
    )


def _vergroebern(elemente: Collection[dict[str, Any]], toleranz: float) -> None:
    """Fewer corners per way; its ends stay, so the ways of a line still meet."""
    for e in elemente:
        if len(e.get("geometry", ())) > 2:
            e["geometry"] = shapely.get_coordinates(LineString(e["geometry"]).simplify(toleranz))


def _innere(elemente: list[dict], form: MultiPolygon) -> list[tuple[dict[str, Any], tuple[float, float]]]:
    paare = [(e, s) for e in elemente if (s := _stelle(e)) is not None]
    if not paare:
        return []
    ebene = flaeche.in_ebene(np.array([s for _, s in paare]))
    drin = np.zeros(len(paare), bool)
    for drehung in (-360, 0, 360):
        drin |= shapely.intersects_xy(form, ebene[:, 0] + drehung, ebene[:, 1])
    return [p for p, d in zip(paare, drin, strict=True) if d]


def _drinnen(elemente: list[dict], form: MultiPolygon) -> list[tuple[dict[str, Any], tuple[float, float]]]:
    return [(e.get("tags", {}), s) for e, s in _innere(elemente, form)]


def bekannteste(elemente: list[dict], form: MultiPolygon) -> list[dict]:
    """As many as are stored. There is no smaller step than the last one, so the least described ones go."""
    hoechstens = min(HALTE_MAX, ORTE_MAX)
    if len(elemente) <= hoechstens:
        return elemente
    return sorted((e for e, _ in _innere(elemente, form)), key=itemgetter("rang"))[:hoechstens]


def _name(tags: dict[str, Any]) -> str | None:
    return str(tags.get("name:de") or tags.get("name") or "").strip()[:100] or None


def _haltart(tags: dict[str, Any]) -> str:
    if tags.get("amenity") == "ferry_terminal":
        return "faehre"
    if tags.get("railway") == "tram_stop":
        return "tram"
    if tags.get("railway") in ("station", "halt"):
        return "ubahn" if tags.get("station") == "subway" or tags.get("subway") == "yes" else "bahn"
    return "bus"


def lies_halte(elemente: list[dict], form: MultiPolygon) -> list[dict[str, Any]]:
    """One entry per stop, not per platform: same name and close together."""
    gruppen: dict[str | None, list[dict[str, Any]]] = defaultdict(list)
    for tags, (lon, lat) in _drinnen(elemente, form):
        name, art = _name(tags), _haltart(tags)
        for halt in gruppen[name] if name else ():
            x, y = halt["_erster"]
            if entfernung_m({"lon": lon, "lat": lat}, {"lon": x, "lat": y}) <= GLEICHER_HALT_M:
                halt["_alle"].append((art, lon, lat))
                break
        else:
            gruppen[name].append({"_erster": (lon, lat), "_alle": [(art, lon, lat)]})
    halte = []
    for name, liste in gruppen.items():
        for halt in liste:
            alle = halt["_alle"]
            # A station lies where its tracks are, not between its bus stops
            wichtig = [a for a in alle if a[0] in ("bahn", "ubahn")] or alle
            _, lon, lat = wichtig[0]
            halte.append(
                {
                    "name": name,
                    "ort": [round(lon, 6), round(lat, 6)],
                    "arten": sorted({a for a, _, _ in alle}),
                }
            )
    if len(halte) > HALTE_MAX:
        raise ZuViel
    return halte


_LINIENART = {
    "bus": "bus",
    "trolleybus": "bus",
    "tram": "tram",
    "subway": "ubahn",
    "ferry": "faehre",
}


FEIN = (0.00005,)  # about 5 m: the layer shows where a line runs, not its lanes
GROB = (0.00005, 0.0002, 0.0008, 0.0032, 0.0128)  # until it fits


def _ecken(punkte: Any) -> np.ndarray:
    """The corners of a way in one piece; longitudes may go beyond 180."""
    if isinstance(punkte, np.ndarray):
        return punkte
    ecken = np.array([[p["lon"], p["lat"]] for p in punkte if p], float).reshape(-1, 2)
    if len(ecken) > 1:
        # A way across the date line jumps from 180 to -180: each point the short way from the one before
        ecken[:, 0] = np.unwrap(ecken[:, 0], period=360)
    return ecken


def _strecken(mitglieder: Any) -> np.ndarray:
    """The numbers of the ways a line runs on."""
    if isinstance(mitglieder, np.ndarray):
        return mitglieder
    rollen = ("platform", "stop")
    return np.array(
        [
            m["ref"]
            for m in mitglieder
            if m["type"] == "way" and not str(m.get("role", "")).startswith(rollen)
        ],
        np.int64,
    )


def lies_linien(
    elemente: list[dict], form: MultiPolygon, stufen: Sequence[float] = FEIN
) -> list[dict[str, Any]]:
    """One entry per line and kind, both directions together, cut at the edge of the area."""
    wege = {e["id"]: e["geometry"] for e in elemente if e["type"] == "way" and "geometry" in e}
    linien: dict[tuple[str, str], set[int]] = defaultdict(set)
    for e in elemente:
        if e["type"] != "relation":
            continue
        tags = e.get("tags", {})
        name = str(tags.get("ref") or tags.get("name") or "").strip()[:40]
        art = _LINIENART.get(tags.get("route", ""), "bahn")
        linien[art, name].update(n for n in _strecken(e.get("members", ())).tolist() if n in wege)
    formen: dict[int, Any] = {}
    for nummer, punkte in wege.items():
        ecken = _ecken(punkte)
        if len(ecken) >= 2:
            formen[nummer] = flaeche.nahe(LineString(flaeche.in_ebene(ecken)), form.centroid.x)
    netze = []
    for (art, name), nummern in sorted(linien.items()):
        if stuecke := [formen[n] for n in sorted(nummern) if n in formen]:
            netze.append((art, name, shapely.line_merge(shapely.unary_union(stuecke))))
    for toleranz in stufen:
        ergebnis = []
        for art, name, netz in netze:
            innen = shapely.intersection(netz.simplify(toleranz), form)
            verlauf = [
                np.round(np.asarray(t.coords), 5).tolist()
                for t in shapely.get_parts(shapely.transform(innen, flaeche.in_grad))
                if t.geom_type == "LineString"
            ]
            if verlauf:
                ergebnis.append({"name": name or None, "art": art, "verlauf": verlauf})
        if sum(len(v) for li in ergebnis for v in li["verlauf"]) <= LINIEN_PUNKTE_MAX:
            return ergebnis
    raise ZuViel


def _ortsart(tags: dict[str, Any]) -> str | None:
    for art, bedingung in _ORTE.items():
        paare = re.findall(r'\["([^"]+)"(?:="([^"]+)")?\]', bedingung)
        if all(k in tags and (not v or tags[k] == v) for k, v in paare):
            return art
    return None


def lies_orte(elemente: list[dict], form: MultiPolygon) -> list[dict[str, Any]]:
    orte = [
        {"name": name, "ort": [round(lon, 6), round(lat, 6)], "art": art}
        for tags, (lon, lat) in _drinnen(elemente, form)
        if (art := _ortsart(tags)) and (name := _name(tags))
    ]
    if len(orte) > ORTE_MAX:
        raise ZuViel
    return orte


_LESER: dict[str, Callable[[list[dict], MultiPolygon], list[dict[str, Any]]]] = {
    "halte": lies_halte,
    "linien": lies_linien,
    "orte": lies_orte,
}


class Kartendaten:
    """Loads the map data of every new game, one game at a time; repeats what failed ever more rarely."""

    def __init__(self, pool: AsyncConnectionPool, overpass: Overpass, ablage: Ablage):
        self._pool, self._overpass, self._ablage = pool, overpass, ablage
        self._teile: dict[UUID, Teile] = {}

    async def naechstes(self) -> bool:
        """False: nothing to do."""
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT g.id, g.area, coalesce(m.attempts, 0), m.stops, m.lines, m.places, m.scope"
                " FROM games g LEFT JOIN game_maps m ON m.game_id = g.id"
                " WHERE g.area ? 'form' AND g.status NOT IN ('beendet', 'abgebrochen')"
                " AND (m.game_id IS NULL OR (m.next_try_at <= now() AND (m.loaded_at IS NULL"
                """ OR jsonb_path_exists(m.scope, '$.* ? (@ == "fehlt" || @ == "keine")'))))"""
                " ORDER BY g.created_at DESC LIMIT 1"
            )
            zeile = await cursor.fetchone()
            if zeile is None:
                return False
            spiel, area, versuche, *alt, umfang = zeile
            # Noted before: a game that brings the server down is not the first one again afterwards
            await conn.execute(
                "INSERT INTO game_maps (game_id, attempts, next_try_at)"
                " VALUES (%(s)s, 1, now() + %(m)s * interval '1 minute')"
                " ON CONFLICT (game_id) DO UPDATE SET attempts = game_maps.attempts + 1,"
                " next_try_at = excluded.next_try_at",
                {"s": spiel, "m": min(60, 2**versuche)},
            )
        # A kind that is there stays; only the others are asked for again
        daten = dict(zip(STUFEN, alt, strict=True)) if umfang else {}
        umfang = {a: FEHLT if u == KEINE else u for a, u in (umfang or dict.fromkeys(STUFEN, FEHLT)).items()}
        teile = self._teile.pop(spiel, None) or Teile()
        neu = await self._overpass.laden(
            flaeche.aus_eigenem(area["form"]),
            teile,
            [a for a in STUFEN if umfang[a] == FEHLT],
            float(area["flaeche_m2"]),
        )
        umfang |= neu.pop("umfang")
        daten |= neu
        if FEHLT in umfang.values():
            log.warning("map data: incomplete, attempt %s", versuche + 1)
            self._teile[spiel] = teile
            while len(self._teile) > GEMERKTE_SPIELE:
                del self._teile[next(iter(self._teile))]
        async with self._pool.connection() as conn:
            await conn.execute(
                "UPDATE game_maps SET stops = %s, lines = %s, places = %s, scope = %s, loaded_at = now()"
                " WHERE game_id = %s",
                (*(Jsonb(daten[a]) for a in STUFEN), Jsonb(umfang), spiel),
            )
        async with self._ablage.sperre(spiel):
            self._ablage.vergessen(spiel)  # built anew, the engine then knows the stops
        return True

    async def laufen(self) -> None:
        while True:
            try:
                weiter = await self.naechstes()
            except Exception as fehler:
                log.error("map data: %s", type(fehler).__name__)
                weiter = False
            await asyncio.sleep(1 if weiter else PAUSE)


async def lesen(pool: AsyncConnectionPool, spiel: UUID) -> dict[str, Any] | None:
    """Stored map data, `umfang` says what is missing; None before the first attempt is over."""
    async with pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT scope, stops, lines, places FROM game_maps WHERE game_id = %s AND loaded_at IS NOT NULL",
            (spiel,),
        )
        zeile = await cursor.fetchone()
    return dict(zip(("umfang", "halte", "linien", "orte"), zeile, strict=True)) if zeile else None
