"""`python -m schnapp`: the server on 127.0.0.1:8080, reached from outside only through the tunnel."""

from __future__ import annotations

import logging

import uvicorn

from schnapp import logs
from schnapp.live.protokoll import HOECHSTGROESSE


def main() -> None:
    logs.setup()
    logging.getLogger("schnapp").info("server starts")
    uvicorn.run(
        "schnapp.app:create_app",
        factory=True,
        host="127.0.0.1",
        port=8080,
        log_config=None,  # ours, see logs.py
        limit_concurrency=1000,
        ws_max_size=HOECHSTGROESSE,
        ws_max_queue=4,
        ws_ping_interval=None,  # signs of life are messages of our own (docs/schnittstelle.md)
        access_log=False,  # would contain addresses and full paths
        proxy_headers=False,
        server_header=False,
        timeout_graceful_shutdown=10,
    )


if __name__ == "__main__":
    main()
