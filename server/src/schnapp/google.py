"""Access tokens of the Firebase service account, one per purpose."""

from __future__ import annotations

import asyncio
import time
from collections.abc import Callable

import httpx
import jwt

OAUTH_URL = "https://oauth2.googleapis.com/token"


class GoogleAccess:
    def __init__(
        self, client: httpx.AsyncClient, account: dict, scope: str, clock: Callable[[], float] = time.time
    ):
        self._client, self._account, self._scope, self._clock = client, account, scope, clock
        self._token = ""
        self._token_until = 0.0
        self._lock = asyncio.Lock()

    async def token(self) -> str:
        """Raises the errors of httpx, jwt or a malformed answer."""
        async with self._lock:
            now = self._clock()
            if now >= self._token_until:
                claims = {
                    "iss": self._account["client_email"],
                    "scope": self._scope,
                    "aud": OAUTH_URL,
                    "iat": int(now),
                    "exp": int(now) + 3600,
                }
                response = await self._client.post(
                    OAUTH_URL,
                    data={
                        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                        "assertion": jwt.encode(claims, self._account["private_key"], algorithm="RS256"),
                    },
                )
                response.raise_for_status()
                answer = response.json()
                self._token = answer["access_token"]
                self._token_until = now + int(answer["expires_in"]) - 300
            return self._token
