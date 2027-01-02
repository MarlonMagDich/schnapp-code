"""Shared by the tests of the numbered rules."""

from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

import pytest
from spielhilfe import DORT, HIER, Partie

from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.fragen import Orte

regel = pytest.mark.regel
BERLIN = ZoneInfo("Europe/Berlin")


def abgelehnt(code):
    return pytest.raises(Abgelehnt, match=f"^{code}$")


def minuten(n):
    return timedelta(minutes=n)


def ergebnis(p):
    return p.z.runden[-1]


class Gebiet:
    absetzen_moeglich = True

    def __init__(self, flaeche_m2=1e8, erlaubt=True, fehlt=None):
        self.flaeche_m2, self._erlaubt, self.fehlt = flaeche_m2, erlaubt, fehlt

    def erlaubt(self, ort, regeln):
        return self._erlaubt

    def absetzen_erlaubt(self, ort):
        return self._erlaubt

    def mitte_fehlt(self, regeln):
        return self.fehlt

    halt = None

    def halt_nahe(self, ort):
        return self.halt

    def orte(self, art):
        return Orte()

    def orte_grund(self):
        return None


def ortszeit(*teile, zone=BERLIN):
    return datetime(*teile, tzinfo=zone).astimezone(UTC)


def volles_spiel():
    p = Partie("abc", "versus", durchgaenge=1)
    p.suchen("abc")
    for wer in ("a1", "b1", "c1"):
        p.tue("standort", wer, ort=DORT)
    p.warte(minutes=3)
    p.lage("b", True)
    p.tue("frage_stellen", "b1", art="radar", ort=HIER)
    p.gib("veto-1")
    p.tue("notfall_ausloesen", "c1", ort=HIER)
    return p
