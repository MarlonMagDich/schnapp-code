"""A real PostgreSQL for the tests: own throw-away cluster on a random local port.

SCHNAPP_TEST_DATABASE_URL (superuser connection) uses an existing server instead, e.g. in CI.
"""

from __future__ import annotations

import os
import secrets
import socket
import subprocess
import uuid
from pathlib import Path

import psycopg
import pytest
from psycopg.conninfo import make_conninfo

from schnapp.migrate import migrate
from schnapp.spiel.kern import Spiel


def _binaries() -> Path:
    found = sorted(Path("/usr/lib/postgresql").glob("*/bin/initdb"), key=lambda p: int(p.parts[-3]))
    if not found:
        pytest.fail("PostgreSQL server programs are missing; set SCHNAPP_TEST_DATABASE_URL")
    return found[-1].parent


@pytest.fixture(scope="session")
def pg_server(tmp_path_factory):
    if url := os.environ.get("SCHNAPP_TEST_DATABASE_URL"):
        yield url
        return
    base = tmp_path_factory.mktemp("pg")
    programs, data, password = _binaries(), base / "data", secrets.token_hex(16)
    (base / "pw").write_text(password)
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    subprocess.run(
        [
            *(programs / "initdb", "-D", data, "-U", "postgres", "-A", "scram-sha-256"),
            *(f"--pwfile={base / 'pw'}", "-E", "UTF8", "--locale=C.UTF-8", "--no-sync"),
        ],
        check=True,
        capture_output=True,
    )
    options = f"-p {port} -c listen_addresses=127.0.0.1 -c unix_socket_directories='' -c fsync=off"
    control = [programs / "pg_ctl", "-D", data, "-w"]
    log = base / "log"
    started = subprocess.run([*control, "-l", log, "-o", options, "start"], stdout=subprocess.DEVNULL)
    if started.returncode:
        pytest.fail(f"test database did not start: {log.read_text()[-500:]}")
    try:
        yield make_conninfo(
            host="127.0.0.1", port=port, user="postgres", password=password, dbname="postgres"
        )
    finally:
        subprocess.run([*control, "-m", "immediate", "stop"], stdout=subprocess.DEVNULL)


def _create(server: str, template: str = "template0") -> str:
    name = f"t_{uuid.uuid4().hex}"
    with psycopg.connect(server, autocommit=True) as conn:
        conn.execute(f'CREATE DATABASE "{name}" TEMPLATE "{template}"')
    return name


def _drop(server: str, name: str) -> None:
    with psycopg.connect(server, autocommit=True) as conn:
        conn.execute(f'DROP DATABASE "{name}" WITH (FORCE)')


@pytest.fixture(scope="session")
def _template(pg_server):
    name = _create(pg_server)
    migrate(make_conninfo(pg_server, dbname=name))
    yield name
    _drop(pg_server, name)


@pytest.fixture
def empty_database(pg_server):
    name = _create(pg_server)
    yield make_conninfo(pg_server, dbname=name)
    _drop(pg_server, name)


@pytest.fixture
def database(pg_server, _template):
    """Connection string of an own, migrated database."""
    name = _create(pg_server, _template)
    yield make_conninfo(pg_server, dbname=name)
    _drop(pg_server, name)


@pytest.fixture(autouse=True)
def ohne_ortungswache():
    """Games about other things play without locations; `test_ortung.py` switches the watch on again."""
    with pytest.MonkeyPatch.context() as eigener:  # a test may undo its own changes earlier
        eigener.setattr(Spiel, "ortung_ueberwachen", False)
        yield
