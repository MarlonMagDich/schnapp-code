import json

import psycopg
import pytest
from psycopg import errors

from schnapp.migrate import MigrationError, available, migrate


@pytest.fixture
def conn(database):
    with psycopg.connect(database, autocommit=True) as c:
        yield c


def one(conn, sql, *args):
    return conn.execute(sql, args).fetchone()[0]


@pytest.fixture
def game(conn):
    account = one(conn, "INSERT INTO accounts (firebase_uid) VALUES ('u1') RETURNING id")
    game = one(conn, "INSERT INTO games (host_id, mode) VALUES (%s, 'klassisch') RETURNING id", account)
    team = one(
        conn,
        "INSERT INTO teams (game_id, name, colour, symbol) VALUES (%s, 'Rot', 'rot', 'stern') RETURNING id",
        game,
    )
    conn.execute(
        "INSERT INTO players (game_id, account_id, team_id) VALUES (%s, %s, %s)", (game, account, team)
    )
    round_ = one(
        conn,
        "INSERT INTO rounds (game_id, number, hiding_team_id, phase, rules, rules_version)"
        " VALUES (%s, 1, %s, 'verstecken', '{}', 1) RETURNING id",
        game,
        team,
    )
    conn.execute(
        "INSERT INTO events (game_id, seq, round_id, team_id, account_id, kind, location, occurred_at)"
        " VALUES (%s, 1, %s, %s, %s, 'standort', %s, now())",
        (game, round_, team, account, json.dumps({"lat": 1, "lon": 2})),
    )
    return {"account": account, "game": game, "team": team, "round": round_}


def test_repeated_run_changes_nothing(empty_database):
    assert migrate(empty_database) == [name for _, name, _ in available()]
    assert migrate(empty_database) == []


def test_failed_migration_leaves_nothing(empty_database):
    broken = [*available(), (len(available()) + 1, "9999_broken.sql", "CREATE TABLE half (); SELECT 1/0")]
    with pytest.raises(errors.DivisionByZero):
        migrate(empty_database, broken)
    with psycopg.connect(empty_database) as c:
        assert one(c, "SELECT to_regclass('half')") is None
        assert one(c, "SELECT count(*) FROM schema_migrations") == len(available())


def test_changed_migration_is_refused(database):
    number, name, sql = available()[0]
    with pytest.raises(MigrationError, match=name):
        migrate(database, [(number, name, sql + "-- x")])


def test_older_code_accepts_newer_schema(database):
    assert migrate(database, []) == []


@pytest.mark.parametrize(
    "sql",
    [
        "UPDATE events SET kind = 'anders'",
        "UPDATE events SET location = '{}'",
        "UPDATE events SET location = NULL, payload = '{\"a\": 1}'",
        "DELETE FROM events",
    ],
)
def test_events_are_unchangeable(conn, game, sql):
    with pytest.raises(errors.RestrictViolation):
        conn.execute(sql)


def test_location_can_be_emptied(conn, game):
    conn.execute("UPDATE events SET location = NULL")
    assert one(conn, "SELECT location FROM events") is None


def test_deleting_a_game_removes_everything(conn, game):
    conn.execute("DELETE FROM games")
    for table in ("teams", "players", "rounds", "events"):
        assert one(conn, f"SELECT count(*) FROM {table}") == 0
    assert one(conn, "SELECT count(*) FROM accounts") == 1


def test_team_of_another_game_is_refused(conn, game):
    other = one(conn, "INSERT INTO games (host_id, mode) VALUES (%s, 'versus') RETURNING id", game["account"])
    with pytest.raises(errors.ForeignKeyViolation):
        conn.execute(
            "INSERT INTO players (game_id, account_id, team_id) VALUES (%s, %s, %s)",
            (other, game["account"], game["team"]),
        )


def test_repeated_delivery_is_stored_once(conn, game):
    sql = (
        "INSERT INTO actions (game_id, account_id, client_id, received_at)"
        " VALUES (%s, %s, '00000000-0000-0000-0000-000000000001', now())"
    )
    conn.execute(sql, (game["game"], game["account"]))
    with pytest.raises(errors.UniqueViolation):
        conn.execute(sql, (game["game"], game["account"]))


def test_deleted_account_keeps_nothing_personal(conn, game):
    with pytest.raises(errors.CheckViolation):
        conn.execute("UPDATE accounts SET deleted_at = now()")
    conn.execute(
        "INSERT INTO actions (game_id, account_id, client_id, received_at)"
        " VALUES (%s, %s, gen_random_uuid(), now())",
        (game["game"], game["account"]),
    )
    conn.execute("UPDATE accounts SET deleted_at = now(), firebase_uid = NULL")


def test_stored_action_does_not_block_deleting_the_account(conn, game):
    account = one(conn, "INSERT INTO accounts (firebase_uid) VALUES ('u2') RETURNING id")
    for sender in (account, game["account"]):
        conn.execute(
            "INSERT INTO actions (game_id, account_id, client_id, received_at)"
            " VALUES (%s, %s, gen_random_uuid(), now())",
            (game["game"], sender),
        )
    conn.execute("DELETE FROM accounts WHERE id = %s", (account,))
    assert one(conn, "SELECT account_id FROM actions") == game["account"]
