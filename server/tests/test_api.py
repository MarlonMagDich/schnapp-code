import logging
from contextlib import asynccontextmanager
from dataclasses import replace

import httpx
import psycopg
import pytest
from firebase import FakeFirebase

from schnapp.app import create_app
from schnapp.settings import Settings


@pytest.fixture(scope="module")
def firebase():
    return FakeFirebase()


@pytest.fixture
def settings(database, tmp_path, firebase):
    return Settings(
        database_url=database,
        photo_dir=tmp_path,
        firebase_project=firebase.account["project_id"],
        firebase_service_account=firebase.account,
        pool_size=2,
    )


@asynccontextmanager
async def serve(settings, firebase):
    app = create_app(settings, firebase.transport)
    async with (
        app.router.lifespan_context(app),
        httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as c,
    ):
        yield c


@pytest.fixture
async def client(settings, firebase):
    async with serve(settings, firebase) as c:
        yield c


def bearer(token):
    return {"Authorization": f"Bearer {token}"}


async def test_account_needs_sign_in(client, firebase):
    for headers in ({}, {"Authorization": "Basic x"}, bearer("")):
        answer = await client.get("/v1/konto", headers=headers)
        assert (answer.status_code, answer.json()["fehler"]) == (401, "anmeldung_fehlt")
    answer = await client.get("/v1/konto", headers=bearer(firebase.token(aud="x")))
    assert (answer.status_code, answer.json()["fehler"]) == (401, "anmeldung_ungueltig")


async def test_account(client, firebase, database):
    headers = bearer(firebase.token())
    assert (await client.get("/v1/konto", headers=headers)).json()["fehler"] == "konto_fehlt"
    with psycopg.connect(database, autocommit=True) as c:
        c.execute("INSERT INTO accounts (firebase_uid, display_name) VALUES ('u1', 'Mia')")
        assert (await client.get("/v1/konto", headers=headers)).json()["name"] == "Mia"
        c.execute("UPDATE accounts SET blocked_at = now()")
    answer = await client.get("/v1/konto", headers=headers)
    assert (answer.status_code, answer.json()["fehler"]) == (403, "konto_gesperrt")


async def test_without_firebase_nobody_gets_in(settings, firebase):
    nobody = replace(settings, firebase_project=None, firebase_service_account=None)
    async with serve(nobody, firebase) as c:
        assert (await c.get("/v1/konto", headers=bearer(firebase.token()))).status_code == 503


async def test_health(client):
    answer = await client.get("/healthz")
    assert answer.status_code == 200
    assert answer.json() == {
        "status": "ok",
        "datenbank": "ok",
        "speicher": "ok",
        "aufgaben": "keine",
        "version": "dev",
    }


async def test_health_without_database(settings, firebase):
    broken = replace(settings, database_url="postgresql://x:geheim@127.0.0.1:1/x")
    async with serve(broken, firebase) as c:
        answer = await c.get("/healthz")
    assert (answer.status_code, answer.json()["datenbank"]) == (503, "fehler")
    assert "geheim" not in answer.text


async def test_health_with_little_disk(settings, firebase):
    async with serve(replace(settings, min_free_disk_mb=10**9), firebase) as c:
        answer = await c.get("/healthz")
    assert (answer.status_code, answer.json()["status"]) == (200, "warnung")


async def test_rate_per_address(settings, firebase):
    async with serve(replace(settings, rate_per_address=2), firebase) as c:

        async def status(address):
            headers = {"CF-Connecting-IP": address} if address else {}
            return (await c.get("/v1/konto", headers=headers)).status_code

        assert [await status("192.0.2.1") for _ in range(3)] == [401, 401, 429]
        assert await status("192.0.2.2") == 401
        # one IPv6 connection cannot help itself with its many addresses
        assert [await status(f"2001:db8::{n}") for n in (1, 2, 3)] == [401, 401, 429]
        assert [await status(None) for _ in range(4)] == [401] * 4


async def test_rate_per_account(settings, firebase):
    async with serve(replace(settings, rate_per_account=2), firebase) as c:
        headers = bearer(firebase.token())
        answers = [(await c.get("/v1/konto", headers=headers)) for _ in range(3)]
    assert [a.status_code for a in answers] == [404, 404, 429]
    assert answers[2].headers["retry-after"] == "10"


@pytest.fixture
async def echo(settings, firebase):
    """The real application with two extra routes: one takes a body, one fails."""
    app = create_app(replace(settings, max_body_bytes=100), firebase.transport)

    @app.post("/echo/{code}")
    async def take(code: str, body: dict) -> int:
        return len(body)

    @app.get("/kaputt/{code}")
    async def broken(code: str) -> None:
        raise ValueError(f"Standort 52.5, 13.4 von Mia, {code}")

    async with (
        app.router.lifespan_context(app),
        httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as c,
    ):
        yield c


async def test_body_limit(echo):
    assert (await echo.post("/echo/x", json={"a": 1})).json() == 1
    assert (await echo.post("/echo/x", json={"a": "x" * 100})).status_code == 413

    async def chunks():  # no Content-Length
        for _ in range(30):
            yield b"12345"

    answer = await echo.post("/echo/x", content=chunks())
    assert (answer.status_code, answer.json()["fehler"]) == (413, "zu_gross")


async def test_errors_and_logs_reveal_nothing(echo, firebase, caplog):
    caplog.set_level(logging.DEBUG)
    token = firebase.token()
    failed = await echo.get(
        "/kaputt/geheimcode?ort=52.5", headers=bearer(token) | {"CF-Connecting-IP": "192.0.2.7"}
    )
    assert (failed.status_code, failed.json()["fehler"]) == (500, "serverfehler")
    invalid = await echo.post("/echo/geheimcode", json=["Mia"])
    assert (invalid.status_code, invalid.json()["fehler"]) == (422, "eingabe_ungueltig")
    missing = await echo.get("/gibt/es/nicht")
    assert (missing.status_code, missing.json()["fehler"]) == (404, "nicht_gefunden")
    ours = "\n".join(r.getMessage() for r in caplog.records if r.name.startswith("schnapp"))
    assert "GET /kaputt/{code} 500" in ours and "ValueError at" in ours
    for secret in ("geheimcode", "52.5", "Mia", token, "192.0.2.7", "gibt"):
        assert secret not in ours + failed.text + invalid.text
    assert all(r.exc_info is None for r in caplog.records)


async def test_nothing_is_cached(client):
    assert (await client.get("/v1/konto")).headers["cache-control"] == "no-store"


async def test_old_app_is_asked_to_update(client, firebase, monkeypatch):
    monkeypatch.setattr("schnapp.deps.AELTESTES", 3)
    for nummer, status in (("2", 426), ("x", 426), ("", 426), ("3", 404), (None, 404)):
        kopf = bearer(firebase.token()) | ({} if nummer is None else {"schnapp-protokoll": nummer})
        answer = await client.get("/v1/konto", headers=kopf)
        assert answer.status_code == status
        if status == 426:
            assert answer.json()["fehler"] == "app_veraltet"
            assert answer.json()["meldung"].startswith("Bitte aktualisieren")
