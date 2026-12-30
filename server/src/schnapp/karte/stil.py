"""The map style of Schnapp, light and dark, for vector tiles in the OpenMapTiles schema.

Few layers (smooth on simple phones), strong edges and dark names on light ground (readable in the sun),
buildings from zoom 14. No stops, lines or shops: stops and lines are a layer of the app (R-04).

The address of a style contains a mark of its content and of the tile edition. So a style never changes under
its address, and a map saved on a phone keeps finding its tiles after OpenFreeMap has published a new edition.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import time
from typing import Any

import httpx

log = logging.getLogger(__name__)

NENNUNG = "© OpenStreetMap, OpenMapTiles"
ERNEUERN = 3600  # seconds until the edition of the tiles is asked for again
EDITIONEN = 20  # older styles this process still answers for

FARBEN: dict[str, dict[str, str]] = {
    "hell": {
        "land": "#f4f2ec",
        "ort": "#e9e6de",
        "wiese": "#d5e8bf",
        "wald": "#b5d49b",
        "park": "#c3e2a8",
        "sand": "#f3e3b3",
        "wasser": "#8cc4ee",
        "haus": "#d0c8bb",
        "hausrand": "#8f8677",
        "weg": "#8a5f2c",
        "strasse": "#ffffff",
        "strassenrand": "#9c968a",
        "haupt": "#ffd76b",
        "hauptrand": "#b3842a",
        "autobahn": "#f7a64a",
        "autobahnrand": "#a85f14",
        "bahn": "#62626e",
        "grenze": "#7a3aa8",
        "schrift": "#12203a",
        "schrift2": "#3a4660",
        "wasserschrift": "#0b3f7a",
        "hof": "#ffffff",
    },
    "dunkel": {
        "land": "#26324b",
        "ort": "#2b3853",
        "wiese": "#294540",
        "wald": "#234a3c",
        "park": "#2a5541",
        "sand": "#35321f",
        "wasser": "#0f4377",
        "haus": "#43537a",
        "hausrand": "#6f83ad",
        "weg": "#a58d63",
        "strasse": "#6a7ba4",
        "strassenrand": "#0c1320",
        "haupt": "#8f7a45",
        "hauptrand": "#0c1320",
        "autobahn": "#a87a38",
        "autobahnrand": "#0c1320",
        "bahn": "#8e9ab5",
        "grenze": "#c9a2f2",
        "schrift": "#f3f6fb",
        "schrift2": "#c6d0e2",
        "wasserschrift": "#a9d0ff",
        "hof": "#0b1424",
    },
}

_LINIE = {"line-cap": "round", "line-join": "round"}
_NAME = ["coalesce", ["get", "name:de"], ["get", "name:latin"], ["get", "name"]]


def _breite(*stufen: float) -> list[Any]:
    return ["interpolate", ["exponential", 1.4], ["zoom"], *stufen]


def _klasse(*namen: str) -> list[Any]:
    return ["match", ["get", "class"], list(namen), True, False]


def _flaeche(name: str, quelle: str, farbe: str, filter_: Any = None, **mehr: Any) -> dict[str, Any]:
    ebene = {
        "id": name,
        "type": "fill",
        "source": "karte",
        "source-layer": quelle,
        "paint": {"fill-color": farbe, **mehr.pop("paint", {})},
        **mehr,
    }
    return ebene | ({"filter": filter_} if filter_ else {})


def _linie(name: str, quelle: str, farbe: str, breite: Any, filter_: Any, **mehr: Any) -> dict[str, Any]:
    return {
        "id": name,
        "type": "line",
        "source": "karte",
        "source-layer": quelle,
        "filter": filter_,
        "layout": _LINIE,
        "paint": {"line-color": farbe, "line-width": breite, **mehr.pop("paint", {})},
        **mehr,
    }


def _schrift(
    name: str, quelle: str, farbe: str, hof: str, groesse: Any, filter_: Any, fett: bool = False, **mehr: Any
) -> dict[str, Any]:
    return {
        "id": name,
        "type": "symbol",
        "source": "karte",
        "source-layer": quelle,
        "filter": filter_,
        "layout": {
            "text-field": _NAME,
            "text-font": ["Noto Sans Bold" if fett else "Noto Sans Regular"],
            "text-size": groesse,
            "text-max-width": 8,
            **mehr.pop("layout", {}),
        },
        "paint": {"text-color": farbe, "text-halo-color": hof, "text-halo-width": 1.8},
        **mehr,
    }


def ebenen(f: dict[str, str]) -> list[dict[str, Any]]:
    tunnel = ["!=", ["get", "brunnel"], "tunnel"]
    klein = ["all", tunnel, _klasse("minor", "service", "track", "raceway", "busway")]
    mittel = ["all", tunnel, _klasse("tertiary", "secondary")]
    gross = ["all", tunnel, _klasse("primary", "trunk")]
    autobahn = ["all", tunnel, _klasse("motorway")]
    linie = {"symbol-placement": "line", "text-max-angle": 35}
    return [
        {"id": "land", "type": "background", "paint": {"background-color": f["land"]}},
        _flaeche("ort", "landuse", f["ort"], _klasse("residential", "commercial", "industrial", "retail")),
        _flaeche("wiese", "landcover", f["wiese"], _klasse("grass", "farmland", "wetland")),
        _flaeche("wald", "landcover", f["wald"], _klasse("wood")),
        _flaeche("park", "park", f["park"], minzoom=9, paint={"fill-opacity": 0.6}),
        _flaeche("friedhof", "landuse", f["wiese"], _klasse("cemetery", "pitch", "playground", "stadium")),
        _flaeche("sand", "landcover", f["sand"], _klasse("sand")),
        _linie(
            "bach",
            "waterway",
            f["wasser"],
            _breite(9, 0.6, 14, 2, 20, 12),
            ["!=", ["get", "brunnel"], "tunnel"],
        ),
        _flaeche("wasser", "water", f["wasser"]),
        _flaeche(
            "haus",
            "building",
            f["haus"],
            minzoom=13,
            paint={
                "fill-outline-color": f["hausrand"],
                "fill-opacity": ["interpolate", ["linear"], ["zoom"], 13, 0, 14, 1],
            },
        ),
        _flaeche("platz", "transportation", f["strasse"], ["==", ["geometry-type"], "Polygon"], minzoom=14),
        _linie(
            "weg",
            "transportation",
            f["weg"],
            _breite(13, 0.7, 16, 2, 20, 5),
            _klasse("path"),
            minzoom=13,
            layout={"line-join": "round"},
            paint={"line-dasharray": [2, 1.2]},
        ),
        _linie(
            "klein-rand",
            "transportation",
            f["strassenrand"],
            _breite(12.5, 0.5, 14, 3.2, 20, 21),
            klein,
            minzoom=12.5,
        ),
        _linie(
            "mittel-rand",
            "transportation",
            f["strassenrand"],
            _breite(9, 0.8, 14, 6, 20, 27),
            mittel,
            minzoom=9,
        ),
        _linie("gross-rand", "transportation", f["hauptrand"], _breite(7, 0.8, 14, 7.5, 20, 31), gross),
        _linie(
            "autobahn-rand", "transportation", f["autobahnrand"], _breite(5, 0.8, 14, 8.5, 20, 34), autobahn
        ),
        _linie("klein", "transportation", f["strasse"], _breite(13, 0.4, 14, 2, 20, 18), klein, minzoom=13),
        _linie("mittel", "transportation", f["strasse"], _breite(9, 0.3, 14, 4.4, 20, 23), mittel, minzoom=9),
        _linie("gross", "transportation", f["haupt"], _breite(7, 0.4, 14, 5.6, 20, 27), gross),
        _linie("autobahn", "transportation", f["autobahn"], _breite(5, 0.4, 14, 6.4, 20, 30), autobahn),
        _linie(
            "bahn", "transportation", f["bahn"], _breite(9, 0.6, 14, 1.6, 20, 4), _klasse("rail", "transit")
        ),
        _linie(
            "grenze",
            "boundary",
            f["grenze"],
            _breite(3, 0.6, 14, 2),
            ["all", ["<=", ["get", "admin_level"], 4], ["!=", ["get", "maritime"], 1]],
            paint={"line-dasharray": [3, 2], "line-opacity": 0.6},
        ),
        _schrift(
            "strassenname",
            "transportation_name",
            f["schrift"],
            f["hof"],
            _breite(13, 11, 18, 16),
            ["!", _klasse("motorway", "rail", "transit")],
            minzoom=13.5,
            layout=linie,
        ),
        _schrift(
            "gewaessername",
            "water_name",
            f["wasserschrift"],
            f["hof"],
            13,
            ["==", ["geometry-type"], "Point"],
        ),
        _schrift(
            "bachname",
            "waterway",
            f["wasserschrift"],
            f["hof"],
            12,
            ["has", "name"],
            minzoom=12,
            layout=linie,
        ),
        _schrift(
            "ortsteil",
            "place",
            f["schrift2"],
            f["hof"],
            _breite(11, 11, 16, 17),
            _klasse("suburb", "quarter", "neighbourhood", "hamlet", "isolated_dwelling"),
            minzoom=11,
        ),
        _schrift(
            "dorf", "place", f["schrift"], f["hof"], _breite(9, 11, 15, 19), _klasse("village"), minzoom=9
        ),
        _schrift(
            "kleinstadt",
            "place",
            f["schrift"],
            f["hof"],
            _breite(7, 11, 14, 21),
            _klasse("town"),
            fett=True,
            minzoom=7,
        ),
        _schrift(
            "stadt",
            "place",
            f["schrift"],
            f["hof"],
            _breite(4, 11, 12, 24),
            _klasse("city"),
            fett=True,
            minzoom=4,
            maxzoom=15,
        ),
        _schrift(
            "land-name",
            "place",
            f["schrift"],
            f["hof"],
            _breite(2, 11, 7, 18),
            _klasse("country"),
            fett=True,
            maxzoom=8,
        ),
    ]


def stil(modus: str, kacheln: dict[str, Any], schriften: str) -> dict[str, Any]:
    return {
        "version": 8,
        "name": f"Schnapp {modus}",
        "sources": {"karte": {"type": "vector", "attribution": NENNUNG} | kacheln},
        "glyphs": schriften,
        "layers": ebenen(FARBEN[modus]),
    }


class Kartenstil:
    """Current styles as text, by the name in their address."""

    def __init__(self, client: httpx.AsyncClient, kacheln: str, schriften: str, kennung: str):
        self._client, self._kacheln, self._schriften, self._kennung = client, kacheln, schriften, kennung
        self._texte: dict[str, str] = {}
        self._aktuell: dict[str, str] = {}
        self._bis = 0.0
        self._sperre = asyncio.Lock()

    async def namen(self) -> dict[str, str]:
        """Mode → name of the current style."""
        async with self._sperre:
            if time.monotonic() >= self._bis:
                quelle = await self._edition()
                if quelle is not None or not self._aktuell:
                    self._bauen(quelle or {"url": self._kacheln})
                self._bis = time.monotonic() + (ERNEUERN if quelle else 60)
        return self._aktuell

    async def text(self, name: str) -> str | None:
        if name not in self._texte:
            await self.namen()  # right after a restart
        return self._texte.get(name)

    async def _edition(self) -> dict[str, Any] | None:
        try:
            antwort = await self._client.get(
                self._kacheln, headers={"User-Agent": self._kennung}, timeout=10, follow_redirects=True
            )
            daten = antwort.raise_for_status().json()
            kacheln = [str(k) for k in daten["tiles"]]
            if not kacheln or not all(k.startswith("https://") for k in kacheln):
                raise ValueError
            return {"tiles": kacheln, "minzoom": int(daten["minzoom"]), "maxzoom": int(daten["maxzoom"])}
        except (httpx.HTTPError, ValueError, KeyError, TypeError) as fehler:
            log.warning("tile edition: %s", type(fehler).__name__)
            return None

    def _bauen(self, quelle: dict[str, Any]) -> None:
        for modus in FARBEN:
            text = json.dumps(stil(modus, quelle, self._schriften), ensure_ascii=False, separators=(",", ":"))
            name = f"{modus}_{hashlib.sha256(text.encode()).hexdigest()[:12]}"
            self._texte[name] = text
            self._aktuell = self._aktuell | {modus: name}
        while len(self._texte) > EDITIONEN:
            del self._texte[next(iter(self._texte))]
