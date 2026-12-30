import subprocess
import sys
from pathlib import Path

import pytest
from pydantic import TypeAdapter, ValidationError

from schnapp.errors import TEXTS
from schnapp.live import protokoll as p
from schnapp.spiel.fehler import TEXTE
from schnapp.spiel.kern import aktionsarten

SKRIPT = Path(__file__).parents[2] / "scripts/schnittstelle.py"
LESEN = TypeAdapter(p.NachrichtDesHandys)
TEAM = "0d3c5b8e-6a1f-4a52-9d55-0f1d6a1f0001"


@pytest.mark.skipif(not (SKRIPT.parents[2] / "docs").exists(), reason="docs are not delivered")
def test_document_and_dart_types_are_up_to_date():
    lauf = subprocess.run([sys.executable, SKRIPT, "--pruefen"], capture_output=True, text=True)
    assert lauf.returncode == 0, lauf.stdout + lauf.stderr


def test_every_action_is_decided():
    assert set(p.AKTIONEN) - {p.CHAT} | set(p.GESPERRT) == set(aktionsarten())
    assert not set(p.AKTIONEN) & set(p.GESPERRT)
    assert not {a for a, wer in aktionsarten().items() if wer == "system"} & set(p.AKTIONEN)
    assert set(p.AKTIONEN) >= p.MIT_ORT
    assert set(TEXTS) | set(TEXTE) >= p.ENDGUELTIG


@pytest.mark.parametrize(
    ("was", "daten"),
    [
        ("beitreten", {}),
        ("beitreten", {"team": "x"}),
        ("team_anlegen", {"name": " ", "farbe": "rot", "symbol": "stern"}),
        ("team_anlegen", {"name": "a\nb", "farbe": "rot", "symbol": "stern"}),
        ("team_anlegen", {"name": "a", "farbe": "r" * 21, "symbol": "stern"}),
        ("team_anlegen", {"name": "a", "farbe": "rot", "symbol": "stern", "team": TEAM}),
        ("spiel_starten", {"zufall": 1}),
        ("antwort_senden", {"fuer": TEAM, "antwort": "nein"}),
        ("fund_entscheiden", {"von": TEAM}),
        ("pausieren", {"x": 1}),
    ],
)
def test_wrong_data_is_refused(was, daten):
    with pytest.raises(ValidationError):
        p.AKTIONEN[was].model_validate(daten)


def test_right_data():
    daten = p.AKTIONEN["team_anlegen"].model_validate({"name": " Füchse ", "farbe": "rot", "symbol": "stern"})
    assert daten.name == "Füchse"
    assert p.AKTIONEN["beitreten"].model_validate({"team": TEAM.upper()}).team == TEAM


@pytest.mark.parametrize(
    "aenderung",
    [
        {"zeit": "2027-06-01T10:00:00"},  # without time zone
        {"ort": {"lat": 91, "lon": 0}},
        {"ort": {"lat": 1, "lon": 0, "hoehe": 3}},
        {"id": "x"},
        {"spieler": TEAM},
    ],
)
def test_wrong_action_message(aenderung):
    gut = {"art": "aktion", "id": TEAM, "was": "standort", "zeit": "2027-06-01T10:00:00Z"}
    gut |= {"gesendet": "2027-06-01T10:00:00Z", "ort": {"lat": 1, "lon": 0}}
    LESEN.validate_python(gut)
    with pytest.raises(ValidationError):
        LESEN.validate_python(gut | aenderung)


def test_token_is_not_shown():
    n = LESEN.validate_python({"art": "anmelden", "protokoll": 1, "token": "geheim", "spiel": TEAM})
    assert "geheim" not in repr(n)
