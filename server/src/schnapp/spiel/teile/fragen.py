"""Questions: asking, answering, the catalogue and the reachable area."""

from __future__ import annotations

import math
from datetime import timedelta
from typing import Any

from schnapp.spiel import fragen
from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import Abfrage, Aktion, _aktion
from schnapp.spiel.fehler import TEXTE, Abgelehnt
from schnapp.spiel.zustand import Ort


class Fragen:
    @_aktion("sucher", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _frage_stellen(self, a: Aktion, team: str) -> None:
        """`daten`: art and parameter (S-100). The answer is worked out here, only from the centre (S-31)."""
        self._zone_noetig()
        r, lage = self.z.runde, self.lage(team)
        if team in r.fragen:
            raise Abgelehnt("frage_offen")
        frage, parameter = fragen.frage(a.daten["art"]), dict(a.daten.get("parameter") or {})
        frage.pruefen(lage, parameter)
        if (fluch := r.fluch_sperrt(team)) is not None:
            raise Abgelehnt("fluch_foto" if fluch.bis is None else "fluch_sperrt")
        if self._verbraucht(frage):
            raise Abgelehnt("schon_gefragt")
        ort = frage.vorbereiten(lage, parameter, a.ort)
        if r.mitte is None:  # somebody who left the game deleted the own places
            raise Abgelehnt("frage_unmoeglich")
        self._stellen(team, a.spieler, frage, parameter, ort, frage.antwort(lage, parameter, ort, r.mitte))

    def _stellen(
        self,
        team: str,
        spieler: str | None,
        frage: fragen.Frage,
        parameter: dict[str, Any],
        ort: Ort | None,
        antwort: Any,
    ) -> None:
        regeln, kosten = self.z.regeln, self._kosten(team, frage, parameter)
        daten = {
            "nr": self.z.runde.fragen_zahl + 1,
            "art": frage.art,
            "parameter": parameter,
            "minuten": 0
            if frage.sofort
            else regeln.foto_antwort_min
            if frage.foto
            else regeln.antwortzeit_min,
            "foto": frage.foto,
            **kosten,
            "antwort": antwort,
        }
        self._melde("frage_gestellt", team=team, spieler=spieler, daten=daten, ort=ort)

    def _kosten(self, team: str | None, frage: fragen.Frage, parameter: dict[str, Any]) -> dict[str, int]:
        """What the hiders draw and keep for it (S-102, S-103, S-144)."""
        r = self.z.runde
        faktor = self.faktor(team, frage.art, parameter) if r and team and not self._verbraucht(frage) else 1
        ziehen, behalten = self.modus.karten(self.z, frage.ziehen, frage.behalten)
        return {"faktor": faktor, "ziehen": ziehen * faktor, "behalten": behalten * faktor}

    def lage(self, team: str | None = None, start: Ort | None = None) -> fragen.Lage:
        """What questions depend on; `start` of a thermometer that is over, else that of `team`."""
        r, g = self.z.runde, self.gebiet
        start = start or (r.thermometer.get(team) if r and team else None)
        grund = self._reichweite_grund() if r else None
        erreichbar = self.fahrplan.holen(r.nr) if r and self.fahrplan and grund is None else None
        reichweite = {"reichweite": erreichbar, "reichweite_grund": grund}
        if g is None:
            return fragen.Lage(self.z.regeln.groesse, start=start, **reichweite)
        return fragen.Lage(self.z.regeln.groesse, g.flaeche_m2, g.orte, g.orte_grund(), start, **reichweite)

    def _reichweite_grund(self) -> str | None:
        r = self.z.runde
        if self.fahrplan is None:
            return "reichweite_aus"
        if "auto" in self.z.regeln.verkehrsmittel:
            return "reichweite_auto"
        if r.umgezogen:
            return "reichweite_umzug"
        if r.startpunkt is None:  # somebody who left the game deleted the own places
            return "frage_unmoeglich"
        return self.fahrplan.grund(r.nr)

    def reichweite_abfrage(self) -> Abfrage:
        """From the start of the round to the start of the search by the clock on the wall: that contains the
        extension and every standstill, and everybody has seen both (S-116)."""
        r, g = self.z.runde, self.gebiet
        return Abfrage(
            runde=r.nr,
            start=dict(r.startpunkt),
            ab=r.begonnen,
            minuten=math.ceil((r.suche_seit - r.begonnen) / timedelta(minutes=1)),
            mittel=self.z.regeln.verkehrsmittel,
            grenzen=g.grenzen() if g else None,
            ebenen=g.ebenen() if g else [],
            halte_nahe=lambda radius_m: g.halt_im_umkreis(r.startpunkt, radius_m) if g else None,
        )

    def fragbar(self, team: str | None, art: str, parameter: dict[str, Any]) -> None:
        """Raises the reason why this team cannot ask it now, wherever it is."""
        [katalog] = [k for k in self.fragenkatalog(team) if k["art"] == art]
        for v in katalog["varianten"]:
            if v["parameter"] == parameter and v["grund"]:
                raise Abgelehnt(v["grund"])

    def faktor(self, team: str, art: str, parameter: dict[str, Any]) -> int:
        """1, 2, 3 …: how often the same question counts already for those who share its answer (S-103)."""
        gestellt = self._gestellt()
        return 1 + sum(
            a == art and d.get("parameter") == parameter and self.modus.sieht_antwort(self.z, team, t)
            for t, a, d in gestellt
        )

    def _gestellt(self) -> list[tuple[str, str, dict[str, Any]]]:
        """Team, kind and data of every question of this round that is open, was answered or met a veto."""
        r = self.z.runde
        offen = [(t, f.art, f.daten) for t, f in r.fragen.items()]
        zaehlt = [x for x in r.antworten if x.gueltig and (x.antwort is not None or x.veto)]
        return offen + [(x.team, x.art, x.daten) for x in zaehlt]

    def _verbraucht(self, frage: fragen.Frage) -> bool:
        """Only once per round, whichever team asked, also where teams do not share answers (S-115)."""
        return (
            frage.einmal and self.z.runde is not None and any(a == frage.art for _, a, _ in self._gestellt())
        )

    def fragenkatalog(self, team: str | None) -> list[dict[str, Any]]:
        """Every question with its cards now, and with the reason if it is not possible (S-101). `vorbehalt`:
        what may still stand against it once the location of the team is known."""
        z, r = self.z, self.z.runde
        allgemein = None
        if r is None or z.phase not in zs.SUCHPHASEN:
            allgemein = "falsche_phase"
        elif team is None or team == r.team:
            allgemein = "nur_sucher"
        elif not z.laeuft():
            allgemein = "uhr_steht"
        elif team in r.fragen:
            allgemein = "frage_offen"
        elif (fluch := r.fluch_sperrt(team)) is not None:
            allgemein = "fluch_foto" if fluch.bis is None else "fluch_sperrt"
        lage, katalog = self.lage(team), []
        for frage in fragen.alle():
            varianten = []
            for parameter, grund in frage.varianten(lage):
                grund = allgemein or grund
                if self._verbraucht(frage):
                    grund = allgemein or "schon_gefragt"
                varianten.append(
                    {
                        "parameter": parameter,
                        **self._kosten(team, frage, parameter),
                        "grund": grund,
                        "meldung": grund and TEXTE[grund],
                    }
                )
            katalog.append(
                {
                    "art": frage.art,
                    "titel": frage.titel,
                    "foto": frage.foto,
                    "vorbehalt": [{"grund": g, "meldung": TEXTE[g]} for g in frage.vorbehalt],
                    "varianten": varianten,
                }
            )
        return katalog

    @_aktion("sucher", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _thermometer_beginnen(self, a: Aktion, team: str) -> None:
        """`ort`: start. Beginning again replaces it (S-105)."""
        self._zone_noetig()
        if a.ort is None:
            raise Abgelehnt("ort_fehlt")
        self._melde("thermometer_begonnen", team=team, spieler=a.spieler, ort=a.ort)

    @_aktion("verstecker", zs.SUCHPHASEN, laufend=True, abschnitt=True)
    def _antwort_senden(self, a: Aktion, _: str) -> None:
        """`daten.fuer`: asking team; `daten.antwort` only where the hiders deliver it (photo, S-31).
        `daten.runde` and `daten.nr` of the question, if given: no other one of this team is answered."""
        r, antwort = self.z.runde, a.daten.get("antwort")
        frage = r.fragen.get(a.daten["fuer"])
        if frage is None or a.daten.get("runde", r.nr) != r.nr or a.daten.get("nr", frage.nr) != frage.nr:
            raise Abgelehnt("keine_frage")
        self._nach(frage.seit)
        if antwort is not None and not frage.daten["foto"]:
            raise Abgelehnt("antwort_fest")
        if antwort is None and frage.daten["foto"]:
            raise Abgelehnt("foto_fehlt")
        self._antworten(a.daten["fuer"], frueh=True, spieler=a.spieler, antwort=antwort)

    def _antworten(self, fuer: str, *, frueh: bool, spieler: str | None = None, antwort: Any = None) -> None:
        frage = self.z.runde.fragen[fuer]
        antwort = frage.daten.get("antwort") if antwort is None else antwort
        daten = {"fuer": fuer, "nr": frage.nr, "antwort": antwort, "frueh": frueh}
        self._melde("antwort_gesendet", team=self.z.runde.team, spieler=spieler, daten=daten)
        if antwort is not None:
            self._ziehen(frage.daten["ziehen"], frage.daten["behalten"])
