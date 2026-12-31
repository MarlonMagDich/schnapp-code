"""The deck: every card with its number, texts and effect values. Effects: `kern.py` (S-130 to S-145).

docs/karten.md and the Dart list of the app are written from here (`code/scripts/schnittstelle.py`).
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Collection, Iterable
from dataclasses import dataclass
from typing import Literal

from schnapp.spiel.regeln import Regeln

ZEIT, POWER, FLUCH = "zeit", "power", "fluch"
TAUSCH_HOECHSTENS = 3
# With so little hiding time a round is short: the large time bonuses would decide it alone
KURZE_VERSTECKZEIT_MIN = 15
_VORHER = " Bis das Foto verschickt ist, könnt ihr keine Frage stellen."


@dataclass(frozen=True)
class Karte:
    """`text` speaks to those it is about: a curse to the seekers, everything else to the hiders."""

    art: str
    sorte: Literal["zeit", "power", "fluch"]
    titel: str
    text: str
    anzahl: int
    bonus_min: int = 0
    dauer_min: int | None = None  # of a curse; None: until the photo is there
    foto: bool = False
    sperrt: bool = False  # no questions meanwhile
    treppen: bool = False  # needs people who can climb stairs (S-140)
    # What has to be chosen to play it: frage (open question of a team), karte, karten, team
    braucht: Literal["frage", "karte", "karten"] | None = None


def _zeit(minuten: int, anzahl: int) -> Karte:
    text = (
        f"Zählt als {minuten} Minuten mehr Versteckzeit, wenn die Karte am Ende der Runde noch auf"
        " eurer Hand ist."
    )
    return Karte(f"zeit{minuten}", "zeit", f"+{minuten} Minuten", text, anzahl, bonus_min=minuten)


def _foto(art: str, titel: str, text: str, anzahl: int) -> Karte:
    return Karte(art, "fluch", titel, text + _VORHER, anzahl, foto=True, sperrt=True)


ALLE: tuple[Karte, ...] = (
    _zeit(5, 16),
    _zeit(10, 9),
    _zeit(15, 3),
    _zeit(20, 1),
    Karte(
        "veto",
        "power",
        "Veto",
        "Ihr beantwortet die offene Frage nicht. Dafür zieht ihr auch keine Karten.",
        5,
        braucht="frage",
    ),
    Karte(
        "wuerfel",
        "power",
        "Neu würfeln",
        "Die offene Frage der Suchenden verfällt. Das Spiel lost dafür eine andere aus, die ihr beantwortet.",
        4,
        braucht="frage",
    ),
    Karte(
        "tausch",
        "power",
        "Kartentausch",
        f"Legt bis zu {TAUSCH_HOECHSTENS} andere Karten ab und zieht genauso viele neue.",
        5,
        braucht="karten",
    ),
    Karte(
        "tasche",
        "power",
        "Große Tasche",
        "Bis zum Ende der Runde passt eine Karte mehr auf eure Hand.",
        3,
    ),
    Karte(
        "doppelt",
        "power",
        "Doppelgänger",
        "Sucht euch eine andere Handkarte aus. Danach habt ihr sie zweimal.",
        3,
        braucht="karte",
    ),
    Karte(
        "umzug",
        "power",
        "Umzug",
        "Ihr sucht euch eine neue Zone. Dafür habt ihr halb so viel Zeit wie zum Verstecken am Anfang."
        " Ihr verliert alle Karten, und die Suchenden erfahren, wo eure alte Zone war. Alte Antworten gelten"
        " nicht mehr. Solange ihr umzieht, zählt eure Versteckzeit nicht weiter.",
        2,
    ),
    Karte(
        "treppenfluch",
        "fluch",
        "Treppenfluch",
        "20 Minuten lang dürft ihr weder Aufzüge noch Rolltreppen benutzen. Wer keine Treppen steigen kann, "
        "ist ausgenommen.",
        3,
        dauer_min=20,
        treppen=True,
    ),
    _foto("touristenfluch", "Touristenfluch", "Macht ein Gruppen-Selfie vor einer Sehenswürdigkeit.", 3),
    Karte(
        "schweigefluch",
        "fluch",
        "Schweigefluch",
        "15 Minuten lang könnt ihr keine Frage stellen.",
        3,
        dauer_min=15,
        sperrt=True,
    ),
    Karte(
        "wurzelfluch",
        "fluch",
        "Wurzelfluch",
        "15 Minuten lang in kein Fahrzeug einsteigen. Wer schon mitfährt, darf sitzen bleiben. Gehen und"
        " Warten ist erlaubt.",
        2,
        dauer_min=15,
    ),
    Karte(
        "fluesterfluch",
        "fluch",
        "Flüsterfluch",
        "20 Minuten lang nur flüstern. Wenn es wichtig ist, sprecht ihr normal, zum Beispiel "
        "im Straßenverkehr oder im Notfall.",
        2,
        dauer_min=20,
    ),
    Karte(
        "gaensefluch",
        "fluch",
        "Gänsefluch",
        "15 Minuten lang geht ihr hintereinander wie die Gänse.",
        2,
        dauer_min=15,
    ),
    Karte(
        "reimfluch",
        "fluch",
        "Reimfluch",
        "15 Minuten lang muss sich reimen, was ihr zueinander sagt. Wenn es wichtig ist, sprecht "
        "ihr normal, zum Beispiel im Straßenverkehr oder im Notfall.",
        2,
        dauer_min=15,
    ),
    Karte(
        "kompassfluch",
        "fluch",
        "Kompassfluch",
        "10 Minuten lang dürft ihr keine Landkarte ansehen, auch nicht die in Schnapp. Schilder lesen "
        "und Leute fragen ist erlaubt.",
        2,
        dauer_min=10,
    ),
    _foto("baumfluch", "Baumfluch", "Macht ein Foto, auf dem jemand von euch einen Baum umarmt.", 2),
    _foto("statuenfluch", "Statuenfluch", "Stellt euch wie Statuen hin und macht ein Foto davon.", 2),
    _foto(
        "farbenfluch",
        "Farbenfluch",
        "Findet drei Dinge in derselben Farbe und macht ein Foto, auf dem alle drei zu sehen sind.",
        2,
    ),
    _foto("zahlenfluch", "Zahlenfluch", "Findet irgendwo draußen eine 7 und macht ein Foto davon.", 2),
)
KARTEN: dict[str, Karte] = {k.art: k for k in ALLE}


def art(karte: str) -> str:
    """A single card is called `<art>-<number>`, a copy by „Doppelgänger“ `<art>-k<number>`."""
    return karte.rpartition("-")[0]


def karte(name: str) -> Karte | None:
    """None: a card that has left the deck since, in a game that is still running."""
    return KARTEN.get(art(name))


def ist_kopie(name: str) -> bool:
    return name.rpartition("-")[2].startswith("k")


def stapel(regeln: Regeln, *, ohne_treppen: bool, aus: Collection[str] = ()) -> list[str]:
    """All cards of this game, unshuffled. `aus`: switched off in the configuration of the server."""
    kurz = regeln.versteckzeit_min <= KURZE_VERSTECKZEIT_MIN
    return [
        f"{k.art}-{nr}"
        for k in ALLE
        if k.art not in aus and not (ohne_treppen and k.treppen) and not (kurz and k.bonus_min > 10)
        for nr in range(1, k.anzahl + 1)
    ]


def zeitbonus_min(hand: Iterable[str], aus: frozenset[str] = frozenset()) -> int:
    """Only what is on the hand at the end counts (S-134)."""
    return sum(
        k.bonus_min * n for a, n in Counter(map(art, hand)).items() if a not in aus and (k := KARTEN.get(a))
    )
