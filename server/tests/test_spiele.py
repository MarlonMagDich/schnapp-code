"""Creating a game, invitation, names: everything on the way into a game."""

import asyncio
from dataclasses import replace
from datetime import timedelta

import httpx
import psycopg
import pytest
from livehilfe import Handy, server
from test_api import bearer, client, firebase, serve, settings  # noqa: F401  (fixtures)

from schnapp import einladung, hinweis
from schnapp.limits import RateLimiter
from schnapp.spiel.regeln import standardregeln
from schnapp.spiele import zeitzone

regel = pytest.mark.regel
LEUTE = ("mia", "ben", "eva")
KREIS = {"art": "umkreis", "mitte": [9.17, 47.66], "radius_m": 2000, "name": "Konstanz"}


@pytest.fixture(autouse=True)
def leute(firebase):  # noqa: F811
    firebase.users.clear()
    firebase.users.update({u: {"localId": u, "validSince": "0"} for u in LEUTE})


class Leute:
    """Requests of several people; `c` is the client of the app under test."""

    def __init__(self, c, firebase, database):  # noqa: F811
        self.c, self.database = c, database
        self.koepfe = {u: bearer(firebase.token(sub=u)) for u in LEUTE}
        self.konten = {}

    async def frage(self, wer, methode, pfad, inhalt=None):
        a = await self.c.request(methode, pfad, json=inhalt, headers=self.koepfe[wer])
        return a.status_code, a.json() if a.content else None

    async def konto(self, wer, version=hinweis.VERSION):
        _, k = await self.frage(wer, "POST", "/v1/konto", {"ab_16": True})
        self.konten[wer] = k["id"]
        await self.frage(wer, "PUT", "/v1/konto/profil", {"name": wer.title(), "symbol": "hase"})
        self.hinweis(wer, version)

    def hinweis(self, wer, version):
        """Which version of the disclaimer the account has confirmed; None: not any."""
        bestaetigt = "now()" if version is not None else "NULL"
        self.sql(
            f"UPDATE accounts SET notice_version = %s, notice_confirmed_at = {bestaetigt} WHERE id = %s",
            version,
            self.konten[wer],
        )

    def sql(self, text, *werte):
        with psycopg.connect(self.database, autocommit=True) as conn:
            cursor = conn.execute(text, werte)
            return cursor.fetchall() if cursor.description else None

    async def anlegen(self, wer="mia", **mehr):
        neu = {"modus": "klassisch", "gebiet": KREIS, "regeln": standardregeln("klein", 1.2e7).als_json()}
        status, antwort = await self.frage(wer, "POST", "/v1/spiele", neu | mehr)
        assert status == 200, antwort
        return antwort["spiel"]

    async def einladung(self, spiel, wer="mia"):
        return (await self.frage(wer, "GET", f"/v1/spiele/{spiel}"))[1]["einladung"]

    async def annehmen(self, wer, code):
        status, antwort = await self.frage(wer, "POST", "/v1/einladung/annehmen", {"code": code})
        return status, antwort.get("fehler") or antwort["spiel"]

    def spieler(self, spiel):
        sql = "SELECT account_id::text FROM players WHERE game_id = %s AND left_at IS NULL"
        return {z[0] for z in self.sql(sql, spiel)}


@pytest.fixture
async def gruppe(client, firebase, database):  # noqa: F811
    g = Leute(client, firebase, database)
    for wer in LEUTE:
        await g.konto(wer)
    return g


async def test_create_and_join(gruppe):
    spiel = await gruppe.anlegen(name="  Feier  am See ")
    e = await gruppe.einladung(spiel)
    assert len(e["code"]) == einladung.LAENGE and set(e["code"]) <= set(einladung.ZEICHEN)
    assert e["link"] == f"https://schnapp.marlonmagdich.de/e/{e['code']}"
    erwartet = {
        **{"spiel": spiel, "name": "Feier am See", "modus": "klassisch", "laeuft": False},
        **{"gebiet": "Konstanz", "gastgeber": "Mia", "spieler": 1, "dabei": False},
    }
    getippt = f" {e['code'][:4].lower()}-{e['code'][4:]} "
    assert await gruppe.frage("ben", "POST", "/v1/einladung", {"code": getippt}) == (200, erwartet)
    assert gruppe.spieler(spiel) == {gruppe.konten["mia"]}  # looking alone changes nothing
    assert await gruppe.annehmen("ben", getippt) == (200, spiel)
    assert await gruppe.annehmen("ben", getippt) == (200, spiel)  # sent again
    assert gruppe.spieler(spiel) == {gruppe.konten["mia"], gruppe.konten["ben"]}
    _, daten = await gruppe.frage("ben", "GET", f"/v1/spiele/{spiel}")
    assert daten["spieler"][gruppe.konten["mia"]] == {"name": "Mia", "symbol": "hase", "blockiert": False}
    assert daten["mindest_teams"] == 2 and set(daten["vorlagen"]["klein"]) == {"standard", "kurz"}
    assert daten["einladung"] == e
    zeile = gruppe.sql("SELECT time_zone, area->'regeln' FROM games")
    assert zeile == [("Europe/Berlin", None)]


async def test_nobody_sees_foreign_games(gruppe):
    spiel = await gruppe.anlegen()
    assert (await gruppe.frage("mia", "GET", "/v1/spiele"))[1]["spiele"] == [
        {
            **{"spiel": spiel, "name": None, "modus": "klassisch", "stand": "lobby"},
            **{"gebiet": "Konstanz", "gastgeber": True, "spieler": 1, "test": False},
        }
    ]
    assert await gruppe.frage("ben", "GET", "/v1/spiele") == (200, {"spiele": []})
    fremd = [
        await gruppe.frage("ben", "GET", f"/v1/spiele/{spiel}"),
        await gruppe.frage("ben", "POST", f"/v1/spiele/{spiel}/einladung"),
        await gruppe.frage("ben", "GET", "/v1/spiele/00000000-0000-4000-8000-000000000000"),
        await gruppe.frage("ben", "POST", "/v1/spiele/00000000-0000-4000-8000-000000000000/einladung"),
    ]
    assert [(s, a["fehler"]) for s, a in fremd] == [(403, "nicht_dabei")] * 4


async def test_who_the_host_has_blocked_gets_in_nowhere(gruppe):
    spiel = await gruppe.anlegen()
    code = (await gruppe.einladung(spiel))["code"]
    sperre = "INSERT INTO blocks (account_id, blocked_id) VALUES (%s, %s)"
    gruppe.sql(sperre, gruppe.konten["mia"], gruppe.konten["ben"])
    gruppe.sql(sperre, gruppe.konten["ben"], gruppe.konten["eva"])  # not the host: changes nothing
    # Like a wrong code, so nobody learns of it
    status, antwort = await gruppe.frage("ben", "POST", "/v1/einladung", {"code": code})
    assert (status, antwort["fehler"]) == (404, "einladung_ungueltig")
    assert await gruppe.annehmen("ben", code) == (404, "einladung_ungueltig")
    assert await gruppe.annehmen("eva", code) == (200, spiel)
    # In the game already: blocking does not throw anybody out
    gruppe.sql(sperre, gruppe.konten["mia"], gruppe.konten["eva"])
    assert await gruppe.annehmen("eva", code) == (200, spiel)


@pytest.mark.parametrize("version", [None, 1])
async def test_invitation_needs_the_current_disclaimer(gruppe, version, monkeypatch):
    """T13 (from FE-01): the real link, an account without a disclaimer or with an older one."""
    monkeypatch.setattr(hinweis, "VERSION", 2)
    gruppe.hinweis("mia", 2)
    spiel = await gruppe.anlegen()
    code = (await gruppe.einladung(spiel))["link"].rpartition("/")[2]
    gruppe.hinweis("ben", version)
    assert (await gruppe.frage("ben", "POST", "/v1/einladung", {"code": code}))[1][
        "fehler"
    ] == "hinweis_fehlt"
    assert await gruppe.annehmen("ben", code) == (403, "hinweis_fehlt")
    assert gruppe.spieler(spiel) == {gruppe.konten["mia"]}
    assert (await gruppe.frage("ben", "GET", f"/v1/spiele/{spiel}"))[0] == 403
    await gruppe.frage("ben", "PUT", "/v1/konto/hinweis", {"version": hinweis.VERSION})
    assert await gruppe.annehmen("ben", code) == (200, spiel)
    assert gruppe.konten["ben"] in gruppe.spieler(spiel)
    # Creating needs it as well
    gruppe.hinweis("eva", version)
    status, antwort = await gruppe.frage(
        "eva", "POST", "/v1/spiele", {"modus": "klassisch", "gebiet": KREIS, "regeln": {}}
    )
    assert (status, antwort["fehler"]) == (403, "hinweis_fehlt")


@regel("S-07")
async def test_invitation_ends(gruppe):
    spiel = await gruppe.anlegen()
    alt = (await gruppe.einladung(spiel))["code"]
    assert await gruppe.annehmen("ben", alt) == (200, spiel)
    status, antwort = await gruppe.frage("ben", "POST", f"/v1/spiele/{spiel}/einladung")
    assert (status, antwort["fehler"]) == (409, "nur_gastgeber")
    # Replaced by the host
    status, neu = await gruppe.frage("mia", "POST", f"/v1/spiele/{spiel}/einladung")
    assert status == 200 and neu["code"] != alt and await gruppe.einladung(spiel) == neu
    assert await gruppe.annehmen("eva", alt) == (404, "einladung_ungueltig")
    # Expired
    gruppe.sql("UPDATE invitations SET expires_at = now() - interval '1 second'")
    assert await gruppe.annehmen("eva", neu["code"]) == (404, "einladung_ungueltig")
    assert await gruppe.einladung(spiel) is None
    _, neu = await gruppe.frage("mia", "POST", f"/v1/spiele/{spiel}/einladung")
    bis = gruppe.sql("SELECT expires_at - now() FROM invitations")[0][0]
    assert einladung.GUELTIG - timedelta(minutes=1) < bis <= einladung.GUELTIG
    for falsch in ("", "!", "0" * 8, neu["code"][:7], neu["code"] + "A", "ß" * 8):
        assert await gruppe.annehmen("eva", falsch) == (404, "einladung_ungueltig")


async def test_attempts_are_limited(gruppe):
    spiel = await gruppe.anlegen()
    code = (await gruppe.einladung(spiel))["code"]
    raten = [await gruppe.annehmen("ben", "ABCDEFGH") for _ in range(einladung.VERSUCHE_JE_MINUTE)]
    assert set(raten) == {(404, "einladung_ungueltig")}
    assert await gruppe.annehmen("ben", code) == (429, "zu_viele_anfragen")
    assert (await gruppe.frage("ben", "POST", "/v1/einladung", {"code": code}))[0] == 429
    assert await gruppe.annehmen("eva", code) == (200, spiel)  # others are not affected


async def test_limits_of_creating(gruppe, client):  # noqa: F811
    falsch = {
        "modus": "fangen",
        "gebiet": KREIS | {"radius_m": 5},
        "name": "x" * 41,
        "regeln": {"groesse": "klein"},
    }
    gut = {"modus": "versus", "gebiet": KREIS, "regeln": standardregeln("klein", 1.2e7).als_json()}
    client._transport.app.state.anlegelimit = RateLimiter(1000)
    for feld, wert in falsch.items():
        assert (await gruppe.frage("mia", "POST", "/v1/spiele", gut | {feld: wert}))[0] in (409, 422), feld
    gross = gut | {"regeln": gut["regeln"] | {"zonenradius_m": 5000}}
    assert (await gruppe.frage("mia", "POST", "/v1/spiele", gross))[1]["fehler"] == "zone_zu_gross"
    assert gruppe.sql("SELECT count(*) FROM games") == [(0,)]
    for _ in range(5):
        await gruppe.anlegen()
    assert (await gruppe.frage("mia", "POST", "/v1/spiele", gut))[1]["fehler"] == "zu_viele_spiele"
    client._transport.app.state.anlegelimit = RateLimiter(1)
    assert [(await gruppe.frage("ben", "POST", "/v1/spiele", gut))[0] for _ in range(2)] == [200, 429]


async def test_limit_of_open_games_holds_for_simultaneous_requests(gruppe, client):  # noqa: F811
    client._transport.app.state.anlegelimit = RateLimiter(1000)
    for _ in range(4):
        await gruppe.anlegen()
    gut = {"modus": "versus", "gebiet": KREIS, "regeln": standardregeln("klein", 1.2e7).als_json()}
    antworten = await asyncio.gather(*(gruppe.frage("mia", "POST", "/v1/spiele", gut) for _ in range(4)))
    assert sorted(a[0] for a in antworten)[0] == 200
    assert [a[1].get("fehler") for a in antworten].count("zu_viele_spiele") == 3
    assert gruppe.sql("SELECT count(*) FROM games") == [(5,)]


async def test_removed_left_and_deleted_people(settings, firebase, database):  # noqa: F811
    """Over the live connection, as the phones do it."""
    async with (
        server(settings, firebase) as app,
        httpx.AsyncClient(base_url=f"http://127.0.0.1:{app.state.port}") as c,
    ):
        g = Leute(c, firebase, database)
        for wer in LEUTE:
            await g.konto(wer)
        spiel = await g.anlegen()
        code = (await g.einladung(spiel))["code"]
        assert await g.annehmen("ben", code) == await g.annehmen("eva", code) == (200, spiel)
        mia, ben = [await Handy(app, firebase.token(sub=u), spiel).verbinden() for u in ("mia", "ben")]
        assert set(mia.sicht["spieler"]) == set(g.konten.values())
        # Left on their own: the same link still works
        with pytest.raises(AssertionError, match="nicht_dabei"):  # the connection ends with it
            await ben.tue("verlassen")  # the receipt may come before the end
            await ben.bis(lambda: False)
        assert g.spieler(spiel) == {g.konten["mia"], g.konten["eva"]}
        assert await g.annehmen("ben", code) == (200, spiel)
        # Removed: the link no longer lets anybody in, until the host makes a new one
        assert (await mia.tue("spieler_entfernen", spieler=g.konten["ben"]))["ok"]
        assert await g.einladung(spiel) is None
        assert await g.annehmen("ben", code) == (404, "einladung_ungueltig")
        _, neu = await g.frage("mia", "POST", f"/v1/spiele/{spiel}/einladung")
        assert await g.annehmen("ben", neu["code"]) == (200, spiel)
        # A deleted account keeps no name
        assert (await g.frage("eva", "DELETE", "/v1/konto"))[0] == 204
        _, daten = await g.frage("mia", "GET", f"/v1/spiele/{spiel}")
        assert daten["spieler"][g.konten["eva"]] == {
            "name": "Gelöschtes Konto",
            "symbol": None,
            "blockiert": False,
        }
        # The end of the game ends the invitation
        assert (await mia.tue("spiel_abbrechen"))["ok"]
        assert g.sql("SELECT count(*) FROM invitations") == [(0,)]
        assert await g.annehmen("ben", neu["code"]) == (404, "einladung_ungueltig")
        assert (await g.frage("mia", "POST", f"/v1/spiele/{spiel}/einladung"))[1]["fehler"] == "falsche_phase"
        assert (await g.frage("mia", "GET", "/v1/spiele"))[1] == {"spiele": []}
        await mia.trennen()
        await ben.trennen()


async def test_replaced_while_joining(gruppe, client, monkeypatch):  # noqa: F811
    spiel = await gruppe.anlegen()
    code = (await gruppe.einladung(spiel))["code"]
    ablage = client._transport.app.state.ablage
    ansehen = ablage.ansehen

    async def dazwischen(*a):
        ergebnis = await ansehen(*a)
        gruppe.sql("UPDATE invitations SET code = 'ZZZZZZZZ'")
        return ergebnis

    monkeypatch.setattr(ablage, "ansehen", dazwischen)
    assert await gruppe.annehmen("ben", code) == (404, "einladung_ungueltig")
    assert gruppe.spieler(spiel) == {gruppe.konten["mia"]}


def test_time_zone_of_the_area():
    def flaeche(lon, lat):
        ring = [[lon, lat], [lon + 0.1, lat], [lon + 0.1, lat + 0.1], [lon, lat]]
        return {"form": {"type": "MultiPolygon", "coordinates": [[ring]]}}

    assert zeitzone(flaeche(13.4, 52.5)) == "Europe/Berlin"
    assert zeitzone(flaeche(-74.0, 40.7)) == "America/New_York"
    assert zeitzone(flaeche(181.0, -17.0)).startswith("Pacific/")  # past the date line


async def test_link_pages(client):  # noqa: F811
    seiten = [await client.get(f"/e/{c}") for c in ("ABCDEFGH", "falsch")]
    assert seiten[0].text == seiten[1].text and "Du bist eingeladen" in seiten[0].text
    assert seiten[0].headers["referrer-policy"] == "no-referrer"
    apple = await client.get("/.well-known/apple-app-site-association")
    android = await client.get("/.well-known/assetlinks.json")
    for datei in (apple, android):
        assert datei.status_code == 200 and datei.headers["content-type"] == "application/json"
    assert apple.json()["applinks"]["details"][0]["components"] == [{"/": "/e/*"}]
    assert android.json()[0]["target"]["package_name"] == "com.mmd.schnapp"


async def test_address_of_the_links_can_change(settings, firebase, database):  # noqa: F811
    async with serve(replace(settings, public_url="https://schnapp.example"), firebase) as c:
        g = Leute(c, firebase, database)
        await g.konto("mia")
        e = await g.einladung(await g.anlegen())
        assert e["link"] == f"https://schnapp.example/e/{e['code']}"
        assert (await c.get(f"/e/{e['code']}")).status_code == 200
