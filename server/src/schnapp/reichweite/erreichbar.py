"""What can be reached in the hiding time: on foot from the start point, and from every stop with what is left
of the time. Every simplification makes it larger, never smaller."""

from __future__ import annotations

import math

import numpy as np
from shapely.geometry import MultiPolygon

from schnapp.geo.ebene import Ebene, vereinigt
from schnapp.geo.kugel import ERDRADIUS, Ort, entfernung_m, entfernungen_m

FUSS_M_MIN = 100  # 6 km/h as the crow flies: brisk, without a single detour
RAD_M_MIN = 330  # 20 km/h as the crow flies
HALT_M = 150  # platforms and exits of a stop, and a start point rounded before it is sent
KREISE = 3000  # more than this take too long to unite
ZELLE_M = 40
ECKEN = 32


class Erreichbar:
    """Circles: `punkte` rows of longitude and latitude, `radien` in metres."""

    def __init__(self, punkte: np.ndarray, radien: np.ndarray):
        self.punkte, self.radien = punkte, radien

    @classmethod
    def rechnen(
        cls,
        start: Ort,
        zu_fuss_min: float,
        m_min: float,
        halte: np.ndarray | None = None,
        grenzen: tuple[float, float, float, float] | None = None,
    ) -> Erreichbar:
        """`zu_fuss_min`: time for the way without transport, `m_min` its speed. `halte`: rows of longitude,
        latitude and minutes that are left there, always on foot. `grenzen`: of the game area; circles that do
        not touch it are left out."""
        radius = zu_fuss_min * m_min + (start.get("genauigkeit_m") or 0) + HALT_M
        punkte, radien = np.array([[start["lon"], start["lat"]]]), np.array([float(radius)])
        if halte is not None and len(halte):
            halte = halte[halte[:, 2] >= 0]
            punkte = np.concatenate([punkte, halte[:, :2]])
            radien = np.concatenate([radien, halte[:, 2] * FUSS_M_MIN + HALT_M])
        if grenzen is not None:
            nah = _beruehrt(grenzen, punkte, radien)
            punkte, radien = punkte[nah], radien[nah]
        return cls(*_ohne_enthaltene(*_zusammengefasst(punkte, radien)))

    def enthaelt(self, ort: Ort) -> bool:
        return bool((entfernungen_m(ort, self.punkte) <= self.radien).any())

    def form(self, ebene: Ebene, rand_m: float) -> MultiPolygon:
        return vereinigt(
            [
                ebene.kreis({"lon": lon, "lat": lat}, float(radius) + rand_m, aussen=True, ecken=ECKEN)
                for (lon, lat), radius in zip(self.punkte.tolist(), self.radien, strict=True)
            ]
        )


def _beruehrt(
    grenzen: tuple[float, float, float, float], punkte: np.ndarray, radien: np.ndarray
) -> np.ndarray:
    """Counted from the circle around the box, which is larger: the nearest place of a box in degrees is not
    exactly the one with the clamped coordinates."""
    west, sued, ost, nord = grenzen
    mitte = {"lon": (west + ost) / 2, "lat": (sued + nord) / 2}
    # The far corners, and the middle of the sides: in a wide box they can be farther than the corners
    rand = [
        {"lon": lon, "lat": lat} for lon in (west, mitte["lon"], ost) for lat in (sued, mitte["lat"], nord)
    ]
    umkreis = max(entfernung_m(mitte, r) for r in rand) * 1.05
    return entfernungen_m(mitte, punkte) <= umkreis + radien


def _zusammengefasst(punkte: np.ndarray, radien: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """At most `KREISE` circles: neighbours become one that contains all of them."""
    zelle = ZELLE_M
    while len(punkte) > 1:
        hoehe = zelle / 111_195
        breite = hoehe / max(0.01, math.cos(math.radians(float(np.abs(punkte[:, 1]).max()))))
        kachel = np.floor(punkte / [breite, hoehe]).astype(np.int64)
        _, gruppe = np.unique(kachel, axis=0, return_inverse=True)
        gruppe = gruppe.reshape(-1)
        if gruppe.max() < KREISE:
            break
        zelle *= 1.5
    else:
        return punkte, radien
    # The largest circle of each group stays and grows until the others are in it
    folge = np.lexsort((-radien, gruppe))
    _, erste = np.unique(gruppe[folge], return_index=True)
    haupt = folge[erste]
    neu = radien[haupt].copy()
    np.maximum.at(neu, gruppe, radien + _paarweise(punkte, punkte[haupt][gruppe]))
    return punkte[haupt], neu


def _paarweise(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    lon_a, lat_a, lon_b, lat_b = (np.radians(x) for x in (a[:, 0], a[:, 1], b[:, 0], b[:, 1]))
    h = np.sin((lat_b - lat_a) / 2) ** 2
    h += np.cos(lat_a) * np.cos(lat_b) * np.sin((lon_b - lon_a) / 2) ** 2
    return 2 * ERDRADIUS * np.arcsin(np.sqrt(np.minimum(1.0, h)))


def _ohne_enthaltene(punkte: np.ndarray, radien: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    folge = np.argsort(-radien)
    punkte, radien = punkte[folge], radien[folge]
    offen, bleibt = np.ones(len(punkte), dtype=bool), []
    for i in range(len(punkte)):
        if not offen[i]:
            continue
        bleibt.append(i)
        weg = entfernungen_m({"lon": punkte[i, 0], "lat": punkte[i, 1]}, punkte)
        offen &= weg + radien > radien[i]
    return punkte[bleibt], radien[bleibt]
