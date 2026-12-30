"""The phone lets the timetables be read before it asks: that may take a while, and the live connection must
stay free for everything else, above all for an emergency."""

from __future__ import annotations

from uuid import UUID

from fastapi import APIRouter, Request

from schnapp.deps import CurrentAccount

router = APIRouter()


@router.post("/v1/spiele/{spiel}/reichweite")
async def bereitstellen(request: Request, konto: CurrentAccount, spiel: UUID) -> dict:
    """After it `frage_stellen` with „reichweite“ is answered at once. Refused with the reason and free of
    charge if it is not possible."""
    await request.app.state.reichweiten.bereitstellen(spiel, str(konto.id))
    return {"bereit": True}
