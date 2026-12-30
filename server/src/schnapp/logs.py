"""Log lines without locations, tokens, names or chat texts.

Rule for all code: log only fixed texts, codes, counts and internal ids. Never log request contents, headers,
query strings, full paths, addresses or the text of an exception (database errors quote values).
"""

from __future__ import annotations

import logging
import sys
import traceback


def setup() -> None:
    handler = logging.StreamHandler(sys.stderr)
    handler.setFormatter(logging.Formatter("%(levelname)s %(name)s %(message)s"))
    root = logging.getLogger()
    root.handlers[:] = [handler]
    root.setLevel(logging.WARNING)
    logging.getLogger("schnapp").setLevel(logging.INFO)
    # uvicorn logs addresses and full paths of WebSockets at INFO
    for name in ("uvicorn", "uvicorn.error", "uvicorn.access"):
        logger = logging.getLogger(name)
        logger.handlers.clear()
        logger.propagate = True
        logger.setLevel(logging.WARNING)


def describe(error: BaseException) -> str:
    """Type and place of an error in our code, without its text."""
    frames = [f for f in traceback.extract_tb(error.__traceback__) if "/schnapp/" in f.filename]
    places = [f"{f.filename.rpartition('/schnapp/')[2]}:{f.lineno}" for f in frames[-4:]]
    return f"{type(error).__name__} at {' > '.join(places) or '?'}"
