"""Stand-in for Google with own keys."""

from __future__ import annotations

import json
import time

import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

from schnapp import auth, google, push

PROJECT = "schnapp-test"


def new_key() -> rsa.RSAPrivateKey:
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


def pem(key: rsa.RSAPrivateKey) -> str:
    return key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ).decode()


class FakeFirebase:
    def __init__(self):
        self.key, self.account_key = new_key(), new_key()
        self.users: dict[str, dict] = {"u1": {"localId": "u1", "validSince": "0"}}
        self.down = False
        self.delete_status = 200
        self.exchange_lost = False  # carried out, but the answer never arrives
        self.emails: list[dict] = []
        self.pushes: list[dict] = []
        self.push_status: list[int] = []  # answers to the next push messages, then 200
        self.calls = {"keys": 0, "lookup": 0, "oauth": 0}
        self.account = {
            "project_id": PROJECT,
            "client_email": "server@example.test",
            "private_key": pem(self.account_key),
        }
        self.transport = httpx.MockTransport(self._answer)

    def _answer(self, request: httpx.Request) -> httpx.Response:
        if self.down:
            raise httpx.ConnectError("down", request=request)
        url = str(request.url)
        if url == auth.KEYS_URL:
            self.calls["keys"] += 1
            key = json.loads(jwt.algorithms.RSAAlgorithm.to_jwk(self.key.public_key()))
            keys = [{**key, "kid": "k1", "alg": "RS256", "use": "sig"}]
            return httpx.Response(200, json={"keys": keys}, headers={"cache-control": "public, max-age=1000"})
        if url == google.OAUTH_URL:
            self.calls["oauth"] += 1
            assertion = dict(x.split("=", 1) for x in request.content.decode().split("&"))["assertion"]
            jwt.decode(
                assertion,
                self.account_key.public_key(),
                algorithms=["RS256"],
                audience=google.OAUTH_URL,
                options={"verify_exp": False, "verify_iat": False},
            )
            return httpx.Response(200, json={"access_token": "zugriff", "expires_in": 3600})
        if url == auth.LOOKUP_URL.format(project=PROJECT):
            self.calls["lookup"] += 1
            assert request.headers["authorization"] == "Bearer zugriff"
            frage = json.loads(request.content)
            users = [
                u
                for u in self.users.values()
                if u["localId"] in frage.get("localId", ()) or u.get("email") in frage.get("email", ())
            ]
            return httpx.Response(200, json={"users": users} if users else {})
        if url == auth.SEND_LINK_URL.format(project=PROJECT):
            assert request.headers["authorization"] == "Bearer zugriff"
            frage = json.loads(request.content)
            # Like Firebase: only for a sign-in of the account
            uid = frage.get("idToken", "").removeprefix("sitzung-")
            if frage["requestType"] != "VERIFY_EMAIL" or uid not in self.users:
                return httpx.Response(400, json={"error": {"message": "INVALID_ID_TOKEN"}})
            self.emails.append(frage | {"email": self.users[uid]["email"]})
            return httpx.Response(200, json={})
        if url == auth.EXCHANGE_URL:
            ausweis = jwt.decode(
                json.loads(request.content)["token"],
                self.account_key.public_key(),
                algorithms=["RS256"],
                audience=auth.EXCHANGE_AUDIENCE,
            )
            uid = ausweis["uid"]
            neu = uid not in self.users
            self.users.setdefault(uid, {"localId": uid, "validSince": "0"})
            if self.exchange_lost:
                raise httpx.ReadTimeout("lost", request=request)
            return httpx.Response(200, json={"idToken": f"sitzung-{uid}", "isNewUser": neu})
        if url == auth.DELETE_URL.format(project=PROJECT):
            assert request.headers["authorization"] == "Bearer zugriff"
            if self.delete_status != 200:
                return httpx.Response(self.delete_status, json={})
            if self.users.pop(json.loads(request.content)["localId"], None) is None:
                return httpx.Response(400, json={"error": {"message": "USER_NOT_FOUND"}})
            return httpx.Response(200, json={})
        if url == push.SEND_URL.format(project=PROJECT):
            assert request.headers["authorization"] == "Bearer zugriff"
            self.pushes.append(json.loads(request.content))
            return httpx.Response(self.push_status.pop(0) if self.push_status else 200, json={})
        return httpx.Response(404)

    def token(self, *, key=None, kid="k1", algorithm="RS256", without=(), now=None, **claims) -> str:
        now = int(time.time() if now is None else now)
        payload = {
            "iss": f"https://securetoken.google.com/{PROJECT}",
            "aud": PROJECT,
            "sub": "u1",
            "iat": now - 5,
            "auth_time": now - 5,
            "exp": now + 3595,
        } | claims
        for name in without:
            del payload[name]
        key = None if algorithm == "none" else key or self.key
        return jwt.encode(payload, key, algorithm=algorithm, headers={"kid": kid} if kid else None)
