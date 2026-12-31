"""The declared restrictions of the Firebase app keys (FE-15) and their comparison with the real ones."""

from __future__ import annotations

import copy
import importlib.util
from pathlib import Path

import httpx
import pytest

DATEI = Path(__file__).resolve().parents[2] / "betrieb/firebase_schluessel.py"
_spec = importlib.util.spec_from_file_location("firebase_schluessel", DATEI)
fs = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(fs)


def _netz(stand: dict) -> httpx.Client:
    def antwort(anfrage: httpx.Request) -> httpx.Response:
        return httpx.Response(200, json={"restrictions": stand[anfrage.url.path.rpartition("/")[2]]})

    return httpx.Client(transport=httpx.MockTransport(antwort))


def test_every_key_is_bound_and_limited_to_free_apis():
    erlaubt = {f"{n}.googleapis.com" for n in (*fs.SIGN_IN, *fs.PUSH)}
    for soll in fs.SOLL.values():
        bindung = next(v for k, v in soll.items() if k.endswith("KeyRestrictions"))
        assert all(bindung.values())
        assert soll["apiTargets"]
        assert {z["service"] for z in soll["apiTargets"]} <= erlaubt


def test_order_does_not_matter():
    stand = copy.deepcopy(fs.SOLL)
    for soll in stand.values():
        soll["apiTargets"].reverse()
    assert fs.pruefen(_netz(stand))


@pytest.mark.parametrize("uid", list(fs.SOLL))
def test_missing_binding_or_further_api_is_reported(uid):
    offen = copy.deepcopy(fs.SOLL)
    offen[uid] = {k: ({} if k.endswith("KeyRestrictions") else v) for k, v in offen[uid].items()}
    assert not fs.pruefen(_netz(offen))
    mehr = copy.deepcopy(fs.SOLL)
    mehr[uid]["apiTargets"].append({"service": "firebasevertexai.googleapis.com"})
    assert not fs.pruefen(_netz(mehr))
