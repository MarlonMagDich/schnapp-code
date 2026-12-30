"""What endpoints ask for: a checked sign-in or an account."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Annotated
from uuid import UUID

from fastapi import Depends, Request
from psycopg_pool import AsyncConnectionPool

from schnapp.auth import AuthUnavailable, Identity, InvalidToken
from schnapp.errors import ApiError
from schnapp.live.protokoll import AELTESTES, KOPFZEILE


@dataclass(frozen=True)
class Account:
    id: UUID


def check_version(request: Request) -> None:
    """Requests without the header come from no app (health check, tests by hand)."""
    number = request.headers.get(KOPFZEILE)
    if number is not None and not (number.isascii() and number.isdigit() and int(number[:9]) >= AELTESTES):
        raise ApiError("app_veraltet")


async def signed_in(request: Request) -> Identity:
    check_version(request)
    scheme, _, token = request.headers.get("authorization", "").partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        raise ApiError("anmeldung_fehlt", {"WWW-Authenticate": "Bearer"})
    verifier = request.app.state.verifier
    if verifier is None:
        raise ApiError("nicht_verfuegbar")
    try:
        identity = await verifier.verify(token.strip())
    except InvalidToken:
        raise ApiError("anmeldung_ungueltig", {"WWW-Authenticate": "Bearer"}) from None
    except AuthUnavailable:
        raise ApiError("nicht_verfuegbar", {"Retry-After": "10"}) from None
    if not request.app.state.account_limiter.allow(identity.uid):
        raise ApiError("zu_viele_anfragen", {"Retry-After": "10"})
    return identity


async def load_account(pool: AsyncConnectionPool, uid: str) -> Account:
    async with pool.connection() as conn:
        cursor = await conn.execute(
            "SELECT id, blocked_at IS NOT NULL FROM accounts WHERE firebase_uid = %s",
            (uid,),
        )
        row = await cursor.fetchone()
    if row is None:
        raise ApiError("konto_fehlt")
    if row[1]:
        raise ApiError("konto_gesperrt")
    return Account(row[0])


async def current_account(request: Request, identity: Annotated[Identity, Depends(signed_in)]) -> Account:
    return await load_account(request.app.state.pool, identity.uid)


SignedIn = Annotated[Identity, Depends(signed_in)]
CurrentAccount = Annotated[Account, Depends(current_account)]
