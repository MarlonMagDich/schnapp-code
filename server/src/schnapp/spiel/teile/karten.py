"""Cards and curses."""

from __future__ import annotations

import math
from typing import Any

from schnapp.spiel import fragen, karten
from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import _IM_SPIEL, _MIT_FLUCH, Aktion, _aktion
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.zustand import Ort


class Karten:
    def handlimit(self) -> int:
        return self.z.regeln.handkarten + self.z.runde.hand_extra

    def _ziehen(self, zahl: int, behalten: int) -> None:
        """The hiders draw; what they keep they choose afterwards (S-131, S-132)."""
        r = self.z.runde
        if not r.gemischt or (len(self._eingeschaltet(r.stapel)) < zahl and self._eingeschaltet(r.abgelegt)):
            self._mischen()
        gezogen = self._eingeschaltet(r.stapel)[:zahl]
        if gezogen:
            daten = {"nr": r.ziehungen_zahl + 1, "karten": gezogen, "behalten": min(behalten, len(gezogen))}
            self._melde("karten_gezogen", team=r.team, daten=daten)

    def _eingeschaltet(self, namen: list[str]) -> list[str]:
        """Without the cards switched off meanwhile, also in a deck shuffled before (S-145)."""
        return [k for k in namen if karten.art(k) not in self.karten_aus]

    def _mischen(self) -> None:
        """A new deck with the first draw of the round, later the discarded cards below the rest."""
        r, neu = self.z.runde, list(self.z.runde.abgelegt)
        if not r.gemischt:
            sucher = [t for t in self.z.aktive_teams() if t != r.team]
            ohne_treppen = all(self.z.teams[t].ohne_treppen for t in sucher)
            neu = karten.stapel(self.z.regeln, ohne_treppen=ohne_treppen, aus=self.karten_aus)
        self.zufall.shuffle(neu)
        self._melde("karten_gemischt", team=r.team, daten={"stapel": [*r.stapel, *neu]})

    def _karten_frei(self) -> None:
        """Whoever has been claimed as found neither plays nor chooses until that is settled (S-133)."""
        if self.z.runde.offene_funde():
            raise Abgelehnt("fund_offen")

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _karten_waehlen(self, a: Aktion, team: str) -> None:
        """`daten`: nr of the draw, `karten` to keep, `abwerfen` from the hand to make room."""
        self._karten_frei()
        r, nehmen, weg = self.z.runde, list(a.daten["karten"]), list(a.daten.get("abwerfen") or ())
        ziehung = r.ziehungen.get(a.daten["nr"])
        if ziehung is None:
            raise Abgelehnt("keine_ziehung")
        if len(set(nehmen)) != len(nehmen) or not set(nehmen) <= set(ziehung.karten):
            raise Abgelehnt("karte_fehlt")
        if len(set(weg)) != len(weg) or not set(weg) <= set(r.hand):
            raise Abgelehnt("karte_fehlt")
        if len(nehmen) > ziehung.behalten:
            raise Abgelehnt("zu_viele_karten")
        if len(r.hand) - len(weg) + len(nehmen) > self.handlimit():
            raise Abgelehnt("hand_voll")
        daten = {"nr": ziehung.nr, "karten": nehmen, "abgeworfen": weg}
        self._melde("karten_gewaehlt", team=team, spieler=a.spieler, daten=daten)

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _karte_abwerfen(self, a: Aktion, team: str) -> None:
        self._karten_frei()
        if a.daten["karte"] not in self.z.runde.hand:
            raise Abgelehnt("karte_fehlt")
        self._melde("karte_abgeworfen", team=team, spieler=a.spieler, daten={"karte": a.daten["karte"]})

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _karte_spielen(self, a: Aktion, team: str) -> None:
        """`daten`: karte, and what the card needs: `fuer` (asking or cursed team), `karten` (others from the
        hand)."""
        self._karten_frei()
        name = a.daten["karte"]
        if name not in self.z.runde.hand:
            raise Abgelehnt("karte_fehlt")
        karte = karten.karte(name)
        if karte is None or karte.art in self.karten_aus:
            raise Abgelehnt("karte_aus")
        if karte.sorte == karten.ZEIT:
            raise Abgelehnt("karte_bleibt")
        tun = self._fluch if karte.sorte == karten.FLUCH else getattr(self, f"_spiele_{karte.art}")
        tun(a, team, karte)

    def _gespielt(self, a: Aktion, team: str, **daten: Any) -> None:
        daten = {"karte": a.daten["karte"], **daten}
        self._melde("karte_gespielt", team=team, spieler=a.spieler, daten=daten)

    def _offene_frage(self, a: Aktion) -> tuple[str, zs.Frage]:
        fuer = a.daten.get("fuer")
        frage = self.z.runde.fragen.get(fuer)
        if frage is None or a.daten.get("nr") not in (None, frage.nr):
            raise Abgelehnt("keine_frage")
        self._nach(frage.seit)
        return fuer, frage

    def _andere_karten(self, a: Aktion, hoechstens: int) -> list[str]:
        andere = list(a.daten.get("karten") or ())
        if not 1 <= len(andere) <= hoechstens or len(set(andere)) != len(andere):
            raise Abgelehnt("karten_waehlen")
        if a.daten["karte"] in andere or not set(andere) <= set(self.z.runde.hand):
            raise Abgelehnt("karte_fehlt")
        return andere

    def _spiele_veto(self, a: Aktion, team: str, _: karten.Karte) -> None:
        fuer, frage = self._offene_frage(a)
        self._gespielt(a, team)
        self._melde("frage_vetiert", team=team, daten={"fuer": fuer, "nr": frage.nr})

    def _spiele_wuerfel(self, a: Aktion, team: str, _: karten.Karte) -> None:
        fuer, alt = self._offene_frage(a)
        andere = self._andere_frage(fuer, alt)
        self._gespielt(a, team)
        self._melde("frage_verfallen", team=team, daten={"fuer": fuer, "nr": alt.nr})
        frage, parameter, ort, antwort = andere
        # Under the name of who asked: the place is still theirs and is deleted with their places
        self._stellen(fuer, alt.von, frage, parameter, ort, antwort)

    def _andere_frage(self, fuer: str, alt: zs.Frage) -> tuple[fragen.Frage, dict[str, Any], Ort | None, Any]:
        """By chance another kind, or another choice of the same one, asked from the same place (S-136)."""
        lage, mitte, moeglich = self.lage(fuer), self.z.runde.mitte, {}
        ort = alt.ort and {k: w for k, w in alt.ort.items() if k != "ziel"}
        for frage in fragen.alle():
            if frage.einmal or frage.art == "thermometer" or mitte is None:
                continue  # one only counts once, the other one needs a way that was chosen for it
            for parameter, grund in frage.varianten(lage):
                if grund or (frage.art, parameter) == (alt.art, alt.daten["parameter"]):
                    continue
                try:
                    wo = frage.vorbereiten(lage, parameter, ort)
                    antwort = frage.antwort(lage, parameter, wo, mitte)
                except Abgelehnt:
                    continue
                moeglich.setdefault(frage.art, []).append((frage, parameter, wo, antwort))
        if not moeglich:
            raise Abgelehnt("keine_andere_frage")
        return self.zufall.choice(moeglich[self.zufall.choice(sorted(moeglich))])

    def _spiele_tausch(self, a: Aktion, team: str, _: karten.Karte) -> None:
        weg = self._andere_karten(a, karten.TAUSCH_HOECHSTENS)
        self._gespielt(a, team, weg=weg)
        self._ziehen(len(weg), len(weg))

    def _spiele_tasche(self, a: Aktion, team: str, _: karten.Karte) -> None:
        self._gespielt(a, team, platz=1)

    def _spiele_doppelt(self, a: Aktion, team: str, _: karten.Karte) -> None:
        [vorlage] = self._andere_karten(a, 1)
        self._gespielt(a, team, neu=[f"{karten.art(vorlage)}-k{self.z.runde.kopien + 1}"])

    def _spiele_umzug(self, a: Aktion, team: str, _: karten.Karte) -> None:
        self._zone_noetig()
        r = self.z.runde
        self._gespielt(a, team, weg=[k for k in r.hand if k != a.daten["karte"]])
        minuten = math.ceil(self.z.regeln.versteckzeit_min / 2)
        self._melde("umzug_begonnen", team=team, daten={"minuten": minuten}, ort=r.mitte)

    def _fluch(self, a: Aktion, team: str, karte: karten.Karte) -> None:
        """Klassisch: every seeking team, Versus: the one the hiders have chosen (S-139)."""
        z, fuer = self.z, a.daten.get("fuer")
        teams = [t for t in z.aktive_teams() if t != team]
        if not self.modus.fluch_trifft_alle:
            if fuer not in teams:
                raise Abgelehnt("team_waehlen")
            teams = [fuer]
        treffen = [t for t in teams if not (karte.treppen and z.teams[t].ohne_treppen)]
        if not treffen:
            raise Abgelehnt("fluch_trifft_nicht")
        self._gespielt(a, team)
        for t in treffen:
            daten = {
                "nr": z.runde.flueche_zahl + 1,
                "art": karte.art,
                "fuer": t,
                "minuten": karte.dauer_min,
                "sperrt": karte.sperrt,
                "treppen": karte.treppen,
            }
            self._melde("fluch_verhaengt", team=team, daten=daten)

    def _fluch_vorbei(self, nr: int, grund: str, spieler: str | None = None, **daten: Any) -> None:
        fluch = self.z.runde.flueche[nr]
        daten = {"nr": nr, "art": fluch.art, "fuer": fluch.fuer, "grund": grund, **daten}
        if fluch.erlassen:
            daten["erlassen"] = True  # the team knows already
        self._melde("fluch_beendet", team=self.z.runde.team, spieler=spieler, daten=daten)

    def _flueche_vorbei(self) -> None:
        """Pause and night rest end every curse, also one that waits for a photo (S-142). Due as long as the
        game stands, so also in one that was stopped before this rule existed."""
        grund = "pause" if zs.PAUSE in self.z.stopps else "nachtruhe"
        for nr in list(self.z.runde.flueche):
            self._fluch_vorbei(nr, grund)

    @_aktion("sucher", _MIT_FLUCH, laufend=True, abschnitt=True)
    def _fluch_loesen(self, a: Aktion, team: str) -> None:
        """`daten`: nr and runde of the curse, `foto`: the proof. Any photo counts (S-141)."""
        r = self.z.runde
        fluch = r.flueche.get(a.daten["nr"])
        if fluch is None or fluch.fuer != team or a.daten.get("runde", r.nr) != r.nr or fluch.bis is not None:
            raise Abgelehnt("kein_fluch")
        self._fluch_vorbei(fluch.nr, "foto", a.spieler, foto=a.daten["foto"])

    @_aktion("verstecker", _MIT_FLUCH, laufend=True, abschnitt=True)
    def _fluch_aufheben(self, a: Aktion, _: str) -> None:
        """The hiders let the seekers off (S-141)."""
        if a.daten["nr"] not in self.z.runde.flueche:
            raise Abgelehnt("kein_fluch")
        self._fluch_vorbei(a.daten["nr"], "aufgehoben", a.spieler)

    @_aktion("team", (zs.LOBBY, *_IM_SPIEL))
    def _treppen_waehlen(self, a: Aktion, team: str) -> None:
        """`daten.ohne`: no curses with stairs for this team, at once and without a reason (S-140)."""
        if self.z.teams[team].ohne_treppen == a.daten["ohne"]:
            return
        self._melde("treppen_gewaehlt", team=team, spieler=a.spieler, daten={"ohne": a.daten["ohne"]})
        if a.daten["ohne"] and self.z.runde is not None:
            for fluch in [
                f for f in self.z.runde.flueche.values() if f.fuer == team and f.treppen and not f.erlassen
            ]:
                self._fluch_vorbei(fluch.nr, "ausgeschlossen", privat=True)
