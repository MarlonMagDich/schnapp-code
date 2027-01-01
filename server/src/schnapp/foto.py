"""Photo answers: upload, stored small and without metadata, shown only to those who see the answer.

A file and its row belong together: the file is written while the row and the account are locked, so a
deletion that comes meanwhile finds both. Files without a row (crash, deleted game) are cleared away
regularly.
"""

from __future__ import annotations

import asyncio
import io
import logging
import re
import time
from collections.abc import Callable
from contextlib import suppress
from datetime import datetime
from pathlib import Path
from typing import Annotated
from uuid import UUID, uuid4

from fastapi import APIRouter, Query, Request, Response
from fastapi.responses import FileResponse
from PIL import Image, ImageOps
from psycopg import AsyncConnection
from psycopg_pool import AsyncConnectionPool
from starlette.requests import ClientDisconnect

from schnapp.ablage import Ablage
from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError, spielfehler
from schnapp.live import sichtbar
from schnapp.logs import describe
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Aktion, Spiel
from schnapp.spiel.zustand import Spieler

log = logging.getLogger(__name__)
router = APIRouter()

FOTO_PFAD = re.compile(r"/v1/spiele/[0-9a-fA-F-]{36}/fotos(/fluch)?")
HOECHSTENS_BYTES = 12 * 1024 * 1024
FRIST = 60  # seconds for one upload
HOECHSTENS_PIXEL = 40_000_000  # more than phones send; the decoder needs memory for them
KANTE = 1600  # pixels of the longer side as stored
QUALITAET = 80
FORMATE = ("JPEG", "PNG", "WEBP")
VERWAIST_NACH = 3600  # seconds until a file without a row counts as left over
AUFRAEUMEN = 6 * 3600


def verkleinern(roh: bytes) -> bytes:
    """A new picture made of the pixels alone: no location, no camera, no thumbnail, no profile."""
    try:
        with Image.open(io.BytesIO(roh), formats=FORMATE) as bild:
            if bild.width * bild.height > HOECHSTENS_PIXEL:
                raise ApiError("zu_gross")
            bild.draft("RGB", (KANTE, KANTE))  # JPEG: decodes only as much as needed
            drehung = bild.getexif().get(0x0112)
            bild.thumbnail((KANTE, KANTE))
            pixel = Image.new("RGB", bild.size, "white")
            if bild.has_transparency_data:
                bild = bild.convert("RGBA")
                pixel.paste(bild, mask=bild.getchannel("A"))
            else:
                pixel.paste(bild.convert("RGB"))
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
        raise ApiError("foto_ungueltig") from None
    if drehung in range(2, 9):
        exif = pixel.getexif()
        exif[0x0112] = drehung
        pixel = ImageOps.exif_transpose(pixel)
    aus = io.BytesIO()
    pixel.save(aus, "JPEG", quality=QUALITAET, optimize=True, exif=b"")
    return aus.getvalue()


class Fotos:
    def __init__(self, pool: AsyncConnectionPool, ordner: Path):
        self._pool, self._ordner = pool, ordner
        # A picture takes much memory while it is made smaller, a slow phone only a little while it sends
        self.empfang, self.rechnen = asyncio.Semaphore(4), asyncio.Semaphore(1)

    def datei(self, kennung: UUID) -> Path:
        return self._ordner / f"{kennung}.jpg"

    async def ablegen(
        self, conn: AsyncConnection, kennung: UUID, spiel: UUID, konto: UUID, jpeg: bytes
    ) -> None:
        """In the transaction that stores the answer: without it no row stays, and `aufraeumen`
        clears the file away."""
        # Locked until file and row are there: the deletion of the account waits and then finds both
        cursor = await conn.execute(
            "SELECT 1 FROM accounts WHERE id = %s AND deleted_at IS NULL FOR SHARE", (konto,)
        )
        if await cursor.fetchone() is None:
            raise ApiError("konto_fehlt")
        await conn.execute(
            "INSERT INTO photos (id, game_id, account_id, bytes) VALUES (%s, %s, %s, %s)",
            (kennung, spiel, konto, len(jpeg)),
        )
        await asyncio.to_thread(self.datei(kennung).write_bytes, jpeg)

    async def verwerfen(self, kennung: UUID) -> None:
        self.datei(kennung).unlink(missing_ok=True)
        async with self._pool.connection() as conn:
            await conn.execute("DELETE FROM photos WHERE id = %s", (kennung,))

    async def loeschen(self, konto: UUID) -> None:
        """Everything this account has sent. The file goes first: as long as a row is left, it is repeated."""
        async with self._pool.connection() as conn:
            cursor = await conn.execute("SELECT id FROM photos WHERE account_id = %s", (konto,))
            kennungen = [z[0] for z in await cursor.fetchall()]
        for kennung in kennungen:
            await self.verwerfen(kennung)

    async def aufraeumen(self) -> int:
        alt = time.time() - VERWAIST_NACH
        dateien = {d.stem: d for d in self._ordner.glob("*.jpg") if d.stat().st_mtime < alt}
        if not dateien:
            return 0
        async with self._pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT id::text FROM photos WHERE id::text = ANY(%s)", (list(dateien),)
            )
            behalten = {z[0] for z in await cursor.fetchall()}
        weg = [d for name, d in dateien.items() if name not in behalten]
        for datei in weg:
            datei.unlink(missing_ok=True)
        return len(weg)

    async def laufen(self) -> None:
        while True:
            try:
                if zahl := await self.aufraeumen():
                    log.info("photos: %s files without a row removed", zahl)
            except Exception as fehler:
                log.warning("photos not cleared: %s", describe(fehler))
            await asyncio.sleep(AUFRAEUMEN)


async def _lesen(request: Request) -> bytes:
    laenge = request.headers.get("content-length", "")
    if laenge.isdigit() and int(laenge) > HOECHSTENS_BYTES:
        raise ApiError("zu_gross", {"Connection": "close"})
    teile = bytearray()
    try:
        async with asyncio.timeout(FRIST):
            async for teil in request.stream():
                teile += teil
                if len(teile) > HOECHSTENS_BYTES:
                    raise ApiError("zu_gross", {"Connection": "close"})
    except TimeoutError:
        raise ApiError("eingabe_ungueltig") from None
    return bytes(teile)


async def _verwerfen(request: Request) -> None:
    """Lets a refused upload run out, within limits: a phone still sending would only see a broken connection
    instead of the reason."""
    rest = HOECHSTENS_BYTES
    with suppress(TimeoutError, RuntimeError, ClientDisconnect):  # RuntimeError: read completely before
        async with asyncio.timeout(FRIST):
            async for teil in request.stream():
                rest -= len(teil)
                if rest < 0:
                    return


@router.post("/v1/spiele/{spiel}/fotos")
async def senden(
    request: Request,
    konto: CurrentAccount,
    spiel: UUID,
    fuer: UUID,
    runde: int,
    nr: int,
    id: Annotated[UUID, Query()],
) -> Response:
    """The body is the picture, `fuer` the team that asked, `runde` and `nr` name its question: if another one
    is open by the time the picture is here, it does not get this photo. `id` is the id of
    the action (S-92): sending it again after a lost answer does no harm. The photo leaves
    for the seekers at once."""

    def offen(s: Spiel) -> None:
        r, wer = s.z.runde, _wer(s, konto)
        if r is None or wer.team != r.team:
            raise Abgelehnt("nur_verstecker")
        frage = r.fragen.get(str(fuer))
        if frage is None or (r.nr, frage.nr) != (runde, nr):
            raise Abgelehnt("keine_frage")
        if not frage.daten["foto"]:
            raise Abgelehnt("antwort_fest")

    def aktion(jetzt: datetime, antwort: dict | None = None) -> Aktion:
        daten = {"fuer": str(fuer), "runde": runde, "nr": nr, "antwort": antwort}
        return Aktion("antwort_senden", jetzt, jetzt, str(konto.id), None, daten, id=id)

    return await _annehmen(request, konto, spiel, offen, aktion)


@router.post("/v1/spiele/{spiel}/fotos/fluch")
async def beweisen(
    request: Request, konto: CurrentAccount, spiel: UUID, runde: int, nr: int, id: Annotated[UUID, Query()]
) -> Response:
    """The proof that ends a curse: `nr` of this curse in this round, all else as for an answer (S-141)."""

    def offen(s: Spiel) -> None:
        r, wer = s.z.runde, _wer(s, konto)
        fluch = r.flueche.get(nr) if r and r.nr == runde else None
        if fluch is None or fluch.fuer != wer.team or fluch.bis is not None:
            raise Abgelehnt("kein_fluch")

    def aktion(jetzt: datetime, foto: dict | None = None) -> Aktion:
        daten = {"runde": runde, "nr": nr, "foto": foto}
        return Aktion("fluch_loesen", jetzt, jetzt, str(konto.id), None, daten, id=id)

    return await _annehmen(request, konto, spiel, offen, aktion)


async def uebergeben(
    ablage: Ablage, fotos: Fotos, spiel: UUID, konto: UUID, aktion: Callable[..., Aktion], jpeg: bytes
) -> None:
    """The photo and the action it belongs to, or neither of them."""
    kennung = uuid4()
    await ablage.ausfuehren(
        spiel,
        aktion(await ablage.jetzt(spiel), {"foto": str(kennung)}),
        nur_mitglied=True,
        dazu=lambda conn: fotos.ablegen(conn, kennung, spiel, konto, jpeg),
    )


def _wer(s: Spiel, konto: CurrentAccount) -> Spieler:
    wer = s.z.spieler.get(str(konto.id))
    if wer is None or not wer.aktiv:
        raise Abgelehnt("nicht_dabei")
    return wer


async def _annehmen(
    request: Request,
    konto: CurrentAccount,
    spiel: UUID,
    offen: Callable[[Spiel], None],
    aktion: Callable[..., Aktion],
) -> Response:
    """`offen` says before the body is read whether anybody waits for this photo; `aktion` hands it over."""
    ablage, fotos = request.app.state.ablage, request.app.state.fotos
    try:
        if await ablage.schon_ausgefuehrt(spiel, aktion(await ablage.jetzt(spiel))):
            return Response(status_code=204)
        await ablage.ansehen(spiel, offen)
        async with fotos.empfang:
            roh = await _lesen(request)
            async with fotos.rechnen:
                jpeg = await asyncio.to_thread(verkleinern, roh)
        # Shielded: a complete photo answers the question even if the app hangs up now
        await asyncio.shield(uebergeben(ablage, fotos, spiel, konto.id, aktion, jpeg))
    except Abgelehnt as grund:
        await _verwerfen(request)
        return spielfehler(grund)
    except ApiError:
        await _verwerfen(request)
        raise
    return Response(status_code=204)


@router.get("/v1/spiele/{spiel}/fotos/{foto}")
async def lesen(request: Request, konto: CurrentAccount, spiel: UUID, foto: UUID) -> Response:
    def darf(s: Spiel) -> bool:
        z = s.z
        return z.dabei(str(konto.id)) and sichtbar.foto(z, z.spieler[str(konto.id)].team, str(foto))

    if not await request.app.state.ablage.ansehen(spiel, darf):
        raise ApiError("nicht_gefunden")  # also for a photo of somebody else: no hint that it exists
    datei = request.app.state.fotos.datei(foto)
    if not datei.is_file():  # deleted with the account
        raise ApiError("nicht_gefunden")
    return FileResponse(datei, media_type="image/jpeg", headers={"Cache-Control": "private, no-store"})
