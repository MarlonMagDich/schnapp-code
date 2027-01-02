"""Stores games: the events of the engine, the tables derived from them and the next due time."""

from __future__ import annotations

import asyncio
import logging
from collections.abc import AsyncIterator, Awaitable, Callable, Collection
from dataclasses import replace
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID
from weakref import WeakValueDictionary

import psycopg
from psycopg import AsyncConnection
from psycopg.types.json import Jsonb
from psycopg_pool import AsyncConnectionPool, PoolTimeout

from schnapp.errors import ApiError
from schnapp.hinweis import pruefe_bestaetigt
from schnapp.spiel import zustand as zs
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.kern import Aktion, Fahrplan, Gebiet, Spiel
from schnapp.spiel.regeln import Regeln
from schnapp.spiel.uhr import Takt, Uhr, serverzeit
from schnapp.spiel.zustand import Ereignis

log = logging.getLogger(__name__)

# Start of the version on the server that made stairs opt-outs private; the next one also wrote `privat`
TREPPEN_PRIVAT_SEIT = datetime(2026, 12, 31, 0, 37, 28, tzinfo=UTC)
HOECHSTENS_IM_SPEICHER = 100
TAKTE_IM_SPEICHER = 1000
_ENDE_REGULAER = ("zeit", "alle_dran")


class Ablage:
    """One process serves all games, so running games stay in memory. The row lock on the game puts its
    actions in order; `last_seq` shows whether the copy in memory is still current."""

    def __init__(
        self,
        pool: AsyncConnectionPool,
        uhr: Uhr = serverzeit,
        gebiet: Callable[..., Gebiet] | None = None,
        karten_aus: frozenset[str] = frozenset(),
    ):
        self.pool, self.uhr, self._gebiet, self.karten_aus = pool, uhr, gebiet, karten_aus
        self._spiele: dict[UUID, Spiel] = {}
        self._takte: dict[UUID, Takt] = {}  # never change once a game exists
        self._sperren: WeakValueDictionary[UUID, asyncio.Lock] = WeakValueDictionary()
        # Told about stored events, in their order and before the next action of the same game
        self.beobachter: Callable[[UUID, list[Ereignis]], None] | None = None
        # The same with the state after them, for the notifications; only looks at it and never waits
        self.melder: Callable[[UUID, zs.Zustand, list[Ereignis]], None] | None = None
        # Reachable areas of a game, and who has to forget what belongs only to a round that is over
        self.fahrplan: Callable[[UUID], Fahrplan] | None = None
        self.nach_runde: list[Callable[[UUID], None]] = []

    def sperre(self, spiel_id: UUID) -> asyncio.Lock:
        """Lines up the actions of a game before they take a connection from the small pool."""
        return self._sperren.setdefault(spiel_id, asyncio.Lock())

    async def anlegen(
        self,
        gastgeber: UUID,
        modus: str,
        regeln: Regeln,
        zeitzone: str = "Europe/Berlin",
        area: dict[str, Any] | None = None,
        name: str | None = None,
        dazu: Callable[[AsyncConnection, UUID], Awaitable[None]] | None = None,
        zeitfaktor: int | None = None,
    ) -> UUID:
        """`dazu` is stored together with the game. `zeitfaktor`: a test game whose clock runs that fast."""
        gebiet = self._gebiet(area, None, False) if self._gebiet and area is not None else None
        jetzt = self.uhr()
        takt = Takt() if zeitfaktor is None else Takt(jetzt, zeitfaktor)
        spiel = Spiel.anlegen(str(gastgeber), modus, regeln, zeitzone, jetzt, gebiet)
        async with self.pool.connection() as conn, conn.transaction():
            await pruefe_bestaetigt(conn, gastgeber)
            cursor = await conn.execute(
                "INSERT INTO games (host_id, name, mode, area, time_zone, rules, test_since, time_factor)"
                " VALUES (%s, %s, %s, %s, %s, %s, %s, %s) RETURNING id",
                (
                    *(gastgeber, name, modus, None if area is None else Jsonb(area), zeitzone, Jsonb({})),
                    *(takt.ab, takt.faktor),
                ),
            )
            spiel_id = (await cursor.fetchone())[0]
            self._takt_merken(spiel_id, takt)
            await self._speichern(conn, spiel_id, spiel)
            if dazu is not None:
                await dazu(conn, spiel_id)
        self._merken(spiel_id, spiel)
        return spiel_id

    async def ausfuehren(
        self,
        spiel_id: UUID,
        aktion: Aktion,
        *,
        nur_mitglied: bool = False,
        dazu: Callable[[AsyncConnection], Awaitable[None]] | None = None,
    ) -> list[Ereignis]:
        """Returns the new events; empty if the action was carried out before. An action refused before is
        refused again (S-92). `aktion.empfangen` is replaced by the server time. `nur_mitglied`: refuses
        people who are not in the game, also for joining. `dazu` is stored together with an action that is
        carried out, or neither of them."""
        async with self.sperre(spiel_id):
            return await self._bearbeiten(spiel_id, aktion, nur_mitglied, dazu)

    async def fortschreiben(self, spiel_id: UUID) -> list[Ereignis]:
        async with self.sperre(spiel_id):
            return await self._bearbeiten(spiel_id, None)

    async def takt(self, spiel_id: UUID) -> Takt:
        if (takt := self._takte.get(spiel_id)) is not None:
            return takt
        async with self.pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT test_since, time_factor FROM games WHERE id = %s", (spiel_id,)
            )
            zeile = await cursor.fetchone()
        if zeile is None:  # not remembered: it may be created later
            return Takt()
        return self._takt_merken(spiel_id, Takt(*zeile))

    async def jetzt(self, spiel_id: UUID) -> datetime:
        """What the clock of this game shows; every moment of an action is by it."""
        return (await self.takt(spiel_id)).um(self.uhr())

    def _takt_merken(self, spiel_id: UUID, takt: Takt) -> Takt:
        self._takte.pop(spiel_id, None)
        self._takte[spiel_id] = takt
        while len(self._takte) > TAKTE_IM_SPEICHER:
            del self._takte[next(iter(self._takte))]
        return takt

    async def faellige(self) -> list[UUID]:
        async with self.pool.connection() as conn:
            cursor = await conn.execute(
                "SELECT id FROM games WHERE next_due_at <= %s ORDER BY next_due_at", (self.uhr(),)
            )
            return [zeile[0] for zeile in await cursor.fetchall()]

    async def _bearbeiten(
        self,
        spiel_id: UUID,
        aktion: Aktion | None,
        nur_mitglied: bool = False,
        dazu: Callable[[AsyncConnection], Awaitable[None]] | None = None,
    ) -> list[Ereignis]:
        abgelehnt = None
        try:
            async with self.pool.connection() as conn, conn.transaction():
                spiel = await self._laden(conn, spiel_id)
                if aktion is not None and await self._schon_da(conn, spiel_id, aktion):
                    return []
                if aktion is not None and aktion.art == "beitreten" and not spiel.z.dabei(aktion.spieler):
                    await pruefe_bestaetigt(conn, aktion.spieler)
                jetzt = self._takte[spiel_id].um(self.uhr())
                try:
                    if aktion is None:
                        spiel.fortschreiben(jetzt)
                    elif nur_mitglied and not spiel.z.dabei(aktion.spieler):
                        raise Abgelehnt("nicht_dabei")
                    else:
                        spiel.ausfuehren(replace(aktion, empfangen=jetzt))
                except Abgelehnt as grund:  # what was due before it is stored all the same
                    abgelehnt = grund
                neu = await self._speichern(conn, spiel_id, spiel)
                if dazu is not None and abgelehnt is None:
                    await dazu(conn)
                if aktion is not None:
                    await self._abhaken(conn, spiel_id, aktion, jetzt, abgelehnt)
        except BaseException:
            self._spiele.pop(spiel_id, None)  # may be ahead of the database
            raise
        self._merken(spiel_id, spiel)
        if any(e.art == "runde_beendet" for e in neu):
            for vergessen in self.nach_runde:
                vergessen(spiel_id)
        if neu and self.beobachter is not None:
            self.beobachter(spiel_id, neu)
        if neu and self.melder is not None:
            self.melder(spiel_id, spiel.z, neu)
        if abgelehnt is not None:
            raise abgelehnt
        return neu

    async def ansehen[T](self, spiel_id: UUID, lesen: Callable[[Spiel], T]) -> T:
        """`lesen` looks at the game without changing it."""
        async with self.sperre(spiel_id):
            async with self.pool.connection() as conn, conn.transaction():
                try:
                    spiel = await self._laden(conn, spiel_id)
                except ApiError:  # no difference between an unknown and a foreign game
                    raise ApiError("nicht_dabei") from None
            self._merken(spiel_id, spiel)
            return lesen(spiel)

    async def schon_ausgefuehrt(self, spiel_id: UUID, aktion: Aktion) -> bool:
        """Whether this action was carried out before; one refused before is refused again (S-92)."""
        async with self.pool.connection() as conn:
            return await self._schon_da(conn, spiel_id, aktion)

    def vergessen(self, spiel_id: UUID) -> None:
        """The next action reads the game from the database again. Under the lock of the game."""
        self._spiele.pop(spiel_id, None)

    def _merken(self, spiel_id: UUID, spiel: Spiel) -> None:
        self._spiele.pop(spiel_id, None)
        if spiel.z.phase != zs.ENDE:
            self._spiele[spiel_id] = spiel
        while len(self._spiele) > HOECHSTENS_IM_SPEICHER:
            del self._spiele[next(iter(self._spiele))]

    @staticmethod
    async def _schon_da(conn: AsyncConnection, spiel_id: UUID, aktion: Aktion) -> bool:
        if aktion.id is None or aktion.spieler is None:
            return False
        cursor = await conn.execute(
            "SELECT refused FROM actions WHERE game_id = %s AND account_id = %s AND client_id = %s",
            (spiel_id, aktion.spieler, aktion.id),
        )
        zeile = await cursor.fetchone()
        if zeile is not None and zeile[0] is not None:
            raise Abgelehnt(zeile[0])
        return zeile is not None

    @staticmethod
    async def _abhaken(
        conn: AsyncConnection, spiel_id: UUID, aktion: Aktion, jetzt: datetime, abgelehnt: Abgelehnt | None
    ) -> None:
        """Remembers who sent the action; its events may be about somebody else or nobody."""
        if aktion.id is None or aktion.spieler is None:
            return
        await conn.execute(
            "INSERT INTO actions (game_id, account_id, client_id, received_at, refused)"
            " VALUES (%s, %s, %s, %s, %s)",
            (spiel_id, aktion.spieler, aktion.id, jetzt, abgelehnt.code if abgelehnt else None),
        )

    async def _laden(self, conn: AsyncConnection, spiel_id: UUID) -> Spiel:
        cursor = await conn.execute(
            "SELECT last_seq, area, test_since, time_factor FROM games WHERE id = %s FOR UPDATE", (spiel_id,)
        )
        zeile = await cursor.fetchone()
        if zeile is None:
            raise ApiError("nicht_gefunden")
        last_seq, area, *takt = zeile
        self._takt_merken(spiel_id, Takt(*takt))
        spiel = self._spiele.get(spiel_id)
        if spiel is None or spiel.z.seq != last_seq or spiel.neu:
            gebiet = None
            if self._gebiet and area is not None:
                cursor = await conn.execute(
                    "SELECT stops, coalesce(scope->>'halte' IN ('fehlt', 'keine'), false),"
                    " CASE WHEN scope->>'orte' NOT IN ('fehlt', 'keine') THEN places END"
                    " FROM game_maps WHERE game_id = %s",
                    (spiel_id,),
                )
                gebiet = self._gebiet(area, *(await cursor.fetchone() or (None, False)))
            spiel = Spiel(gebiet=gebiet)
            async for e in lesen(conn, spiel_id):
                spiel.z.anwenden(e)
        spiel.fahrplan = self.fahrplan and self.fahrplan(spiel_id)
        spiel.karten_aus = self.karten_aus
        return spiel

    async def _speichern(self, conn: AsyncConnection, spiel_id: UUID, spiel: Spiel) -> list[Ereignis]:
        z, neu = spiel.z, spiel.neu
        for e in neu:
            await _ableiten(conn, spiel_id, e, z)
            await conn.execute(
                "INSERT INTO events (game_id, seq, round_id, team_id, account_id, kind, payload, location,"
                " client_id, occurred_at, received_at, effective_at, sort_order) VALUES (%s, %s,"
                " (SELECT id FROM rounds WHERE game_id = %s AND number = %s),"
                " %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)",
                (
                    spiel_id,
                    e.seq,
                    spiel_id,
                    e.runde,
                    e.team,
                    e.spieler,
                    e.art,
                    Jsonb(e.daten),
                    None if e.ort is None else Jsonb(e.ort),
                    e.aktion_id,
                    e.zeit,
                    e.empfangen,
                    e.wirksam,
                    e.folge,
                ),
            )
        if z.phase == zs.LOBBY:
            status = "lobby"
        elif z.phase == zs.ENDE:
            status = "beendet" if z.ende_grund in _ENDE_REGULAER else "abgebrochen"
        else:
            status = "pausiert" if z.stopps - {zs.ANFAHRT} else "laeuft"
        faellig = spiel.faellig()
        await conn.execute(
            "UPDATE games SET status = %s, host_id = %s, rules = %s, rules_version = %s, last_seq = %s,"
            " started_at = %s, ended_at = %s, next_due_at = %s WHERE id = %s",
            (
                status,
                z.gastgeber,
                Jsonb(z.regeln.als_json()),
                z.regeln_version,
                z.seq,
                z.gestartet,
                z.zeit if z.phase == zs.ENDE else None,
                faellig and self._takte[spiel_id].echt(faellig),
                spiel_id,
            ),
        )
        if z.runde is not None:
            await conn.execute(
                "UPDATE rounds SET phase = %s WHERE game_id = %s AND number = %s AND phase <> %s",
                (z.phase, spiel_id, z.runde.nr, z.phase),
            )
        spiel.neu = []
        return neu


async def _ableiten(conn: AsyncConnection, spiel_id: UUID, e: Ereignis, z: zs.Zustand) -> None:
    """Rows the event points to and results for other queries. The history stays the source."""
    match e.art:
        case "team_angelegt":
            await conn.execute(
                "INSERT INTO teams (game_id, id, name, colour, symbol) VALUES (%s, %s, %s, %s, %s)",
                (spiel_id, e.team, e.daten["name"], e.daten["farbe"], e.daten["symbol"]),
            )
        case "spiel_angelegt" | "spieler_beigetreten":
            await conn.execute(
                "INSERT INTO players (game_id, account_id, team_id, joined_at) VALUES (%s, %s, %s, %s)"
                " ON CONFLICT (game_id, account_id) DO UPDATE SET team_id = excluded.team_id, left_at = NULL,"
                " joined_at = CASE WHEN players.left_at IS NULL THEN players.joined_at"
                " ELSE excluded.joined_at END",
                (spiel_id, e.spieler, e.team, e.gilt_ab),
            )
        case "spieler_gegangen":
            await conn.execute(
                "UPDATE players SET left_at = %s WHERE game_id = %s AND account_id = %s",
                (e.gilt_ab, spiel_id, e.spieler),
            )
            if e.daten["entfernt"]:  # else the old link would let them in again
                await conn.execute("DELETE FROM invitations WHERE game_id = %s", (spiel_id,))
        case "spiel_beendet":
            await conn.execute("DELETE FROM invitations WHERE game_id = %s", (spiel_id,))
        case "runde_begonnen":
            # Rules change only between rounds: the version may be older than the present one only if
            # several rounds are stored at once, which cannot happen
            await conn.execute(
                "INSERT INTO rounds (game_id, number, hiding_team_id, phase, rules, rules_version,"
                " started_at) VALUES (%s, %s, %s, %s, %s, %s, %s)",
                (
                    spiel_id,
                    e.daten["nr"],
                    e.team,
                    zs.VERSTECKEN,
                    Jsonb(z.regeln.als_json()),
                    e.daten["regeln_version"],
                    e.gilt_ab,
                ),
            )
        case "runde_beendet":
            await conn.execute(
                "UPDATE rounds SET phase = %s, ended_at = %s, result = %s WHERE game_id = %s AND number = %s",
                (zs.ENDE, e.gilt_ab, Jsonb(e.daten["ergebnis"]), spiel_id, e.runde),
            )


async def verlauf(conn: AsyncConnection, spiel_id: UUID) -> list[Ereignis]:
    return [e async for e in lesen(conn, spiel_id)]


async def lesen(
    conn: AsyncConnection, spiel_id: UUID, *, nur: Collection[str] | None = None, ohne: Collection[str] = ()
) -> AsyncIterator[Ereignis]:
    """The history piece by piece: a week has very many events, and other games must not wait meanwhile.
    Needs a transaction. `nur` and `ohne`: kinds of events, for whoever does not need the whole state.

    A stairs opt-out received since TREPPEN_PRIVAT_SEIT is private even if it does not say `privat`. Stored
    events are unchangeable, so it is added here (S-140)."""
    sql = (
        "SELECT e.seq, e.kind, e.occurred_at, e.received_at, r.number, e.team_id::text, e.account_id::text,"
        " CASE WHEN e.kind = 'fluch_beendet' AND e.payload->>'grund' = 'ausgeschlossen'"
        " AND e.received_at >= %s"
        " THEN e.payload || '{\"privat\": true}' ELSE e.payload END,"
        " e.location, e.client_id, e.effective_at, e.sort_order"
        " FROM events e LEFT JOIN rounds r ON r.id = e.round_id WHERE e.game_id = %s"
        " AND (%s::text[] IS NULL OR e.kind = ANY(%s)) AND e.kind <> ALL(%s) ORDER BY e.seq"
    )
    arten = None if nur is None else list(nur)
    async with conn.cursor(name="verlauf") as cursor:
        cursor.itersize = 500
        await cursor.execute(sql, (TREPPEN_PRIVAT_SEIT, spiel_id, arten, arten, list(ohne)))
        async for zeile in cursor:
            yield Ereignis(*zeile)


async def takten(ablage: Ablage, abstand: float = 1.0) -> None:
    """Wakes games whose due time has come, also those missed while the server was down (S-41)."""
    gesperrt: dict[UUID, datetime] = {}  # a game that fails is tried again only after a minute
    while True:
        try:
            for spiel_id in await ablage.faellige():
                if gesperrt.get(spiel_id, ablage.uhr()) > ablage.uhr():
                    continue
                gesperrt.pop(spiel_id, None)
                try:
                    await ablage.fortschreiben(spiel_id)
                except (psycopg.OperationalError, PoolTimeout):
                    raise
                except Exception as fehler:
                    gesperrt[spiel_id] = ablage.uhr() + timedelta(minutes=1)
                    log.error("game %s could not be continued: %s", spiel_id, type(fehler).__name__)
        except (psycopg.OperationalError, PoolTimeout) as fehler:
            log.warning("due games not readable: %s", type(fehler).__name__)
        await asyncio.sleep(abstand)
