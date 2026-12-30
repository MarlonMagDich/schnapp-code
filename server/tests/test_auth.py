import base64
import hmac

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from firebase import PROJECT, FakeFirebase, new_key

from schnapp.auth import AuthUnavailable, InvalidToken, Revocations, SigningKeys, TokenVerifier

NOW = 1_800_000_000


class Clock:
    now = float(NOW)

    def __call__(self):
        return self.now


@pytest.fixture(scope="module")
def shared():
    return FakeFirebase()  # generating keys is slow


@pytest.fixture
def firebase(shared):
    shared.users = {"u1": {"localId": "u1", "validSince": "0"}}
    shared.down = False
    shared.calls = dict.fromkeys(shared.calls, 0)
    return shared


@pytest.fixture
def clock():
    return Clock()


@pytest.fixture
async def verifier(firebase, clock):
    async with httpx.AsyncClient(transport=firebase.transport) as client:
        yield TokenVerifier(
            PROJECT, SigningKeys(client, clock), Revocations(client, firebase.account, clock), clock
        )


async def test_valid_token(verifier, firebase):
    identity = await verifier.verify(firebase.token(now=NOW))
    assert (identity.uid, identity.auth_time) == ("u1", NOW - 5)
    await verifier.verify(firebase.token(now=NOW))
    assert firebase.calls == {"keys": 1, "lookup": 1, "oauth": 1}


@pytest.mark.parametrize(
    "change",
    [
        {"aud": "anderes-projekt"},
        {"iss": "https://securetoken.google.com/anderes-projekt"},
        {"exp": NOW - 11},
        {"iat": NOW + 60},
        {"auth_time": NOW + 60},
        {"exp": True},
        {"sub": ""},
        {"sub": "x" * 129},
        {"without": ["sub"]},
        {"without": ["exp"]},
        {"without": ["auth_time"]},
        {"kid": None},
        {"kid": "k2"},
        {"key": "x" * 40, "algorithm": "HS256"},
        {"algorithm": "none"},
    ],
    ids=str,
)
async def test_refused(verifier, firebase, change):
    with pytest.raises(InvalidToken):
        await verifier.verify(firebase.token(now=NOW, **change))


async def test_foreign_signature(verifier, firebase):
    with pytest.raises(InvalidToken):
        await verifier.verify(firebase.token(now=NOW, key=new_key()))


async def test_public_key_as_hmac_secret(verifier, firebase):
    # PyJWT refuses to build such a token, so it is put together by hand
    public = firebase.key.public_key().public_bytes(Encoding.PEM, PublicFormat.SubjectPublicKeyInfo)
    _, payload, _ = firebase.token(now=NOW).split(".")
    header = base64.urlsafe_b64encode(b'{"alg":"HS256","kid":"k1"}').decode().rstrip("=")
    signature = hmac.digest(public, f"{header}.{payload}".encode(), "sha256")
    with pytest.raises(InvalidToken):
        await verifier.verify(
            f"{header}.{payload}.{base64.urlsafe_b64encode(signature).decode().rstrip('=')}"
        )


@pytest.mark.parametrize("token", ["", "a.b.c", "x" * 9000, "ü.ü.ü"])
async def test_garbage(verifier, token):
    with pytest.raises(InvalidToken):
        await verifier.verify(token)


async def test_revoked_sign_in(verifier, firebase, clock):
    token = firebase.token(now=NOW)
    await verifier.verify(token)
    firebase.users["u1"]["validSince"] = str(NOW)
    clock.now += Revocations.FRESH
    with pytest.raises(InvalidToken):
        await verifier.verify(token)
    clock.now += 10
    await verifier.verify(firebase.token(now=clock.now))  # signed in again


@pytest.mark.parametrize("users", [{}, {"u1": {"localId": "u1", "disabled": True}}])
async def test_deleted_or_disabled(verifier, firebase, users):
    firebase.users = users
    with pytest.raises(InvalidToken):
        await verifier.verify(firebase.token(now=NOW))


async def test_outage(verifier, firebase, clock):
    token = firebase.token(now=NOW)
    firebase.down = True
    with pytest.raises(AuthUnavailable):
        await verifier.verify(token)
    firebase.down = False
    clock.now += SigningKeys.RETRY_AFTER
    await verifier.verify(token)
    firebase.down = True
    clock.now += Revocations.FRESH
    await verifier.verify(token)  # last answer still counts
    clock.now += Revocations.STALE
    with pytest.raises(AuthUnavailable):
        await verifier.verify(token)


async def test_unknown_key_does_not_flood_google(verifier, firebase):
    for _ in range(5):
        with pytest.raises(InvalidToken):
            await verifier.verify(firebase.token(now=NOW, kid="k9"))
    assert firebase.calls["keys"] == 1


def test_token_helper_signs_for_real(firebase):
    with pytest.raises(jwt.ExpiredSignatureError):
        jwt.decode(
            firebase.token(now=1000), firebase.key.public_key(), algorithms=["RS256"], audience=PROJECT
        )
