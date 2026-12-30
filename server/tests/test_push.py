import asyncio
import json
import time
import uuid
from types import SimpleNamespace

import pytest
from livehilfe import konto_anlegen
from test_api import bearer, client, firebase, settings  # noqa: F401  (fixtures)

from schnapp import push
from schnapp.live.sichtbar import EREIGNISSE

SPIEL = uuid.uuid4()


@pytest.fixture
def konten(client, firebase, database):  # noqa: F811
    firebase.pushes.clear()
    firebase.users["u2"] = {"localId": "u2", "validSince": "0"}
    return {uid: konto_anlegen(database, uid) for uid in ("u1", "u2")}


@pytest.fixture
def dienst(client):  # noqa: F811
    return client._transport.app.state.push


async def melden(client, firebase, uid, fid, system="android"):  # noqa: F811
    kopf = bearer(firebase.token(sub=uid))
    return (await client.put("/v1/geraet", json={"fid": fid, "system": system}, headers=kopf)).status_code


async def test_devices_of_the_right_people(client, firebase, konten, dienst):  # noqa: F811
    assert await melden(client, firebase, "u1", "t1") == 204
    assert await melden(client, firebase, "u1", "t2", "ios") == 204
    assert await melden(client, firebase, "u2", "t3") == 204
    assert await dienst.senden([konten["u1"]], "neues", SPIEL) == 2
    assert {p["message"]["fid"] for p in firebase.pushes} == {"t1", "t2"}
    # Somebody else signs in on the same phone
    assert await melden(client, firebase, "u2", "t1") == 204
    assert await dienst.senden([konten["u1"]], "neues", SPIEL) == 1
    # Signing off: only the own phone
    for uid, uebrig in (("u1", 2), ("u2", 1)):
        kopf = bearer(firebase.token(sub=uid))
        antwort = await client.post("/v1/geraet/abmelden", json={"fid": "t3"}, headers=kopf)
        assert antwort.status_code == 204
        assert await dienst.senden([konten["u2"]], "neues", SPIEL) == uebrig


async def test_only_the_newest_devices_stay(client, firebase, konten, dienst):  # noqa: F811
    for n in range(push.JE_KONTO + 2):
        await melden(client, firebase, "u1", f"n{n}")
    await dienst.senden([konten["u1"]], "neues", SPIEL)
    assert {p["message"]["fid"] for p in firebase.pushes} == {f"n{n}" for n in range(2, push.JE_KONTO + 2)}


@pytest.mark.parametrize(
    "inhalt",
    [{}, {"fid": "", "system": "ios"}, {"fid": "a b", "system": "ios"}, {"fid": "a", "system": "x"}],
)
async def test_wrong_input(client, firebase, konten, inhalt):  # noqa: F811
    antwort = await client.put("/v1/geraet", json=inhalt, headers=bearer(firebase.token()))
    assert antwort.status_code == 422
    assert (await client.put("/v1/geraet", json=inhalt)).status_code == 401


async def test_google_refuses(client, firebase, konten, dienst, caplog, monkeypatch):  # noqa: F811
    async def sofort(_):
        pass

    monkeypatch.setattr(push.asyncio, "sleep", sofort)
    await melden(client, firebase, "u1", "geheimfid")
    for status, erfolg, versuche in (([400], 0, 1), ([503], 1, 2), ([500, 500], 0, 2), ([429], 1, 2)):
        firebase.pushes.clear()
        firebase.push_status = status
        assert await dienst.senden([konten["u1"]], "neues", SPIEL) == erfolg
        assert len(firebase.pushes) == versuche
    firebase.down = True
    try:
        assert await dienst.senden([konten["u1"]], "neues", SPIEL) == 0
    finally:
        firebase.down = False
    firebase.push_status = [404]  # app removed: the device is forgotten
    assert await dienst.senden([konten["u1"]], "neues", SPIEL) == 0
    firebase.pushes.clear()
    assert await dienst.senden([konten["u1"]], "neues", SPIEL) == 0 and not firebase.pushes
    assert "geheimfid" not in caplog.text


def pausen_ersetzen(monkeypatch, sleep):
    """Only in `push`: the database pool sleeps as well."""
    monkeypatch.setattr(push, "asyncio", SimpleNamespace(**vars(asyncio) | {"sleep": sleep}))


@pytest.mark.parametrize("wechsel", ["abgemeldet", "anderes_konto", "hin_und_zurueck", "nur_gemeldet"])
@pytest.mark.parametrize("wartet", ["platz", "wiederholung"])
async def test_waiting_message_belongs_to_one_registration(
    client,  # noqa: F811
    firebase,  # noqa: F811
    konten,
    dienst,
    monkeypatch,
    wechsel,
    wartet,
):
    """The phone changes while its message waits for a free place or for the second attempt."""
    erreicht, weiter = asyncio.Event(), asyncio.Event()

    async def anhalten(*_):
        erreicht.set()
        await weiter.wait()

    await melden(client, firebase, "u1", "w1")
    if wartet == "platz":
        monkeypatch.setattr(dienst._platz, "acquire", anhalten)
    else:
        firebase.push_status = [503]
        pausen_ersetzen(monkeypatch, anhalten)
    sendet = asyncio.create_task(dienst.senden([konten["u1"]], "notfall", SPIEL))
    await asyncio.wait_for(erreicht.wait(), 5)
    firebase.pushes.clear()
    if wechsel == "abgemeldet":
        kopf = bearer(firebase.token(sub="u1"))
        await client.post("/v1/geraet/abmelden", json={"fid": "w1"}, headers=kopf)
    elif wechsel != "nur_gemeldet":
        await melden(client, firebase, "u2", "w1")
    if wechsel in ("hin_und_zurueck", "nur_gemeldet"):
        await melden(client, firebase, "u1", "w1")
    weiter.set()
    erwartet = 1 if wechsel == "nur_gemeldet" else 0
    assert await asyncio.wait_for(sendet, 5) == erwartet == len(firebase.pushes)


@pytest.mark.parametrize("wechsel", ["abgemeldet", "anderes_konto"])
async def test_no_change_before_transmission(client, firebase, konten, dienst, monkeypatch, wechsel):  # noqa: F811
    """The change is only confirmed once the checked message has left; nothing leaves after it."""
    erreicht, weiter, ablauf, post = asyncio.Event(), asyncio.Event(), [], dienst._client.post

    async def warten(url, **mehr):
        if url == dienst._url:  # valid, but the connection is not free yet
            erreicht.set()
            await weiter.wait()
            ablauf.append("gesendet")
        return await post(url, **mehr)

    async def wechseln():
        if wechsel == "abgemeldet":
            kopf = bearer(firebase.token(sub="u1"))
            antwort = await client.post("/v1/geraet/abmelden", json={"fid": "z1"}, headers=kopf)
            assert antwort.status_code == 204
        else:
            assert await melden(client, firebase, "u2", "z1") == 204
        ablauf.append("gewechselt")

    await melden(client, firebase, "u1", "z1")
    monkeypatch.setattr(dienst._client, "post", warten)
    sendet = asyncio.create_task(dienst.senden([konten["u1"]], "notfall", SPIEL))
    await asyncio.wait_for(erreicht.wait(), 5)
    aendert = asyncio.create_task(wechseln())
    await asyncio.sleep(0.3)
    assert ablauf == []
    weiter.set()
    assert await asyncio.wait_for(sendet, 5) == 1
    await asyncio.wait_for(aendert, 5)
    assert ablauf == ["gesendet", "gewechselt"]
    assert await dienst.senden([konten["u1"]], "notfall", SPIEL) == 0 and len(firebase.pushes) == 1


async def test_hanging_transmission_does_not_block_signing_off(client, firebase, konten, dienst, monkeypatch):  # noqa: F811
    post = dienst._client.post

    async def haengen(url, **mehr):
        return await (asyncio.Event().wait() if url == dienst._url else post(url, **mehr))

    await melden(client, firebase, "u1", "l1")
    monkeypatch.setattr(dienst._client, "post", haengen)
    monkeypatch.setattr(push, "SENDEFRIST", 0.05)
    sendet = asyncio.create_task(dienst.senden([konten["u1"]], "neues", SPIEL))
    await asyncio.sleep(0.02)
    kopf = bearer(firebase.token(sub="u1"))
    antwort = client.post("/v1/geraet/abmelden", json={"fid": "l1"}, headers=kopf)
    assert (await asyncio.wait_for(antwort, 3)).status_code == 204
    assert await asyncio.wait_for(sendet, 5) == 0


@pytest.mark.parametrize("wartet", ["platz", "wiederholung"])
async def test_expired_message_is_not_sent(client, firebase, konten, dienst, monkeypatch, wartet):  # noqa: F811
    jetzt = time.time()
    monkeypatch.setattr(push, "time", SimpleNamespace(time=lambda: jetzt))

    async def ablaufen(*_):
        nonlocal jetzt
        jetzt += push.HALTBAR

    await melden(client, firebase, "u1", "x1")
    if wartet == "platz":
        monkeypatch.setattr(dienst._platz, "acquire", ablaufen)
    else:
        firebase.push_status = [503]
        pausen_ersetzen(monkeypatch, ablaufen)
    assert await dienst.senden([konten["u1"]], "notfall", SPIEL) == 0
    assert len(firebase.pushes) == (0 if wartet == "platz" else 1)


async def test_connection_wait_ends_in_time(client, firebase, konten, dienst, monkeypatch):  # noqa: F811
    beginn = jetzt = int(time.time())
    monkeypatch.setattr(push, "time", SimpleNamespace(time=lambda: jetzt))
    post, versuche = dienst._client.post, []

    async def warten(url, **mehr):
        nonlocal jetzt
        if url == dienst._url:
            versuche.append(mehr["json"]["message"]["android"]["ttl"])
            try:
                await asyncio.sleep(2)
            finally:
                jetzt = beginn + push.HALTBAR
        return await post(url, **mehr)

    async def fast_abgelaufen(*_):
        nonlocal jetzt
        jetzt = beginn + push.HALTBAR - 0.1

    await melden(client, firebase, "u1", "v1")
    monkeypatch.setattr(dienst._client, "post", warten)
    monkeypatch.setattr(dienst._platz, "acquire", fast_abgelaufen)
    assert await dienst.senden([konten["u1"]], "notfall", SPIEL) == 0
    assert versuche == ["0s"] and not firebase.pushes


@pytest.mark.parametrize("wechsel", ["abgemeldet", "anderes_konto"])
async def test_change_goes_before_queued(client, firebase, konten, dienst, monkeypatch, wechsel):  # noqa: F811
    """Firebase hangs and several messages wait for the same phone: only the one under way is waited for."""
    erreicht, weiter, post, versuche = asyncio.Event(), asyncio.Event(), dienst._client.post, []

    async def haengen(url, **mehr):
        if url == dienst._url:
            versuche.append(url)
            erreicht.set()
            await weiter.wait()
        return await post(url, **mehr)

    await melden(client, firebase, "u1", "q1")
    monkeypatch.setattr(dienst._client, "post", haengen)
    senden = [asyncio.create_task(dienst.senden([konten["u1"]], "neues", SPIEL)) for _ in range(5)]
    await asyncio.wait_for(erreicht.wait(), 5)
    await asyncio.sleep(0.2)  # the others queue at the phone
    if wechsel == "abgemeldet":
        kopf = bearer(firebase.token(sub="u1"))
        anfrage = client.post("/v1/geraet/abmelden", json={"fid": "q1"}, headers=kopf)
    else:
        anfrage = melden(client, firebase, "u2", "q1")
    aendert = asyncio.create_task(anfrage)
    await asyncio.sleep(0.3)
    assert not aendert.done()
    weiter.set()
    await asyncio.wait_for(aendert, 5)
    assert sum(await asyncio.wait_for(asyncio.gather(*senden), 5)) == 1 == len(versuche)


async def test_both_systems_drop_it_at_the_same_moment(client, firebase, konten, dienst, monkeypatch):  # noqa: F811
    jetzt = int(time.time())
    monkeypatch.setattr(push, "time", SimpleNamespace(time=lambda: jetzt))

    async def spaeter(_):
        nonlocal jetzt
        jetzt += 60

    pausen_ersetzen(monkeypatch, spaeter)
    bis = int(jetzt) + push.HALTBAR
    await melden(client, firebase, "u1", "h1")
    firebase.push_status = [503]
    assert await dienst.senden([konten["u1"]], "notfall", SPIEL) == 1
    erste, zweite = (p["message"] for p in firebase.pushes)
    assert erste["android"]["ttl"] == "3590s" and zweite["android"]["ttl"] == "3530s"
    for m in (erste, zweite):
        assert m["apns"]["headers"]["apns-expiration"] == str(bis)


def test_nothing_but_a_fixed_text_and_the_game():
    """Everything a message contains: nothing in it depends on what happens in the game."""
    for art, m in push.MITTEILUNGEN.items():
        n = push.nachricht("t", art, SPIEL, int(time.time()) + push.HALTBAR)["message"]
        assert set(n) == {"fid", "notification", "data", "android", "apns"}
        assert n["notification"] == {"title": m.titel, "body": m.text}
        assert n["data"] == {"art": art, "spiel": str(SPIEL)}
        text = json.dumps(n, ensure_ascii=False).lower()
        for wort in ("lat", "lon", "meter", "zone", "mitte", "versteck", "haltestelle", *EREIGNISSE):
            assert wort not in text.replace("notfall", "")
