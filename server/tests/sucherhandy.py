"""Reading along on a seeker's phone: the real app code against a real server while the hider acts secretly.

Not part of the normal checks (needs Flutter): uv run --no-sync pytest -q tests/sucherhandy.py
"""

import asyncio
import json
import os
from pathlib import Path

from test_live import firebase, gruppe, settings  # noqa: F401  (fixtures)

FLUTTER = os.environ.get("SCHNAPP_FLUTTER", str(Path.home() / ".cache/flutter-3.47.5/flutter/bin"))
APP = Path(__file__).parents[2] / "app"
UNTERWEGS, MITTE = {"lat": 47.6612, "lon": 9.1734}, {"lat": 47.6623, "lon": 9.1745}


async def test_seeker_reads_along(gruppe, tmp_path):  # noqa: F811
    await gruppe.starten()
    mitschrift = tmp_path / "mitschrift.json"
    umgebung = os.environ | {
        "SUCHER_SERVER": f"ws://127.0.0.1:{gruppe.app.state.port}/v1/live",
        "SUCHER_TOKEN": gruppe.b.token,
        "SUCHER_SPIEL": str(gruppe.spiel),
        "SUCHER_MITSCHRIFT": str(mitschrift),
    }
    app = await asyncio.create_subprocess_exec(
        *(f"{FLUTTER}/flutter", "test", "--no-pub", "test/live/sucher_mitlesen_test.dart"),
        cwd=APP,
        env=umgebung,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.STDOUT,
    )
    ausgabe = asyncio.create_task(app.stdout.read())
    try:
        async with asyncio.timeout(600):
            while not mitschrift.with_suffix(".bereit").exists():
                assert app.returncode is None, (await ausgabe).decode()[-3000:]
                await asyncio.sleep(0.2)
            assert (await gruppe.a.tue("standort", ort=UNTERWEGS))["ok"]
            assert (await gruppe.a.tue("hier_verstecken", ort=MITTE))["ok"]
            assert (await gruppe.a.tue("standort", ort=MITTE))["ok"]
            assert (await gruppe.a.tue("pausieren"))["ok"]  # everybody sees this one: the end
            text = (await ausgabe).decode()
            assert await app.wait() == 0, text[-3000:]
    finally:
        if app.returncode is None:
            app.kill()

    # The hider's phone shows that all of it happened
    assert "mitte_gesetzt" in gruppe.a.arten()
    assert gruppe.a.sicht["runde"]["mitte"]["lat"] == MITTE["lat"]
    m = json.loads(mitschrift.read_text())
    assert "pause_begonnen" in json.dumps(m["empfangen"]) and m["gespeichert"] and m["sicht"]
    alles = json.dumps(m, ensure_ascii=False)
    for geheim in (*UNTERWEGS.values(), *MITTE.values(), "mitte_gesetzt", "hier_verstecken"):
        assert str(geheim) not in alles, geheim
    # The rules everybody knows also contain the word
    assert "mitte" not in json.dumps({k: v for k, v in m["sicht"].items() if k != "regeln"})
    # Between the start and the pause nothing at all reached the seeker
    neu = [e for n in m["empfangen"][m["vorher"] :] if n["art"] == "ereignisse" for e in n["liste"]]
    assert [e["art"] for e in neu] == ["pause_begonnen"]
    print(json.dumps({k: m[k] for k in ("angezeigt", "sicht")}, ensure_ascii=False))
    print("messages after the start:", json.dumps(m["empfangen"][m["vorher"] :], ensure_ascii=False))
