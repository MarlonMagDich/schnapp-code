"""Screen texts of the emulator without credentials (code/scripts/bildschirm_texte.py)."""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

SKRIPT = Path(__file__).resolve().parents[2] / "scripts/bildschirm_texte.py"
WERT = "Marke7Passwort9Probe"


def _knoten(text: str, klasse: str = "android.view.View", **mehr: str) -> str:
    felder = {"text": text, "class": klasse, "enabled": "true", "bounds": "[0,0][9,9]", **mehr}
    return "<node " + " ".join(f'{k.replace("_", "-")}="{v}"' for k, v in felder.items()) + "/>"


def _lauf(eingabe: str, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(SKRIPT), *args],
        input=eingabe,
        capture_output=True,
        text=True,
        check=False,
    )


def _dump(*knoten: str) -> str:
    return f"<hierarchy>{''.join(knoten)}</hierarchy>UI hierchary dumped to: /dev/tty\n"


def test_input_fields_never_show_their_content() -> None:
    lauf = _lauf(
        _dump(
            _knoten("Konto erstellen", clickable="true"),
            _knoten("a@example.com", "android.widget.EditText"),
            _knoten(WERT, "android.widget.EditText", password="false"),  # made visible
            _knoten("", "android.widget.EditText", content_desc=WERT),
            _knoten(WERT, password="true"),
            _knoten("", "android.widget.EditText"),
        )
    )
    assert lauf.returncode == 0
    assert WERT not in lauf.stdout + lauf.stderr
    assert "a@example.com" not in lauf.stdout
    assert "[0,0][9,9] ce- Konto erstellen" in lauf.stdout
    assert lauf.stdout.count("<field: filled>") == 4
    assert lauf.stdout.count("<field: empty>") == 1


def test_known_secret_is_masked_in_other_texts(tmp_path: Path) -> None:
    datei = tmp_path / "wert"
    datei.write_text(WERT + "\n")
    lauf = _lauf(_dump(_knoten(f"Passwort {WERT} falsch")), "--geheim", str(datei))
    assert lauf.returncode == 0
    assert "Passwort <masked> falsch" in lauf.stdout
    assert WERT not in lauf.stdout


def test_unreadable_input_or_empty_secret_prints_nothing(tmp_path: Path) -> None:
    lauf = _lauf(f"<hierarchy>{WERT}")
    assert (lauf.returncode, lauf.stdout) == (1, "")
    assert WERT not in lauf.stderr
    leer = tmp_path / "leer"
    leer.write_text("")
    lauf = _lauf(_dump(_knoten("Text")), "--geheim", str(leer))
    assert (lauf.returncode, lauf.stdout) == (2, "")
