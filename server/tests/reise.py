"""Two phones from the invitation to the start and the end of a game: the real app against a real server.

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
                assert {await bis(f"{rolle}_geortet") for rolle in ROLLEN} == {"versteckt", "sucht"}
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
