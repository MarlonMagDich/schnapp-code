"""`POST /v1/testspiel`: a running game with simulated players, with one request."""

from __future__ import annotations

from fastapi import APIRouter, Request
from pydantic import BaseModel, ConfigDict

from schnapp.deps import CurrentAccount
from schnapp.errors import ApiError
from schnapp.hinweis import pruefe_bestaetigt
from schnapp.karte import gebiet
from schnapp.live.protokoll import Ort
from schnapp.spiele import zeitzone
from schnapp.testspiel.betrieb import FAKTOR, RADIUS_M, Rolle

router = APIRouter()

BEISPIEL = ("Leipzig", Ort(lat=51.3406, lon=12.3747, genauigkeit_m=5))  # flat, many places, no large water


class NeuesTestspiel(BaseModel):
    """`ort`: where the person is; without it the example place."""

    model_config = ConfigDict(extra="forbid")

    rolle: Rolle
    ort: Ort | None = None


@router.post("/v1/testspiel")
async def anlegen(request: Request, konto: CurrentAccount, neu: NeuesTestspiel) -> dict:
    app = request.app.state
    if not app.anlegelimit.allow(str(konto.id)):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
    async with app.pool.connection() as conn:
        await pruefe_bestaetigt(conn, konto.id)
    name, ort = BEISPIEL if neu.ort is None else (None, neu.ort)
    kreis = gebiet.PerUmkreis(art="umkreis", mitte=(ort.lon, ort.lat), radius_m=RADIUS_M, name=name)
    area = await gebiet.bauen(kreis, app.ortssuche)
    # The whole game takes place on the map, the start is exactly where the finger was
    start = {"lat": ort.lat, "lon": ort.lon, "genauigkeit_m": 5}
    spiel = await app.testspiele.anlegen(konto.id, neu.rolle, area, zeitzone(area), start)
    return {"spiel": str(spiel), "takt": FAKTOR}
