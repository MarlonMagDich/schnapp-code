"""WebSocket `/v1/live`: sign-in, catching up, actions, signs of life (docs/schnittstelle.md)."""

from __future__ import annotations

import asyncio
import json
import logging
import secrets
import time
from datetime import datetime
from typing import Any
from uuid import uuid4

import psycopg
from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from psycopg_pool import PoolTimeout
from pydantic import TypeAdapter, ValidationError

from schnapp import chat
from schnapp.auth import LEEWAY, AuthUnavailable, Identity, InvalidToken
from schnapp.deps import load_account
from schnapp.errors import TEXTS, ApiError
from schnapp.live import protokoll as p
from schnapp.live.sichtbar import STROM
from schnapp.live.strom import Strom
from schnapp.live.zentrale import Verbindung, Zentrale
from schnapp.logs import describe
from schnapp.spiel.fehler import TEXTE, Abgelehnt
from schnapp.spiel.kern import Aktion

log = logging.getLogger(__name__)
router = APIRouter()

NACHPRUEFEN = 300  # seconds between two questions whether the sign-in still counts
STAPEL = 200  # messages sent at once while catching up
_LESEN: TypeAdapter[Any] = TypeAdapter(p.NachrichtDesHandys)


class _Leitung:
    """The socket with whole JSON messages; two tasks send on it."""

    def __init__(self, ws: WebSocket):
        self.ws, self._sperre = ws, asyncio.Lock()

    async def senden(self, art: str, **felder: Any) -> None:
        text = json.dumps({"art": art, **felder}, ensure_ascii=False, separators=(",", ":"))
        async with self._sperre, asyncio.timeout(p.STILLE):
            await self.ws.send_text(text)

    async def lesen(self, frist: float) -> Any:
        async with asyncio.timeout(frist):
            text = await self.ws.receive_text()
        try:
            return _LESEN.validate_json(text)
        except ValidationError:
            # Only the id is taken from a wrong message, so that the phone can drop this action
            raise _Ungueltig(_nur_id(text)) from None


class _Ungueltig(Exception):
    def __init__(self, aktion: str | None):
        super().__init__()
        self.aktion = aktion


def _nur_id(text: str) -> str | None:
    try:
        roh = json.loads(text)
        kennung = roh["id"] if roh["art"] == "aktion" else None
    except (ValueError, KeyError, TypeError, RecursionError):
        return None
    return kennung if isinstance(kennung, str) and len(kennung) <= 64 else None


def _text(code: str) -> str:
    return TEXTS[code][1] if code in TEXTS else TEXTE[code]


@router.websocket("/v1/live")
async def live(ws: WebSocket) -> None:
    await ws.accept()
    leitung, code = _Leitung(ws), None
    try:
        await _bedienen(ws, leitung)
    except* (WebSocketDisconnect, TimeoutError, _Ende):
        pass
    except* ApiError as gruppe:
        code = _erster(gruppe).code
    except* _Ungueltig:
        code = "eingabe_ungueltig"
    except* InvalidToken:
        code = "anmeldung_ungueltig"
    except* (AuthUnavailable, psycopg.OperationalError, PoolTimeout):
        code = "nicht_verfuegbar"
    except* RuntimeError:  # sending on a closed socket
        log.info("websocket closed while sending")
    except* Exception as gruppe:
        code = "serverfehler"
        log.error("websocket %s", describe(_erster(gruppe)))
    try:
        if code is not None:
            await leitung.senden("fehler", fehler=code, meldung=_text(code))
        await ws.close(p.SCHLUSS if code else 1001)
    except (RuntimeError, WebSocketDisconnect, TimeoutError):
        pass  # already closed


class _Ende(Exception):
    """The server gives this connection up without an error; the phone connects again."""


def _erster(gruppe: BaseExceptionGroup) -> Any:
    fehler: BaseException = gruppe
    while isinstance(fehler, BaseExceptionGroup):
        fehler = fehler.exceptions[0]
    return fehler


async def _bedienen(ws: WebSocket, leitung: _Leitung) -> None:
    app = ws.app.state
    erste = await leitung.lesen(p.ANMELDEFRIST)
    if not isinstance(erste, p.Anmelden):
        raise ApiError("anmeldung_fehlt")
    if erste.protokoll < p.AELTESTES:
        raise ApiError("app_veraltet")
    if app.verifier is None:
        raise ApiError("nicht_verfuegbar")
    ausweis = await app.verifier.verify(erste.token)
    if not app.account_limiter.allow(ausweis.uid):
        raise ApiError("zu_viele_anfragen")
    konto = await load_account(app.pool, ausweis.uid)

    zentrale: Zentrale = app.zentrale
    verbindung, strom = await zentrale.verbinden(erste.spiel, str(konto.id))
    try:
        # A number the server does not know belongs to another stream (restored database)
        von_vorn = erste.strom != STROM or erste.nr > strom.zahl(verbindung.konto)
        verbindung.nr = 0 if von_vorn else erste.nr
        verbindung.chat = {} if von_vorn else dict(erste.chat)
        await leitung.senden(
            "willkommen",
            konto=verbindung.konto,
            strom=STROM,
            von_vorn=von_vorn,
            zeit=zentrale.ablage.uhr().isoformat(),
        )
        verbindung.neu.set()
        sitzung = _Sitzung(app, leitung, verbindung, strom, ausweis)
        async with asyncio.TaskGroup() as gruppe:
            gruppe.create_task(sitzung.senden())
            gruppe.create_task(sitzung.empfangen())
            gruppe.create_task(sitzung.nachpruefen())
    finally:
        zentrale.trennen(verbindung)


class _Sitzung:
    def __init__(self, app: Any, leitung: _Leitung, verbindung: Verbindung, strom: Strom, ausweis: Identity):
        self.app, self.leitung, self.v, self.strom, self.ausweis = app, leitung, verbindung, strom, ausweis
        self.zentrale: Zentrale = app.zentrale

    async def senden(self) -> None:
        """Everything new for this person, then the changed parts of the view. Hidden events wake this task
        too, but then there is nothing to send: seekers get no message at all."""
        voll = True
        while True:
            await self.v.neu.wait()
            self.v.neu.clear()
            if self.v.beendet:
                raise _Ende
            # No await between reading messages, membership and view: all three show the same moment
            while liste := self.strom.ab(self.v.konto, self.v.nr, STAPEL):
                self.v.nr = liste[-1]["nr"]
                await self.leitung.senden("ereignisse", liste=liste)
            if not self.strom.dabei(self.v.konto):
                raise ApiError("nicht_dabei")
            sicht = self.strom.sicht(self.v.konto)
            felder = {k: w for k, w in sicht.items() if k not in self.v.gesehen or self.v.gesehen[k] != w}
            felder |= {k: None for k in self.v.gesehen if k not in sicht}
            self.v.gesehen = sicht
            if felder or voll:
                await self.leitung.senden("sicht", voll=voll, felder=felder)
                voll = False
            await self._chat()

    async def _chat(self) -> None:
        while self.v.chat_neu:
            self.v.chat_neu = False
            async with self.app.pool.connection() as conn:
                liste = await chat.lesen(conn, self.v.spiel, self.v.konto, self.v.chat)
            if liste:
                for n in liste:
                    self.v.chat[n["team"] or chat.ALLE] = n["stand"]
                self.v.chat_neu |= len(liste) == chat.STAPEL
                await self.leitung.senden("chat", liste=liste)

    async def empfangen(self) -> None:
        while True:
            try:
                n = await self.leitung.lesen(p.STILLE)
            except _Ungueltig as fehler:
                if fehler.aktion is None:
                    raise
                await self._quittung(fehler.aktion, "eingabe_ungueltig", endgueltig=True)
                continue
            match n:
                case p.Ping():
                    await self.leitung.senden("pong", zeit=self.zentrale.ablage.uhr().isoformat())
                case p.Token():
                    neu = await self.app.verifier.verify(n.token)
                    if neu.uid != self.ausweis.uid:
                        raise ApiError("anmeldung_ungueltig")
                    self.ausweis = neu
                case p.AktionSenden():
                    await self._aktion(n)
                case _:
                    raise ApiError("eingabe_ungueltig")

    async def _aktion(self, n: p.AktionSenden) -> None:
        # Never a limit in front of a call for help
        if n.was != "notfall_ausloesen" and not self.app.account_limiter.allow(self.ausweis.uid):
            return await self._quittung(str(n.id), "zu_viele_anfragen", endgueltig=False)
        if n.was not in p.AKTIONEN:
            return await self._quittung(str(n.id), "aktion_unbekannt", endgueltig=True)
        try:
            daten = p.AKTIONEN[n.was].model_validate(n.daten).model_dump()
        except ValidationError:
            return await self._quittung(str(n.id), "eingabe_ungueltig", endgueltig=True)
        if n.ort is not None and n.was not in p.MIT_ORT:
            return await self._quittung(str(n.id), "eingabe_ungueltig", endgueltig=True)
        # Chosen here, never by the phone
        if n.was == "team_anlegen":
            daten["team"] = str(uuid4())
        elif n.was == "spiel_starten":
            daten["zufall"] = secrets.randbits(53)
        jetzt = self.zentrale.ablage.uhr()
        if n.was == p.CHAT:
            return await self._nachricht(n, daten, p.geschehen_um(jetzt, n.zeit, n.gesendet))
        aktion = Aktion(
            art=n.was,
            zeit=p.geschehen_um(jetzt, n.zeit, n.gesendet),
            empfangen=jetzt,
            spieler=self.v.konto,
            daten=daten,
            ort=None if n.ort is None else n.ort.model_dump(exclude_none=True),
            id=n.id,
        )
        try:
            # Shielded: a phone that hangs up must not tear storing and telling the others apart
            await asyncio.shield(self.zentrale.ablage.ausfuehren(self.v.spiel, aktion, nur_mitglied=True))
        except Abgelehnt as grund:
            return await self._quittung(str(n.id), grund.code, endgueltig=True)
        except (psycopg.OperationalError, PoolTimeout):
            return await self._quittung(str(n.id), "nicht_verfuegbar", endgueltig=False)
        except Exception as fehler:
            log.error("action %s %s", n.was, describe(fehler))
            return await self._quittung(str(n.id), "serverfehler", endgueltig=False)
        await self._quittung(str(n.id))

    async def _nachricht(self, n: p.AktionSenden, daten: dict[str, Any], zeit: datetime) -> None:
        if not self.app.chatlimit.allow(self.v.konto):
            return await self._quittung(str(n.id), "zu_viele_anfragen", endgueltig=False)
        ablage, an_team = self.zentrale.ablage, daten["an"] == "team"
        try:
            await asyncio.shield(
                chat.senden(ablage, self.v.spiel, self.v.konto, n.id, daten["text"], zeit, team=an_team)
            )
        except (Abgelehnt, ApiError) as grund:
            return await self._quittung(str(n.id), grund.code)
        except (psycopg.OperationalError, PoolTimeout):
            return await self._quittung(str(n.id), "nicht_verfuegbar", endgueltig=False)
        except Exception as fehler:
            log.error("chat %s", describe(fehler))
            return await self._quittung(str(n.id), "serverfehler", endgueltig=False)
        self.zentrale.neue_nachricht(self.v.spiel)
        await self._quittung(str(n.id))

    async def _quittung(self, kennung: str, code: str | None = None, *, endgueltig: bool = True) -> None:
        grund = {} if code is None else {"fehler": code, "meldung": _text(code)}
        await self.leitung.senden("quittung", id=kennung, ok=code is None, endgueltig=endgueltig, **grund)

    async def nachpruefen(self) -> None:
        """The sign-in may expire, be revoked or the account be blocked while the connection lives."""
        while True:
            rest = self.ausweis.expires_at + LEEWAY - time.time()
            await asyncio.sleep(max(0.0, min(NACHPRUEFEN, rest)))
            if time.time() >= self.ausweis.expires_at + LEEWAY:
                raise ApiError("anmeldung_ungueltig")
            await self.app.verifier.still_valid(self.ausweis)
            await load_account(self.app.pool, self.ausweis.uid)
