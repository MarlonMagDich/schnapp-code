import asyncio
import uuid
from datetime import UTC, timedelta
from itertools import pairwise

import psycopg
import pytest
from psycopg_pool import AsyncConnectionPool
from spielhilfe import DORT, HIER, START, fragedaten, regeln
from spielhilfe import regeln as runde_regeln

from schnapp import mitteilungen
from schnapp.ablage import TREPPEN_PRIVAT_SEIT, Ablage, takten, verlauf
from schnapp.errors import ApiError
from schnapp.live.strom import Strom
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Aktion


class Uhr:
    def __init__(self):
        self.jetzt = START

    def __call__(self):
        return self.jetzt

    def warte(self, **dauer):
        self.jetzt += timedelta(**dauer)


@pytest.fixture
async def pool(database):
    async with AsyncConnectionPool(database, min_size=1, max_size=4, open=False) as p:
        yield p


@pytest.fixture
def uhr():
    return Uhr()


class Runde:
    """A stored game with two teams; `ablage` can be replaced like after a restart."""

    def __init__(self, pool, uhr):
        self.pool, self.uhr, self.ablage = pool, uhr, Ablage(pool, uhr)

    async def aufbauen(self, **werte):
        self.a, self.b = [await self._konto(name) for name in ("a", "b")]
        self.id = await self.ablage.anlegen(self.a, "klassisch", regeln(**werte))
        self.teams = {}
        for wer, farbe in ((self.a, "rot"), (self.b, "blau")):
            team = self.teams[wer] = str(uuid.uuid4())
            if wer != self.a:
                await self.tue("beitreten", wer)
            await self.tue("team_anlegen", wer, team=team, name=f"T{team[:4]}", farbe=farbe, symbol="stern")
        return self

    async def _konto(self, name):
        return (
            await self.zeile(
                "INSERT INTO accounts (firebase_uid, notice_version, notice_confirmed_at)"
                " VALUES (%s, 1, now()) RETURNING id",
                name,
            )
        )[0]

    async def tue(self, art, wer, /, ort=None, id=None, **daten):
        if art == "frage_stellen":
            daten, ort = fragedaten(**daten), ort or HIER
        aktion = Aktion(art, self.uhr(), self.uhr(), str(wer), None, daten, ort, id)
        return [e.art for e in await self.ablage.ausfuehren(self.id, aktion)]

    async def suchen(self):
        await self.tue("spiel_starten", self.a, ort=HIER, reihenfolge=list(self.teams.values()))
        await self.tue("hier_verstecken", self.a, ort=HIER)
        self.uhr.warte(minutes=30)
        await self.ablage.fortschreiben(self.id)
        return self

    async def zeile(self, sql, *werte):
        async with self.pool.connection() as conn:
            return await (await conn.execute(sql, werte)).fetchone()

    async def zustand(self):
        async with self.pool.connection() as conn, conn.transaction():
            return (await Ablage(self.pool, self.uhr)._laden(conn, self.id)).z


@pytest.fixture
async def runde(pool, uhr):
    return await Runde(pool, uhr).aufbauen()


async def test_stored_game(runde):
    await runde.suchen()
    im_speicher = runde.ablage._spiele[runde.id].z
    assert await runde.zustand() == im_speicher and im_speicher.phase == zs.SUCHEN
    status, faellig, seq = await runde.zeile("SELECT status, next_due_at, last_seq FROM games")
    assert (status, seq) == ("laeuft", im_speicher.seq)
    assert faellig == START + timedelta(hours=6)
    assert await runde.zeile("SELECT number, phase, rules_version FROM rounds") == (1, "suchen", 1)

    runde.uhr.warte(minutes=10)
    await runde.tue("fund_melden", runde.b)
    await runde.tue("fund_bestaetigen", runde.a, von=runde.teams[runde.b])
    phase, sekunden = await runde.zeile("SELECT phase, (result->>'versteckt_s')::float FROM rounds")
    assert (phase, sekunden) == ("ende", 600)


async def test_ride_counts_as_running(runde):
    """Lists and the limit of open games must not take it for a pause."""
    neu = runde_regeln(rundenstart="absetzen").als_json()
    await runde.tue("regeln_aendern", runde.a, regeln=neu)
    await runde.tue("spiel_starten", runde.a, reihenfolge=list(runde.teams.values()))
    assert await runde.zeile("SELECT status FROM games") == ("laeuft",)
    assert await runde.zeile("SELECT number, phase FROM rounds") == (1, "anfahrt")
    await runde.tue("pausieren", runde.a)
    assert await runde.zeile("SELECT status FROM games") == ("pausiert",)
    assert await runde.zustand() == runde.ablage._spiele[runde.id].z


async def test_restart_keeps_due_times(runde):
    await runde.suchen()
    await runde.tue("frage_stellen", runde.b, art="radar")
    runde.ablage = Ablage(runde.pool, runde.uhr)
    assert await runde.ablage.faellige() == []
    runde.uhr.warte(minutes=20)
    assert await runde.ablage.faellige() == [runde.id]
    aufgabe = asyncio.create_task(takten(runde.ablage, 0.01))
    async with asyncio.timeout(5):
        while await runde.ablage.faellige():  # noqa: ASYNC110  (the loop has no signal)
            await asyncio.sleep(0.01)
    aufgabe.cancel()
    zeit, empfangen = await runde.zeile(
        "SELECT occurred_at, received_at FROM events WHERE kind = 'antwort_gesendet'"
    )
    assert zeit.astimezone(UTC) == START + timedelta(minutes=35)
    assert empfangen.astimezone(UTC) == START + timedelta(minutes=50)


async def test_order_grows_whatever_the_clock_does(runde):
    """Of the message and of the view; the same after a restart."""
    await runde.suchen()
    gemeldet = []
    runde.ablage.melder = lambda spiel, z, neu: gemeldet.append(
        (mitteilungen.folge(neu[-1]), mitteilungen.verteilen(z, neu, spiel)[str(runde.b)].folge)
    )
    for schritt in (300, 0, -60, 0, 120):  # the same microsecond, set back, and on again
        runde.uhr.warte(seconds=schritt)
        await runde.tue("fortsetzen" if len(gemeldet) % 2 else "pausieren", runde.a)
        if len(gemeldet) == 3:
            melder, runde.ablage = runde.ablage.melder, Ablage(runde.pool, runde.uhr)
            runde.ablage.melder = melder
    async with runde.pool.connection() as conn, conn.transaction():
        ereignisse = await verlauf(conn, runde.id)
    folgen = [mitteilungen.folge(e) for e in ereignisse]
    assert all(a < b for a, b in pairwise(folgen))
    strom, sichten = Strom(), {}
    for e in ereignisse:
        strom.anwenden(e)
        sichten[mitteilungen.folge(e)] = strom.folge(str(runde.b))
    assert len(gemeldet) == 5
    assert all(push == sichten[letztes] for letztes, push in gemeldet)


async def test_pause_and_lobby_are_not_due(runde):
    assert await runde.zeile("SELECT status, next_due_at FROM games") == ("lobby", None)
    await runde.suchen()
    await runde.tue("pausieren", runde.a)
    assert await runde.zeile("SELECT status, next_due_at FROM games") == ("pausiert", None)


async def test_refused_action_keeps_what_was_due(runde):
    await runde.suchen()
    await runde.tue("frage_stellen", runde.b, art="radar")
    runde.uhr.warte(minutes=6)
    with pytest.raises(Abgelehnt):
        await runde.tue("frage_stellen", runde.a, art="radar")
    assert (await runde.zustand()).runde.fragen == {}
    assert await runde.zustand() == runde.ablage._spiele[runde.id].z


async def test_delivered_twice_counts_once(runde):
    aktion = uuid.uuid4()
    assert await runde.tue("treppen_waehlen", runde.a, ohne=True, id=aktion) == ["treppen_gewaehlt"]
    await runde.tue("treppen_waehlen", runde.a, ohne=False, id=uuid.uuid4())
    assert await runde.tue("treppen_waehlen", runde.a, ohne=True, id=aktion) == []


async def test_repeated_host_handoff(runde):
    aktion = uuid.uuid4()
    daten = {"spieler": str(runde.b), "id": aktion}
    assert await runde.tue("gastgeber_weitergeben", runde.a, **daten) == ["gastgeber_gewechselt"]
    assert await runde.tue("gastgeber_weitergeben", runde.a, **daten) == []
    # The id belongs to the sender: the new host may use the same one
    daten["spieler"] = str(runde.a)
    assert await runde.tue("gastgeber_weitergeben", runde.b, **daten) == ["gastgeber_gewechselt"]


async def test_repeated_removal(runde):
    aktion = uuid.uuid4()
    daten = {"spieler": str(runde.b), "id": aktion}
    assert await runde.tue("spieler_entfernen", runde.a, **daten) == ["spieler_gegangen"]
    assert await runde.tue("spieler_entfernen", runde.a, **daten) == []


async def test_repeated_start_with_an_empty_team(runde):
    c = await runde._konto("c")
    await runde.tue("beitreten", c)
    await runde.tue("team_anlegen", c, team=str(uuid.uuid4()), name="Leer", farbe="gelb", symbol="stern")
    await runde.tue("beitreten", c, team=runde.teams[runde.b])
    daten = {"ort": HIER, "reihenfolge": list(runde.teams.values()), "id": uuid.uuid4()}
    arten = ["team_ausgeschieden", "spiel_gestartet", "runde_begonnen"]
    assert await runde.tue("spiel_starten", runde.a, **daten) == arten
    runde.ablage = Ablage(runde.pool, runde.uhr)
    assert await runde.tue("spiel_starten", runde.a, **daten) == []


async def test_refused_action_is_refused_again(runde):
    """The answer may have got lost; only a new id is a new attempt (S-92)."""
    aktion = uuid.uuid4()
    with pytest.raises(Abgelehnt):
        await runde.tue("frage_stellen", runde.b, art="radar", id=aktion)
    await runde.suchen()
    runde.ablage = Ablage(runde.pool, runde.uhr)
    with pytest.raises(Abgelehnt, match="falsche_phase"):
        await runde.tue("frage_stellen", runde.b, art="radar", id=aktion)
    assert await runde.tue("frage_stellen", runde.b, art="radar", id=uuid.uuid4()) == ["frage_gestellt"]


async def test_caller_cannot_change_a_stored_game(runde):
    await runde.suchen()
    ort, parameter = dict(HIER), {"radius_m": 1000}
    ereignisse = []
    for art, wer, daten in (
        ("standort", runde.a, {}),
        ("frage_stellen", runde.b, {"art": "radar", "parameter": parameter}),
    ):
        aktion = Aktion(art, runde.uhr(), runde.uhr(), str(wer), None, daten, ort)
        ereignisse += await runde.ablage.ausfuehren(runde.id, aktion)
    vorher = await runde.zustand()
    ort["lat"] = 0
    parameter["radius_m"] = 5
    for e in ereignisse:
        e.ort["lat"] = 1
        e.daten["antwort"] = "nein"
    im_speicher = runde.ablage._spiele[runde.id].z
    assert im_speicher == vorher == await runde.zustand()
    assert im_speicher.teams[runde.teams[runde.a]].ort == HIER
    assert im_speicher.runde.fragen[runde.teams[runde.b]].daten["parameter"] == {"radius_m": 1000}


async def test_simultaneous_actions(runde):
    await runde.suchen()
    ergebnisse = await asyncio.gather(
        *(runde.tue("standort", wer, ort=DORT) for wer in (runde.a, runde.b) * 10),
        *(runde.tue("frage_stellen", runde.b, art="radar") for _ in range(3)),
        return_exceptions=True,
    )
    assert sum(isinstance(e, Abgelehnt) for e in ergebnisse) == 2
    assert not [e for e in ergebnisse if isinstance(e, Exception) and not isinstance(e, Abgelehnt)]
    assert await runde.zustand() == runde.ablage._spiele[runde.id].z


async def test_failed_storing_leaves_no_trace(runde, monkeypatch):
    await runde.suchen()
    vorher = await runde.zustand()

    async def kaputt(*_):
        raise psycopg.OperationalError

    with monkeypatch.context() as m:
        m.setattr("schnapp.ablage._ableiten", kaputt)
        with pytest.raises(psycopg.OperationalError):
            await runde.tue("frage_stellen", runde.b, art="radar")
    assert await runde.zustand() == vorher
    assert await runde.tue("frage_stellen", runde.b, art="radar") == ["frage_gestellt"]


async def test_leaving_and_end(runde):
    await runde.suchen()
    await runde.tue("verlassen", runde.b)
    status, beendet, faellig = await runde.zeile("SELECT status, ended_at, next_due_at FROM games")
    assert status == "abgebrochen" and beendet is not None and faellig is None
    assert await runde.zeile("SELECT count(*) FROM players WHERE left_at IS NOT NULL") == (1,)
    assert runde.id not in runde.ablage._spiele
    async with runde.pool.connection() as conn:
        assert len(await verlauf(conn, runde.id)) == (await runde.zeile("SELECT last_seq FROM games"))[0]


@pytest.mark.parametrize("fassung", ["first", "repair 1", "repair 1, resumed", "now", "no opt-out"])
async def test_every_history_tells_the_hiders_once_that_stairs_are_over(runde, fassung):
    """The first version ended the curse for everybody at the opt-out; the next one only for the team, but
    without `privat`, and at the usual time for the hiders. Such a round can also go on in this version."""
    await runde.suchen()
    spiel, team = runde.ablage._spiele[runde.id], runde.teams[runde.b]
    spiel._jetzt = (runde.uhr(),) * 3
    daten = {"nr": 1, "art": "treppenfluch", "fuer": team, "minuten": 20, "sperrt": False, "treppen": True}
    spiel._melde("fluch_verhaengt", team=runde.teams[runde.a], daten=daten)
    async with runde.pool.connection() as conn:
        await runde.ablage._speichern(conn, runde.id, spiel)

    async def ohne_privat():
        async with runde.pool.connection() as conn:
            await conn.execute("ALTER TABLE events DISABLE TRIGGER events_unchangeable")
            await conn.execute("UPDATE events SET payload = payload - 'privat' WHERE kind = 'fluch_beendet'")
            if fassung == "first":
                await conn.execute(
                    "UPDATE events SET received_at = %s WHERE kind = 'fluch_beendet'",
                    (TREPPEN_PRIVAT_SEIT - timedelta(seconds=1),),
                )
            await conn.execute("ALTER TABLE events ENABLE TRIGGER events_unchangeable")
        runde.ablage = Ablage(runde.pool, runde.uhr)

    runde.uhr.warte(minutes=5)
    if fassung != "no opt-out":
        await runde.tue("treppen_waehlen", runde.b, ohne=True)
    if fassung in ("first", "repair 1, resumed"):
        await ohne_privat()
        assert set((await runde.zustand()).runde.flueche) == (set() if fassung == "first" else {1})
    runde.uhr.warte(minutes=15)
    await runde.ablage.fortschreiben(runde.id)
    if fassung == "repair 1":
        await ohne_privat()

    strom = Strom()
    async with runde.pool.connection() as conn:
        for e in await verlauf(conn, runde.id):
            strom.anwenden(e)
    gesehen = {
        wer: [n for n in strom.ab(str(wer), 0, 1000) if n["art"] == "fluch_beendet"]
        for wer in (runde.a, runde.b)
    }
    [ende] = gesehen[runde.a]
    assert ende["daten"] == {"nr": 1, "art": "treppenfluch", "fuer": team, "grund": "zeit"}
    minuten = 35 if fassung == "first" else 50
    assert ende["zeit"] == (START + timedelta(minutes=minuten)).isoformat()
    [frei] = gesehen[runde.b]
    assert frei["daten"]["grund"] == ("zeit" if fassung == "no opt-out" else "ausgeschlossen")
    assert (await runde.zustand()).runde.flueche == {}


async def test_unknown_game(pool, uhr):
    with pytest.raises(ApiError):
        await Ablage(pool, uhr).fortschreiben(uuid.uuid4())


async def test_one_broken_game_does_not_stop_the_others(runde, monkeypatch, caplog):
    await runde.suchen()
    andere = Runde(runde.pool, runde.uhr)
    andere._konto = lambda name: Runde._konto(andere, name + "2")
    andere.ablage = runde.ablage
    await andere.aufbauen()
    await andere.suchen()
    runde.uhr.warte(hours=10)
    echt = runde.ablage.fortschreiben

    async def fortschreiben(spiel_id):
        if spiel_id == runde.id:
            raise ValueError
        return await echt(spiel_id)

    monkeypatch.setattr(runde.ablage, "fortschreiben", fortschreiben)
    aufgabe = asyncio.create_task(takten(runde.ablage, 0.01))
    async with asyncio.timeout(5):
        while andere.id in await runde.ablage.faellige():  # noqa: ASYNC110
            await asyncio.sleep(0.01)
    await asyncio.sleep(0.05)
    aufgabe.cancel()
    assert caplog.text.count("could not be continued") == 1
