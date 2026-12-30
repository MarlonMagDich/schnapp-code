"""Forward-only schema migrations: `python -m schnapp.migrate`.

Files `migrations/NNNN_name.sql` run in order, each in its own transaction. A deployment that fails its
health check returns to the previous code but keeps the schema, so a migration must stay usable for the
previous version: add first, remove in a later deployment.
"""

from __future__ import annotations

import hashlib
import re
import sys
from importlib import resources

import psycopg

from schnapp.settings import Settings

LOCK = 0x5C48_4E41  # any constant: only one migration run at a time
NAME = re.compile(r"^(\d{4})_[a-z0-9_]+\.sql$")


class MigrationError(RuntimeError):
    pass


def available() -> list[tuple[int, str, str]]:
    found = []
    for entry in resources.files("schnapp").joinpath("migrations").iterdir():
        if match := NAME.match(entry.name):
            found.append((int(match[1]), entry.name, entry.read_text(encoding="utf-8")))
    found.sort()
    if [number for number, _, _ in found] != list(range(1, len(found) + 1)):
        raise MigrationError("migration numbers must be 1, 2, 3 … without gaps")
    return found


def migrate(database_url: str, migrations: list[tuple[int, str, str]] | None = None) -> list[str]:
    """Apply what is missing and return the names of the applied files."""
    migrations = available() if migrations is None else migrations
    applied = []
    with psycopg.connect(database_url, autocommit=True) as conn:
        conn.execute("SET lock_timeout = '30s'")
        conn.execute("SELECT pg_advisory_lock(%s)", (LOCK,))
        conn.execute(
            "CREATE TABLE IF NOT EXISTS schema_migrations (number integer PRIMARY KEY, name text NOT NULL,"
            " checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())"
        )
        done = dict(conn.execute("SELECT number, checksum FROM schema_migrations").fetchall())
        for number, name, sql in migrations:
            checksum = hashlib.sha256(sql.encode()).hexdigest()
            if number in done:
                if done[number] != checksum:
                    raise MigrationError(f"{name} was changed after it had been applied")
                continue
            with conn.transaction():
                conn.execute(sql)
                conn.execute(
                    "INSERT INTO schema_migrations (number, name, checksum) VALUES (%s, %s, %s)",
                    (number, name, checksum),
                )
            applied.append(name)
    return applied


def main() -> int:
    applied = migrate(Settings.from_env().database_url)
    print(f"migrations applied: {', '.join(applied) or 'none'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
