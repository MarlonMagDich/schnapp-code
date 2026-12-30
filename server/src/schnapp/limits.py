"""Outermost layer of every request: rate per address, size of the body, one log line, safe errors."""

from __future__ import annotations

import ipaddress
import logging
import re
import time
from collections import OrderedDict
from collections.abc import Callable

from starlette.types import ASGIApp, Message, Receive, Scope, Send

from schnapp.errors import error_response
from schnapp.logs import describe

log = logging.getLogger("schnapp.request")


class RateLimiter:
    """Token bucket per key: a burst up to the minute's amount, then evenly spread. Memory is bounded."""

    MAX_KEYS = 20_000

    def __init__(self, per_minute: int, clock: Callable[[], float] = time.monotonic):
        self._capacity, self._clock = float(per_minute), clock
        self._buckets: OrderedDict[str, tuple[float, float]] = OrderedDict()

    def allow(self, key: str) -> bool:
        now = self._clock()
        left, since = self._buckets.get(key, (self._capacity, now))
        left = min(self._capacity, left + (now - since) * self._capacity / 60)
        allowed = left >= 1
        self._buckets[key] = (left - 1 if allowed else left, now)
        self._buckets.move_to_end(key)
        if len(self._buckets) > self.MAX_KEYS:
            self._buckets.popitem(last=False)
        return allowed


def client_key(scope: Scope) -> str | None:
    """Address of the phone as reported by Cloudflare. The port is only reachable through the tunnel, so the
    header is reliable; without it the request comes from this machine (health check)."""
    for name, value in scope["headers"]:
        if name == b"cf-connecting-ip":
            try:
                address = ipaddress.ip_address(value.decode("ascii"))
            except ValueError:
                return "invalid"
            if address.version == 6:  # one connection usually owns a whole /64
                return str(ipaddress.ip_network((address, 64), strict=False))
            return str(address)
    return None


class TooLarge(Exception):
    pass


class Gate:
    def __init__(
        self,
        app: ASGIApp,
        limiter: RateLimiter,
        max_body: int,
        streamed: re.Pattern[str] | None = None,
    ):
        """`streamed`: paths whose handler reads the body itself, with an own limit, after its checks."""
        self.app, self.limiter, self.max_body, self.streamed = app, limiter, max_body, streamed

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "lifespan":
            return await self.app(scope, receive, send)
        key = client_key(scope)
        allowed = key is None or self.limiter.allow(key)
        if scope["type"] == "websocket":
            if not allowed:
                return await send({"type": "websocket.close", "code": 1008})
            try:
                return await self.app(scope, receive, send)
            except Exception as error:
                log.error("websocket %s", describe(error))
                return None

        started, status = time.monotonic(), 0

        async def send_logged(message: Message) -> None:
            nonlocal status
            if message["type"] == "http.response.start":
                status = message["status"]
                headers = message.setdefault("headers", [])
                present = {name.lower() for name, _ in headers}
                # Nothing of a game may stay in a cache between server and phone
                if b"cache-control" not in present:
                    headers.append((b"cache-control", b"no-store"))
                headers.append((b"x-content-type-options", b"nosniff"))
            await send(message)

        try:
            if not allowed:
                await error_response("zu_viele_anfragen", {"Retry-After": "10"})(scope, receive, send_logged)
            else:
                selbst = self.streamed is not None and self.streamed.fullmatch(scope["path"])
                await self.app(scope, receive if selbst else await self._read(scope, receive), send_logged)
        except TooLarge:
            await error_response("zu_gross", {"Connection": "close"})(scope, receive, send_logged)
        except Exception as error:
            log.error("request %s", describe(error))
            if not status:
                await error_response("serverfehler")(scope, receive, send_logged)
        finally:
            # The pattern of the route, never the real path: paths contain ids and invitation codes
            route = getattr(scope.get("route"), "path", "-")
            if route != "/healthz" or status != 200:
                log.info("%s %s %s %dms", scope["method"], route, status, (time.monotonic() - started) * 1000)

    async def _read(self, scope: Scope, receive: Receive) -> Receive:
        """Read the body up to the limit, so that a missing or wrong Content-Length does not help."""
        for name, value in scope["headers"]:
            if name == b"content-length" and (not value.isdigit() or int(value) > self.max_body):
                raise TooLarge
        messages: list[Message] = []
        size = 0
        while True:
            message = await receive()
            messages.append(message)
            size += len(message.get("body", b""))
            if size > self.max_body:
                raise TooLarge
            if message["type"] != "http.request" or not message.get("more_body"):
                break
        messages.reverse()

        async def replay() -> Message:
            return messages.pop() if messages else await receive()

        return replay
