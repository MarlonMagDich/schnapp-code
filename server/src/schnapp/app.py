"""Application factory; started by `python -m schnapp`."""

from __future__ import annotations

import asyncio
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx
import psycopg
from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from psycopg_pool import AsyncConnectionPool, PoolTimeout
from starlette.exceptions import HTTPException

from schnapp import chat
from schnapp.ablage import Ablage, takten
from schnapp.auth import Identities, Revocations, SigningKeys, TokenVerifier
from schnapp.bote import Bote
from schnapp.einladung import VERSUCHE_JE_MINUTE
from schnapp.einladung import router as invitation_router
from schnapp.errors import (
    ApiError,
    handle_api_error,
    handle_database_down,
    handle_http_error,
    handle_invalid_input,
    handle_refused,
)
from schnapp.foto import FOTO_PFAD, Fotos
from schnapp.foto import router as photo_router
from schnapp.health import router as health_router
from schnapp.hinweis import router as notice_router
from schnapp.karte.gebiet import Spielgebiet
from schnapp.karte.orte import Kartendaten, Overpass
from schnapp.karte.stil import Kartenstil
from schnapp.karte.suche import Ortssuche
from schnapp.karte.wege import SUCHEN_JE_MINUTE
from schnapp.karte.wege import router as map_router
from schnapp.konto import Loescher, nachholen
from schnapp.konto import router as account_router
from schnapp.limits import Gate, RateLimiter
from schnapp.live.flaechen import Flaechen
from schnapp.live.flaechen import router as question_router
from schnapp.live.verbindung import router as live_router
from schnapp.live.zentrale import Zentrale, wachen
from schnapp.loeschlink import Loeschlink
from schnapp.loeschlink import router as link_router
from schnapp.meldung import JE_MINUTE as MELDUNGEN_JE_MINUTE
from schnapp.meldung import router as report_router
from schnapp.mitteilungen import marken_ableiten
from schnapp.push import Push
from schnapp.push import router as push_router
from schnapp.reichweite.dienst import Motis
from schnapp.reichweite.runden import Runden
from schnapp.reichweite.wege import router as reach_router
from schnapp.seiten import router as pages_router
from schnapp.settings import Settings
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiele import ANLEGEN_JE_MINUTE
from schnapp.spiele import router as game_router
from schnapp.statistik import router as statistics_router
from schnapp.testspiel.betrieb import Testspiele
from schnapp.testspiel.wege import router as test_router


def create_app(
    settings: Settings | None = None, transport: httpx.AsyncBaseTransport | None = None
) -> FastAPI:
    """`transport` replaces all outgoing connections in tests."""
    settings = settings or Settings.from_env()

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        # open() does not wait: after a reboot the server may start before the database
        pool = AsyncConnectionPool(
            settings.database_url,
            min_size=1,
            max_size=settings.pool_size,
            timeout=5,
            open=False,
            check=AsyncConnectionPool.check_connection,
        )
        async with httpx.AsyncClient(timeout=5, transport=transport) as client:
            if settings.firebase_project and settings.firebase_service_account:
                app.state.verifier = TokenVerifier(
                    settings.firebase_project,
                    SigningKeys(client),
                    Revocations(client, settings.firebase_service_account),
                )
                app.state.push = Push(pool, client, settings.firebase_service_account, settings.push_off)
            await pool.open()
            app.state.pool = pool
            app.state.ablage = Ablage(pool, gebiet=Spielgebiet, karten_aus=settings.cards_off)
            app.state.flaechen = Flaechen()
            # Transitous asks for name, version and a way of contact
            kennung = f"{settings.user_agent.split('/')[0]}/{settings.version} (+{settings.public_url})"
            app.state.reichweiten = Runden(
                app.state.ablage,
                settings.timetable_url and Motis(client, settings.timetable_url, kennung),
            )
            app.state.ablage.fahrplan = app.state.reichweiten.sicht
            app.state.ablage.nach_runde += [app.state.reichweiten.vergessen, app.state.flaechen.vergessen]
            app.state.ortssuche = Ortssuche(client, settings.place_search_url, settings.user_agent)
            app.state.kartenstil = Kartenstil(
                client, settings.map_tiles_url, settings.map_glyphs_url, settings.user_agent
            )
            kartendaten = Kartendaten(
                pool,
                Overpass(client, settings.overpass_urls, settings.user_agent),
                app.state.ablage,
            )
            app.state.zentrale = Zentrale(app.state.ablage)
            app.state.fotos = Fotos(pool, settings.photo_dir)
            app.state.testspiele = Testspiele(
                app.state.ablage, app.state.fotos, app.state.flaechen, app.state.reichweiten
            )
            aufgaben = [
                asyncio.create_task(takten(app.state.ablage)),
                asyncio.create_task(wachen(app.state.zentrale)),
                asyncio.create_task(kartendaten.laufen()),
                asyncio.create_task(app.state.fotos.laufen()),
                asyncio.create_task(app.state.testspiele.laufen()),
            ]
            if app.state.push is not None:
                marken_ableiten(settings.firebase_service_account["private_key"])
                app.state.bote = Bote(app.state.ablage, app.state.push)
                identities = Identities(client, settings.firebase_service_account)
                app.state.loeschlink = Loeschlink(pool, identities, settings.firebase_service_account)
                app.state.loescher = Loescher(
                    pool,
                    app.state.zentrale,
                    app.state.push,
                    identities,
                    app.state.verifier,
                    app.state.fotos,
                )
                aufgaben.append(asyncio.create_task(nachholen(app.state.loescher, app.state.loeschlink)))
            try:
                yield
            finally:
                for aufgabe in aufgaben:
                    aufgabe.cancel()
                await asyncio.gather(*aufgaben, return_exceptions=True)
                if app.state.bote is not None:
                    await app.state.bote.schliessen()
                await pool.close()

    # No public API description: the only client is our own app.
    app = FastAPI(title="Schnapp", docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    app.state.settings = settings
    app.state.verifier = None  # stays None until Firebase is configured: nobody can sign in
    app.state.push = None
    app.state.bote = None
    app.state.loeschlink = None
    app.state.account_limiter = RateLimiter(settings.rate_per_account)
    app.state.suchlimit = RateLimiter(SUCHEN_JE_MINUTE)
    app.state.einladungslimit = RateLimiter(VERSUCHE_JE_MINUTE)
    app.state.chatlimit = RateLimiter(chat.JE_MINUTE)
    app.state.meldelimit = RateLimiter(MELDUNGEN_JE_MINUTE)
    app.state.anlegelimit = RateLimiter(ANLEGEN_JE_MINUTE)
    app.add_exception_handler(ApiError, handle_api_error)
    app.add_exception_handler(Abgelehnt, handle_refused)
    app.add_exception_handler(HTTPException, handle_http_error)
    app.add_exception_handler(RequestValidationError, handle_invalid_input)
    app.add_exception_handler(psycopg.OperationalError, handle_database_down)
    app.add_exception_handler(PoolTimeout, handle_database_down)
    app.add_middleware(
        Gate,
        limiter=RateLimiter(settings.rate_per_address),
        max_body=settings.max_body_bytes,
        streamed=FOTO_PFAD,
    )

    app.include_router(health_router)
    app.include_router(live_router)
    app.include_router(question_router)
    app.include_router(reach_router)
    app.include_router(photo_router)
    app.include_router(push_router)
    app.include_router(account_router)
    app.include_router(map_router)
    app.include_router(test_router)
    app.include_router(game_router)
    app.include_router(statistics_router)
    app.include_router(invitation_router)
    app.include_router(report_router)
    app.include_router(link_router)
    app.include_router(notice_router)
    app.include_router(pages_router)

    return app
