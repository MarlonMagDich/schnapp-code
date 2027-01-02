"""The one visibility filter: everything about a game that leaves the server passes `nachricht` or `sicht`.

Closed by default: an event kind, event field or state field without an entry here is never sent, and
`test_sichtbar.py` fails until somebody has decided about it. `None` means decided: stays on the server.
What someone sees depends only on the state and the own team, never on being the host.
"""

from __future__ import annotations

import hashlib
from collections import Counter
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

from schnapp.spiel import karten, modi, wertung
from schnapp.spiel import zustand as zs
from schnapp.spiel.zustand import Antwort, Ereignis, Ort, Zustand


@dataclass(frozen=True)
class Blick:
    """Somebody of `team` (None: in no team) looks at the state `z`."""

    z: Zustand
    team: str | None
    karten_aus: frozenset[str] = frozenset()  # switched off in the configuration

    @property
    def verstecker(self) -> bool:
        return self.team is not None and self.z.runde is not None and self.team == self.z.runde.team

    def endphase(self) -> bool:
        return self.verstecker or self.z.regeln.endphase_fuer_sucher

    def frage(self, von: str) -> bool:
        """Klassisch: all seekers share questions and answers. Versus: only the asking team (S-34)."""
        if self.verstecker or self.team == von:
            return True
        return self.team is not None and modi.modus(self.z.modus).sieht_antwort(self.z, self.team, von)


Wer = Callable[[Blick, Ereignis], bool]


def _alle(b: Blick, e: Ereignis) -> bool:
    return True


def _verstecker(b: Blick, e: Ereignis) -> bool:
    return b.verstecker


def _eigenes_team(b: Blick, e: Ereignis) -> bool:
    return b.team is not None and b.team == e.team


def _endphase(b: Blick, e: Ereignis) -> bool:
    return b.endphase()


def _frage(b: Blick, e: Ereignis) -> bool:
    return b.frage(e.team)


def _antwort(b: Blick, e: Ereignis) -> bool:
    return b.frage(e.daten["fuer"])


def _verflucht(b: Blick, e: Ereignis) -> bool:
    """Other seeking teams learn neither of the curse nor that a team was spared (S-140)."""
    return b.verstecker or (b.team is not None and b.team == e.daten["fuer"])


def _verfluchtes_team(b: Blick, e: Ereignis) -> bool:
    return b.team is not None and b.team == e.daten["fuer"]


def _fluch_ende(b: Blick, e: Ereignis) -> bool:
    """A team that excludes stairs is free at once and alone knows it; for the hiders the curse ends at its
    usual time, and of that the team hears nothing (S-140)."""
    if b.verstecker:
        return not e.daten.get("privat")
    return _verfluchtes_team(b, e) and not e.daten.get("erlassen")


def _fluch_grund(b: Blick, e: Ereignis) -> bool:
    """Histories from before `privat` end the curse for the hiders at the opt-out; to them it looks as if the
    time were over, never that the team cannot climb stairs."""
    return not b.verstecker or e.daten["grund"] != "ausgeschlossen"


def _thermometer(b: Blick, e: Ereignis) -> bool:
    """A start is a place of the seekers: not even for other seekers (S-33)."""
    return b.verstecker or b.team == e.team


# --- events ---


@dataclass(frozen=True)
class Feld:
    """`typ`: Dart type for the generated app code. `teil`: the allowed keys of a nested object.
    `form`: what of the value may go out; None: nothing. `sonst`: what the others get instead of the value."""

    typ: str
    wer: Wer = _alle
    teil: tuple[str, ...] | None = None
    form: Callable[[Any], Any] = lambda wert: wert
    sonst: Any = None


@dataclass(frozen=True)
class Regel:
    """`wer` None: nobody. `team` and `spieler` of an event are fields like any other."""

    wer: Wer | None
    felder: Mapping[str, Feld | None]
    echte_zeit: bool = False  # shows when it really happened instead of when it took effect


# Without `in_zone`: of a round that counts, `suchpunkte` in the view tells it
ERGEBNIS = (
    *("nr", "team", "ende", "gesucht", "versteckt_s", "gestanden_s", "zeitbonus_min", "finder", "sucher"),
    *("fragen", "hand", "gespielt", "regeln_version"),
)
# Fields of an answer that is more than a text: name and number of a place on the map, id of a photo
ANTWORT: tuple[str, ...] = ("nr", "ort", "foto")
PARAMETER = ("radius_m", "strecke_m", "reichweite_m", "ortsart", "motiv")
KARTEN = ("faktor", "ziehen", "behalten")
_TEXT, _ZAHL, _LISTE = Feld("String"), Feld("int"), Feld("List<String>")
_TEAM, _SPIELER = {"team": _TEXT}, {"spieler": _TEXT}
_BEIDE = _TEAM | _SPIELER


def _antwort_teil(antwort: Any) -> str | dict[str, Any] | None:
    """A text, or the decided fields of an object; their values must be plain, so nothing hides deeper."""
    if isinstance(antwort, str):
        return antwort
    if not isinstance(antwort, Mapping):
        return None
    teil = {k: antwort[k] for k in ANTWORT if isinstance(antwort.get(k), str | int | float)}
    return teil or None


def _alle_sehen(**felder: Feld | None) -> Regel:
    return Regel(_alle, felder)


def _nur_verstecker(**felder: Feld | None) -> Regel:
    return Regel(_verstecker, felder)


EREIGNISSE: dict[str, Regel] = {
    "spiel_angelegt": _alle_sehen(**_SPIELER, modus=_TEXT, zeitzone=None, regeln=None),  # both in the view
    "team_angelegt": _alle_sehen(**_BEIDE, name=_TEXT, farbe=_TEXT, symbol=_TEXT),
    "spieler_beigetreten": _alle_sehen(**_BEIDE),
    "spieler_bereit": _alle_sehen(**_BEIDE, bereit=Feld("bool"), fehlt=Feld("List<String>")),
    "spieler_gegangen": _alle_sehen(**_BEIDE, entfernt=Feld("bool")),
    "team_ausgeschieden": _alle_sehen(**_TEAM),
    "gastgeber_gewechselt": _alle_sehen(**_SPIELER, grund=_TEXT),
    # A phone without network says something about where it is; the view shows it where that does no harm
    "gastgeber_weg": Regel(None, {"spieler": None}),
    "gastgeber_da": Regel(None, {"spieler": None}),
    "regeln_geaendert": _alle_sehen(**_SPIELER, regeln=None, version=_ZAHL, geaendert=Feld("List<String>")),
    "spiel_gestartet": _alle_sehen(**_SPIELER, reihenfolge=Feld("List<String>")),
    "naechstes_team": _alle_sehen(**_TEAM),
    "runde_begonnen": _alle_sehen(**_BEIDE, nr=_ZAHL, regeln_version=_ZAHL, anfahrt=Feld("bool")),
    "absetzen_zurueckgenommen": _alle_sehen(**_BEIDE),
    "abgesetzt": _alle_sehen(**_BEIDE),  # the place is the start point in the view
    # Places are only in the view, never in a message that is stored and delivered again
    "standort": Regel(None, dict.fromkeys(("team", "spieler", "akku", "lage", "tempo", "platz"))),
    # A flat battery or a silent phone is nobody else's concern
    "ortung_still": Regel(_eigenes_team, {"team": None}),
    "ortungshandy_gewechselt": Regel(_eigenes_team, {"team": None, "spieler": _TEXT}),
    "standort_fehlt": Regel(None, {"team": None}),  # the view says that the game stands still
    "verkehrsmittel": _nur_verstecker(**_BEIDE, drin=Feld("bool")),
    "mitte_gesetzt": _nur_verstecker(**_BEIDE, automatisch=Feld("bool")),
    "versteckzeit_verlaengert": _alle_sehen(team=None, minuten=None),  # no reason, no length (S-24)
    "suche_begonnen": _alle_sehen(**_TEAM),
    "zone_verlassen": _nur_verstecker(team=None),
    "versteckzeit_steht": _nur_verstecker(team=None),
    "zone_betreten": _nur_verstecker(team=None),
    "sucher_in_zone": _nur_verstecker(**_TEAM),
    "sucher_aus_zone": _nur_verstecker(**_TEAM),
    "endphase_begonnen": Regel(_endphase, {"team": None}),
    "endphase_vorbei": Regel(_endphase, {"team": None}),
    "platz_verlassen": _nur_verstecker(team=None),
    "platz_betreten": _nur_verstecker(team=None),
    "versteck_gewechselt": _nur_verstecker(**_BEIDE),
    "thermometer_begonnen": Regel(_thermometer, {**_BEIDE}),
    "frage_gestellt": Regel(
        _frage,
        {
            **_BEIDE,
            "nr": Feld("int", _verstecker),  # counts the questions of all teams
            "art": _TEXT,
            "minuten": _ZAHL,
            "foto": Feld("bool"),
            "parameter": Feld("Map<String, dynamic>", teil=PARAMETER),
            **dict.fromkeys(KARTEN, _ZAHL),
            "antwort": Feld("Object", _verstecker, form=_antwort_teil),
        },
    ),
    "antwort_gesendet": Regel(
        _antwort,
        {
            "team": None,
            "spieler": Feld("String", _verstecker),
            "fuer": _TEXT,
            "nr": Feld("int", _verstecker),
            "antwort": Feld("Object", form=_antwort_teil),
            "frueh": Feld("bool", _verstecker),
        },
    ),
    # Seekers learn only what a card does to them, never which cards the hiders have, draw or lose
    "karten_gemischt": Regel(None, {"team": None, "stapel": None}),
    "karten_gezogen": _nur_verstecker(**_TEAM, nr=_ZAHL, karten=_LISTE, behalten=_ZAHL),
    "karten_gewaehlt": _nur_verstecker(**_BEIDE, nr=_ZAHL, karten=_LISTE, abgeworfen=_LISTE),
    "karte_gespielt": _nur_verstecker(**_BEIDE, karte=_TEXT, weg=_LISTE, neu=_LISTE, platz=_ZAHL),
    "karte_abgeworfen": _nur_verstecker(**_BEIDE, karte=_TEXT),
    "frage_vetiert": Regel(_antwort, {"team": None, "fuer": _TEXT, "nr": Feld("int", _verstecker)}),
    "frage_verfallen": Regel(_antwort, {"team": None, "fuer": _TEXT, "nr": Feld("int", _verstecker)}),
    "umzug_begonnen": _alle_sehen(**_TEAM, minuten=_ZAHL),
    "fluch_verhaengt": Regel(
        _verflucht,
        {
            "team": None,
            "nr": _ZAHL,
            "art": _TEXT,
            "fuer": _TEXT,
            "minuten": _ZAHL,
            "sperrt": None,
            "treppen": None,
        },
    ),
    "fluch_beendet": Regel(
        _fluch_ende,
        {
            "team": None,
            "spieler": Feld("String", _verfluchtes_team),
            "nr": _ZAHL,
            "art": _TEXT,
            "fuer": _TEXT,
            "grund": Feld("String", _fluch_grund, sonst="zeit"),
            "erlassen": None,
            "privat": None,
            "foto": Feld("Object", form=_antwort_teil),
        },
    ),
    "treppen_gewaehlt": Regel(_eigenes_team, {"team": None, "spieler": _TEXT, "ohne": Feld("bool")}),
    "fund_gemeldet": Regel(_alle, {**_BEIDE}, echte_zeit=True),
    "fund_bestritten": _alle_sehen(**_BEIDE, von=_TEXT),
    "fund_verworfen": _alle_sehen(**_BEIDE, von=_TEXT),
    "fund_bestaetigt": _alle_sehen(**_BEIDE, von=_TEXT),
    "schluss_erreicht": _alle_sehen(),
    "runde_beendet": _alle_sehen(
        **_TEAM, ergebnis=Feld("Map<String, dynamic>", teil=ERGEBNIS), naechstes=_TEXT
    ),
    "spiel_beendet": _alle_sehen(grund=_TEXT),
    "pause_begonnen": _alle_sehen(**_SPIELER, grund=_TEXT),  # only if it began by itself (S-169)
    "pause_beendet": _alle_sehen(**_SPIELER),
    "nachtruhe_begonnen": _alle_sehen(),
    "nachtruhe_beendet": _alle_sehen(),
    "notfall_ausgeloest": Regel(_alle, {**_BEIDE}, echte_zeit=True),
    "notfall_standort": Regel(None, {"team": None, "spieler": None}),  # only in the view, while it lasts
    "notfall_zugestimmt": _alle_sehen(**_BEIDE, wie=_TEXT),
    "notfall_beendet": _alle_sehen(wie=_TEXT),
}


def nachricht(z: Zustand, e: Ereignis, team: str | None) -> dict[str, Any] | None:
    """What `team` learns about `e`; None: not even that something happened. `z`: the state after it."""
    regel, blick = EREIGNISSE.get(e.art), Blick(z, team)
    if regel is None or regel.wer is None or not regel.wer(blick, e):
        return None
    felder = {}
    for name, wert in {"team": e.team, "spieler": e.spieler, **e.daten}.items():
        feld = regel.felder.get(name)
        if feld is None or wert is None:
            continue
        wert = feld.form(wert) if feld.wer(blick, e) else feld.sonst
        if wert is not None:
            felder[name] = wert if feld.teil is None else {k: wert[k] for k in feld.teil if k in wert}
    return {"art": e.art, "zeit": _zeit(e.zeit if regel.echte_zeit else e.gilt_ab), "daten": felder}


# --- state ---


def _zeit(wert: datetime | None) -> str | None:
    return None if wert is None else wert.isoformat()


def _s(wert: timedelta | None) -> float | None:
    """Moment on the game clock in seconds."""
    return None if wert is None else round(wert.total_seconds(), 3)


def _ort(ort: Ort | None) -> dict[str, float] | None:
    return None if ort is None else {k: ort[k] for k in ("lat", "lon", "genauigkeit_m") if k in ort}


@dataclass(frozen=True)
class Wert:
    """One field of the view: who sees it and what exactly."""

    typ: str
    lies: Callable[[Blick], Any]
    wer: Callable[[Blick], bool] = lambda b: True


def _verborgen(b: Blick) -> bool:
    return b.verstecker


def _phase(b: Blick) -> str:
    return zs.SUCHEN if b.z.phase == zs.ENDPHASE and not b.endphase() else b.z.phase


def _regeln_vorher(b: Blick) -> dict[str, Any] | None:
    letzte = b.z.regeln_letzte
    return letzte.als_json() if b.z.phase == zs.WECHSEL and letzte not in (None, b.z.regeln) else None


def _stopps(b: Blick) -> list[str]:
    """Why a location is missing, or whose, would tell seekers about the hiders."""
    return sorted("unterbrochen" if s == zs.KEIN_STANDORT else s for s in b.z.stopps)


def _gastgeber_weg(b: Blick) -> bool:
    r, wirt = b.z.runde, b.z.spieler.get(b.z.gastgeber)
    return r is None or b.verstecker or wirt is None or wirt.team != r.team


def _orte(b: Blick) -> dict[str, Any]:
    """Own team; hiders also see the seekers (S-33); in an emergency everybody sees everybody."""
    alle = b.verstecker or zs.NOTFALL in b.z.stopps
    return {
        t: {"ort": _ort(team.ort), "zeit": _zeit(team.ort_zeit)}
        for t, team in b.z.teams.items()
        if team.ort is not None and team.aktiv and (alle or t == b.team)
    }


def _notfall(b: Blick) -> dict[str, Any] | None:
    """Everybody sees every player, also those without a team; closed again as soon as it is over (S-85)."""
    n = b.z.notfall
    return n and {
        "rufe": {s: _zeit(zeit) for s, zeit in n.rufe.items()},
        "orte": {s: {"ort": _ort(ort), "zeit": _zeit(zeit)} for s, (ort, zeit) in n.orte.items()},
        "wahl": dict(n.wahl),
    }


def _ortung(b: Blick) -> dict[str, Any] | None:
    """Only about the own team: whose phone locates it and whether another one should."""
    team = b.z.teams.get(b.team) if b.team is not None and b.z.im_spiel() else None
    return team and {"handy": team.ortungshandy, "akku": team.akku, "still": team.still}


def _fragen(b: Blick) -> dict[str, Any]:
    fragen = {}
    for team, f in b.z.runde.fragen.items():
        if not b.frage(team):
            continue
        fragen[team] = _frage_teil(f.art, f.daten, f.ort) | {
            "foto": f.daten["foto"],
            "faellig_s": _s(f.faellig),
        }
        if b.verstecker:
            fragen[team] |= {"nr": f.nr, "antwort": _antwort_teil(f.daten.get("antwort"))}
    return fragen


def _frage_teil(art: str, daten: dict[str, Any], ort: Ort | None) -> dict[str, Any]:
    """`ziel`: the place a „Vergleich“ is about, known to the seekers and asked of the hiders."""
    teil = {k: daten[k] for k in KARTEN if k in daten}
    parameter = daten.get("parameter", {})
    ziel = (ort or {}).get("ziel")
    return teil | {
        "art": art,
        "parameter": {k: parameter[k] for k in PARAMETER if k in parameter},
        "ziel": ziel and {k: ziel[k] for k in ("nr", "name")},
    }


def antworten(z: Zustand, team: str | None) -> list[tuple[int, Antwort]]:
    """Answers of this round `team` may see, each with its number among those of the team that asked."""
    blick, zahl, liste = Blick(z, team), Counter(), []
    for a in z.runde.antworten if z.runde else ():
        zahl[a.team] += 1
        if blick.frage(a.team):
            liste.append((zahl[a.team], a))
    return liste


def foto(z: Zustand, team: str | None, kennung: str) -> bool:
    """Whoever saw the answer, also after the round: both teams, in Klassisch everybody who plays."""
    if team is None or kennung not in z.fotos:
        return False
    versteckt, gefragt = z.fotos[kennung]
    return team in (versteckt, gefragt) or modi.modus(z.modus).sieht_antwort(z, team, gefragt)


def _antworten(b: Blick) -> list[dict[str, Any]]:
    return [
        _frage_teil(a.art, a.daten, a.ort)
        | {"team": a.team, "nummer": nummer, "antwort": _antwort_teil(a.antwort), "gueltig": a.gueltig}
        | {"veto": a.veto}
        for nummer, a in antworten(b.z, b.team)
    ]


def _thermometer_starts(b: Blick) -> dict[str, Any]:
    starts = b.z.runde.thermometer
    return {t: _ort(ort) for t, ort in starts.items() if b.verstecker or t == b.team}


def _ziehungen(b: Blick) -> list[dict[str, Any]]:
    ziehungen = b.z.runde.ziehungen.values()
    return [{"nr": x.nr, "karten": list(x.karten), "behalten": x.behalten} for x in ziehungen]


def _flueche(b: Blick) -> list[dict[str, Any]]:
    """Hiders see all, a seeking team only its own."""
    return [
        {"nr": f.nr, "art": f.art, "fuer": f.fuer, "bis_s": _s(f.bis), "sperrt": f.sperrt}
        for f in b.z.runde.flueche.values()
        if b.verstecker or (b.team == f.fuer and not f.erlassen)
    ]


def _beweise(b: Blick) -> list[dict[str, Any]]:
    alle = b.z.runde.beweise
    return [
        {k: x[k] for k in ("nr", "art", "fuer", "foto")} for x in alle if b.verstecker or b.team == x["fuer"]
    ]


def _versteckt(b: Blick, f: zs.Fund) -> timedelta:
    """Hiding clock at a claim; to seekers without the stopped time, as their clock shows it (S-53)."""
    r = b.z.runde
    return f.versteckt if b.verstecker else f.spielzeit - r.suche_ab - r.umzug_dauer


def _fund_bis(b: Blick) -> float | None:
    """Until when further teams may claim; None: no claim yet, or no such window in this mode (S-63)."""
    fenster, funde = modi.modus(b.z.modus).fund_fenster, b.z.runde.funde.values()
    return _s(min(f.eingang for f in funde) + fenster) if fenster is not None and funde else None


def _ergebnisse(b: Blick) -> list[dict[str, Any]]:
    """`zeit_s` and `suchpunkte` only of rounds that count (S-155)."""
    modus = modi.modus(b.z.modus)
    return [
        {k: r[k] for k in ERGEBNIS}
        | {
            "zeit_s": wertung.zeit_s(r) if wertung.zaehlt(r) else None,
            "suchpunkte": modus.suchpunkte(r) if wertung.zaehlt(r) else None,
        }
        for r in b.z.runden
    ]


def _wertung(b: Blick) -> list[dict[str, Any]]:
    return modi.modus(b.z.modus).wertung(b.z)


RUNDE: dict[str, Wert] = {
    "nr": Wert("int", lambda b: b.z.runde.nr),
    "team": Wert("String", lambda b: b.z.runde.team),
    "startpunkt": Wert("Map<String, dynamic>?", lambda b: _ort(b.z.runde.startpunkt)),
    "zuruecknehmen_bis": Wert("String?", lambda b: _zeit(b.z.runde.zuruecknehmen_bis()), _verborgen),
    "fahrt_pause": Wert("bool", lambda b: b.z.runde.fahrt_pause),  # by itself (S-169)
    "versteck_ende_s": Wert("num", lambda b: _s(b.z.runde.versteck_ende)),
    "verlaengert": Wert("bool", lambda b: b.z.runde.verlaengert),
    "suche_ab_s": Wert("num?", lambda b: _s(b.z.runde.suche_ab)),
    "fragen": Wert("Map<String, dynamic>", _fragen),
    "antworten": Wert("List<dynamic>", _antworten),
    "thermometer": Wert("Map<String, dynamic>", _thermometer_starts),
    "funde": Wert(
        "Map<String, dynamic>",
        lambda b: {
            t: {
                "stand": f.stand,
                "spielzeit_s": _s(f.spielzeit),
                "eingang_s": _s(f.eingang),
                "versteckt_s": _s(_versteckt(b, f)),
                "entscheiden_ab": _zeit(f.zeit + zs.ENTSCHEID_FRIST),
            }
            for t, f in b.z.runde.funde.items()
        },
    ),
    "fund_bis_s": Wert("num?", _fund_bis),
    "mitte": Wert("Map<String, dynamic>?", lambda b: _ort(b.z.runde.mitte), _verborgen),
    "mitte_gesetzt": Wert("bool", lambda b: b.z.runde.mitte_gesetzt, _verborgen),
    "im_verkehrsmittel": Wert("bool", lambda b: b.z.runde.im_verkehrsmittel, _verborgen),
    "ausserhalb_seit_s": Wert("num?", lambda b: _s(b.z.runde.ausserhalb_seit), _verborgen),
    "steht_seit_s": Wert("num?", lambda b: _s(b.z.runde.steht_seit), _verborgen),
    "gestanden_s": Wert("num", lambda b: _s(b.z.runde.gestanden), _verborgen),
    "sucher_in_zone": Wert("List<String>", lambda b: sorted(b.z.runde.in_zone), _verborgen),
    "vom_platz": Wert("bool", lambda b: b.z.runde.vom_platz, _verborgen),
    # „Umzug“ gives the old zone away to everybody (S-138)
    "umzug": Wert("bool", lambda b: b.z.runde.umzug_seit is not None),
    "alte_zonen": Wert("List<dynamic>", lambda b: [_ort(o) for o in b.z.runde.alte_zonen]),
    "umzug_dauer_s": Wert("num", lambda b: _s(b.z.runde.umzug_dauer)),
    "flueche": Wert("List<dynamic>", _flueche),
    "beweise": Wert("List<dynamic>", _beweise),
    "hand": Wert("List<String>", lambda b: list(b.z.runde.hand), _verborgen),
    # What the hand would count now; without cards switched off (S-145)
    "zeitbonus_min": Wert("int", lambda b: karten.zeitbonus_min(b.z.runde.hand, b.karten_aus), _verborgen),
    "handlimit": Wert("int", lambda b: b.z.regeln.handkarten + b.z.runde.hand_extra, _verborgen),
    "ziehungen": Wert("List<dynamic>", _ziehungen, _verborgen),
}


def _runde(b: Blick) -> dict[str, Any] | None:
    if b.z.runde is None:
        return None
    return {name: w.lies(b) for name, w in RUNDE.items() if w.wer(b)}


SICHT: dict[str, Wert] = {
    "modus": Wert("String", lambda b: b.z.modus),
    "zeitzone": Wert("String", lambda b: b.z.zeitzone),
    "gastgeber": Wert("String", lambda b: b.z.gastgeber),
    "gastgeber_weg_seit": Wert("String?", lambda b: _zeit(b.z.gastgeber_weg_seit), _gastgeber_weg),
    "regeln": Wert("Map<String, dynamic>", lambda b: b.z.regeln.als_json()),
    "regeln_version": Wert("int", lambda b: b.z.regeln_version),
    # Rules of the last round while others are chosen for the next one (S-14)
    "regeln_vorher": Wert("Map<String, dynamic>?", _regeln_vorher),
    "phase": Wert("String", _phase),
    "teams": Wert(
        "Map<String, dynamic>",
        lambda b: {
            t: {"name": x.name, "farbe": x.farbe, "symbol": x.symbol, "aktiv": x.aktiv}
            for t, x in b.z.teams.items()
        },
    ),
    "spieler": Wert(
        "Map<String, dynamic>",
        # Ready and permissions belong to the lobby: afterwards they would only be out of date
        lambda b: {
            s: {"team": x.team}
            | ({"bereit": x.bereit, "fehlt": list(x.fehlt)} if b.z.phase == zs.LOBBY else {})
            for s, x in b.z.spieler.items()
            if x.aktiv
        },
    ),
    "reihenfolge": Wert("List<String>", lambda b: list(b.z.reihenfolge)),
    "naechstes_team": Wert("String?", lambda b: b.z.naechstes_team),
    "gestartet": Wert("String?", lambda b: _zeit(b.z.gestartet)),
    "ende_grund": Wert("String?", lambda b: b.z.ende_grund),
    "stopps": Wert("List<String>", _stopps),
    "eigener_standort_fehlt": Wert("bool", lambda b: b.team in b.z.ohne_standort),
    "notfall": Wert("Map<String, dynamic>?", _notfall),
    # Game clock: stands at `stand_s`, or shows it at the moment `seit` and runs
    "spieluhr": Wert(
        "Map<String, dynamic>",
        lambda b: {"stand_s": _s(b.z.uhr_stand), "seit": _zeit(b.z.laeuft_seit)},
    ),
    "orte": Wert("Map<String, dynamic>", _orte),
    "ortung": Wert("Map<String, dynamic>?", _ortung),
    # Only about the own team, nobody else is told (S-140)
    "ohne_treppen": Wert("bool", lambda b: b.team in b.z.teams and b.z.teams[b.team].ohne_treppen),
    "runde": Wert("Map<String, dynamic>?", _runde),
    "ergebnisse": Wert("List<dynamic>", _ergebnisse),
    # Standings after the rounds so far; the app shows them and never works out anything itself
    "wertung": Wert("List<dynamic>", _wertung),
    "sieger": Wert("List<String>", lambda b: wertung.sieger(b.z, _wertung(b))),
}


def sicht(z: Zustand, team: str | None, karten_aus: frozenset[str] = frozenset()) -> dict[str, Any]:
    """The state as `team` may know it."""
    blick = Blick(z, team, karten_aus)
    return {name: w.lies(blick) for name, w in SICHT.items() if w.wer(blick)}


# Every field of the state: under which name a view shows it, or None: never. Only for the check.
ZUSTAND: dict[str, str | None] = {
    **{
        f"Zustand.{n}": n
        for n in SICHT
        if n
        not in {
            *("spieluhr", "orte", "ortung", "ergebnisse", "eigener_standort_fehlt", "regeln_vorher"),
            "ohne_treppen",
            *("wertung", "sieger"),
        }
    },
    "Zustand.seq": None,  # gaps would tell about hidden events
    "Zustand.folge": None,  # of a hidden event too; the view carries that of the last one the person may see
    "Zustand.zeit": None,  # time of the last event, also of a hidden one
    "Zustand.regeln_letzte": "regeln_vorher",
    "Zustand.runden": "ergebnisse",
    "Zustand.uhr_verlauf": None,
    "Zustand.abschnitt_ab": None,
    "Zustand.fotos": None,  # only through `foto`
    "Zustand.ohne_standort": "eigener_standort_fehlt",
    "Zustand.uhr_stand": "spieluhr",
    "Zustand.laeuft_seit": "spieluhr",
    "Team.name": "teams",
    "Team.farbe": "teams",
    "Team.symbol": "teams",
    "Team.aktiv": "teams",
    "Team.ort": "orte",
    "Team.ort_zeit": "orte",
    "Team.ort_von": None,
    "Team.ortungshandy": "ortung",
    "Team.akku": "ortung",
    "Team.gehoert": None,
    "Team.still": "ortung",
    "Team.ohne_treppen": "ohne_treppen",
    "Spieler.team": "spieler",
    "Spieler.aktiv": "spieler",
    "Spieler.bereit": "spieler",
    "Spieler.fehlt": "spieler",
    "Notfall.seit": None,
    "Notfall.rufe": "notfall",
    "Notfall.orte": "notfall",
    "Notfall.wahl": "notfall",
    "Runde.nr": "runde.nr",
    "Runde.team": "runde.team",
    "Runde.regeln_version": None,
    "Runde.beginn": None,
    "Runde.begonnen": None,
    "Runde.abgesetzt_um": "runde.zuruecknehmen_bis",
    "Runde.fahrt": None,
    "Runde.fahrt_pause": "runde.fahrt_pause",
    "Runde.fahrt_verlauf": None,
    "Runde.suche_seit": None,
    "Runde.umgezogen": None,
    "Runde.umzug_seit": "runde.umzug",
    "Runde.alte_zonen": "runde.alte_zonen",
    "Runde.tempo": None,
    "Runde.gefahren": None,
    "Runde.lagen": None,
    "Runde.mitte_statt_ort": None,
    "Runde.versteck_ende": "runde.versteck_ende_s",
    "Runde.startpunkt": "runde.startpunkt",
    "Runde.verlaengert": "runde.verlaengert",
    "Runde.im_verkehrsmittel": "runde.im_verkehrsmittel",
    "Runde.mitte_gesetzt": "runde.mitte_gesetzt",
    "Runde.mitte": "runde.mitte",
    "Runde.suche_ab": "runde.suche_ab_s",
    "Runde.ausserhalb_seit": "runde.ausserhalb_seit_s",
    "Runde.steht_seit": "runde.steht_seit_s",
    "Runde.gestanden": "runde.gestanden_s",
    "Runde.standzeiten": None,
    "Runde.verworfen": None,
    "Runde.fund_ab": None,
    "Runde.zone_verlauf": None,  # in the points of the result
    "Runde.in_zone": "runde.sucher_in_zone",
    "Runde.platz": None,  # the hiders are there themselves
    "Runde.platz_lage": None,
    "Runde.vom_platz": "runde.vom_platz",
    "Runde.fragen": "runde.fragen",
    "Runde.fragen_zahl": None,
    "Runde.gefragt": None,  # in the result
    "Runde.gespielt": None,  # in the result
    "Runde.antworten": "runde.antworten",
    "Runde.thermometer": "runde.thermometer",
    "Runde.funde": "runde.funde",
    "Runde.hand": "runde.hand",
    "Runde.hand_extra": "runde.handlimit",
    "Runde.stapel": None,  # not even the hiders know what comes next
    "Runde.abgelegt": None,
    "Runde.gemischt": None,
    "Runde.ziehungen": "runde.ziehungen",
    "Runde.ziehungen_zahl": None,
    "Runde.kopien": None,
    "Runde.flueche": "runde.flueche",
    "Runde.flueche_zahl": None,
    "Runde.beweise": "runde.beweise",
    "Runde.umzug_dauer": "runde.umzug_dauer_s",
    "Ziehung.nr": "runde.ziehungen",
    "Ziehung.karten": "runde.ziehungen",
    "Ziehung.behalten": "runde.ziehungen",
    "Fluch.nr": "runde.flueche",
    "Fluch.art": "runde.flueche",
    "Fluch.fuer": "runde.flueche",
    "Fluch.bis": "runde.flueche",
    "Fluch.sperrt": "runde.flueche",
    "Fluch.treppen": None,
    "Fluch.erlassen": None,
    "Frage.nr": "runde.fragen",
    "Frage.art": "runde.fragen",
    "Frage.faellig": "runde.fragen",
    "Frage.daten": "runde.fragen",
    "Frage.seit": None,
    "Frage.ort": "runde.fragen",  # only `ziel`
    "Frage.start": None,
    "Frage.von": None,
    "Antwort.team": "runde.antworten",
    "Antwort.art": "runde.antworten",
    "Antwort.daten": "runde.antworten",
    "Antwort.antwort": "runde.antworten",
    "Antwort.ort": "runde.antworten",  # only `ziel`
    "Antwort.start": None,
    "Antwort.gueltig": "runde.antworten",
    "Antwort.veto": "runde.antworten",
    "Fund.zeit": "runde.funde",
    "Fund.spielzeit": "runde.funde",
    "Fund.eingang": "runde.funde",
    "Fund.versteckt": "runde.funde",  # to seekers without the stopped time of the hiders
    "Fund.stand": "runde.funde",
}


def _kennung() -> str:
    """Changes with every change that could number the messages differently; phones then start anew."""
    zustand = Path(zs.__file__)
    dateien = [Path(__file__), zustand, zustand.with_name("bausteine.py")]
    for ordner in ("ereignisse", "modi"):
        dateien += sorted((zustand.parent / ordner).glob("*.py"))
    summe = hashlib.sha256()
    for datei in dateien:
        summe.update(datei.read_bytes())
    return summe.hexdigest()[:12]


STROM = _kennung()
