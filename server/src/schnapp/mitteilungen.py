"""Every notification: who gets it, its fixed German text, how urgent it is.
Table: docs/benachrichtigungen.md.

Google and Apple see these texts and they stand on the lock screen: never a place, a distance, a card,
a centre or a name. What goes out is chosen from `ARTEN`, nothing is ever put into a text.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from hashlib import blake2b, sha256
from pathlib import Path
from secrets import token_bytes
from typing import Any

from schnapp.live import sichtbar
from schnapp.live.sichtbar import Blick
from schnapp.spiel import zustand as zs
from schnapp.spiel.zustand import Ereignis, Zustand

STUNDE = 3600

# Switches of the settings page: signal (sound and vibration, `signal.dart`) and urgency.
# `dringend`: also through a focus mode if the phone allows it; `hoch`: appears on top; `normal`: in the list
SCHALTER: dict[str, tuple[str, str]] = {
    "frage": ("frage", "dringend"),
    "antwort": ("antwort", "hoch"),
    "fluch": ("fluch", "dringend"),
    "zeit": ("zeitKnapp", "dringend"),
    "zone": ("zoneVerlassen", "dringend"),
    "sucher": ("endphase", "dringend"),
    "fund": ("gefunden", "dringend"),
    "runde": ("rundenstart", "hoch"),
    "pause": ("hinweis", "hoch"),
    "regeln": ("hinweis", "normal"),
    "chat": ("hinweis", "normal"),
    "ortung": ("hinweis", "hoch"),
    "notfall": ("notfall", "dringend"),
}
IMMER = "notfall"  # cannot be switched off

# One notification per subject: a newer one takes the place of the older one. The numbers are its id on the
# phone, also in the app (`mitteilung.dart`)
THEMEN = {
    "frage": 1,
    "antwort": 2,
    "fluch": 3,
    "zone": 4,
    "sucher": 5,
    "fund": 6,
    "runde": 7,
    "pause": 8,
    "regeln": 9,
    "chat_team": 10,
    "chat_alle": 11,
    "ortung": 12,
    "notfall": 13,
    # Planned on the phone
    "zeit_versteck": 20,
    "zeit_frage": 21,
}
VOM_HANDY = ("zeit_versteck", "zeit_frage")
SPIEL = tuple(t for t in THEMEN if t != "notfall")  # over with the game


@dataclass(frozen=True)
class Art:
    wer: str  # for the table
    titel: str
    text: str
    schalter: str
    thema: str
    aktion: str = "oeffnen"
    haltbar: int = STUNDE  # seconds until an undelivered one is worthless
    vorrang: int = 0  # of several about one subject at the same moment the highest stays, else the last
    alarm: bool = False  # sounds whatever the settings say, also in the hiding place (D-50)


@dataclass(frozen=True)
class Zusatz:
    """What a phone needs to put a message in its place; it says nothing about the game."""

    folge: int = 0  # an older message never undoes a newer one, see `folge`
    # The events or the chat message it is about, as in the live connection (`marke`), separated by commas
    marke: str = ""
    frage: int = 0  # the question it is about, see `fragennummer`


KEIN_ZUSATZ = Zusatz()
MARKEN = 8  # so many events one message names at most
_ANFANG = datetime(1970, 1, 1, tzinfo=UTC)
_schluessel = token_bytes(32)


def marken_ableiten(geheimnis: str) -> None:
    """From now on the names of events come from this secret: the same after a restart of the server."""
    global _schluessel
    _schluessel = sha256(b"marke\0" + geheimnis.encode()).digest()


def folge(e: Ereignis) -> int:
    """Order of what happened in one game: microseconds when the server stored it. The view carries that of
    the last event the person may see, so the phone can compare view and message."""
    return (e.empfangen - _ANFANG) // timedelta(microseconds=1)


def marke(e: Ereignis) -> str:
    """Names an event without saying which number it has: that would tell how much is hidden."""
    return blake2b(f"{e.seq} {folge(e)}".encode(), key=_schluessel, digest_size=8).hexdigest()


def fragennummer(spiel: object, runde: int, fuer: str, nr: int) -> int:
    """Opaque number of a question, above those of `THEMEN`: also the id of its reminder on the phone, which
    works out the same (`Thema.frage` in `mitteilung.dart`)."""
    return 0x10000000 + int(sha256(f"{spiel}/{runde}/{fuer}/{nr}".encode()).hexdigest()[:7], 16)


@dataclass(frozen=True)
class Aktionsknopf:
    knopf: str
    text: str


AKTIONEN = {
    "oeffnen": Aktionsknopf("–", "opens the game"),
    "frage": Aktionsknopf("Frage öffnen", "opens the game at the question"),
    "foto": Aktionsknopf("Foto aufnehmen", "opens the game and the camera"),
    "antwort": Aktionsknopf("Antwort ansehen", "opens the answers"),
    "karten": Aktionsknopf("Karten ansehen", "opens the cards"),
    "fund": Aktionsknopf("Jetzt klären", "opens the game at the claim"),
    "chat": Aktionsknopf("Antworten", "text field, sends into the same chat"),
}

ARTEN: dict[str, Art] = {
    "frage": Art(
        "hiders", "Neue Frage", "Seht sie euch an, bevor die Zeit um ist.", "frage", "frage", "frage"
    ),
    "frage_foto": Art(
        "hiders", "Foto gefragt", "Nehmt es auf, bevor die Zeit um ist.", "frage", "frage", "foto"
    ),
    "karten": Art(
        "hiders",
        "Ihr dürft wählen",
        "Die Frage ist beantwortet. Seht nach, was ihr bekommt.",
        "frage",
        "frage",
        "karten",
    ),
    "antwort": Art(
        "asking team, Klassisch: all seekers",
        "Antwort ist da",
        "Seht nach, was sie euch verrät.",
        "antwort",
        "antwort",
        "antwort",
    ),
    "frage_anders": Art(
        "asking team, Klassisch: all seekers",
        "Neues zu eurer Frage",
        "Seht nach, was jetzt gilt.",
        "antwort",
        "antwort",
    ),
    "fluch": Art(
        "cursed team", "Ein Fluch trifft euch", "Seht nach, was ihr jetzt tun müsst.", "fluch", "fluch"
    ),
    "fluch_vorbei": Art("cursed team", "Der Fluch ist vorbei", "Ihr seid wieder frei.", "fluch", "fluch"),
    "zone_verlassen": Art(
        "hiders",
        "Ihr seid außerhalb eurer Zone",
        "Geht zurück, sonst bleibt eure Uhr stehen.",
        "zone",
        "zone",
        haltbar=600,
    ),
    "versteckzeit_steht": Art(
        "hiders", "Eure Uhr steht", "Sie läuft weiter, sobald ihr zurück seid.", "zone", "zone"
    ),
    "platz_verlassen": Art(
        "hiders",
        "Bleibt, wo ihr wart",
        "In der Endphase dürft ihr nicht mehr wechseln.",
        "zone",
        "zone",
        haltbar=600,
    ),
    "sucher_da": Art(
        "hiders", "Jetzt ganz leise", "Es wird ernst. Bleibt, wo ihr seid.", "sucher", "sucher", haltbar=600
    ),
    "endphase": Art(
        "seekers, unless switched off by rule",
        "Die Endphase läuft",
        "Jetzt zählt es. Öffnet Schnapp.",
        "sucher",
        "sucher",
        haltbar=600,
    ),
    "endphase_vorbei": Art(
        "hiders; seekers, unless switched off by rule",
        "Endphase vorbei",
        "Die Suche geht normal weiter.",
        "sucher",
        "sucher",
        haltbar=600,
    ),
    "gefunden_frage": Art(
        "hiders",
        "Wurdet ihr gefunden?",
        "Ein Team sagt ja. Bestätigt es oder widersprecht.",
        "fund",
        "fund",
        "fund",
    ),
    "fund_gemeldet": Art(
        "seekers", "Ein Fund ist gemeldet", "Jetzt müssen die Versteckten zustimmen.", "fund", "fund"
    ),
    "fund_bestritten": Art(
        "everybody", "Der Fund ist umstritten", "Die Uhr steht, bis das geklärt ist.", "fund", "fund", "fund"
    ),
    "fund_verworfen": Art("everybody", "Doch nicht gefunden", "Die Suche geht weiter.", "fund", "fund"),
    "gefunden": Art("everybody", "Schnapp!", "Das Versteck ist gefunden.", "fund", "fund", vorrang=1),
    "schluss": Art(
        "everybody",
        "Die Spielzeit ist um",
        "Klärt noch den offenen Fund, dann ist Schluss.",
        "fund",
        "fund",
        "fund",
    ),
    "runde": Art("everybody", "Die Runde beginnt", "Die Versteckzeit läuft.", "runde", "runde"),
    "anfahrt": Art(
        "everybody", "Gemeinsam unterwegs", "Die Versteckzeit beginnt erst beim Absetzen.", "runde", "runde"
    ),
    "abgesetzt": Art(
        "everybody", "Abgesetzt – Versteckzeit läuft", "Ab jetzt zählt die Uhr.", "runde", "runde"
    ),
    "absetzen_zurueck": Art(
        "everybody", "Absetzen zurückgenommen", "Ihr fahrt gemeinsam weiter, die Uhr steht.", "runde", "runde"
    ),
    "verlaengert": Art(
        "everybody", "Versteckzeit verlängert", "Die Suche beginnt etwas später.", "runde", "runde"
    ),
    "zone_automatisch": Art(
        "hiders", "Die Suche beginnt", "Eure Zone wurde automatisch festgelegt.", "runde", "runde", vorrang=1
    ),
    "suche": Art("everybody", "Die Suche beginnt", "Die Versteckzeit ist um.", "runde", "runde"),
    "neue_zone": Art(
        "everybody", "Es wird neu versteckt", "Die Suche macht Pause, bis die Zeit um ist.", "runde", "runde"
    ),
    "runde_vorbei": Art("everybody", "Runde vorbei", "Seht euch das Ergebnis an.", "runde", "runde"),
    "spiel_vorbei": Art(
        "everybody", "Das Spiel ist vorbei", "Seht nach, wie es ausgegangen ist.", "runde", "runde"
    ),
    "pause": Art("everybody", "Pause", "Die Uhr steht.", "pause", "pause"),
    "anfahrt_pausiert": Art(
        "everybody",
        "Anfahrt pausiert",
        "Ihr seid schon lange unterwegs. Setzt fort, wenn es weitergeht.",
        "pause",
        "pause",
    ),
    "weiter": Art("everybody", "Weiter geht’s", "Die Pause ist vorbei.", "pause", "pause"),
    "nachtruhe": Art("everybody", "Nachtruhe", "Die Uhr steht bis zum Morgen.", "pause", "pause"),
    "morgen": Art("everybody", "Guten Morgen", "Die Nachtruhe ist vorbei, es geht weiter.", "pause", "pause"),
    "regeln": Art(
        "everybody, not in the lobby",
        "Regeln geändert",
        "Seht nach, was ab der nächsten Runde gilt.",
        "regeln",
        "regeln",
        haltbar=12 * STUNDE,
    ),
    "chat_team": Art(
        "own team",
        "Neues im Team-Chat",
        "Dein Team hat geschrieben.",
        "chat",
        "chat_team",
        "chat",
        haltbar=12 * STUNDE,
    ),
    "chat_alle": Art(
        "everybody",
        "Neues im Chat",
        "Im Chat für alle wurde geschrieben.",
        "chat",
        "chat_alle",
        "chat",
        haltbar=12 * STUNDE,
    ),
    "ortung_still": Art(
        "own team", "Euer Standort fehlt", "Öffnet Schnapp oder nehmt ein anderes Handy.", "ortung", "ortung"
    ),
    "ortung_du": Art(
        "whose phone is located now",
        "Dein Handy ist dran",
        "Öffne Schnapp, damit es dein Team ortet.",
        "ortung",
        "ortung",
    ),
    "notfall": Art(
        "everybody",
        "Notfall",
        "Jemand aus deinem Spiel braucht Hilfe. Öffne Schnapp.",
        "notfall",
        "notfall",
        vorrang=1,
        alarm=True,
    ),
    "notfall_vorbei": Art(
        "everybody", "Notfall beendet", "Seht nach, wie es weitergeht.", "notfall", "notfall"
    ),
}

# On the phone, without network; in the app `mitteilung.dart` (a test compares them)
HANDY_ARTEN: dict[str, Art] = {
    "zeit_versteck": Art(
        "hiders, 5 min before the end of the hiding time",
        "Noch 5 Minuten",
        "Dann beginnt die Suche.",
        "zeit",
        "zeit_versteck",
    ),
    "zeit_frage": Art(
        "hiders, 1 min before the answer is due",
        "Noch 1 Minute",
        "Dann ist die Zeit für die Frage um.",
        "zeit",
        "zeit_frage",
        "frage",
    ),
    "zeit_foto": Art(
        "hiders, 2 min before the photo is due",
        "Noch 2 Minuten",
        "Euer Foto fehlt noch.",
        "zeit",
        "zeit_frage",
        "foto",
    ),
}


Wer = Callable[[Blick, Ereignis], str | None]


def _alle(art: str) -> Wer:
    return lambda b, e: art


def _seiten(verstecker: str | None, sucher: str | None) -> Wer:
    return lambda b, e: verstecker if b.verstecker else sucher


def _antwort(b: Blick, e: Ereignis) -> str | None:
    if b.verstecker:
        return None
    return "frage_anders" if e.daten["antwort"] is None else "antwort"


@dataclass(frozen=True)
class Folge:
    """What an event does to the notifications of whoever may see it (`sichtbar.EREIGNISSE`).
    `weg`: subjects that are out of date with it, for everybody who may see it."""

    art: Wer = lambda b, e: None
    weg: tuple[str, ...] = ()


# Kinds without an entry notify nobody. `test_mitteilungen.py` fails until a new kind has been decided about
FOLGEN: dict[str, Folge] = {
    "regeln_geaendert": Folge(lambda b, e: None if b.z.phase == zs.LOBBY else "regeln"),
    "runde_begonnen": Folge(
        lambda b, e: "anfahrt" if e.daten.get("anfahrt") else "runde", ("fund", "sucher", "regeln")
    ),
    "abgesetzt": Folge(_alle("abgesetzt")),
    "absetzen_zurueckgenommen": Folge(_alle("absetzen_zurueck"), ("zeit_versteck",)),
    "ortung_still": Folge(_alle("ortung_still")),
    "mitte_gesetzt": Folge(lambda b, e: "zone_automatisch" if e.daten.get("automatisch") else None),
    "versteckzeit_verlaengert": Folge(_alle("verlaengert")),
    "suche_begonnen": Folge(_alle("suche"), ("zeit_versteck",)),
    "zone_verlassen": Folge(_alle("zone_verlassen")),
    "versteckzeit_steht": Folge(_alle("versteckzeit_steht")),
    "zone_betreten": Folge(weg=("zone",)),
    "sucher_in_zone": Folge(_alle("sucher_da")),
    "endphase_begonnen": Folge(_seiten("sucher_da", "endphase")),
    "endphase_vorbei": Folge(_alle("endphase_vorbei")),
    "platz_verlassen": Folge(_alle("platz_verlassen")),
    "platz_betreten": Folge(weg=("zone",)),
    "frage_gestellt": Folge(lambda b, e: _frage(b, e)),
    # The reminder of this question only, see `verteilen`
    "antwort_gesendet": Folge(_antwort, ("frage",)),
    "karten_gezogen": Folge(_alle("karten")),
    "karten_gewaehlt": Folge(weg=("frage",)),
    "frage_vetiert": Folge(_seiten(None, "frage_anders"), ("frage",)),
    "frage_verfallen": Folge(_seiten(None, "frage_anders"), ("frage",)),
    "umzug_begonnen": Folge(_alle("neue_zone"), ("zone", "sucher")),
    "fluch_verhaengt": Folge(_seiten(None, "fluch")),
    "fluch_beendet": Folge(_seiten(None, "fluch_vorbei")),
    "fund_gemeldet": Folge(_seiten("gefunden_frage", "fund_gemeldet")),
    "fund_bestritten": Folge(_alle("fund_bestritten")),
    "fund_verworfen": Folge(_alle("fund_verworfen")),
    "fund_bestaetigt": Folge(_alle("gefunden"), ("zone", "sucher")),
    "schluss_erreicht": Folge(_alle("schluss")),
    "runde_beendet": Folge(
        _alle("runde_vorbei"), ("frage", "antwort", "fluch", "zone", "sucher", *VOM_HANDY)
    ),
    "spiel_beendet": Folge(_alle("spiel_vorbei"), SPIEL),
    "pause_begonnen": Folge(
        lambda b, e: "anfahrt_pausiert" if e.daten.get("grund") == zs.ANFAHRT else "pause", VOM_HANDY
    ),
    "pause_beendet": Folge(_alle("weiter")),
    "nachtruhe_begonnen": Folge(_alle("nachtruhe"), VOM_HANDY),
    "nachtruhe_beendet": Folge(_alle("morgen")),
    "notfall_ausgeloest": Folge(_alle("notfall"), VOM_HANDY),
    "notfall_beendet": Folge(_alle("notfall_vorbei")),
}
# Decided: the view is enough. Also everything nobody may see is without a notification
OHNE = frozenset(
    {
        *("spiel_angelegt", "team_angelegt", "spieler_beigetreten", "spieler_bereit", "spieler_gegangen"),
        *("team_ausgeschieden", "gastgeber_gewechselt", "gastgeber_weg", "gastgeber_da", "naechstes_team"),
        "spiel_gestartet",  # the round begins in the same moment
        *("standort", "standort_fehlt", "verkehrsmittel", "sucher_aus_zone", "versteck_gewechselt"),
        *("thermometer_begonnen", "karten_gemischt", "karte_gespielt", "karte_abgeworfen"),
        *("treppen_gewaehlt", "notfall_standort", "notfall_zugestimmt"),
        "ortungshandy_gewechselt",  # told only to the one whose phone it is
    }
)


def _frage(b: Blick, e: Ereignis) -> str | None:
    if not b.verstecker:
        return None
    return "frage_foto" if e.daten.get("foto") else "frage"


@dataclass
class Post:
    """What one person gets because of what happened at one moment."""

    arten: dict[str, str] = field(default_factory=dict)  # subject: kind
    weg: set[str | int] = field(default_factory=set)  # subjects out of date, and questions that are settled
    leise: bool = False  # without sound: the team hides
    folge: int = 0  # of the newest event
    marken: dict[str, tuple[str, ...]] = field(default_factory=dict)  # subject: the events its kind tells
    frage: int = 0  # of the newest question

    def dazu(self, art: str, e: Ereignis) -> None:
        thema = ARTEN[art].thema
        alt = self.arten.get(thema)
        if alt is None or ARTEN[art].vorrang >= ARTEN[alt].vorrang:
            self._setzen(thema, art, (marke(e),))
        self.weg.discard(thema)

    def _setzen(self, thema: str, art: str, marken: tuple[str, ...]) -> None:
        """Another kind takes the place of the one before, whose events are then told by nobody."""
        vorher = self.marken.get(thema, ()) if self.arten.get(thema) == art else ()
        self.arten[thema], self.marken[thema] = art, (*vorher, *marken)[-MARKEN:]

    def zusatz(self, art: str | None) -> Zusatz:
        if art is None:
            return Zusatz(self.folge)
        frage = self.frage if art in ("frage", "frage_foto") else 0
        return Zusatz(self.folge, ",".join(self.marken.get(ARTEN[art].thema, ())), frage)

    def ueberholt(self, themen: tuple[str | int, ...]) -> None:
        for thema in themen:
            self.arten.pop(thema, None)
        self.weg.update(themen)

    def danach(self, neu: Post) -> None:
        """What happened later, before this has left."""
        self.ueberholt(tuple(neu.weg))
        for thema, art in neu.arten.items():
            self._setzen(thema, art, neu.marken[thema])
        self.weg -= neu.arten.keys()
        self.frage = neu.frage or self.frage
        self.leise, self.folge = neu.leise, neu.folge


def leise(z: Zustand, team: str | None) -> bool:
    """The team is in its hiding place, or the search runs: a sound could give it away. In an emergency too:
    only the alarm itself sounds (`Art.alarm`). Like `_folgen` in the app (`begleiter.dart`)."""
    r = z.runde
    if r is None or team is None or r.team != team:
        return False
    if z.phase == zs.VERSTECKEN:
        return r.mitte_gesetzt
    return z.phase in zs.SUCHPHASEN


def leise_konten(z: Zustand) -> set[str]:
    return {wer for wer, s in z.spieler.items() if leise(z, s.team)}


def _frage_von(spiel: object, z: Zustand, e: Ereignis) -> int:
    """The question an event is about. Only for the hiders: others would learn how many there were."""
    fuer = e.team if e.art == "frage_gestellt" else e.daten["fuer"]
    return fragennummer(spiel, e.runde or z.runde.nr, fuer, e.daten["nr"])


def verteilen(z: Zustand, ereignisse: list[Ereignis], spiel: object = None) -> dict[str, Post]:
    """`z`: the state after these events. Nobody hears of what they did themselves; a location is not done by
    anybody, the phone sends it from the pocket."""
    selbst = {e.spieler for e in ereignisse if e.aktion_id is not None and e.art != "standort"}
    post: dict[str, Post] = {}
    for wer, spieler in z.spieler.items():
        if not spieler.aktiv:
            continue
        p = Post(leise=leise(z, spieler.team))
        for e in ereignisse:
            if e.art == "ortungshandy_gewechselt":
                if e.team == spieler.team and z.teams[e.team].ortungshandy == wer:
                    p.folge = folge(e)
                    p.dazu("ortung_du", e)
                continue
            wirkung = FOLGEN.get(e.art)
            if wirkung is None or sichtbar.nachricht(z, e, spieler.team) is None:
                continue
            p.folge = folge(e)
            p.ueberholt(wirkung.weg)
            if z.runde is not None and Blick(z, spieler.team).verstecker:
                if e.art == "frage_gestellt":
                    p.frage = _frage_von(spiel, z, e)
                elif e.art in ("antwort_gesendet", "frage_vetiert", "frage_verfallen"):
                    p.weg.add(_frage_von(spiel, z, e))
            # The located phone notices by itself that it has left the zone, also without network
            if e.art == "zone_verlassen" and z.teams[spieler.team].ortungshandy == wer:
                continue
            if (art := wirkung.art(Blick(z, spieler.team), e)) is not None:
                p.dazu(art, e)
        if wer in selbst:
            p.arten.clear()
        if p.arten or p.weg:
            post[wer] = p
    return post


def tabelle() -> str:
    """For docs/benachrichtigungen.md."""
    kopf = ["Kind", "Who", "Title", "Text", "Switch", "Urgency", "Vibration and sound", "Action", "Replaces"]
    zeilen = [kopf, ["---"] * len(kopf)]
    for name, a in (ARTEN | HANDY_ARTEN).items():
        signal, stufe = SCHALTER[a.schalter]
        werte: list[Any] = [
            f"`{name}`",
            a.wer,
            f"„{a.titel}“",
            f"„{a.text}“",
            f"`{a.schalter}`",
            f"`{stufe}`",
        ]
        zeilen.append([*werte, f"`{signal}`", AKTIONEN[a.aktion].knopf, f"`{a.thema}`"])
    return "\n".join(f"| {' | '.join(z)} |" for z in zeilen)


def eintragen(text: str) -> str:
    """The document with the current table."""
    vorn, rest = text.split("<!-- Tabelle -->\n", 1)
    return f"{vorn}<!-- Tabelle -->\n{tabelle()}\n<!-- Ende -->{rest.split('<!-- Ende -->', 1)[1]}"


if __name__ == "__main__":
    datei = Path(__file__).parents[4] / "docs/benachrichtigungen.md"
    datei.write_text(eintragen(datei.read_text()))
