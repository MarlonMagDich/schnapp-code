"""Errors that reach the app: a stable code for the app and a German text for people."""

from __future__ import annotations

from fastapi.exceptions import RequestValidationError
from starlette.exceptions import HTTPException
from starlette.requests import Request
from starlette.responses import JSONResponse

from schnapp.spiel.fehler import TEXTE, Abgelehnt

TEXTS = {
    "anmeldung_fehlt": (401, "Bitte melde dich an."),
    "anmeldung_ungueltig": (401, "Deine Anmeldung ist abgelaufen. Bitte melde dich erneut an."),
    "anmeldung_zu_alt": (403, "Bitte melde dich zur Sicherheit noch einmal an."),
    "hinweis_fehlt": (403, "Bitte bestätige zuerst den Hinweis „Bevor es losgeht“."),
    "konto_gesperrt": (403, "Dieses Konto ist gesperrt."),
    "nicht_dabei": (403, "Du bist in diesem Spiel nicht dabei."),
    "konto_fehlt": (404, "Für diese Anmeldung gibt es noch kein Konto."),
    "nicht_gefunden": (404, "Das gibt es nicht (mehr)."),
    "nicht_erlaubt": (405, "Das geht hier nicht."),
    "link_ungueltig": (
        410,
        "Der Link ist abgelaufen oder wurde schon benutzt. Fordere einen neuen an.",
    ),
    "bestaetigung_falsch": (
        403,
        "Der Bestätigungscode stimmt nicht. Er steht auf der Seite, auf der du den Link angefordert hast.",
    ),
    "einladung_ungueltig": (
        404,
        "Diese Einladung gilt nicht mehr, oder der Code stimmt nicht. Lass dir vom Host eine neue schicken.",
    ),
    "zu_viele_spiele": (409, "Du hast schon fünf offene Spiele. Beende oder verlasse zuerst eins davon."),
    "zu_viele_testspiele": (
        503,
        "Gerade laufen sehr viele Testspiele. Versuch es in ein paar Minuten noch einmal.",
    ),
    "nicht_im_testspiel": (409, "Das geht im Testspiel nicht."),
    "hinweis_veraltet": (409, "Der Hinweis wurde geändert. Bitte lies die neue Fassung."),
    "spiel_laeuft_noch": (409, "Das Spiel läuft noch. Danach kannst du deine Wege löschen."),
    "eingabe_ungueltig": (422, "Die Eingabe ist unvollständig oder ungültig."),
    "gebiet_kreuzt": (422, "Die Linien kreuzen sich. Verschieb einen Punkt, bis sich nichts mehr kreuzt."),
    "gebiet_zu_klein": (422, "Das Gebiet ist zu klein. Es braucht Platz für mindestens eine Versteckzone."),
    "gebiet_zu_gross": (422, "Das Gebiet ist zu groß. Wähle einen kleineren Ort oder Umkreis."),
    "gebiet_am_pol": (422, "So nah am Pol gibt es keine Karte. Wähle ein anderes Gebiet."),
    "ort_ohne_grenze": (422, "Für diesen Ort gibt es keine Grenze. Nimm einen Umkreis oder zeichne selbst."),
    "foto_ungueltig": (422, "Dieses Foto lässt sich nicht verwenden. Nimm ein anderes."),
    "zu_gross": (413, "Das ist zu groß."),
    "zu_viele_anfragen": (429, "Zu viele Anfragen. Bitte warte einen Moment."),
    "app_veraltet": (426, "Bitte aktualisieren: Diese Version von Schnapp ist zu alt zum Mitspielen."),
    "serverfehler": (500, "Da ist etwas schiefgelaufen. Bitte versuche es noch einmal."),
    "suche_nicht_verfuegbar": (
        503,
        "Die Ortssuche geht gerade nicht. Nimm so lange einen Umkreis oder zeichne dein Gebiet.",
    ),
    "loeschung_laeuft": (
        503,
        "Dein Konto wird noch gelöscht. Den Rest erledigt unser Server in den nächsten Minuten von allein.",
    ),
    "nicht_verfuegbar": (
        503,
        "Der Server ist gerade nicht erreichbar. Bitte versuche es gleich noch einmal.",
    ),
}


class ApiError(Exception):
    def __init__(self, code: str, headers: dict[str, str] | None = None):
        super().__init__(code)
        self.code = code
        self.status = TEXTS[code][0]
        self.headers = headers


def error_response(code: str, headers: dict[str, str] | None = None) -> JSONResponse:
    status, text = TEXTS[code]
    return JSONResponse({"fehler": code, "meldung": text}, status, headers)


async def handle_api_error(_: Request, error: ApiError) -> JSONResponse:
    return error_response(error.code, error.headers)


def spielfehler(grund: Abgelehnt) -> JSONResponse:
    """The same codes and texts as over the live connection."""
    return JSONResponse({"fehler": grund.code, "meldung": TEXTE[grund.code]}, 409)


async def handle_refused(_: Request, grund: Abgelehnt) -> JSONResponse:
    return spielfehler(grund)


async def handle_http_error(_: Request, error: HTTPException) -> JSONResponse:
    code = {404: "nicht_gefunden", 405: "nicht_erlaubt"}.get(error.status_code)
    if code is None:
        code = "eingabe_ungueltig" if error.status_code < 500 else "serverfehler"
    return error_response(code, error.headers)


async def handle_invalid_input(_: Request, __: RequestValidationError) -> JSONResponse:
    # The original answer quotes the input
    return error_response("eingabe_ungueltig")


async def handle_database_down(_: Request, __: Exception) -> JSONResponse:
    return error_response("nicht_verfuegbar", {"Retry-After": "5"})
