"""From the message of a phone to an action of the engine: one way in for real and simulated players."""

from __future__ import annotations

import secrets
from typing import Any
from uuid import uuid4

from pydantic import ValidationError

from schnapp.live import protokoll as p
from schnapp.spiel.kern import Aktion
from schnapp.spiel.uhr import Takt, Uhr


class Unzulaessig(Exception):
    """No phone may send this; `code` is the error for its receipt."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


def lesen(n: p.AktionSenden) -> dict[str, Any]:
    """The checked `daten` of an action."""
    if n.was not in p.AKTIONEN:
        raise Unzulaessig("aktion_unbekannt")
    try:
        daten = p.AKTIONEN[n.was].model_validate(n.daten).model_dump()
    except ValidationError:
        raise Unzulaessig("eingabe_ungueltig") from None
    if n.ort is not None and n.was not in p.MIT_ORT:
        raise Unzulaessig("eingabe_ungueltig")
    # Chosen here, never by the phone
    if n.was == "team_anlegen":
        daten["team"] = str(uuid4())
    elif n.was == "spiel_starten":
        daten["zufall"] = secrets.randbits(53)
    return daten


def aktion(n: p.AktionSenden, daten: dict[str, Any], konto: str, uhr: Uhr, takt: Takt) -> Aktion:
    """All moments by the clock of the game: in a test game a minute on the way counts as many."""
    jetzt = uhr()
    return Aktion(
        art=n.was,
        zeit=takt.um(p.geschehen_um(jetzt, n.zeit, n.gesendet)),
        empfangen=takt.um(jetzt),
        spieler=konto,
        daten=daten,
        ort=None if n.ort is None else n.ort.model_dump(exclude_none=True),
        id=n.id,
    )
