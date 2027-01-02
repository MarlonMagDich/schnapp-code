"""The real app against a real server: two phones from the invitation to the end, and one person alone.

Not part of the normal checks (needs Flutter): uv run --no-sync pytest -q tests/reise.py
"""

import asyncio
import contextlib
import json
import os
import signal
from datetime import timedelta
from pathlib import Path

import httpx
import numpy as np
from livehilfe import server
from test_api import firebase, settings  # noqa: F401  (fixtures)
from test_spiele import KREIS, Leute, leute  # noqa: F401

from schnapp import hinweis
from schnapp.reichweite import erreichbar, runden
from schnapp.spiel import karten, wertung
from schnapp.testspiel import betrieb, wege

FLUTTER = os.environ.get("SCHNAPP_FLUTTER", str(Path.home() / ".cache/flutter-3.47.5/flutter/bin"))
APP = Path(__file__).parents[2] / "app"
ROLLEN = ("host", "gast")


def genau(sekunden):
    """As the app writes a time."""
    h, m, s = int(sekunden) // 3600, int(sekunden) // 60 % 60, int(sekunden) % 60
    return " ".join([f"{h} Std."] * (h > 0) + [f"{m} Min."] * (h + m > 0) + [f"{s} Sek."])


class Fahrplan:
    """One stop in the middle, ten minutes away."""

    async def fahrzeiten(self, start, ab, minuten, modi, *, rad):
        return np.array([[*KREIS["mitte"], 10, 1]])


async def test_two_phones_from_the_invitation_to_the_start(
    settings,  # noqa: F811
    firebase,  # noqa: F811
    database,
    tmp_path,
    monkeypatch,
):
    async with (
        server(settings, firebase) as app,
        httpx.AsyncClient(base_url=f"http://127.0.0.1:{app.state.port}") as c,
    ):
        # Every draw is the same curse, so that both phones know what comes
        app.state.ablage.karten_aus = frozenset(karten.KARTEN) - {"touristenfluch"}
        leute = Leute(c, firebase, database)
        await leute.konto("mia")
        await leute.konto("ben", version=None)
        protokoll = tmp_path / "flutter.log"
        # One command for both phones: a second compiler needs too much memory
        handys = await asyncio.create_subprocess_exec(
            *(f"{FLUTTER}/flutter", "test", "--no-pub", "-j", "2", "-r", "expanded"),
            f"--dart-define=SERVER=http://127.0.0.1:{app.state.port}",
            *(f"test/spiel/reise_{rolle}_test.dart" for rolle in ROLLEN),
            cwd=APP,
            env=os.environ
            | {
                "REISE_TOKEN_HOST": firebase.token(sub="mia"),
                "REISE_TOKEN_GAST": firebase.token(sub="ben"),
                "REISE_ORDNER": str(tmp_path),
                "REISE_GEBIET": json.dumps(KREIS),
            },
            stdout=protokoll.open("wb"),
            stderr=asyncio.subprocess.STDOUT,
            start_new_session=True,
        )

        async def bis(name):
            while not (tmp_path / name).exists():
                text = protokoll.read_text(errors="replace")
                assert handys.returncode is None and "[E]" not in text, text[-6000:]
                await asyncio.sleep(0.1)
            return (tmp_path / name).read_text()

        try:
            async with asyncio.timeout(360):
                await bis("hinweis_gezeigt")
                # The link alone lets nobody in before the disclaimer is confirmed
                (spiel,) = leute.sql("SELECT id FROM games")[0]
                assert leute.spieler(spiel) == {leute.konten["mia"]}
                code = (await bis("link")).rsplit("/", 1)[-1]
                assert await leute.annehmen("ben", code) == (403, "hinweis_fehlt")
                (tmp_path / "draussen").touch()
                for rolle in ROLLEN:
                    gehoert = json.loads(await bis(f"{rolle}_gestartet"))
                    assert gehoert == ["countdown", "countdown", "countdown", "rundenstart"], rolle
                arten = [a for (a,) in leute.sql("SELECT kind FROM events ORDER BY seq")]
                assert arten[-2:] == ["spiel_gestartet", "runde_begonnen"]
                (tmp_path / "orten").touch()
                # Both open map and rules during the ride, then the hiders drop the seekers
                assert {await bis(f"{rolle}_fahrt") for rolle in ROLLEN} == {"versteckt", "sucht"}
                assert leute.sql("SELECT count(*) FROM events WHERE kind = 'abgesetzt'") == [(0,)]
                (tmp_path / "absetzen").touch()
                assert {await bis(f"{rolle}_geortet") for rolle in ROLLEN} == {"versteckt", "sucht"}
                assert leute.sql("SELECT count(*) FROM events WHERE kind = 'abgesetzt'") == [(1,)]
                # Just before the end of the hiding time; then a question and a photo, both answered early
                uhr = app.state.ablage.uhr
                monkeypatch.setattr(
                    app.state.ablage, "uhr", lambda: uhr() + timedelta(minutes=29, seconds=40)
                )
                # Slow walkers, or the small area would be in reach everywhere
                for modul in (runden, erreichbar):
                    monkeypatch.setattr(modul, "FUSS_M_MIN", 30)
                app.state.reichweiten.dienst = Fahrplan()
                (tmp_path / "fragen").touch()
                for rolle in ROLLEN:
                    await bis(f"{rolle}_gefragt")
                antworten = [
                    a
                    for (a,) in leute.sql(
                        "SELECT payload->'antwort' FROM events WHERE kind = 'antwort_gesendet'"
                    )
                ]
                assert antworten[0] == "nein" and "foto" in antworten[1] and antworten[2] == "gezeigt"
                arten = [a for (a,) in leute.sql("SELECT kind FROM events ORDER BY seq")]
                assert arten.index("fluch_verhaengt") < arten.index("fluch_beendet")
                assert arten[-3:] == ["fund_gemeldet", "fund_bestaetigt", "runde_beendet"]
                ((ergebnis,),) = leute.sql(
                    "SELECT payload->'ergebnis' FROM events WHERE kind = 'runde_beendet'"
                )
                assert ergebnis["ende"] == "gefunden" and wertung.zeit_s(ergebnis) > 0
                erwartet = {genau(ergebnis["versteckt_s"]), genau(wertung.zeit_s(ergebnis))}
                for rolle in ROLLEN:
                    texte = json.loads(await bis(f"{rolle}_ergebnis"))
                    assert erwartet <= set(texte), (rolle, erwartet, texte)
                monkeypatch.setattr(hinweis, "VERSION", 2)
                (tmp_path / "neue_fassung").touch()
                for rolle in ROLLEN:
                    await bis(f"{rolle}_fertig")
                assert leute.sql("SELECT notice_version FROM accounts") == [(2,), (2,)]
                arten = [a for (a,) in leute.sql("SELECT kind FROM events ORDER BY seq")]
                assert arten.count("standort") >= 2
                assert "standort" not in arten[arten.index("spiel_beendet") :]
                assert await handys.wait() == 0, protokoll.read_text()[-6000:]
        finally:
            # The whole group: Flutter leaves the app itself running otherwise
            with contextlib.suppress(ProcessLookupError):
                os.killpg(handys.pid, signal.SIGKILL)


async def test_a_test_game_alone(settings, firebase, database, tmp_path, monkeypatch):  # noqa: F811
    """One person, one phone, the simulated players of the server: both rounds until the award ceremony."""
    monkeypatch.setattr(betrieb, "FAKTOR", 60)
    monkeypatch.setattr(wege, "FAKTOR", 60)
    monkeypatch.setattr(betrieb, "SCHRITT_S", 0.5)
    async with (
        server(settings, firebase) as app,
        httpx.AsyncClient(base_url=f"http://127.0.0.1:{app.state.port}") as c,
    ):
        leute = Leute(c, firebase, database)
        await leute.konto("mia")
        protokoll = tmp_path / "flutter.log"
        handy = await asyncio.create_subprocess_exec(
            *(f"{FLUTTER}/flutter", "test", "--no-pub", "-r", "expanded"),
            f"--dart-define=SERVER=http://127.0.0.1:{app.state.port}",
            "test/spiel/reise_allein_test.dart",
            cwd=APP,
            env=os.environ | {"REISE_TOKEN": firebase.token(sub="mia"), "REISE_ORDNER": str(tmp_path)},
            stdout=protokoll.open("wb"),
            stderr=asyncio.subprocess.STDOUT,
            start_new_session=True,
        )
        try:
            async with asyncio.timeout(360):
                while handy.returncode is None:
                    # Where somebody would find them with the eyes
                    orte = leute.sql(
                        "SELECT location FROM events WHERE kind = 'mitte_gesetzt' AND location IS NOT NULL"
                        " ORDER BY seq LIMIT 1"
                    )
                    if orte and not (tmp_path / "mitte").exists():
                        (tmp_path / "neu").write_text(json.dumps([orte[0][0]["lat"], orte[0][0]["lon"]]))
                        (tmp_path / "neu").rename(tmp_path / "mitte")
                    with contextlib.suppress(TimeoutError):
                        await asyncio.wait_for(handy.wait(), 0.5)
            assert handy.returncode == 0, protokoll.read_text(errors="replace")[-6000:]
        finally:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(handy.pid, signal.SIGKILL)
        arten = [a for (a,) in leute.sql("SELECT kind FROM events ORDER BY seq")]
        assert arten.count("fund_bestaetigt") == arten.count("runde_beendet") == 2
        assert leute.sql("SELECT payload->>'grund' FROM events WHERE kind = 'spiel_beendet'") == [
            ("alle_dran",)
        ]
