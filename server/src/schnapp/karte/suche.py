"""Place search with Nominatim. Its terms (operations.osmfoundation.org/policies/nominatim, read 2026-12-30):
at most one request per second for the whole app, no suggestions while typing, results cached, own User-Agent,
and it must be possible to switch the service without a new app. Hence: only this server asks, one after the
other, and `SCHNAPP_PLACE_SEARCH_URL` names another server or `aus`.
"""

from __future__ import annotations

import asyncio
import logging
import time
from collections import OrderedDict
from collections.abc import Callable
from typing import Any

import httpx
from shapely.geometry import MultiPolygon

from schnapp.errors import ApiError
from schnapp.karte import flaeche

log = logging.getLogger(__name__)

ABSTAND = 1.1  # seconds between two requests
WARTENDE = 8  # more people waiting get „gleich noch einmal“
TREFFER = 8
ECKEN = 2000  # points of a boundary
HALTBAR = 24 * 3600
ANTWORT_MAX = 12 * 1024 * 1024


class Merker:
    """Small cache in memory: bounded, entries expire."""

    def __init__(self, hoechstens: int, haltbar: float = HALTBAR, uhr: Callable[[], float] = time.monotonic):
        self._hoechstens, self._haltbar, self._uhr = hoechstens, haltbar, uhr
        self._inhalt: OrderedDict[str, tuple[float, Any]] = OrderedDict()

    def holen(self, schluessel: str) -> Any | None:
        bis, wert = self._inhalt.get(schluessel, (0.0, None))
        return wert if bis > self._uhr() else None

    def merken(self, schluessel: str, wert: Any) -> None:
        self._inhalt[schluessel] = (self._uhr() + self._haltbar, wert)
        self._inhalt.move_to_end(schluessel)
        if len(self._inhalt) > self._hoechstens:
            self._inhalt.popitem(last=False)


async def lies_begrenzt(
    client: httpx.AsyncClient, hoechstens: int, *args: Any, **kwargs: Any
) -> httpx.Response:
    """Like client.request, but stops reading after `hoechstens` bytes (ValueError)."""
    async with client.stream(*args, **kwargs) as antwort:
        teile, laenge = [], 0
        async for teil in antwort.aiter_bytes():
            laenge += len(teil)
            if laenge > hoechstens:
                raise ValueError("answer too large")
            teile.append(teil)
    return httpx.Response(antwort.status_code, content=b"".join(teile), request=antwort.request)


class Ortssuche:
    def __init__(
        self, client: httpx.AsyncClient, adresse: str | None, kennung: str, abstand: float = ABSTAND
    ):
        self._client, self._adresse, self._kennung, self._abstand = client, adresse, kennung, abstand
        self._treffer, self._grenzen = Merker(500), Merker(100)
        self._reihe = asyncio.Lock()
        self._wartende = 0
        self._naechste = 0.0

    async def suchen(self, text: str) -> list[dict[str, Any]]:
        text = " ".join(text.split())
        schluessel = text.casefold()
        if (bekannt := self._treffer.holen(schluessel)) is not None:
            return bekannt
        # The coarse outline only tells whether there is one
        antwort = await self._fragen(
            "search", {"q": text, "limit": TREFFER, "polygon_geojson": 1, "polygon_threshold": 0.01}
        )
        treffer = [t for zeile in antwort if (t := _treffer(zeile)) is not None]
        self._treffer.merken(schluessel, treffer)
        return treffer

    async def grenze(self, osm: str) -> tuple[MultiPolygon, bool]:
        """Boundary of a hit; True: parts far away were left out."""
        if (bekannt := self._grenzen.holen(osm)) is not None:
            return bekannt
        antwort = await self._fragen(
            "lookup", {"osm_ids": osm, "polygon_geojson": 1, "polygon_threshold": 0.0001}
        )
        if not antwort:
            raise ApiError("ort_ohne_grenze")

        def rechnen() -> tuple[MultiPolygon, bool]:
            form, weggelassen = flaeche.ohne_ferne_teile(flaeche.aus_geojson(antwort[0].get("geojson") or {}))
            return flaeche.vereinfacht(form, ECKEN), weggelassen

        ergebnis = await asyncio.to_thread(rechnen)
        self._grenzen.merken(osm, ergebnis)
        return ergebnis

    async def _fragen(self, weg: str, werte: dict[str, Any]) -> list[dict[str, Any]]:
        if self._adresse is None:
            raise ApiError("suche_nicht_verfuegbar")
        if self._wartende >= WARTENDE:
            raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
        self._wartende += 1
        try:
            async with self._reihe:
                await asyncio.sleep(max(0.0, self._naechste - time.monotonic()))
                try:
                    antwort = await lies_begrenzt(
                        self._client,
                        ANTWORT_MAX,
                        "GET",
                        f"{self._adresse}/{weg}",
                        params={"format": "jsonv2", "accept-language": "de"} | werte,
                        headers={"User-Agent": self._kennung},
                        timeout=15,
                    )
                finally:
                    self._naechste = time.monotonic() + self._abstand
        except (httpx.HTTPError, ValueError) as fehler:
            log.warning("place search: %s", type(fehler).__name__)
            raise ApiError("suche_nicht_verfuegbar") from None
        finally:
            self._wartende -= 1
        try:
            daten = antwort.json() if antwort.status_code == 200 else None
        except ValueError:
            daten = None
        if not isinstance(daten, list):
            log.warning("place search: status %s", antwort.status_code)
            raise ApiError("suche_nicht_verfuegbar")
        return daten


def _treffer(zeile: dict[str, Any]) -> dict[str, Any] | None:
    try:
        ganz = str(zeile["display_name"])
        name = str(zeile.get("name") or ganz.split(",")[0]).strip()
        mitte = [round(float(zeile["lon"]), 6), round(float(zeile["lat"]), 6)]
        art = {"relation": "R", "way": "W"}.get(zeile.get("osm_type"))
        grenze = art and (zeile.get("geojson") or {}).get("type") in ("Polygon", "MultiPolygon")
        rest = ganz.removeprefix(name).lstrip(" ,")
        return {
            "name": name[:100],
            "lage": rest[:200],
            "mitte": mitte,
            "osm": f"{art}{int(zeile['osm_id'])}" if grenze else None,
        }
    except (KeyError, TypeError, ValueError):
        return None
