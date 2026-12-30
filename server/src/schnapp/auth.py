"""Checks Firebase ID tokens. Firebase only says who somebody is; everything else is our own data.

Checked: signature with Google's current keys, project, expiry, and whether the sign-in was revoked or
the Firebase account disabled or deleted (asked at most once a minute per account).
"""

from __future__ import annotations

import asyncio
import re
import time
from collections import OrderedDict
from collections.abc import Callable
from contextlib import suppress
from dataclasses import dataclass

import httpx
import jwt

from schnapp.google import GoogleAccess

KEYS_URL = "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com"
LOOKUP_URL = "https://identitytoolkit.googleapis.com/v1/projects/{project}/accounts:lookup"
SEND_LINK_URL = "https://identitytoolkit.googleapis.com/v1/projects/{project}/accounts:sendOobCode"
EXCHANGE_URL = "https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken"
EXCHANGE_AUDIENCE = (
    "https://identitytoolkit.googleapis.com/google.identity.identitytoolkit.v1.IdentityToolkit"
)
DELETE_URL = "https://identitytoolkit.googleapis.com/v1/projects/{project}/accounts:delete"
SCOPE = "https://www.googleapis.com/auth/identitytoolkit"
LEEWAY = 10  # seconds of clock difference
SITZUNG_FRIST = 300  # seconds in which Firebase accepts the sign-in of the server for an account
MAX_TOKEN_LENGTH = 8192


class InvalidToken(Exception):
    """The sign-in does not count (wrong, expired, revoked). Never contains token contents."""


class AuthUnavailable(Exception):
    """Cannot be decided now: Firebase not configured or not reachable."""


@dataclass(frozen=True)
class Identity:
    uid: str
    auth_time: int
    expires_at: int
    per_email: bool = False  # password or email link: the token does not say which


class SigningKeys:
    """Google's public keys, kept as long as Google allows."""

    RETRY_AFTER = 30  # an unknown key id asks Google at most this often

    def __init__(self, client: httpx.AsyncClient, clock: Callable[[], float] = time.time):
        self._client, self._clock = client, clock
        self._keys: dict[str, jwt.PyJWK] = {}
        self._fresh_until = 0.0
        self._last_attempt = float("-inf")
        self._lock = asyncio.Lock()

    async def get(self, kid: str) -> jwt.PyJWK:
        if kid in self._keys and self._clock() < self._fresh_until:
            return self._keys[kid]
        async with self._lock:
            now = self._clock()
            stale = now >= self._fresh_until
            if (stale or kid not in self._keys) and now - self._last_attempt >= self.RETRY_AFTER:
                self._last_attempt = now
                await self._load(now)
            if self._clock() >= self._fresh_until:
                raise AuthUnavailable("signing keys not available")
            if kid not in self._keys:
                raise InvalidToken("unknown key")
            return self._keys[kid]

    async def _load(self, now: float) -> None:
        try:
            response = await self._client.get(KEYS_URL)
            response.raise_for_status()
            keys = {k["kid"]: jwt.PyJWK(k, algorithm="RS256") for k in response.json()["keys"]}
        except (httpx.HTTPError, ValueError, KeyError, TypeError, jwt.PyJWTError):
            return  # keys that are still valid stay in use
        match = re.search(r"max-age=(\d+)", response.headers.get("cache-control", ""))
        self._keys = keys
        self._fresh_until = now + min(int(match[1]) if match else 3600, 86400)


class Revocations:
    """Asks Firebase whether sign-ins of an account still count."""

    FRESH = 60  # seconds until the next question
    STALE = 900  # an outage at Google must not end a running game: the last answer counts this long
    MAX_ENTRIES = 10_000

    def __init__(self, client: httpx.AsyncClient, account: dict, clock: Callable[[], float] = time.time):
        self._client, self._clock = client, clock
        self._url = LOOKUP_URL.format(project=account["project_id"])
        self._access = GoogleAccess(client, account, SCOPE, clock)
        # uid -> (asked at, sign-ins count from then on (None = disabled or deleted), email link redeemed)
        self._known: OrderedDict[str, tuple[float, int | None, bool]] = OrderedDict()

    async def check(self, identity: Identity) -> None:
        now = self._clock()
        known = self._known.get(identity.uid)
        # An answer from before this sign-in does not know yet whether it came from an email link
        neuer = identity.per_email and known is not None and identity.auth_time + LEEWAY >= known[0]
        if known is None or neuer or now - known[0] >= self.FRESH:
            try:
                known = (now, *await self._stand(identity.uid))
            except (httpx.HTTPError, ValueError, KeyError, TypeError, AttributeError, jwt.PyJWTError):
                # Without a newer answer nobody can tell a password from an email link: closed, not open
                if known is None or neuer or now - known[0] >= self.STALE:
                    raise AuthUnavailable("revocation check failed") from None
            else:
                self._known[identity.uid] = known
                self._known.move_to_end(identity.uid)
                while len(self._known) > self.MAX_ENTRIES:
                    self._known.popitem(last=False)
        self._zulassen(identity, known[1], known[2])

    async def check_now(self, identity: Identity) -> None:
        """Asks Firebase in any case; neither a kept answer nor an outage counts as valid."""
        try:
            since, link = await self._stand(identity.uid)
        except (httpx.HTTPError, ValueError, KeyError, TypeError, AttributeError, jwt.PyJWTError):
            raise AuthUnavailable("revocation check failed") from None
        self._zulassen(identity, since, link)

    @staticmethod
    def _zulassen(identity: Identity, since: int | None, link: bool) -> None:
        if since is None or identity.auth_time < since:
            raise InvalidToken("revoked")
        # Nothing of ours sends or redeems sign-in links of Firebase: such a sign-in opens nothing
        if link and identity.per_email:
            raise InvalidToken("email link")

    def vergessen(self, uid: str) -> None:
        """The identity was deleted: its tokens count no longer, although the last answer is still fresh."""
        self._known[uid] = (self._clock(), None, False)
        self._known.move_to_end(uid)

    async def _stand(self, uid: str) -> tuple[int | None, bool]:
        response = await self._client.post(
            self._url,
            json={"localId": [uid]},
            headers={"Authorization": f"Bearer {await self._access.token()}"},
        )
        response.raise_for_status()
        users = response.json().get("users") or []
        if not users or users[0].get("disabled"):
            return None, False
        return int(users[0].get("validSince", 0)), users[0].get("emailLinkSignin") is True


class Identities:
    """The sign-ins stored at Firebase."""

    def __init__(self, client: httpx.AsyncClient, account: dict, clock: Callable[[], float] = time.time):
        self._client, self._project = client, account["project_id"]
        self._account, self._clock = account, clock
        self._access = GoogleAccess(client, account, SCOPE, clock)

    async def _fragen(self, url: str, inhalt: dict, kopf: dict | None = None) -> httpx.Response:
        return await self._client.post(
            url.format(project=self._project),
            json=inhalt,
            headers={"Authorization": f"Bearer {await self._access.token()}"} | (kopf or {}),
        )

    async def loeschen(self, uid: str) -> None:
        """Raises unless the identity is gone afterwards."""
        antwort = await self._fragen(DELETE_URL, {"localId": uid})
        if antwort.status_code == 400 and "USER_NOT_FOUND" in antwort.text:
            return
        antwort.raise_for_status()

    async def vorhanden(self, uids: list[str]) -> set[str]:
        """Which of at most 100 exist."""
        antwort = await self._fragen(LOOKUP_URL, {"localId": uids})
        antwort.raise_for_status()
        return {u["localId"] for u in antwort.json().get("users") or []}

    async def fuer_loeschlink(self, email: str) -> str | None:
        """The account with this address, if a link may go there: only Apple sign-ins without a password.

        The email contains a code of Firebase that confirms the address. On an address that is already
        confirmed it changes nothing, so accounts with an unconfirmed one get no email.
        """
        antwort = await self._fragen(LOOKUP_URL, {"email": [email]})
        antwort.raise_for_status()
        users = antwort.json().get("users") or []
        if not users:
            return None
        nutzer = users[0]
        apple = any(p.get("providerId") == "apple.com" for p in nutzer.get("providerUserInfo") or [])
        if not apple or nutzer.get("emailVerified") is not True or nutzer.get("passwordUpdatedAt"):
            return None
        return nutzer["localId"]

    async def leer_neu_angelegt(self, uid: str) -> bool:
        """Exists without address and provider: only our own sign-in in `sitzung` leaves such an identity."""
        antwort = await self._fragen(LOOKUP_URL, {"localId": [uid]})
        antwort.raise_for_status()
        return any(
            not u.get("email") and not u.get("providerUserInfo") for u in antwort.json().get("users") or []
        )

    async def sitzung(self, uid: str) -> str | None:
        """A sign-in of the account for `link_senden`, never for anybody else; None if it no longer exists.

        Firebase creates a missing identity again. After an error it may therefore be there: the caller has to
        remember the uid beforehand and check it later, but not before SITZUNG_FRIST seconds have passed.
        """
        jetzt = int(self._clock())
        ausweis = {
            "iss": self._account["client_email"],
            "sub": self._account["client_email"],
            "aud": EXCHANGE_AUDIENCE,
            "iat": jetzt,
            "exp": jetzt + SITZUNG_FRIST,
            "uid": uid,
        }
        token = jwt.encode(ausweis, self._account["private_key"], algorithm="RS256")
        antwort = await self._fragen(EXCHANGE_URL, {"token": token, "returnSecureToken": True})
        antwort.raise_for_status()
        anmeldung = antwort.json()
        if anmeldung.get("isNewUser"):  # deleted in the meantime: Firebase has just created it again
            await self.loeschen(uid)
            return None
        return anmeldung["idToken"]

    async def link_senden(self, sitzung: str, ziel: str) -> None:
        """Email in German to the address of the account, with a link that leads to `ziel`.

        Firebase's email for confirming an address: its code gives no session and sets no password, unlike
        the one of a sign-in link. Firebase sends it only for a sign-in of the account, see `sitzung`.
        """
        antwort = await self._fragen(
            SEND_LINK_URL,
            {"requestType": "VERIFY_EMAIL", "idToken": sitzung, "continueUrl": ziel},
            {"X-Firebase-Locale": "de"},
        )
        antwort.raise_for_status()


class TokenVerifier:
    def __init__(
        self,
        project: str,
        keys: SigningKeys,
        revocations: Revocations,
        clock: Callable[[], float] = time.time,
    ):
        self._project, self._keys, self._revocations, self._clock = project, keys, revocations, clock

    async def verify(self, token: str) -> Identity:
        if len(token) > MAX_TOKEN_LENGTH:
            raise InvalidToken("too long")
        try:
            header = jwt.get_unverified_header(token)
        except jwt.PyJWTError:
            raise InvalidToken("malformed") from None
        kid = header.get("kid")
        if header.get("alg") != "RS256" or not isinstance(kid, str):
            raise InvalidToken("wrong algorithm")
        key = await self._keys.get(kid)
        try:
            claims = jwt.decode(
                token,
                key,
                algorithms=["RS256"],
                audience=self._project,
                issuer=f"https://securetoken.google.com/{self._project}",
                # Times are checked below with our own clock
                options={
                    "require": ["exp", "iat", "aud", "iss", "sub", "auth_time"],
                    "verify_exp": False,
                    "verify_iat": False,
                    "verify_nbf": False,
                },
            )
        except jwt.PyJWTError as error:
            raise InvalidToken(type(error).__name__) from None
        uid, now = claims["sub"], self._clock()
        times = [claims["exp"], claims["iat"], claims["auth_time"]]
        if any(isinstance(t, bool) or not isinstance(t, int) for t in times):
            raise InvalidToken("times")
        expires_at, issued_at, auth_time = times
        if now >= expires_at + LEEWAY:
            raise InvalidToken("expired")
        if issued_at > now + LEEWAY or auth_time > now + LEEWAY:
            raise InvalidToken("from the future")
        if not isinstance(uid, str) or not 1 <= len(uid) <= 128:
            raise InvalidToken("subject")
        firebase = claims.get("firebase")
        per_email = isinstance(firebase, dict) and firebase.get("sign_in_provider") == "password"
        identity = Identity(uid=uid, auth_time=auth_time, expires_at=expires_at, per_email=per_email)
        await self._revocations.check(identity)
        return identity

    def vergessen(self, uid: str) -> None:
        self._revocations.vergessen(uid)

    async def jetzt_gueltig(self, identity: Identity) -> None:
        await self._revocations.check_now(identity)

    async def still_valid(self, identity: Identity) -> None:
        """For long connections: raises when the sign-in was revoked since. An outage ends no connection."""
        with suppress(AuthUnavailable):
            await self._revocations.check(identity)
