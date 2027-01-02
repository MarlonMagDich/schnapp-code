"""What phones and server say to each other: versions, messages, actions and their checks.

`code/scripts/schnittstelle.py` writes the tables in docs/schnittstelle.md and the Dart types from here.
"""

from __future__ import annotations

from datetime import datetime, timedelta
from typing import Annotated, Any, Literal
from uuid import UUID

from pydantic import AfterValidator, AwareDatetime, BaseModel, ConfigDict, Field, StringConstraints

from schnapp.chat import saeubern

# Raise PROTOKOLL with every change an older app does not understand; AELTESTES is the oldest one still served
PROTOKOLL = 1
AELTESTES = 1
KOPFZEILE = "schnapp-protokoll"  # the same number in ordinary requests

PULS = 20  # seconds between two signs of life of the phone
STILLE = 60  # silence after which either side gives the connection up
ANMELDEFRIST = 10
HOECHSTGROESSE = 16 * 1024  # bytes of one message of a phone
HOECHSTALTER = timedelta(days=14)  # longest duration of a game: nothing is older

Kennung = Annotated[str, AfterValidator(lambda wert: str(UUID(wert)))]
Wort = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=40, pattern=r"^[^\x00-\x1f\x7f]+$")
]

Teamname = Annotated[Wort, StringConstraints(max_length=20)]


class _Streng(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True, allow_inf_nan=False)


class Ort(_Streng):
    lat: float = Field(ge=-90, le=90)
    lon: float = Field(ge=-180, le=180)
    genauigkeit_m: float | None = Field(default=None, ge=0, le=100_000)


# --- actions: exactly the fields a phone may send ---


class Leer(_Streng):
    pass


class MitTeam(_Streng):
    team: Kennung


class NeuesTeam(_Streng):
    name: Teamname
    farbe: Literal["rot", "blau", "gruen", "gelb", "lila"]
    symbol: Literal["kreis", "quadrat", "dreieck", "stern", "kreuz"]


class Bereit(_Streng):
    bereit: bool
    fehlt: list[Literal["ortung_aus", "standort", "genauer_standort", "mitteilungen"]] = Field(max_length=4)


class MitSpieler(_Streng):
    spieler: Kennung


class NeueRegeln(_Streng):
    regeln: dict[str, Any]


class Start(_Streng):
    reihenfolge: list[Kennung] | None = Field(default=None, max_length=100)


class Akku(_Streng):
    """Battery of the location phone in percent, if it knows it."""

    akku: int | None = Field(default=None, ge=0, le=100)
    laedt: bool = False


class Drin(_Streng):
    drin: bool


class Fuer(_Streng):
    fuer: Kennung


class NeueFrage(_Streng):
    """Checked against the catalogue of the game (`spiel/fragen.py`)."""

    art: Wort
    parameter: dict[Wort, Annotated[int, Field(strict=True)] | Wort] = Field(max_length=4)


class Von(_Streng):
    von: Kennung


class Entscheid(_Streng):
    von: Kennung
    gefunden: bool


class NachNotfall(_Streng):
    wie: Literal["weiter", "wiederholen", "beenden"] = "weiter"


Kartenname = Annotated[str, StringConstraints(max_length=30, pattern=r"^[a-z0-9]+-k?[0-9]+$")]


class Wahl(_Streng):
    """`karten` stay, `abwerfen` leaves the hand to make room."""

    nr: int = Field(ge=1)
    karten: list[Kartenname] = Field(max_length=20)
    abwerfen: list[Kartenname] = Field(default_factory=list, max_length=20)


class EineKarte(_Streng):
    karte: Kartenname


class Ausspielen(_Streng):
    """`fuer`: the asking team (`nr`: its question) or the cursed one; `karten`: others it is about."""

    karte: Kartenname
    fuer: Kennung | None = None
    nr: int | None = Field(default=None, ge=1)
    karten: list[Kartenname] = Field(default_factory=list, max_length=20)


class EinFluch(_Streng):
    nr: int = Field(ge=1)


class OhneTreppen(_Streng):
    ohne: bool


class NeueNachricht(_Streng):
    an: Literal["alle", "team"]
    text: Annotated[str, StringConstraints(max_length=2000), AfterValidator(saeubern)]


AKTIONEN: dict[str, type[_Streng]] = {
    "beitreten": MitTeam,
    "team_anlegen": NeuesTeam,
    "bereit_melden": Bereit,
    "verlassen": Leer,
    "spieler_entfernen": MitSpieler,
    "gastgeber_weitergeben": MitSpieler,
    "gastgeber_uebernehmen": Leer,
    "regeln_aendern": NeueRegeln,
    "spiel_starten": Start,
    "runde_starten": Leer,
    "spiel_abbrechen": Leer,
    "standort": Akku,
    "ortung_uebernehmen": MitSpieler,
    "hier_absetzen": Leer,
    "absetzen_zuruecknehmen": Leer,
    "hier_verstecken": Leer,
    "verkehrsmittel": Drin,
    "versteck_wechseln": Leer,
    "thermometer_beginnen": Leer,
    "frage_stellen": NeueFrage,
    "antwort_senden": Fuer,
    "karten_waehlen": Wahl,
    "karte_spielen": Ausspielen,
    "karte_abwerfen": EineKarte,
    "fluch_aufheben": EinFluch,
    "treppen_waehlen": OhneTreppen,
    "fund_melden": Leer,
    "fund_bestaetigen": Von,
    "fund_bestreiten": Von,
    "fund_zurueckziehen": Leer,
    "fund_entscheiden": Entscheid,
    "pausieren": Leer,
    "fortsetzen": Leer,
    "notfall_ausloesen": Leer,
    "notfall_standort": Leer,
    "notfall_zustimmen": NachNotfall,
    "chat_senden": NeueNachricht,
}
# Not for the engine: a message is no move and never stands in the history
CHAT = "chat_senden"
MIT_ORT = {
    "spiel_starten",
    "runde_starten",
    "standort",
    "hier_absetzen",
    "hier_verstecken",
    "versteck_wechseln",
    "thermometer_beginnen",
    "frage_stellen",
    "notfall_ausloesen",
    "notfall_standort",
}
# Actions of the engine that no phone may send, each with the reason
GESPERRT = {
    "gastgeber_verbindung": "the server watches the connection itself",
    "fluch_loesen": "only with the photo, by its own request",
}


# --- messages of the phone ---


class Anmelden(_Streng):
    """Always the first message. `strom` and `nr`: the last message the phone has stored."""

    art: Literal["anmelden"]
    protokoll: int = Field(ge=1)
    token: str = Field(min_length=1, max_length=8192, repr=False)
    spiel: UUID
    strom: str | None = Field(default=None, max_length=64)
    nr: int = Field(default=0, ge=0)
    chat: dict[Kennung | Literal["alle"], Annotated[int, Field(ge=0, lt=2**31)]] = Field(
        default_factory=dict, max_length=10
    )  # last `stand` the phone has of each chat


class Token(_Streng):
    """A fresh sign-in before the old one expires."""

    art: Literal["token"]
    token: str = Field(min_length=1, max_length=8192, repr=False)


class AktionSenden(_Streng):
    """`zeit` and `gesendet` by the clock of the phone: when it happened and when this message left. Only the
    difference counts, so a wrong clock does no harm."""

    art: Literal["aktion"]
    id: UUID
    was: str = Field(max_length=40)
    zeit: AwareDatetime
    gesendet: AwareDatetime
    daten: dict[str, Any] = Field(default_factory=dict)
    ort: Ort | None = None


class Ping(_Streng):
    art: Literal["ping"]


NachrichtDesHandys = Annotated[Anmelden | Token | AktionSenden | Ping, Field(discriminator="art")]

# Messages of the server: fields and their Dart types
NACHRICHTEN_DES_SERVERS: dict[str, dict[str, str]] = {
    "willkommen": {
        "konto": "String",
        "strom": "String",
        "von_vorn": "bool",
        "zeit": "DateTime",
        "takt": "int",
    },
    "ereignisse": {"liste": "List<Ereignis>"},
    "sicht": {"voll": "bool", "felder": "Map<String, dynamic>", "folge": "int"},
    "chat": {"liste": "List<Nachricht>"},
    "quittung": {
        "id": "String",
        "ok": "bool",
        "endgueltig": "bool",
        "fehler": "String?",
        "meldung": "String?",
    },
    "pong": {"zeit": "DateTime"},
    "fehler": {"fehler": "String", "meldung": "String"},
}
# After these errors a new attempt cannot succeed; after all others the phone tries again
ENDGUELTIG = {
    "app_veraltet",
    "konto_gesperrt",
    "konto_fehlt",
    "nicht_gefunden",
    "nicht_dabei",
    "eingabe_ungueltig",
}
SCHLUSS = 4000  # close code after a `fehler` message


def geschehen_um(jetzt: datetime, zeit: datetime, gesendet: datetime) -> datetime:
    """Real time of an action in server time (S-93)."""
    return jetzt - min(max(gesendet - zeit, timedelta()), HOECHSTALTER)
