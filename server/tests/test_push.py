import asyncio
import json
import time
import uuid
from types import SimpleNamespace

import pytest
from livehilfe import konto_anlegen
from test_api import bearer, client, firebase, settings  # noqa: F401  (fixtures)

from schnapp import push
from schnapp.mitteilungen import ARTEN, THEMEN
from schnapp.settings import Settings, SettingsError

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
    assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 2
    assert {p["message"]["fid"] for p in firebase.pushes} == {"t1", "t2"}
    # Somebody else signs in on the same phone
    assert await melden(client, firebase, "u2", "t1") == 204
    assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 1
    # Signing off: only the own phone
    for uid, uebrig in (("u1", 2), ("u2", 1)):
        kopf = bearer(firebase.token(sub=uid))
        antwort = await client.post("/v1/geraet/abmelden", json={"fid": "t3"}, headers=kopf)
        assert antwort.status_code == 204
        assert await dienst.senden([konten["u2"]], "pause", SPIEL) == uebrig


async def test_only_the_newest_devices_stay(client, firebase, konten, dienst):  # noqa: F811
    for n in range(push.JE_KONTO + 2):
        await melden(client, firebase, "u1", f"n{n}")
    await dienst.senden([konten["u1"]], "pause", SPIEL)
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
        assert await dienst.senden([konten["u1"]], "pause", SPIEL) == erfolg
        assert len(firebase.pushes) == versuche
    firebase.down = True
    try:
        assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 0
    finally:
        firebase.down = False
    firebase.push_status = [404]  # app removed: the device is forgotten
    assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 0
    firebase.pushes.clear()
    assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 0 and not firebase.pushes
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
    sendet = asyncio.create_task(dienst.senden([konten["u1"]], "pause", SPIEL))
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
    senden = [asyncio.create_task(dienst.senden([konten["u1"]], "pause", SPIEL)) for _ in range(5)]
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
    await melden(client, firebase, "u1", "h2", "ios")
    monkeypatch.setattr(push, "GLEICHZEITIG", 1)
    firebase.push_status = [503, 503]
    assert await dienst.senden([konten["u1"]], "notfall", SPIEL) == 2
    android = [p["message"]["android"]["ttl"] for p in firebase.pushes if p["message"]["fid"] == "h1"]
    apple = [p["message"]["apns"]["headers"] for p in firebase.pushes if p["message"]["fid"] == "h2"]
    assert android[0] == "3590s" and int(android[1][:-1]) < 3590
    assert [k["apns-expiration"] for k in apple] == [str(bis)] * 2


def handy(system="android", **mehr):
    return push.Handy("t", uuid.uuid4(), system, **mehr)


ZAHLEN = {str(n) for n in THEMEN.values()}


@pytest.mark.parametrize("art", ARTEN)
def test_nothing_but_a_fixed_text_and_the_game(art):
    """Everything a message contains: nothing in it depends on what happens in the game."""
    a, bis = ARTEN[art], int(time.time()) + push.HALTBAR
    fest = {"spiel": str(SPIEL), "art": art, "nr": str(THEMEN[a.thema]), "schalter": a.schalter}
    fest |= {"aktion": a.aktion, "weg": "1,2"}
    alarm = {"alarm": "1"} if art == "notfall" else {}
    n = push.nachricht(handy(), art, SPIEL, bis, {"antwort", "frage"}, leise=True)["message"]
    assert set(n) == {"fid", "data", "android"} and set(n["android"]) == {"priority", "ttl"}
    assert n["data"] == fest | {"titel": a.titel, "text": a.text, "leise": "1"} | alarm
    n = push.nachricht(handy("ios"), art, SPIEL, bis, {"antwort", "frage"}, leise=True)["message"]
    assert set(n) == {"fid", "data", "apns"} and n["data"] == fest
    assert set(n["apns"]) == {"headers", "payload"} and set(n["apns"]["payload"]) == {"aps"}
    aps = n["apns"]["payload"]["aps"]
    assert aps.pop("alert") == {"title": a.titel, "body": a.text}
    assert aps.pop("interruption-level") in ("active", "time-sensitive")
    assert aps == {
        "content-available": 1,
        "category": a.aktion,
        "thread-id": str(SPIEL),
        "sound": "notfall.wav" if art == "notfall" else "stille.wav",
    }
    assert n["apns"]["headers"]["apns-collapse-id"] in ZAHLEN


@pytest.mark.parametrize("system", ["android", "ios"])
def test_tidying_up_shows_nothing(system):
    n = push.nachricht(handy(system), None, SPIEL, int(time.time()) + push.HALTBAR, ["zone"])["message"]
    assert n["data"] == {"spiel": str(SPIEL), "weg": "4"}
    assert "alert" not in json.dumps(n) and "sound" not in json.dumps(n)


def test_sound_of_an_iphone():
    klang = lambda art, leise=False, **mehr: handy("ios", **mehr).klang(ARTEN[art], leise)  # noqa: E731
    assert klang("frage") == "frage.wav" and klang("zone_verlassen") == "zoneVerlassen.wav"
    assert klang("frage", leise=True) == "stille.wav" == klang("frage", ton=False)
    assert klang("frage", leise=True, vibration=False) is None
    assert klang("notfall", leise=True, ton=False, vibration=False) == "notfall.wav"
    assert klang("notfall_vorbei", leise=True) == "stille.wav"  # the alarm is over, the hiding place is not


async def test_switched_off_on_the_phone(client, firebase, konten, dienst):  # noqa: F811
    kopf = bearer(firebase.token(sub="u1"))
    koerper = {"fid": "s1", "system": "ios", "aus": ["chat", "notfall", "gibt_es_nicht"], "ton": False}
    assert (await client.put("/v1/geraet", json=koerper, headers=kopf)).status_code == 204
    await melden(client, firebase, "u2", "s2")
    beide = list(konten.values())
    assert await dienst.senden(beide, "chat_alle", SPIEL) == 1
    assert firebase.pushes.pop()["message"]["fid"] == "s2"
    # Out of date is out of date, whatever is switched off; the emergency never is
    assert await dienst.senden([konten["u1"]], "chat_alle", SPIEL, ["zone"]) == 1
    assert firebase.pushes.pop()["message"]["data"] == {"spiel": str(SPIEL), "weg": "4"}
    assert await dienst.senden([konten["u1"]], "notfall", SPIEL) == 1
    assert firebase.pushes.pop()["message"]["apns"]["payload"]["aps"]["sound"] == "notfall.wav"
    assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 1
    # Switched on again
    assert await melden(client, firebase, "u1", "s1", "ios") == 204
    firebase.pushes.clear()
    assert await dienst.senden([konten["u1"]], "chat_alle", SPIEL) == 1
    assert firebase.pushes.pop()["message"]["apns"]["payload"]["aps"]["sound"] == "hinweis.wav"


async def test_switched_off_on_the_server(client, firebase, konten, dienst, monkeypatch):  # noqa: F811
    await melden(client, firebase, "u1", "o1")
    monkeypatch.setattr(dienst, "_aus", frozenset({"chat"}))
    assert await dienst.senden([konten["u1"]], "chat_team", SPIEL) == 0
    assert await dienst.senden([konten["u1"]], "pause", SPIEL) == 1


def test_setting_for_switching_off(monkeypatch):
    monkeypatch.setenv("SCHNAPP_DATABASE_URL", "postgresql://x")
    monkeypatch.setenv("SCHNAPP_PHOTO_DIR", "/tmp/fotos")
    monkeypatch.setenv("SCHNAPP_PUSH_OFF", "chat, regeln")
    assert Settings.from_env().push_off == {"chat", "regeln"}
    for falsch in ("notfall", "gibt_es_nicht"):
        monkeypatch.setenv("SCHNAPP_PUSH_OFF", falsch)
        with pytest.raises(SettingsError):
            Settings.from_env()
