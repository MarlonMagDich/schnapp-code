"""Evaluation of the location prototype (code/scripts/messung_auswerten.py)."""

import importlib.util
import json
import sys
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

SKRIPT = Path(__file__).resolve().parents[2] / "scripts/messung_auswerten.py"
spec = importlib.util.spec_from_file_location("messung_auswerten", SKRIPT)
messung = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = messung
spec.loader.exec_module(messung)

BEGINN = datetime(2027, 1, 2, 10, tzinfo=UTC)


def lauf(minuten=60, takt=5, fehlt=(0, 0), akku=(80, 75), genau=6.0, profil="normal", laedt=False, **aus):
    """Recording with the screen locked after 10 s; no fixes between the seconds `fehlt`."""

    def z(art, s, **werte):
        zeit = (BEGINN + timedelta(seconds=s)).isoformat().replace("+00:00", "Z")
        return {"art": art, "zeit": zeit, **werte}

    ende = minuten * 60
    zeilen = [z("beginn", 0, format=3, profil=profil, system="android", akku=akku[0], laedt=laedt)]
    if aus.get("gesperrt", True):
        zeilen.append(z("sperre", 10, gesperrt=True))
    for s in range(takt, ende, takt):
        if not fehlt[0] < s < fehlt[1]:
            p = z("punkt", s, genauigkeit_m=genau, app="hintergrund", akku=akku[0], laedt=laedt)
            zeilen.append(p | {"empfangen": p["zeit"]})
    if aus.get("ende", True):
        zeilen.append(z("ende", ende, akku=akku[1], laedt=laedt))
    return zeilen


def test_good_run_passes():
    e = messung.auswerten(lauf())
    assert (e.urteil, e.punkte, e.luecke_s) == ("PASSED", 719, 5)
    assert e.akku_pro_stunde == pytest.approx(5)
    assert e.genauigkeit_p90 == 6


def test_gap_limit_is_exact():
    assert messung.auswerten(lauf(fehlt=(600, 660))).urteil == "PASSED"
    e = messung.auswerten(lauf(fehlt=(600, 665)))
    assert (e.urteil, e.luecke_gesperrt_s, e.luecken_gesperrt) == ("FAILED", 65, 1)


def test_location_that_dies_early_is_a_gap():
    assert messung.auswerten(lauf(fehlt=(1800, 3600))).luecke_gesperrt_s == 1800


def sperre(s, gesperrt):
    return {"art": "sperre", "zeit": (BEGINN + timedelta(seconds=s)).isoformat(), "gesperrt": gesperrt}


def test_only_the_locked_part_of_a_gap_counts():
    # Unlocked from 640 to 650 s within a gap from 600 to 700 s
    e = messung.auswerten([*lauf(fehlt=(600, 700)), sperre(640, False), sperre(650, True)])
    assert (e.luecke_s, e.luecke_gesperrt_s, e.urteil) == (100, 90, "FAILED")
    # Reported as locked only for the last 30 s of the gap: no proof either way
    e = messung.auswerten([*lauf(fehlt=(600, 700)), sperre(600, False), sperre(670, True)])
    assert (e.luecke_gesperrt_s, e.urteil) == (30, "NOT USABLE")


def test_background_is_not_locked():
    zeilen = [{**z, "app": "hintergrund"} for z in lauf(gesperrt=False)]
    e = messung.auswerten([*zeilen, sperre(1, False)])
    assert (e.gesperrt_anteil, e.urteil) == (0, "NOT USABLE")
    assert messung.auswerten(zeilen).unbrauchbar == ["screen lock not recorded reliably (app before 0.1.1)"]


def app(s, zustand):
    return {"art": "app", "zeit": (BEGINN + timedelta(seconds=s)).isoformat(), "app": zustand}


@pytest.mark.parametrize("app_ab", [600, 612])
def test_late_report_of_the_lock_cannot_hide_a_gap(app_ab):
    # Really locked at 600 s, reported at 612 s, the app change on time or just as late
    zeilen = [*lauf(fehlt=(600, 670)), sperre(500, False), sperre(612, True), app(app_ab, "hintergrund")]
    e = messung.auswerten(zeilen)
    assert (e.luecke_gesperrt_s, e.urteil) == (58, "NOT USABLE")
    assert e.unbrauchbar == ["gap of 70 s, perhaps with locked screen"]


def test_recording_of_an_older_build_is_not_usable():
    kopf, *rest = lauf()
    assert messung.auswerten([kopf | {"format": 2}, *rest]).urteil == "NOT USABLE"
    del kopf["format"]
    assert messung.auswerten([kopf, *rest]).urteil == "NOT USABLE"


def test_gap_with_open_screen_is_only_reported():
    e = messung.auswerten(lauf(fehlt=(600, 700), gesperrt=False))
    assert e.luecke_s == 100
    assert e.luecke_gesperrt_s == 0
    assert e.urteil == "NOT USABLE"


@pytest.mark.parametrize(
    ("aenderung", "urteil"),
    [
        ({"akku": (80, 74)}, "PASSED"),
        ({"akku": (80, 73)}, "FAILED"),
        ({"genau": 26.0}, "FAILED"),
        ({"genau": 26.0, "profil": "sparsam", "takt": 30}, "PASSED"),
        ({"ende": False}, "FAILED"),
        ({"laedt": True}, "NOT USABLE"),
        ({"minuten": 20}, "NOT USABLE"),
        ({"akku": (None, None)}, "NOT USABLE"),
    ],
)
def test_verdict(aenderung, urteil):
    assert messung.auswerten(lauf(**aenderung)).urteil == urteil


@pytest.mark.parametrize(
    ("gut", "schlecht", "bestanden"), [(6, 1, False), (9, 1, True), (89, 11, False), (90, 10, True)]
)
def test_nine_of_ten_fixes_are_counted(gut, schlecht, bestanden):
    zeilen = lauf(takt=30)
    punkte = [z for z in zeilen if z["art"] == "punkt"][: gut + schlecht]
    for nummer, p in enumerate(punkte):
        p["genauigkeit_m"] = 25.0 if nummer < gut else 80.0
    e = messung.auswerten([zeilen[0], *punkte, zeilen[-1]])
    assert ("9 of 10 fixes are not within 25 m" not in e.verstoesse) == bestanden
    assert (e.genauigkeit_p90 <= 25) == bestanden


def test_battery_read_by_hand_wins():
    e = messung.auswerten(lauf(akku=(80, 80)), akku=(83, 73))
    assert e.akku_pro_stunde == pytest.approx(10)


def test_command_line(tmp_path, capsys):
    gut, schlecht, fremd = (tmp_path / n for n in ("gut.jsonl", "schlecht.jsonl", "fremd.jsonl"))
    gut.write_text("\n".join(map(json.dumps, lauf())))
    # A killed app leaves half a line and no end
    schlecht.write_text("\n".join(map(json.dumps, lauf(ende=False))) + '\n{"art": "pu')
    fremd.write_text("{}\n")
    assert messung.main([str(gut)]) == 0
    assert messung.main([str(gut), str(fremd)]) == 2
    assert messung.main([str(gut), str(schlecht), str(fremd)]) == 1
    assert "gut.jsonl: PASSED" in capsys.readouterr().out
