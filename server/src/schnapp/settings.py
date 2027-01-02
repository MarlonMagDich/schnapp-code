"""Configuration, read only from the environment (SCHNAPP_*)."""

from __future__ import annotations

import base64
import json
import os
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path

from schnapp.mitteilungen import IMMER, SCHALTER
from schnapp.spiel.karten import KARTEN, ZEIT


class SettingsError(RuntimeError):
    """A required variable is missing or invalid. Never contains the value."""


@dataclass(frozen=True)
class Settings:
    # repr=False: the connection string contains the password
    database_url: str = field(repr=False)
    photo_dir: Path
    version: str = "dev"
    firebase_project: str | None = None
    firebase_service_account: dict | None = field(default=None, repr=False)
    pool_size: int = 5
    max_body_bytes: int = 64 * 1024
    # Many players can share one address of a mobile network, therefore far more than per account
    rate_per_address: int = 900
    rate_per_account: int = 240
    min_free_disk_mb: int = 500
    cards_off: frozenset[str] = frozenset()  # kinds of cards nobody draws or plays any more
    push_off: frozenset[str] = frozenset()  # kinds of notifications nobody gets any more
    # Services of others, exchangeable without a new app. None: switched off (`aus`)
    place_search_url: str | None = "https://nominatim.openstreetmap.org"
    overpass_urls: tuple[str, ...] = (
        "https://overpass.private.coffee/api/interpreter",
        "https://ovp.dresel.systems/api{region}/interpreter",
    )
    timetable_url: str | None = "https://api.transitous.org/api/v6/one-to-all"
    map_tiles_url: str = "https://tiles.openfreemap.org/planet"
    map_glyphs_url: str = "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf"
    # Address in invitation links; old addresses keep working as long as they lead here
    public_url: str = "https://schnapp.marlonmagdich.de"
    # How this server names itself there, as Nominatim and OpenFreeMap demand; the timetable service gets
    # version and `public_url` as well
    user_agent: str = "Schnapp-Spiel/1.0"

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> Settings:
        env = os.environ if env is None else env

        def text(name: str) -> str | None:
            return env.get(f"SCHNAPP_{name}", "").strip() or None

        def required(name: str) -> str:
            value = text(name)
            if value is None:
                raise SettingsError(f"SCHNAPP_{name} is missing")
            return value

        def number(name: str, default: int) -> int:
            value = text(name)
            if value is None:
                return default
            if not value.isascii() or not value.isdigit() or int(value) == 0:
                raise SettingsError(f"SCHNAPP_{name} must be a positive whole number")
            return int(value)

        def addresses(name: str, default: tuple[str, ...]) -> tuple[str, ...]:
            value = text(name)
            if value is None:
                return default
            if value == "aus":
                return ()
            urls = tuple(url.strip().rstrip("/") for url in value.split(","))
            if not all(url.startswith("https://") for url in urls):
                raise SettingsError(f"SCHNAPP_{name} must be https addresses or 'aus'")
            return urls

        def address(name: str, default: str) -> str:
            urls = addresses(name, (default,))
            if len(urls) != 1:
                raise SettingsError(f"SCHNAPP_{name} must be one https address")
            return urls[0]

        cards_off = frozenset(k.strip() for k in (text("CARDS_OFF") or "").split(",") if k.strip())
        if unknown := cards_off - KARTEN.keys():
            raise SettingsError(f"SCHNAPP_CARDS_OFF: unknown card {', '.join(sorted(unknown))}")
        if not any(k.sorte == ZEIT and k.art not in cards_off for k in KARTEN.values()):
            raise SettingsError("SCHNAPP_CARDS_OFF must leave a time bonus in the deck")
        push_off = frozenset(k.strip() for k in (text("PUSH_OFF") or "").split(",") if k.strip())
        if unknown := push_off - (SCHALTER.keys() - {IMMER}):
            raise SettingsError(f"SCHNAPP_PUSH_OFF: unknown or never off: {', '.join(sorted(unknown))}")
        account = None
        if (encoded := text("FIREBASE_SERVICE_ACCOUNT")) is not None:
            try:
                account = json.loads(base64.b64decode(encoded, validate=True))
                project = account["project_id"]
            except (ValueError, KeyError, TypeError):
                # `from None`: the original error quotes the content
                raise SettingsError(
                    "SCHNAPP_FIREBASE_SERVICE_ACCOUNT must be a service account file in base64"
                ) from None
        else:
            project = None
        return cls(
            database_url=required("DATABASE_URL"),
            photo_dir=Path(required("PHOTO_DIR")),
            version=text("VERSION") or "dev",
            firebase_project=text("FIREBASE_PROJECT") or project,
            firebase_service_account=account,
            pool_size=number("POOL_SIZE", cls.pool_size),
            max_body_bytes=number("MAX_BODY_BYTES", cls.max_body_bytes),
            rate_per_address=number("RATE_PER_ADDRESS", cls.rate_per_address),
            rate_per_account=number("RATE_PER_ACCOUNT", cls.rate_per_account),
            min_free_disk_mb=number("MIN_FREE_DISK_MB", cls.min_free_disk_mb),
            cards_off=cards_off,
            push_off=push_off,
            place_search_url=next(iter(addresses("PLACE_SEARCH_URL", (cls.place_search_url,))), None),
            overpass_urls=addresses("OVERPASS_URLS", cls.overpass_urls),
            timetable_url=next(iter(addresses("TIMETABLE_URL", (cls.timetable_url,))), None),
            map_tiles_url=address("MAP_TILES_URL", cls.map_tiles_url),
            map_glyphs_url=address("MAP_GLYPHS_URL", cls.map_glyphs_url),
            public_url=address("PUBLIC_URL", cls.public_url),
            user_agent=text("USER_AGENT") or cls.user_agent,
        )
