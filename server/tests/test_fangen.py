"""Proof that a further mode needs no change to the engine: a small „Fangen“, only for this test."""

from datetime import timedelta

import pytest
from spielhilfe import HIER, Partie

from schnapp.spiel import modi
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import Abgelehnt


class Fangen(modi.Modus):
    """One team runs with a head start, the others chase it; whoever catches it runs next."""

    name = "fangen"
    titel = "Fangen"
    mit_zone = False

    def naechstes_team(self, z):
        faenger = [t for t, f in z.runde.funde.items() if f.stand == "bestaetigt"] if z.runde else []
        return next((t for t in [*faenger, *z.reihenfolge] if z.teams[t].aktiv), None)


@pytest.fixture
def fangen(monkeypatch):
    monkeypatch.setitem(modi._MODI, "fangen", Fangen())


def test_tag(fangen):
    p = Partie("abc", "fangen", dauer_stunden=2, versteckzeit_min=5)
    p.starten("abc")
    with pytest.raises(Abgelehnt):
        p.tue("hier_verstecken", "a1", ort=HIER)
    laeufer = []
    for faenger in "cbab":
        laeufer.append(p.z.runde.team)
        p.warte(minutes=15)  # head start without a centre, then the chase
        assert p.z.phase == zs.SUCHEN and not p.z.runde.mitte_gesetzt
        p.finden(faenger)
        p.tue("runde_starten", "a1", ort=HIER)
    assert laeufer == list("acba")
    p.warte(hours=2)
    assert p.z.ende_grund == "zeit" and p.z.uhr_stand == timedelta(hours=2)
    assert p.neu_aufgebaut() == p.z
