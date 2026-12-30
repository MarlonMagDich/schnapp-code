"""/healthz: database, version, disk. Public, therefore without numbers or error texts."""

from __future__ import annotations

import logging
import shutil

import psycopg
from fastapi import APIRouter, Request
from psycopg_pool import PoolTimeout
from starlette.responses import JSONResponse

router = APIRouter()
log = logging.getLogger("schnapp.health")


@router.get("/healthz")
async def healthz(request: Request) -> JSONResponse:
    state = request.app.state
    try:
        async with state.pool.connection(timeout=3) as conn:
            await conn.execute("SELECT 1 FROM accounts LIMIT 1")
            # Not at once: nobody shall be able to tell from it that they have just been reported
            cursor = await conn.execute(
                "SELECT EXISTS (SELECT 1 FROM reports WHERE handled_at IS NULL"
                " AND created_at < now() - interval '15 minutes')"
            )
            offen = (await cursor.fetchone())[0]
        database = True
    except (psycopg.Error, PoolTimeout) as error:
        log.warning("database check failed: %s", type(error).__name__)
        database = offen = False
    try:
        free_mb = shutil.disk_usage(state.settings.photo_dir).free // 1024**2
    except OSError:
        free_mb = 0
    disk = free_mb >= state.settings.min_free_disk_mb
    # Little disk space is a warning: the running game is still served
    status = "ok" if database and disk else "warnung" if database else "fehler"
    return JSONResponse(
        {
            "status": status,
            "datenbank": "ok" if database else "fehler",
            "speicher": "ok" if disk else "knapp",
            "aufgaben": "offen" if offen else "keine",  # reports for the admin, see `waechter.sh`
            "version": state.settings.version,
        },
        200 if database else 503,
        {"Cache-Control": "no-store"},
    )
