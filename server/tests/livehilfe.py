"""A phone and a running server for tests of the live connection."""

from __future__ import annotations

import asyncio
import io
import json
import uuid
from contextlib import asynccontextmanager
from datetime import UTC, datetime, timedelta

import psycopg
import uvicorn
from PIL import Image
from websockets.asyncio.client import connect
from websockets.exceptions import ConnectionClosedError

from schnapp.app import create_app
from schnapp.live.protokoll import HOECHSTGROESSE


@asynccontextmanager
async def server(settings, firebase, port=0):
    app = create_app(settings, firebase.transport)
    konfiguration = uvicorn.Config(
        app, host="127.0.0.1", port=port, log_config=None, ws_max_size=HOECHSTGROESSE, ws_ping_interval=None
    )
    s = uvicorn.Server(konfiguration)
    s.install_signal_handlers = lambda: None
    laeuft = asyncio.create_task(s.serve())
    while not s.started:  # noqa: ASYNC110  (uvicorn has no event for it)
        await asyncio.sleep(0.01)
    app.state.port = s.servers[0].sockets[0].getsockname()[1]
    try:
        yield app
    finally:
        s.should_exit = True
        await laeuft


class Handy:
    """Stores messages and view like the app does and checks the numbers."""

    def __init__(self, app, token, spiel):
        self.app, self.token, self.spiel = app, token, str(spiel)
        self.strom, self.liste, self.sicht, self.quittungen = None, [], {}, {}
        self.roh, self.fehler, self.ws, self.code = [], None, None, None

    async def verbinden(self, **mehr):
        self.ws = await connect(f"ws://127.0.0.1:{self.app.state.port}/v1/live")
        self.fehler = None
        anmelden = {"art": "anmelden", "protokoll": 1, "token": self.token, "spiel": self.spiel}
        if self.strom:
            anmelden |= {"strom": self.strom, "nr": len(self.liste)}
        await self.ws.send(json.dumps(anmelden | mehr))
        self._liest = asyncio.create_task(self._lesen())
        self.vorher = len(self.roh)
        await self.bis(lambda: self.fehler or any(n["art"] == "sicht" for n in self.roh[self.vorher :]))
        return self

    async def _lesen(self):
        try:
            async for text in self.ws:
                self._merken(json.loads(text))
        except ConnectionClosedError:
            pass
        self.code = self.ws.close_code

    def _merken(self, n):
        self.roh.append(n)
        match n["art"]:
            case "willkommen":
                self.strom, self.konto = n["strom"], n["konto"]
                if n["von_vorn"]:
                    self.liste = []
            case "ereignisse":
                for e in n["liste"]:
                    assert e["nr"] == len(self.liste) + 1, "gap or repetition"
                    self.liste.append(e)
            case "sicht":
                self.sicht = n["felder"] if n["voll"] else self.sicht | n["felder"]
            case "quittung":
                self.quittungen[n["id"]] = n
            case "fehler":
                self.fehler = n["fehler"]

    async def bis(self, bedingung, frist=10):
        async with asyncio.timeout(frist):
            while not bedingung():
                if self._liest.done():
                    self._liest.result()
                    if bedingung():
                        return
                    raise AssertionError(f"connection closed: {self.fehler}")
                await asyncio.sleep(0.005)

    async def tue(self, was, ort=None, vor=0, id=None, uhr=timedelta(), **daten):
        """`uhr`: how wrong the clock of this phone is."""
        id = id or str(uuid.uuid4())
        jetzt = datetime.now(UTC) + uhr
        n = {"art": "aktion", "id": id, "was": was, "daten": daten, "gesendet": jetzt.isoformat()}
        n |= {"zeit": (jetzt - timedelta(seconds=vor)).isoformat()} | ({"ort": ort} if ort else {})
        self.quittungen.pop(id, None)
        await self.ws.send(json.dumps(n))
        await self.bis(lambda: id in self.quittungen)
        return self.quittungen[id]

    async def trennen(self):
        if self.ws:
            await self.ws.close()
            await self._liest

    def arten(self):
        return [e["art"] for e in self.liste]


def bild(groesse=(400, 300), art="JPEG", **mehr):
    """A picture that names a place, a camera and a direction, with a red left half."""
    b = Image.new("RGB", groesse, "blue")
    b.paste("red", (0, 0, groesse[0] // 2, groesse[1]))
    exif = b.getexif()
    exif[0x0110], exif[0x0112] = "Geheimkamera", mehr.pop("drehung", 1)
    exif.get_ifd(0x8825).update({1: "N", 2: (47.0, 39.0, 36.0), 3: "E", 4: (9.0, 10.0, 12.0)})
    aus = io.BytesIO()
    b.save(aus, art, exif=exif, **mehr)
    return aus.getvalue()


def konto_anlegen(database, uid):
    with psycopg.connect(database) as conn:
        return conn.execute(
            "INSERT INTO accounts (firebase_uid, notice_version, notice_confirmed_at)"
            " VALUES (%s, 1, now()) RETURNING id",
            (uid,),
        ).fetchone()[0]
