"""Travel times from a timetable service. Only place, time and means of transport leave this server: nothing
about the zone, a game or a person."""

from __future__ import annotations

import asyncio
import json
import logging
import re
import time
from collections import deque
from collections.abc import Iterable, Iterator
from datetime import UTC, datetime
from typing import Any, Protocol

import httpx
import numpy as np

from schnapp.geo.kugel import Ort
from schnapp.karte.suche import lies_begrenzt

log = logging.getLogger(__name__)

FRIST = 18  # seconds, waiting for other queries included; the app gives up after 30
ANTWORT_MAX = 40 * 1024 * 1024  # Köln with 200 minutes is 24 MB
JE_TAG = 600  # Transitous wants to be asked first above about 720
FUSSWEG_MAX_S = 7200  # the service walks no longer than this anyway
TAG_S = 24 * 3600

# Which kind a line is differs between countries and cities: neighbours are included, that only makes the
# reachable area larger. Never `RAIL` or `TRANSIT`: they contain long-distance trains and coaches.
MODI: dict[str, tuple[str, ...]] = {
    "bus": ("BUS",),
    "tram": ("TRAM", "SUBWAY", "FUNICULAR"),
    "ubahn": ("SUBWAY", "TRAM"),
    "sbahn": ("SUBURBAN", "REGIONAL_RAIL"),
    "regionalzug": ("REGIONAL_RAIL", "REGIONAL_FAST_RAIL", "SUBURBAN"),
    "fernzug": ("HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL"),
    "faehre": ("FERRY",),
}


def modi(mittel: Iterable[str]) -> list[str]:
    """Empty: no public transport, there is nothing to ask. „Rad“ and „Auto“ have no timetable."""
    mittel = set(mittel)
    liste = {m for art in mittel for m in MODI.get(art, ())}
    if {"bus", "fernzug"} <= mittel:
        liste.add("COACH")
    return sorted(liste)


_LISTE, _TRENNER = re.compile(r'"all"\s*:\s*\[\s*'), re.compile(r"\s*([,\]])\s*")


class KeinFahrplan(Exception):
    """No answer, or one that cannot be right."""


class Fahrplandienst(Protocol):
    async def fahrzeiten(
        self, start: Ort, ab: datetime, minuten: int, modi: list[str], *, rad: bool
    ) -> np.ndarray:
        """Stops that can be reached: rows of longitude, latitude, minutes since `ab` and 1 if transport was
        used, else 0. Raises `KeinFahrplan`."""
        ...


class Motis:
    """`one-to-all` of MOTIS, as Transitous runs it (transitous.org/api)."""

    def __init__(self, client: httpx.AsyncClient, adresse: str, kennung: str, frist: float = FRIST):
        self._client, self._adresse, self._kennung, self._frist = client, adresse, kennung, frist
        self._einzeln = asyncio.Semaphore(1)  # one large answer at a time in the memory
        self._gefragt: deque[float] = deque()

    async def fahrzeiten(
        self, start: Ort, ab: datetime, minuten: int, modi: list[str], *, rad: bool
    ) -> np.ndarray:
        jetzt = time.monotonic()
        while self._gefragt and self._gefragt[0] < jetzt - TAG_S:
            self._gefragt.popleft()
        if len(self._gefragt) >= JE_TAG:
            log.error("timetables: more than %s queries in a day", JE_TAG)
            raise KeinFahrplan("limit")
        self._gefragt.append(jetzt)
        werte: dict[str, Any] = {
            # About 100 m: enough for the service, and no more than it has to know
            "one": f"{start['lat']:.3f},{start['lon']:.3f}",
            "time": ab.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "maxTravelTime": minuten,
            "arriveBy": "false",
            "transitModes": ",".join(modi),
            "preTransitModes": "BIKE" if rad else "WALK",
            "maxPreTransitTime": min(minuten * 60, FUSSWEG_MAX_S),
            "pedestrianSpeed": 1.7,
            "cyclingSpeed": 6,
            # Changes as fast as somebody who runs
            "useRoutedTransfers": "true",
            "transferTimeFactor": 0.4,
        }
        try:
            async with asyncio.timeout(self._frist), self._einzeln:
                antwort = await lies_begrenzt(
                    self._client,
                    ANTWORT_MAX,
                    "GET",
                    self._adresse,
                    params=werte,
                    headers={"User-Agent": self._kennung},
                    timeout=self._frist,
                )
                if antwort.status_code != 200:
                    raise KeinFahrplan(f"status {antwort.status_code}")
                return await asyncio.to_thread(lesen, antwort.content, minuten)
        except (httpx.HTTPError, TimeoutError, ValueError, KeyError, TypeError) as fehler:
            log.warning("timetables: %s", type(fehler).__name__)
            raise KeinFahrplan(type(fehler).__name__) from None
        except KeinFahrplan as fehler:
            log.warning("timetables: %s", fehler)
            raise


def lesen(inhalt: bytes, minuten: int) -> np.ndarray:
    """One stop after the other: the whole answer as objects would need a multiple of its size."""
    zeilen = np.array(
        [
            (o["place"]["lon"], o["place"]["lat"], o["duration"], 1 if o["k"] > 0 else 0)
            for o in _eintraege(inhalt)
        ],
        dtype=float,
    ).reshape(-1, 4)
    # Outside its timetable the service answers with negative times instead of an error
    if len(zeilen) and not (zeilen[:, 2].min() >= 0 and zeilen[:, 2].max() <= minuten):
        raise ValueError("impossible travel times")
    if len(zeilen) and not (np.abs(zeilen[:, 0]).max() <= 180 and np.abs(zeilen[:, 1]).max() <= 90):
        raise ValueError("impossible places")
    return zeilen


def _eintraege(inhalt: bytes) -> Iterator[dict[str, Any]]:
    # Latin-1 needs one byte per letter. Names come out wrong, but only numbers are read
    text, lies = inhalt.decode("latin-1"), json.JSONDecoder().raw_decode
    anfang = _LISTE.search(text)
    if anfang is None:
        raise ValueError("unexpected answer")
    # Only the list of the answer itself: one inside another field leaves brackets open here
    if not isinstance(json.loads(text[: anfang.start()] + '"all":0}'), dict):
        raise ValueError("unexpected answer")
    stelle = anfang.end()
    if text.startswith("]", stelle):
        return _ganz(text, anfang.end(), stelle)
    while True:
        eintrag, stelle = lies(text, stelle)
        yield eintrag
        weiter = _TRENNER.match(text, stelle)
        if weiter is None:
            raise ValueError("unexpected answer")
        if weiter[1] == "]":
            return _ganz(text, anfang.end(), weiter.start(1))
        stelle = weiter.end()


def _ganz(text: str, anfang: int, ende: int) -> None:
    """What is around the list has to be a complete answer: a connection may break right after the list."""
    # Objects as pairs: a dict would hide a second list, and with it another answer
    huelle = json.loads(text[:anfang] + text[ende:], object_pairs_hook=tuple)
    if not isinstance(huelle, tuple) or [wert for name, wert in huelle if name == "all"] != [[]]:
        raise ValueError("unexpected answer")
