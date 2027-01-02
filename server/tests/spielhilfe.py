"""A game played by hand: own clock, short names for actions, check of every state."""

from __future__ import annotations

import json
import random
from datetime import UTC, datetime, timedelta

from schnapp.spiel import zustand as zs
from schnapp.spiel.kern import Aktion, Spiel
from schnapp.spiel.regeln import lies_regeln, standardregeln

ZIEHEN = ["karten_gemischt", "karten_gezogen"]  # follows the first answer of a round
START = datetime(2027, 6, 1, 8, 0, tzinfo=UTC)  # 10:00 in Berlin
HIER = {"lat": 47.66, "lon": 9.17}
DORT = {"lat": 47.67, "lon": 9.18}


def regeln(groesse="klein", **werte):
    return lies_regeln(standardregeln(groesse).als_json() | werte)


FARBEN = ("rot", "blau", "gruen", "gelb", "lila")
FOTO = {"foto": "3f0c1c52-0f5e-4a59-9d0e-0a4f3b1c2d3e"}


def fragedaten(art="radar", parameter=None):
    """Without parameters: a radar that reaches from HIER to HIER („ja“), a thermometer or a photo."""
    usual = {"radar": {"radius_m": 1000}, "thermometer": {"strecke_m": 500}, "foto": {"motiv": "baum"}}
    return {"art": art, "parameter": usual[art] if parameter is None else parameter}


class Partie:
    """Teams a, b, c …; the players are a1, b1 …; a1 is the host."""

    def __init__(
        self,
        teams="ab",
        modus="klassisch",
        start=START,
        zone="Europe/Berlin",
        gebiet=None,
        ortung=False,
        **werte,
    ):
        self.jetzt = start
        self.spiel = Spiel.anlegen("a1", modus, regeln(**werte), zone, start, gebiet)
        self.spiel.zufall = random.Random(1)
        self.spiel.ortung_ueberwachen = ortung  # else every test would have to send locations all the time
        self.verlauf = []
        self._pruefen()
        for team in teams:
            self.team(team)

    @property
    def z(self):
        return self.spiel.z

    def team(self, team):
        if f"{team}1" not in self.z.spieler:
            self.tue("beitreten", f"{team}1")
        self.tue(
            "team_anlegen",
            f"{team}1",
            team=team,
            name=f"Team {team}",
            farbe=FARBEN[ord(team[0]) % 5],
            symbol="stern",
        )

    def warte(self, **dauer):
        return self.bis(self.jetzt + timedelta(**dauer))

    def bis(self, zeit):
        self.jetzt = zeit
        self.spiel.fortschreiben(zeit)
        return self._pruefen()

    def tue(self, art, spieler=None, /, *, ort=None, von_team=None, vor=0, **daten):
        """`vor`: the action really happened that many seconds ago."""
        zeit = self.jetzt - timedelta(seconds=vor)
        if art == "frage_stellen":
            daten, ort = fragedaten(**daten), ort or HIER
        try:
            self.spiel.ausfuehren(Aktion(art, zeit, self.jetzt, spieler, von_team, daten, ort))
        finally:
            neu = self._pruefen()
        return neu

    def lage(self, team, drin):
        """Two locations in or outside the zone; returns what follows from them."""
        mitte, handy = self.z.runde.mitte, self.z.teams[team].ortungshandy
        weg = 0 if drin else (self.z.regeln.zonenradius_m + 150) / 111_195
        arten = []
        for vor in (0.001, 0):  # the same measurement twice confirms nothing (S-54)
            arten += self.tue("standort", handy, vor=vor, ort=mitte | {"lat": mitte["lat"] + weg})
        return [a for a in arten if a != "standort"]

    def stumm(self, team):
        """The game stands because no phone of the team says anything."""
        self.spiel._jetzt = (self.jetzt,) * 3
        self.spiel._melde("standort_fehlt", team=team)
        return self._pruefen()

    def gib(self, *karten):
        """Puts cards on the hand of the hiders, however they came by them."""
        self.spiel._jetzt = (self.jetzt,) * 3
        if not self.z.runde.gemischt:
            self.spiel._mischen()
        nr, team = self.z.runde.ziehungen_zahl + 1, self.z.runde.team
        if not karten:
            return self._pruefen()
        daten = {"nr": nr, "karten": list(karten), "behalten": len(karten)}
        self.spiel._melde("karten_gezogen", team=team, daten=daten)
        daten = {"nr": nr, "karten": list(karten), "abgeworfen": []}
        self.spiel._melde("karten_gewaehlt", team=team, spieler=self.z.mitglieder(team)[0], daten=daten)
        return self._pruefen()

    def spiele(self, karte, **daten):
        """Gets the card and plays it."""
        self.gib(karte)
        return self.tue("karte_spielen", self.z.runde.team + "1", karte=karte, **daten)

    def starten(self, reihenfolge=None, **daten):
        reihenfolge = reihenfolge or sorted(self.z.teams)
        return self.tue("spiel_starten", "a1", ort=HIER, reihenfolge=list(reihenfolge), **daten)

    def ohne_start(self, reihenfolge=None):
        """The game begins with a ride: no start point yet."""
        reihenfolge = list(reihenfolge or sorted(self.z.teams))
        self.tue("spiel_starten", "a1", reihenfolge=reihenfolge)
        return self

    def suchen(self, reihenfolge=None):
        """To the start of the search, with a centre."""
        if self.z.phase == zs.LOBBY:
            self.starten(reihenfolge)
        else:
            self.tue("runde_starten", self.z.gastgeber, ort=HIER)
        wer, minuten = self.z.runde.team + "1", self.z.regeln.versteckzeit_min
        if self.z.phase == zs.ANFAHRT:
            self.tue("hier_absetzen", wer, ort=HIER)
        self.tue("hier_verstecken", wer, ort=HIER)
        if self.spiel.ortung_ueberwachen:  # the search needs a place that is not old (S-23)
            self.warte(minutes=minuten - 1)
            self.tue("standort", self.z.teams[self.z.runde.team].ortungshandy, ort=HIER)
            minuten = 1
        self.warte(minutes=minuten)
        assert self.z.phase == zs.SUCHEN
        return self

    def finden(self, team="b", vorher=None):
        if vorher:
            self.warte(**vorher)
        self.tue("fund_melden", f"{team}1")
        self.tue("fund_bestaetigen", self.z.runde.team + "1", von=team)

    def versteckt(self):
        return self.z.versteckt(self.jetzt)

    def _pruefen(self):
        neu, self.spiel.neu = self.spiel.neu, []
        self.verlauf += neu
        pruefe_zustand(self.spiel, self.jetzt)
        return [e.art for e in neu]

    def arten(self):
        return [e.art for e in self.verlauf]

    def letztes(self, art):
        return next(e for e in reversed(self.verlauf) if e.art == art)

    def neu_aufgebaut(self):
        return Spiel.aus_verlauf(self.verlauf).z


def pruefe_zustand(spiel, jetzt):
    """What must hold after every step."""
    z, r = spiel.z, spiel.z.runde
    assert (r is not None) == (z.phase in zs.RUNDENPHASEN)
    assert z.laeuft() == (z.im_spiel() and not z.stopps)
    assert (z.naechstes_team is not None) == (z.phase == zs.WECHSEL)
    assert (zs.KEIN_STANDORT in z.stopps) == bool(z.ohne_standort)
    assert zs.NULL <= z.versteckt() <= z.spielzeit()
    assert z.zeit <= jetzt
    assert (z.ende_grund is not None) == (z.phase == zs.ENDE)
    if z.phase != zs.ENDE:
        assert z.spieler[z.gastgeber].aktiv
    if z.im_spiel():
        assert len(z.aktive_teams()) >= 2
        assert all(z.mitglieder(t) for t in z.aktive_teams())
    faellig = spiel.faellig()
    assert faellig is None or faellig >= z.zeit
    if r is None:
        assert not z.stopps & {zs.STREIT, zs.SCHLUSS}
        return
    aktiv = set(z.aktive_teams())
    sucher = aktiv - {r.team}
    assert r.team in aktiv
    vorher = (zs.ANFAHRT, zs.VERSTECKEN)
    assert (r.suche_ab is None or r.umzug_seit is not None) == (z.phase in vorher)
    assert (zs.ANFAHRT in z.stopps) == (z.phase == zs.ANFAHRT)
    assert z.phase != zs.ANFAHRT or (r.startpunkt is None and r.suche_ab is None)
    assert (r.faehrt_seit() is not None) == (z.stopps == {zs.ANFAHRT})
    assert r.umzug_seit is None or (r.umgezogen and not r.fragen and not r.hand and not r.ziehungen)
    if z.phase not in vorher and spiel.modus.mit_zone:
        assert r.mitte_gesetzt
    assert (z.phase == zs.GEFUNDEN) == bool(r.bestaetigt())
    if z.phase in zs.SUCHPHASEN:
        assert (z.phase == zs.ENDPHASE) == bool(r.in_zone)
    assert (zs.STREIT in z.stopps) == any(f.stand == "streit" for f in r.funde.values())
    assert set(r.fragen) <= sucher and r.in_zone <= sucher and set(r.offene_funde()) <= sucher
    assert len(r.hand) <= z.regeln.handkarten + r.hand_extra
    ueberall = [*r.stapel, *r.abgelegt, *r.hand, *(k for x in r.ziehungen.values() for k in x.karten)]
    assert len(ueberall) == len(set(ueberall)), "a card in two places"
    assert all(1 <= x.behalten <= len(x.karten) for x in r.ziehungen.values())
    assert {f.fuer for f in r.flueche.values()} <= sucher
    assert r.steht_seit is None or r.ausserhalb_seit is not None


def hat_ort(wert) -> bool:
    text = json.dumps(wert)
    return '"lat"' in text or '"lon"' in text
