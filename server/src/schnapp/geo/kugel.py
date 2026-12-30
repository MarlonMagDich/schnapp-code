"""Distances on the sphere."""

from __future__ import annotations

import math
from collections.abc import Mapping
from typing import Any

import numpy as np

from schnapp.karte.flaeche import ERDRADIUS

Ort = Mapping[str, Any]


def entfernung_m(a: Ort, b: Ort) -> float:
    """Great-circle distance."""
    breite_a, breite_b = math.radians(a["lat"]), math.radians(b["lat"])
    laenge = math.radians(b["lon"] - a["lon"])
    h = math.sin((breite_b - breite_a) / 2) ** 2
    h += math.cos(breite_a) * math.cos(breite_b) * math.sin(laenge / 2) ** 2
    return 2 * ERDRADIUS * math.asin(math.sqrt(min(1.0, h)))


def entfernungen_m(ort: Ort, punkte: np.ndarray) -> np.ndarray:
    """From one place to many; `punkte`: rows of longitude, latitude."""
    laenge, breite = np.radians(punkte[:, 0]), np.radians(punkte[:, 1])
    breite_a = math.radians(ort["lat"])
    h = np.sin((breite - breite_a) / 2) ** 2
    h += math.cos(breite_a) * np.cos(breite) * np.sin((laenge - math.radians(ort["lon"])) / 2) ** 2
    return 2 * ERDRADIUS * np.arcsin(np.sqrt(np.minimum(1.0, h)))
