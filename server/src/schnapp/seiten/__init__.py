"""Web pages for people without the app. Static files have a version in their name: browsers keep copies."""

from __future__ import annotations

from importlib import resources

from fastapi import APIRouter
from starlette.responses import JSONResponse, Response

from schnapp.errors import ApiError

router = APIRouter()

_ARTEN = {"css": "text/css", "js": "text/javascript"}
# Nothing from Google is loaded before the visitor chooses a way to sign in (konto-loeschen_*.js)
_KOPF = {
    "Content-Security-Policy": "default-src 'none'; style-src 'self'; img-src 'self' data:; "
    "script-src 'self' https://www.gstatic.com https://apis.google.com; "
    "connect-src 'self' https://identitytoolkit.googleapis.com https://securetoken.googleapis.com; "
    "frame-src https://schnapp-1.firebaseapp.com; base-uri 'none'; form-action 'none'; "
    "frame-ancestors 'none'",
    "Referrer-Policy": "no-referrer",
}
_ORDNER = resources.files(__name__)
_DATEIEN = {
    e.name: e.read_bytes() for e in _ORDNER.iterdir() if e.name.rpartition(".")[2] in ("css", "js", "html")
}


@router.get("/konto-loeschen")
async def konto_loeschen() -> Response:
    return Response(_DATEIEN["konto-loeschen.html"], media_type="text/html", headers=_KOPF)


@router.get("/e/{code}")
async def einladung(code: str) -> Response:
    """For phones without the app; with it the link opens there. The same for every code, right or wrong."""
    return Response(_DATEIEN["einladung.html"], media_type="text/html", headers=_KOPF)


# Which app may open links to this address. Every address in an invitation link needs both files; the app
# names the same addresses (AndroidManifest.xml, Runner.entitlements). See docs/architektur.md, „Links“
APP = "com.mmd.schnapp"
APPLE_TEAM = "8T7MK7955U"
# Certificate with which Google Play signs the app (not the upload key)
PLAY_SHA256 = (
    "27:10:D0:7E:2F:E4:A8:2F:B5:E4:90:87:48:FB:82:BC:06:5E:58:8E:7F:C0:A9:56:88:73:51:11:94:DA:9E:A6"
)


@router.get("/.well-known/apple-app-site-association")
async def apple() -> JSONResponse:
    details = [{"appIDs": [f"{APPLE_TEAM}.{APP}"], "components": [{"/": "/e/*"}]}]
    return JSONResponse({"applinks": {"details": details}})


@router.get("/.well-known/assetlinks.json")
async def android() -> JSONResponse:
    ziel = {"namespace": "android_app", "package_name": APP, "sha256_cert_fingerprints": [PLAY_SHA256]}
    return JSONResponse([{"relation": ["delegate_permission/common.handle_all_urls"], "target": ziel}])


@router.get("/seiten/{datei}")
async def datei(datei: str) -> Response:
    art = _ARTEN.get(datei.rpartition(".")[2])
    if art is None or datei not in _DATEIEN:
        raise ApiError("nicht_gefunden")
    return Response(
        _DATEIEN[datei], media_type=art, headers={"Cache-Control": "public, max-age=31536000, immutable"}
    )
