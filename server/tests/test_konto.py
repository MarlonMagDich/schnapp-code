import asyncio
import json
import logging
import re
import time
import uuid
from datetime import timedelta

import httpx
import jwt
import psycopg
import pytest
from livehilfe import Handy, bild, konto_anlegen, server
from spielhilfe import regeln
from test_api import bearer, client, firebase, settings  # noqa: F401  (fixtures)

from schnapp import hinweis, konto
from schnapp.abgleich import abgleichen
from schnapp.errors import ApiError
from schnapp.limits import RateLimiter
from schnapp.loeschlink import GUELTIG, PRUEFEN_NACH, SEITE
from schnapp.spiel.kern import Aktion

# Six decimals: "47.66" also occurs in timestamps (seconds) and made the searches fail by chance
HIER = {"lat": 47.661357, "lon": 9.174826}
PROFIL = {"name": "Mia Muster", "symbol": "hase"}


@pytest.fixture(autouse=True)
def leute(firebase):  # noqa: F811
    firebase.users.clear()
    firebase.users.update({u: {"localId": u, "validSince": "0"} for u in ("u1", "u2")})
    firebase.delete_status, firebase.down, firebase.exchange_lost = 200, False, False
    firebase.emails.clear()


@pytest.fixture
def kopf(firebase):  # noqa: F811
    return bearer(firebase.token())


def zeile(database, sql, *werte):
    with psycopg.connect(database, autocommit=True) as c:
        cursor = c.execute(sql, werte)
        return cursor.fetchone() if cursor.description else None


# --- account, age, profile, disclaimer ---


async def test_account_only_with_the_age_confirmed(client, kopf, database):  # noqa: F811
    for inhalt in ({}, {"ab_16": False}, {"ab_16": True, "alter": 17}):
        assert (await client.post("/v1/konto", json=inhalt, headers=kopf)).status_code == 422
    assert zeile(database, "SELECT count(*) FROM accounts") == (0,)
    erste = await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    nochmal = await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    assert erste.status_code == 200 and erste.json() == nochmal.json()
    assert erste.json() | {"id": 0} == {"id": 0, "name": None, "symbol": None, "hinweis_faellig": True}
    assert zeile(database, "SELECT age_confirmed_on = current_date FROM accounts") == (True,)


async def test_profile(client, kopf):  # noqa: F811
    await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    antwort = await client.put("/v1/konto/profil", json=PROFIL | {"name": "  Mia \t Muster "}, headers=kopf)
    assert antwort.json()["name"] == "Mia Muster"
    falsch = ["", "   ", "x" * 25, "a\u200bb", "a\u202eb", "...", "gelöschtes  konto", "a\u0000b", 5]
    for name in falsch:
        antwort = await client.put("/v1/konto/profil", json=PROFIL | {"name": name}, headers=kopf)
        assert antwort.status_code == 422, name
    antwort = await client.put("/v1/konto/profil", json=PROFIL | {"symbol": "foto"}, headers=kopf)
    assert antwort.status_code == 422
    assert (await client.get("/v1/konto", headers=kopf)).json()["name"] == "Mia Muster"


async def test_disclaimer_is_confirmed_once_per_version(client, kopf, database, monkeypatch):  # noqa: F811
    await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    text = (await client.get("/v1/hinweis")).json()
    assert (text["version"], text["titel"], text["knopf"]) == (1, "Bevor es losgeht", "Verstanden")
    assert "Privatgrundstücken" in " ".join(text["absaetze"])
    antwort = await client.put("/v1/konto/hinweis", json={"version": 2}, headers=kopf)
    assert (antwort.status_code, antwort.json()["fehler"]) == (409, "hinweis_veraltet")
    antwort = await client.put("/v1/konto/hinweis", json={"version": 1}, headers=kopf)
    assert antwort.json()["hinweis_faellig"] is False
    wann = zeile(database, "SELECT notice_confirmed_at FROM accounts WHERE notice_version = 1")
    await client.put("/v1/konto/hinweis", json={"version": 1}, headers=kopf)
    assert zeile(database, "SELECT notice_confirmed_at FROM accounts") == wann
    monkeypatch.setattr(hinweis, "VERSION", 2)
    assert (await client.get("/v1/konto", headers=kopf)).json()["hinweis_faellig"] is True


async def test_no_way_into_a_game_without_the_disclaimer(client, kopf, database, monkeypatch):  # noqa: F811
    ablage = client._transport.app.state.ablage
    a, b = konto_anlegen(database, "u1"), konto_anlegen(database, "u2")
    zeile(database, "UPDATE accounts SET notice_version = NULL, notice_confirmed_at = NULL")

    async def beitreten(wer, **daten):
        jetzt = ablage.uhr()
        await ablage.ausfuehren(spiel, Aktion("beitreten", jetzt, jetzt, str(wer), daten=daten))

    with pytest.raises(ApiError, match="hinweis_fehlt"):
        await ablage.anlegen(a, "klassisch", regeln())
    await client.put("/v1/konto/hinweis", json={"version": 1}, headers=kopf)
    spiel = await ablage.anlegen(a, "klassisch", regeln())
    with pytest.raises(ApiError, match="hinweis_fehlt"):
        await beitreten(b)
    assert zeile(database, "SELECT count(*) FROM players") == (1,)
    # A new version: not for somebody who is inside already, and not asked while the game runs
    monkeypatch.setattr(hinweis, "VERSION", 2)
    await beitreten(a)
    # Somebody new who confirmed only the old text stays out until the current one is confirmed
    zeile(database, "UPDATE accounts SET notice_version = 1, notice_confirmed_at = now() WHERE id = %s", b)
    with pytest.raises(ApiError, match="hinweis_fehlt"):
        await beitreten(b)
    assert zeile(database, "SELECT count(*) FROM players") == (1,)
    zeile(database, "UPDATE accounts SET notice_version = 2 WHERE id = %s", b)
    await beitreten(b)
    assert zeile(database, "SELECT count(*) FROM players") == (2,)
    zeile(database, "UPDATE games SET status = 'laeuft'")
    assert (await client.get("/v1/konto", headers=kopf)).json()["hinweis_faellig"] is False
    zeile(database, "UPDATE games SET status = 'beendet'")
    assert (await client.get("/v1/konto", headers=kopf)).json()["hinweis_faellig"] is True


# --- places and deletion in a real game ---


class Partie:
    """u1 hides and has sent places, u2 seeks."""

    def __init__(self, app, firebase, database):  # noqa: F811
        self.app, self.firebase, self.database = app, firebase, database
        self.http = httpx.AsyncClient(base_url=f"http://127.0.0.1:{app.state.port}")

    async def aufbauen(self):
        for uid, name in (("u1", "Mia Muster"), ("u2", "Ben")):
            kopf = bearer(self.firebase.token(sub=uid))
            await self.http.post("/v1/konto", json={"ab_16": True}, headers=kopf)
            await self.http.put("/v1/konto/profil", json={"name": name, "symbol": "hase"}, headers=kopf)
            await self.http.put("/v1/konto/hinweis", json={"version": 1}, headers=kopf)
            await self.http.put("/v1/geraet", json={"fid": f"fid-{uid}", "system": "ios"}, headers=kopf)
        self.konto = {
            uid: zeile(self.database, "SELECT id FROM accounts WHERE firebase_uid = %s", uid)[0]
            for uid in ("u1", "u2")
        }
        ablage = self.app.state.ablage
        self.spiel = await ablage.anlegen(self.konto["u1"], "klassisch", regeln())
        jetzt = ablage.uhr()
        await ablage.ausfuehren(self.spiel, Aktion("beitreten", jetzt, jetzt, str(self.konto["u2"])))
        self.a, self.b = [
            await Handy(self.app, self.firebase.token(sub=u), self.spiel).verbinden() for u in ("u1", "u2")
        ]
        for handy, name, farbe in ((self.a, "Füchse", "rot"), (self.b, "Dachse", "blau")):
            assert (await handy.tue("team_anlegen", name=name, farbe=farbe, symbol="stern"))["ok"]
        await self.b.bis(lambda: len(self.b.sicht["teams"]) == 2)
        ordnung = sorted(self.b.sicht["teams"], key=lambda t: self.b.sicht["teams"][t]["name"] != "Füchse")
        assert (await self.a.tue("spiel_starten", ort=HIER, reihenfolge=ordnung))["ok"]
        assert (await self.a.tue("standort", ort=HIER))["ok"]
        assert (await self.b.tue("standort", ort={"lat": 50.123456, "lon": 8.654321}))["ok"]
        assert (await self.a.tue("hier_verstecken", ort=HIER))["ok"]
        return self

    async def suchen(self):
        """The hiding time is over; the clock of the server goes on from there."""
        ablage, vorher = self.app.state.ablage, self.app.state.ablage.uhr
        ablage.uhr = lambda: vorher() + timedelta(minutes=31)
        await ablage.fortschreiben(self.spiel)
        return ablage._spiele[self.spiel].z

    async def foto(self, roh, motiv="baum", uid="u1", **mehr):
        """u2 asks for a photo, u1 sends it."""
        z = self.app.state.ablage._spiele[self.spiel].z
        [fuer] = {s.team for w, s in z.spieler.items() if w == str(self.konto["u2"])}
        if fuer not in z.runde.fragen:
            assert (await self.b.tue("frage_stellen", art="foto", parameter={"motiv": motiv}))["ok"]
        z = self.app.state.ablage._spiele[self.spiel].z
        params = {"fuer": fuer, "runde": z.runde.nr, "nr": z.runde.fragen[fuer].nr, "id": str(uuid.uuid4())}
        params |= mehr
        return await self.frage("POST", f"/v1/spiele/{self.spiel}/fotos", uid, params=params, content=roh)

    async def frage(self, methode, pfad, uid="u1", **mehr):
        claims = mehr.pop("claims", {})
        kopf = bearer(self.firebase.token(sub=uid, **claims))
        return await self.http.request(methode, pfad, headers=kopf, **mehr)

    def orte(self, uid):
        return zeile(
            self.database,
            "SELECT count(*) FROM events WHERE account_id = %s AND location IS NOT NULL",
            self.konto[uid],
        )[0]

    def alles(self):
        """Every value of every table as text."""
        with psycopg.connect(self.database) as c:
            tabellen = c.execute("SELECT tablename FROM pg_tables WHERE schemaname = 'public'").fetchall()
            return "\n".join(
                str(z[0])
                for (t,) in tabellen
                for z in c.execute(f'SELECT to_jsonb(x)::text FROM "{t}" x').fetchall()
            )


@pytest.fixture
async def partie(settings, firebase, database):  # noqa: F811
    async with server(settings, firebase) as app:
        p = await Partie(app, firebase, database).aufbauen()
        yield p
        await p.a.trennen()
        await p.b.trennen()
        await p.http.aclose()


async def test_own_places(partie):
    p = partie
    [spiel] = (await p.frage("GET", "/v1/konto/orte")).json()["spiele"]
    assert (spiel["id"], spiel["orte"], spiel["loeschbar"]) == (str(p.spiel), 3, False)
    auswahl = {"spiele": [str(p.spiel)]}
    antwort = await p.frage("POST", "/v1/konto/orte/loeschen", json=auswahl)
    assert (antwort.status_code, antwort.json()["fehler"]) == (409, "spiel_laeuft_noch")
    # A game the person has nothing to do with
    antwort = await p.frage("POST", "/v1/konto/orte/loeschen", json={"spiele": [str(uuid.uuid4())]})
    assert antwort.status_code == 409 and p.orte("u1") == 3

    assert (await p.a.tue("spiel_abbrechen"))["ok"]
    vorher = zeile(p.database, "SELECT count(*), max(seq) FROM events")
    assert (await p.frage("POST", "/v1/konto/orte/loeschen", json=auswahl)).status_code == 204
    assert (p.orte("u1"), p.orte("u2")) == (0, 1)
    assert str(HIER["lat"]) not in p.alles() and "50.123456" in p.alles()
    assert zeile(p.database, "SELECT count(*), max(seq) FROM events") == vorher
    # The history still works, for the others too
    await p.b.trennen()
    await p.b.verbinden()
    assert p.b.sicht["phase"] == "ende" and "spiel_beendet" in p.b.arten()
    assert (await p.frage("GET", "/v1/konto/orte")).json() == {"spiele": []}


async def test_copied_centre_belongs_to_the_own_places(partie):
    """The server took the centre from the last location: no account at that event."""
    p = partie
    zeile(
        p.database,
        "INSERT INTO events (game_id, seq, team_id, kind, location, occurred_at)"
        " SELECT game_id, 9999, team_id, 'mitte_gesetzt', location, now() FROM events"
        " WHERE account_id = %s AND kind = 'standort'",
        p.konto["u1"],
    )
    zeile(p.database, "UPDATE games SET status = 'beendet'")
    await p.frage("POST", "/v1/konto/orte/loeschen", json={"spiele": [str(p.spiel)]})
    assert str(HIER["lat"]) not in p.alles()


async def test_deletion_leaves_nothing_personal(partie, caplog):
    p = partie
    caplog.set_level(logging.DEBUG)
    antwort = await p.frage("DELETE", "/v1/konto", claims={"auth_time": int(time.time()) - 400})
    assert (antwort.status_code, antwort.json()["fehler"]) == (403, "anmeldung_zu_alt")
    # The only files of an account are its photos: the service may write nowhere else (`ReadWritePaths`)
    await p.suchen()
    assert (await p.foto(bild())).status_code == 204
    ordner = p.app.state.settings.photo_dir
    assert len([d for d in ordner.rglob("*") if d.is_file()]) == 1
    assert (await p.a.tue("chat_senden", an="alle", text="Ich wohne in der Rosengasse"))["ok"]
    vorher = p.alles()
    spuren = ["Mia Muster", "Rosengasse", "u1", "fid-u1", str(HIER["lat"]), str(HIER["lon"])]
    assert all(s in vorher for s in spuren)

    assert (await p.frage("DELETE", "/v1/konto")).status_code == 204
    nachher = p.alles()
    assert [s for s in spuren if s in nachher] == []
    assert [d for d in p.app.state.settings.photo_dir.rglob("*") if d.is_file()] == []
    assert "Ben" in nachher and "50.123456" in nachher
    assert set(p.firebase.users) == {"u2"}
    konto = p.konto["u1"]
    assert zeile(
        p.database,
        "SELECT num_nonnulls(firebase_uid, display_name, symbol, age_confirmed_on, notice_version,"
        " notice_confirmed_at) FROM accounts WHERE id = %s",
        konto,
    ) == (0,)
    for tabelle in ("devices", "actions", "photos"):
        assert zeile(p.database, f"SELECT count(*) FROM {tabelle} WHERE account_id = %s", konto) == (0,)
    assert zeile(p.database, "SELECT count(*) FROM account_deletions") == (0,)
    # Own phone is out, the results of the others stay
    async with asyncio.timeout(5):
        await p.a._liest
    assert zeile(p.database, "SELECT left_at IS NOT NULL FROM players WHERE account_id = %s", konto) == (
        True,
    )
    assert zeile(p.database, "SELECT status FROM games") == ("abgebrochen",)
    # In the log neither sign-in nor names, places or phones
    assert [s for s in ("Mia Muster", "fid-u1", str(HIER["lat"])) if s in caplog.text] == []
    assert not any("u1" in r.getMessage().split() for r in caplog.records)
    # The old sign-in opens nothing and creates nothing any more
    for methode, pfad, mehr in (("GET", "/v1/konto", {}), ("POST", "/v1/konto", {"json": {"ab_16": True}})):
        assert (await p.frage(methode, pfad, **mehr)).status_code == 401


async def test_deletion_is_made_up_for(partie):
    """Firebase refuses: everything of ours is gone all the same, the identity follows."""
    p = partie
    p.firebase.delete_status = 500
    antwort = await p.frage("DELETE", "/v1/konto")  # an app from before the 202
    assert (antwort.status_code, antwort.json()["fehler"]) == (503, "loeschung_laeuft")
    antwort = await p.frage("DELETE", "/v1/konto?laeuft=true")
    assert (antwort.status_code, antwort.json()) == (202, {"stand": "laeuft"})  # never reported as done
    assert "Mia Muster" not in p.alles() and p.orte("u1") == 0
    # Meanwhile the same sign-in gets no new account
    antwort = await p.frage("POST", "/v1/konto", json={"ab_16": True})
    assert (antwort.status_code, antwort.json()["fehler"]) == (401, "anmeldung_ungueltig")
    p.firebase.delete_status = 200
    await p.app.state.loescher.nachholen()
    assert "u1" not in p.firebase.users
    assert zeile(p.database, "SELECT count(*) FROM account_deletions") == (0,)


async def test_repeated_deletion_keeps_the_open_cleanup(partie, monkeypatch):
    """The first request stops at the places; the second no longer finds the account, only the row."""
    p = partie

    async def kaputt(*_):
        raise RuntimeError("places")

    with monkeypatch.context() as m:
        m.setattr(konto, "orte_leeren", kaputt)
        for _ in range(2):
            assert (await p.frage("DELETE", "/v1/konto?laeuft=true")).status_code == 202
            assert "u1" in p.firebase.users and p.orte("u1") > 0
            assert zeile(p.database, "SELECT account_id FROM account_deletions") == (p.konto["u1"],)
    assert (await p.frage("DELETE", "/v1/konto")).status_code == 204
    assert "u1" not in p.firebase.users and p.orte("u1") == 0
    assert zeile(p.database, "SELECT count(*) FROM account_deletions") == (0,)


async def test_creation_under_way_loses_against_a_deletion(client, kopf, firebase, database):  # noqa: F811
    """The sign-in was checked, then the whole deletion ran, only then the account is to be created."""
    app = client._transport.app
    geprueft, weiter = asyncio.Event(), asyncio.Event()
    echt = app.state.verifier.verify

    async def verify(token):
        ausweis = await echt(token)
        geprueft.set()
        await weiter.wait()
        return ausweis

    app.state.verifier.verify = verify
    neu = asyncio.create_task(client.post("/v1/konto", json={"ab_16": True}, headers=kopf))
    async with asyncio.timeout(5):
        await geprueft.wait()
        app.state.verifier.verify = echt
        assert (await client.delete("/v1/konto", headers=kopf)).status_code == 204
        assert zeile(database, "SELECT count(*) FROM account_deletions") == (0,)
        weiter.set()
        antwort = await neu
    assert (antwort.status_code, antwort.json()["fehler"]) == (401, "anmeldung_ungueltig")
    assert zeile(database, "SELECT count(*) FROM accounts") == (0,)


async def test_sign_in_without_account_can_be_deleted(client, kopf, firebase):  # noqa: F811
    """Somebody younger than 16 signed in first."""
    assert (await client.delete("/v1/konto", headers=kopf)).status_code == 204
    assert "u1" not in firebase.users


async def test_after_a_restore_deletions_are_repeated(settings, firebase, database):  # noqa: F811
    konto_anlegen(database, "u1")
    konto_anlegen(database, "weg")
    async with httpx.AsyncClient(transport=firebase.transport) as c:
        assert await abgleichen(settings, False, c) == (2, 1)
        assert zeile(database, "SELECT count(*) FROM accounts WHERE deleted_at IS NULL") == (2,)
        assert await abgleichen(settings, True, c) == (2, 1)
    assert zeile(database, "SELECT firebase_uid FROM accounts WHERE deleted_at IS NULL") == ("u1",)
    assert zeile(database, "SELECT firebase_uid FROM account_deletions") == ("weg",)


# --- deletion by a link to the address ---

APPLE = {
    "localId": "u1",
    "validSince": "0",
    "email": "mia@example.org",
    "emailVerified": True,
    "providerUserInfo": [{"providerId": "apple.com"}],
}


async def link_holen(client, firebase):  # noqa: F811
    """The pass from the email and the confirmation code from the page."""
    firebase.users["u1"] = dict(APPLE)
    antwort = await client.post("/v1/konto/loeschlink", json={"email": "mia@example.org"})
    assert antwort.status_code == 200
    bestaetigung = antwort.json()["bestaetigung"]
    await client._transport.app.state.loeschlink.fertig()
    (email,) = firebase.emails
    assert (email["requestType"], email["email"]) == ("VERIFY_EMAIL", "mia@example.org")
    # Behind the #: the browser sends it with no request, so it reaches no log on the way
    seite, _, code = email["continueUrl"].partition("#code=")
    assert seite == SEITE and code
    # Whoever sees the link does not see the confirmation code, neither plain nor inside the pass
    inhalt = json.dumps(jwt.decode(code, options={"verify_signature": False}))
    for form in (bestaetigung, bestaetigung.replace("-", "")):
        assert form not in json.dumps(email) and form not in inhalt
    return code, bestaetigung


async def einloesen(client, code, bestaetigung):  # noqa: F811
    return await client.post(
        "/v1/konto/loeschlink/einloesen", json={"code": code, "bestaetigung": bestaetigung}
    )


async def test_link_alone_deletes_nothing(client, firebase, kopf, database, monkeypatch):  # noqa: F811
    """Firebase's pages get the link: without the code from our page it is worth nothing."""
    await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    code, bestaetigung = await link_holen(client, firebase)
    ohne = await client.post("/v1/konto/loeschlink/einloesen", json={"code": code})
    assert ohne.status_code == 422
    # The code of another request does not fit either
    fremd = (await client.post("/v1/konto/loeschlink", json={"email": "x@example.org"})).json()
    for falsch in ("", "AAAA-AAAA", code[:40], fremd["bestaetigung"]):
        antwort = await einloesen(client, code, falsch)
        assert (antwort.status_code, antwort.json()["fehler"]) == (403, "bestaetigung_falsch")
    assert (await einloesen(client, code, "BBBB-BBBB")).status_code == 403
    assert (await einloesen(client, code, "CCCC-CCCC")).status_code == 429  # no trying out
    assert "u1" in firebase.users
    assert zeile(database, "SELECT count(*) FROM accounts WHERE firebase_uid = 'u1'") == (1,)
    # Typed by hand on another device
    monkeypatch.setattr(client._transport.app.state.loeschlink, "_versuche", RateLimiter(5))
    assert (await einloesen(client, code, f" {bestaetigung.lower().replace('-', ' ')} ")).status_code == 204
    assert "u1" not in firebase.users


async def test_deletion_by_link_is_pending_until_done(client, firebase, kopf, database):  # noqa: F811
    await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    paar = await link_holen(client, firebase)
    firebase.delete_status = 500
    antwort = await einloesen(client, *paar)
    assert (antwort.status_code, antwort.json()) == (202, {"stand": "laeuft"})
    assert "u1" in firebase.users
    firebase.delete_status = 200
    assert (await einloesen(client, *paar)).status_code == 204
    assert "u1" not in firebase.users
    assert zeile(database, "SELECT count(*) FROM account_deletions") == (0,)


async def test_link_deletes_and_opens_nothing_else(client, firebase, kopf, database):  # noqa: F811
    await client.post("/v1/konto", json={"ab_16": True}, headers=kopf)
    code, bestaetigung = await link_holen(client, firebase)
    # The pass is no sign-in, on no endpoint that asks for one
    pfade = client._transport.app.openapi()["paths"]
    gefragt = 0
    for pfad, methoden in pfade.items():
        for methode in methoden:
            if "/v1/" in pfad and "loeschlink" not in pfad:
                ziel = pfad.replace("{", "").replace("}", "")
                antwort = await client.request(methode, ziel, headers=bearer(code), json={})
                if antwort.status_code != 200:  # the disclaimer text is public
                    assert antwort.status_code == 401, (methode, pfad)
                    gefragt += 1
    assert gefragt >= 8
    assert zeile(database, "SELECT count(*) FROM accounts WHERE firebase_uid = 'u1'") == (1,)
    # Nor does a sign-in token open the deletion by link
    assert (await einloesen(client, firebase.token(), bestaetigung)).status_code == 410
    assert (await einloesen(client, code, bestaetigung)).status_code == 204
    assert "u1" not in firebase.users
    assert zeile(database, "SELECT count(*) FROM accounts WHERE firebase_uid = 'u1'") == (0,)
    antwort = await einloesen(client, code, bestaetigung)
    assert (antwort.status_code, antwort.json()["fehler"]) == (410, "link_ungueltig")


@pytest.mark.parametrize(
    "anders",
    [
        {"providerUserInfo": [{"providerId": "password"}], "passwordUpdatedAt": 1, "emailVerified": False},
        {"providerUserInfo": [{"providerId": "password"}], "passwordUpdatedAt": 1},
        {
            "providerUserInfo": [{"providerId": "apple.com"}, {"providerId": "password"}],
            "passwordUpdatedAt": 1,
        },
        {"providerUserInfo": [{"providerId": "google.com"}]},
        {"emailVerified": False},
    ],
)
async def test_no_link_where_its_code_could_cost_a_sign_in(client, firebase, anders):  # noqa: F811
    firebase.users["u1"] = APPLE | anders
    assert (await client.post("/v1/konto/loeschlink", json={"email": "mia@example.org"})).status_code == 200
    await client._transport.app.state.loeschlink.fertig()
    assert firebase.emails == []


async def test_no_email_and_no_identity_after_a_deletion_in_between(client, firebase):  # noqa: F811
    """Deleted between the question for the address and the email: Firebase creates it anew, we remove it."""
    dienst = await link_nach_loeschung(client, firebase)
    assert (firebase.emails, "u1" in firebase.users) == ([], False)
    assert await offene_pruefungen(dienst) == 0


async def link_nach_loeschung(client, firebase):  # noqa: F811
    dienst = client._transport.app.state.loeschlink
    firebase.users["u1"] = dict(APPLE)
    fragen = dienst._firebase.fuer_loeschlink

    async def dann_geloescht(email):
        uid = await fragen(email)
        firebase.users.pop(uid)
        return uid

    dienst._firebase.fuer_loeschlink = dann_geloescht
    dienst.anfordern("mia@example.org")
    await dienst.fertig()
    return dienst


async def offene_pruefungen(dienst, *, altern=False):
    async with dienst._pool.connection() as conn:
        if altern:
            await conn.execute(
                "UPDATE identity_checks SET started_at = started_at - make_interval(secs => %s)",
                (PRUEFEN_NACH + 1,),
            )
        return (await (await conn.execute("SELECT count(*) FROM identity_checks")).fetchone())[0]


@pytest.mark.parametrize("stoerung", ["answer lost", "clean-up refused"])
async def test_identity_created_again_is_removed_later(client, firebase, stoerung):  # noqa: F811
    if stoerung == "answer lost":
        firebase.exchange_lost = True
    else:
        firebase.delete_status = 500
    dienst = await link_nach_loeschung(client, firebase)
    assert (firebase.emails, "u1" in firebase.users) == ([], True)
    # Too early: the sign-in could still be carried out at Firebase after the check
    await dienst.nachholen()
    assert await offene_pruefungen(dienst, altern=True) == 1
    # Firebase still refuses: it stays on the list
    firebase.delete_status = 500
    await dienst.nachholen()
    assert (await offene_pruefungen(dienst), "u1" in firebase.users) == (1, True)
    firebase.delete_status = 200
    await dienst.nachholen()
    assert (await offene_pruefungen(dienst), "u1" in firebase.users) == (0, False)


async def test_lost_answer_never_costs_an_existing_account(client, firebase):  # noqa: F811
    dienst = client._transport.app.state.loeschlink
    firebase.users["u1"], firebase.exchange_lost = dict(APPLE), True
    dienst.anfordern("mia@example.org")
    await dienst.fertig()
    assert (firebase.emails, await offene_pruefungen(dienst, altern=True)) == ([], 1)
    await dienst.nachholen()
    assert (firebase.users["u1"], await offene_pruefungen(dienst)) == (APPLE, 0)


async def test_link_expires(client, firebase, monkeypatch):  # noqa: F811
    paar = await link_holen(client, firebase)
    dienst = client._transport.app.state.loeschlink
    monkeypatch.setattr(dienst, "_clock", lambda: time.time() + GUELTIG + 1)
    assert (await einloesen(client, *paar)).status_code == 410
    assert "u1" in firebase.users


async def test_link_for_an_unknown_address(client, firebase):  # noqa: F811
    """Same kind of answer, no email and no identity. Opening a link creates none either."""
    vorher = dict(firebase.users)
    antwort = await client.post("/v1/konto/loeschlink", json={"email": "niemand@example.org"})
    assert antwort.status_code == 200
    assert re.fullmatch(r"[A-Z2-9]{4}-[A-Z2-9]{4}", antwort.json()["bestaetigung"])
    await client._transport.app.state.loeschlink.fertig()
    assert (firebase.emails, firebase.users) == ([], vorher)
    fremd = client._transport.app.state.loeschlink.ausstellen("gibtsnicht", "AAAA-AAAA")
    assert (await einloesen(client, fremd, "AAAA-AAAA")).status_code == 410
    assert firebase.users == vorher
    seite = (await client.get("/seiten/konto-loeschen_10.js")).text
    assert "signInWithEmailLink" not in seite  # the page never redeems at Firebase
    assert "location.hash" in seite and "location.search" not in seite  # the pass is never part of a request


async def test_link_is_not_sent_without_end(client, firebase):  # noqa: F811
    codes = [
        (await client.post("/v1/konto/loeschlink", json={"email": a})).status_code
        for a in ("mia@example.org", "Mia@example.org", "mia@example.org", "keine")
    ]
    assert codes == [200, 200, 429, 422]


async def test_sign_in_by_email_link_opens_nothing(client, firebase, database):  # noqa: F811
    """Somebody redeems the code of Firebase from the email past our page, right after a normal request."""
    passwort = {"firebase": {"sign_in_provider": "password"}}
    normal = bearer(firebase.token(auth_time=int(time.time()) - 600, **passwort))
    assert (await client.post("/v1/konto", json={"ab_16": True}, headers=normal)).status_code == 200
    firebase.users["u1"]["emailLinkSignin"] = True
    link = bearer(firebase.token(auth_time=int(time.time()), **passwort))
    for methode, pfad in (("GET", "/v1/konto"), ("GET", "/v1/konto/orte"), ("DELETE", "/v1/konto")):
        assert (await client.request(methode, pfad, headers=link)).status_code == 401
    # The person's own Apple sign-in still works
    apple = bearer(firebase.token(firebase={"sign_in_provider": "apple.com"}))
    assert (await client.get("/v1/konto", headers=apple)).status_code == 200


async def test_email_link_during_an_outage_opens_nothing(partie):
    """The last answer is fresh but older than the sign-in, and Firebase does not answer."""
    p = partie
    apple = {"firebase": {"sign_in_provider": "apple.com"}}
    assert (await p.frage("GET", "/v1/konto", claims=apple)).status_code == 200  # fills the cache
    p.firebase.users["u1"]["emailLinkSignin"] = True
    p.firebase.down = True
    link = {"auth_time": int(time.time()), "firebase": {"sign_in_provider": "password"}}
    wege = [
        ("GET", "/v1/konto", {}),
        ("GET", "/v1/konto/orte", {}),
        ("PUT", "/v1/konto/profil", {"json": PROFIL}),
        ("PUT", "/v1/geraet", {"json": {"fid": "fremd", "system": "ios"}}),
        ("DELETE", "/v1/konto", {}),
    ]
    for methode, pfad, mehr in wege:
        assert (await p.frage(methode, pfad, claims=link, **mehr)).status_code == 503, pfad
    handy = await Handy(p.app, p.firebase.token(**link), p.spiel).verbinden()
    assert handy.fehler and not handy.sicht
    await handy.trennen()
    # Other sign-ins of the account still count on the last answer: the game goes on
    assert (await p.frage("GET", "/v1/konto", claims=apple)).status_code == 200
    p.firebase.down = False
    assert (await p.frage("GET", "/v1/konto", claims=link)).status_code == 401


# --- web page ---


async def test_page_for_deleting(client):  # noqa: F811
    seite = await client.get("/konto-loeschen")
    assert seite.status_code == 200 and "text/html" in seite.headers["content-type"]
    assert "frame-ancestors 'none'" in seite.headers["content-security-policy"]
    assert seite.headers["referrer-policy"] == "no-referrer"
    for datei in ("seite_3.css", "konto-loeschen_10.js"):
        assert f"/seiten/{datei}" in seite.text
        assert "immutable" in (await client.get(f"/seiten/{datei}")).headers["cache-control"]
    for datei in ("__init__.py", "konto-loeschen.html", "gibtsnicht_1.css"):
        assert (await client.get(f"/seiten/{datei}")).status_code == 404
    assert json.dumps(seite.text).count("https://") == 0  # nothing foreign before signing in
