"""Test games on the server: sets one up and moves its simulated players, as if each had a phone."""

from __future__ import annotations

import asyncio
import io
import logging
from contextlib import suppress
from datetime import UTC, datetime
from functools import lru_cache
from typing import Any, Literal
from uuid import UUID, uuid4

from PIL import Image, ImageDraw
from psycopg import AsyncConnection
from pydantic import ValidationError
from shapely import prepare

from schnapp.ablage import Ablage
from schnapp.errors import ApiError
from schnapp.foto import Fotos, uebergeben
from schnapp.karte import flaeche
from schnapp.live import protokoll as p
from schnapp.live import sichtbar
from schnapp.live.aktion import Unzulaessig, aktion, lesen
from schnapp.live.flaechen import Flaechen, lesen_fuer
from schnapp.logs import describe
from schnapp.reichweite.runden import Runden
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Aktion, Spiel
from schnapp.spiel.regeln import Regeln, vorlagen
from schnapp.testspiel.mitspieler import Mitspieler, Umfeld, Zug

log = logging.getLogger(__name__)

FAKTOR = 10  # a minute of the game lasts 6 s
SCHRITT_S = 2.0
GLEICHZEITIG = 10  # running test games on the whole server
RADIUS_M = 900
VERSTECKZEIT_MIN = 10
DAUER_STUNDEN = 4  # by the clock of the game: at most 24 min
NAME = "Testspiel"
EIGENES_TEAM = {"name": "Mein Team", "farbe": "blau", "symbol": "quadrat"}
ANDERES_TEAM = {"name": "Füchse", "farbe": "rot", "symbol": "kreis"}
SIMULIERTE = (("simuliert:mia", "Mia (simuliert)", "hase"), ("simuliert:ben", "Ben (simuliert)", "vogel"))
_LAUFEND = ["laeuft", "pausiert"]

Rolle = Literal["sucher", "verstecker"]


def regeln(flaeche_m2: float) -> Regeln:
    """Short, on foot, and without a night: whoever tries it out in the evening wants to play as well."""
    kurz = vorlagen(flaeche_m2)["klein"]["kurz"]
    return Regeln.model_validate(
        kurz
        | {"versteckzeit_min": VERSTECKZEIT_MIN, "dauer_stunden": DAUER_STUNDEN, "dauer_tage": None}
        | {"nachtruhe": None, "mitte": "ueberall", "verkehrsmittel": []}
    )


@lru_cache(maxsize=1)
def testfoto() -> bytes:
    """What a simulated player photographs: a drawing, so nobody takes it for a real place."""
    bild = Image.new("RGB", (800, 600), "#9fd0f5")
    d = ImageDraw.Draw(bild)
    d.ellipse((620, 60, 720, 160), fill="#ffd54a")
    d.rectangle((0, 420, 800, 600), fill="#7cb66a")
    d.rectangle((250, 300, 290, 460), fill="#7a5233")
    d.ellipse((160, 130, 380, 340), fill="#3f8f4f")
    aus = io.BytesIO()
    bild.save(aus, "JPEG", quality=80)
    return aus.getvalue()


class Testspiele:
    def __init__(self, ablage: Ablage, fotos: Fotos, flaechen: Flaechen, reichweiten: Runden):
        self._ablage, self._fotos = ablage, fotos
        self._flaechen, self._reichweiten = flaechen, reichweiten
        # Counting the open games and setting up the next one belong together (one process serves all)
        self._beim_anlegen = asyncio.Lock()
        self._koepfe: dict[tuple[UUID, str], Mitspieler] = {}
        # Per player: the answers it was worked out for, and what they rule out
        self._ausgeschlossen: dict[tuple[UUID, str], tuple[Any, tuple[Any, list]]] = {}

    # --- setting up ---

    async def anlegen(self, konto: UUID, rolle: Rolle, area: dict, zeitzone: str, ort: dict) -> UUID:
        """A game with everybody in it that has just begun. The one before of the same person ends."""
        async with self._beim_anlegen:
            return await self._anlegen(konto, rolle, area, zeitzone, ort)

    async def _anlegen(self, konto: UUID, rolle: Rolle, area: dict, zeitzone: str, ort: dict) -> UUID:
        ablage = self._ablage
        async with ablage.pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT id, host_id = %s FROM games WHERE test_since IS NOT NULL AND status IN"
                " ('lobby', 'laeuft', 'pausiert')",
                (konto,),
            )
            offen = await cursor.fetchall()
            simulierte = [str(await self._konto(conn, *wer)) for wer in SIMULIERTE]
        for spiel, eigenes in offen:
            if eigenes:
                await self._beenden(spiel, str(konto))
        if sum(not eigenes for _, eigenes in offen) >= GLEICHZEITIG:
            raise ApiError("zu_viele_testspiele")
        spiel = await ablage.anlegen(
            konto,
            "klassisch",
            regeln(area["flaeche_m2"]),
            zeitzone,
            area,
            NAME,
            dazu=_bekannte_karte,
            zeitfaktor=FAKTOR,
        )
        ich, bereit = str(konto), {"bereit": True, "fehlt": []}
        try:
            await self._tun(spiel, ich, "team_anlegen", EIGENES_TEAM)
            await self._tun(spiel, ich, "bereit_melden", bereit)
            for i, wer in enumerate(simulierte):
                teams = await ablage.ansehen(spiel, lambda s: list(s.z.teams))
                await self._beitreten(spiel, wer, teams[1] if i else None)
                if not i:
                    await self._tun(spiel, wer, "team_anlegen", ANDERES_TEAM)
                await self._tun(spiel, wer, "bereit_melden", bereit)
            teams = await ablage.ansehen(spiel, lambda s: list(s.z.teams))
            reihenfolge = teams if rolle == "verstecker" else teams[::-1]
            await self._tun(spiel, ich, "spiel_starten", {"reihenfolge": reihenfolge}, ort)
        except BaseException:
            await self._beenden(spiel, ich)
            raise
        return spiel

    async def _beenden(self, spiel: UUID, konto: str) -> None:
        with suppress(Abgelehnt):  # over by itself meanwhile
            await self._tun(spiel, konto, "spiel_abbrechen", {})

    async def _beitreten(self, spiel: UUID, konto: str, team: str | None) -> None:
        jetzt = await self._ablage.jetzt(spiel)
        await self._ablage.ausfuehren(spiel, Aktion("beitreten", jetzt, jetzt, konto, daten={"team": team}))

    @staticmethod
    async def _konto(conn: AsyncConnection, uid: str, name: str, symbol: str) -> UUID:
        """The same few accounts play in all test games. Nobody can sign in as one: no identity at Firebase
        has such a name."""
        await conn.execute(
            "INSERT INTO accounts (firebase_uid, display_name, symbol, simulated) VALUES (%s, %s, %s, true)"
            " ON CONFLICT (firebase_uid) DO NOTHING",
            (uid, name, symbol),
        )
        cursor = await conn.execute("SELECT id FROM accounts WHERE firebase_uid = %s AND simulated", (uid,))
        return (await cursor.fetchone())[0]

    # --- playing ---

    async def _tun(self, spiel: UUID, konto: str, was: str, daten: dict, ort: Any = None) -> None:
        """The way of a message of a phone: the same checks, the same filter of who may do it."""
        jetzt = datetime.now(UTC)
        n = p.AktionSenden(
            art="aktion", id=uuid4(), was=was, zeit=jetzt, gesendet=jetzt, daten=daten, ort=ort
        )
        zug = aktion(n, lesen(n), konto, self._ablage.uhr, await self._ablage.takt(spiel))
        await self._ablage.ausfuehren(spiel, zug, nur_mitglied=True)

    async def _foto(self, spiel: UUID, konto: str, zug: Zug) -> None:
        feld = "antwort" if zug.was == "antwort_senden" else "foto"

        def mit_foto(jetzt: datetime, foto: dict) -> Aktion:
            return Aktion(zug.was, jetzt, jetzt, konto, daten=zug.daten | {feld: foto}, id=uuid4())

        await uebergeben(self._ablage, self._fotos, spiel, UUID(konto), mit_foto, testfoto())

    async def schritt(self, spiel: UUID, konto: str) -> None:
        """One look at the game and what follows from it."""
        kopf = self._koepfe.setdefault((spiel, konto), Mitspieler(konto))

        def ansehen(s: Spiel) -> tuple:
            team = s.z.spieler[konto].team if s.z.dabei(konto) else None
            fragen = s.fragenkatalog(team) if s.z.phase in zs.SUCHPHASEN else []
            return sichtbar.sicht(s.z, team, self._ablage.karten_aus), fragen, s.gebiet, team

        sicht, fragen, gebiet, team = await self._ablage.ansehen(spiel, ansehen)
        if team is None:
            return
        zu, stellen = await self._zu(spiel, konto, sicht, team)
        u = Umfeld(
            sicht=sicht,
            jetzt=await self._ablage.jetzt(spiel),
            im_gebiet=gebiet.enthaelt,
            fragen=fragen,
            moeglich=lambda o: zu is None or not zu.intersects(flaeche.punkt(o["lon"], o["lat"], zu)),
            stellen=stellen,
        )
        for zug in kopf.schritt(u):
            try:
                if zug.foto:
                    await self._foto(spiel, konto, zug)
                else:
                    await self._tun(spiel, konto, zug.was, zug.daten, zug.ort)
            except Abgelehnt as grund:  # like a phone: the game has gone on, or the answer is no
                log.debug("simulated player: %s refused: %s", zug.was, grund.code)
                kopf.abgelehnt(zug)
            except (Unzulaessig, ValidationError) as fehler:
                log.error("simulated player: %s is no valid message: %s", zug.was, type(fehler).__name__)

    async def _zu(self, spiel: UUID, konto: str, sicht: dict, team: str) -> tuple[Any, list]:
        """What the answers rule out and where the centre can still be. Like the app it asks again
        only after a new answer."""
        r = sicht["runde"]
        if r is None or r["team"] == team or not r["antworten"]:
            return None, []
        stand = (r["nr"], len(r["antworten"]), len(r["alte_zonen"]))
        alt = self._ausgeschlossen.get((spiel, konto))
        if alt is None or alt[0] != stand:
            a = await lesen_fuer(self._ablage, self._flaechen, self._reichweiten, spiel, konto)
            form = flaeche.aus_eigenem(a["gesamt"]) if a["gesamt"] else None
            if form is not None:
                prepare(form)
            stellen = [{"lon": lon, "lat": lat} for lon, lat in a["teile"]]
            alt = self._ausgeschlossen[spiel, konto] = stand, (form, stellen)
        return alt[1]

    async def runde(self) -> None:
        """One step of every simulated player."""
        async with self._ablage.pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT g.id, a.id::text FROM games g"
                " JOIN players m ON m.game_id = g.id AND m.left_at IS NULL"
                " JOIN accounts a ON a.id = m.account_id AND a.simulated"
                " WHERE g.test_since IS NOT NULL AND g.status = ANY(%s) ORDER BY g.id, a.id",
                (_LAUFEND,),
            )
            alle = [tuple(z) for z in await cursor.fetchall()]
        for merker in (self._koepfe, self._ausgeschlossen):
            for weg in merker.keys() - set(alle):
                del merker[weg]
        for spiel, konto in alle:
            try:
                await self.schritt(spiel, konto)
            except Exception as fehler:
                log.warning("simulated player: %s", describe(fehler))

    async def laufen(self) -> None:
        while True:
            await asyncio.sleep(SCHRITT_S)
            try:
                await self.runde()
            except Exception as fehler:
                log.warning("test games: %s", type(fehler).__name__)


async def _bekannte_karte(conn: AsyncConnection, spiel: UUID) -> None:
    """The map data of an equal area are taken over: a second test at the same place asks nobody again."""
    await conn.execute(
        "INSERT INTO game_maps (game_id, stops, lines, places, scope, loaded_at, attempts, next_try_at)"
        " SELECT neu.id, m.stops, m.lines, m.places, m.scope, m.loaded_at, 1, now()"
        " FROM games neu JOIN games alt ON alt.area->'form' = neu.area->'form' AND alt.id <> neu.id"
        " JOIN game_maps m ON m.game_id = alt.id"
        " WHERE neu.id = %s AND m.loaded_at > now() - interval '30 days'"
        """ AND NOT jsonb_path_exists(m.scope, '$.* ? (@ == "fehlt" || @ == "keine")')"""
        " ORDER BY m.loaded_at DESC LIMIT 1",
        (spiel,),
    )
