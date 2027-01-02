"""The engine: checks actions, runs the clocks and turns both into events. No network, no database.

`Spiel.ausfuehren` takes an action, `Spiel.fortschreiben` everything that has become due. Both append to
`Spiel.neu`; the caller stores these events. Rule numbers (S-xx): docs/spielregeln.md.
"""

from __future__ import annotations

import random
from collections.abc import Iterable
from copy import deepcopy
from datetime import datetime
from typing import Any
from uuid import UUID
from zoneinfo import ZoneInfo

from schnapp.spiel import modi
from schnapp.spiel import zustand as zs
from schnapp.spiel.aktion import _AKTIONEN, _NICHT_IM_NOTFALL, Abfrage, Aktion, Fahrplan, Gebiet, aktionsarten
from schnapp.spiel.bausteine import naechste_reihe
from schnapp.spiel.fehler import Abgelehnt
from schnapp.spiel.regeln import Regeln, pruefe_gebiet
from schnapp.spiel.zustand import Ereignis, Ort, Zustand

# isort: off
# The order in which the actions are registered: the random games in the tests depend on it
from schnapp.spiel.teile.leute import Leute
from schnapp.spiel.teile.runden import Runden
from schnapp.spiel.teile.orte import Orte
from schnapp.spiel.teile.fragen import Fragen
from schnapp.spiel.teile.karten import Karten
from schnapp.spiel.teile.fund import Funde
from schnapp.spiel.teile.notfall import Notfaelle
from schnapp.spiel.teile.anfahrt import Anfahrt
from schnapp.spiel.teile.uhren import Uhren
# isort: on

__all__ = ["Abfrage", "Aktion", "Fahrplan", "Gebiet", "Spiel", "aktionsarten"]


class Spiel(Uhren, Leute, Runden, Orte, Fragen, Karten, Funde, Notfaelle, Anfahrt):
    ortung_ueberwachen = True  # tests about other things play without locations

    def __init__(self, zustand: Zustand | None = None, gebiet: Gebiet | None = None):
        self.z = zustand or Zustand()
        self.gebiet = gebiet
        self.fahrplan: Fahrplan | None = None
        self.karten_aus: frozenset[str] = frozenset()  # switched off in the configuration
        # Whatever chance decides stands in the history afterwards; tests put in one they can repeat
        self.zufall: random.Random = random.SystemRandom()
        self.neu: list[Ereignis] = []
        self._jetzt: tuple[datetime, datetime, datetime] | None = None  # happened, received, takes effect
        self._aktion_id: UUID | None = None

    @classmethod
    def anlegen(
        cls,
        gastgeber: str,
        modus: str,
        regeln: Regeln,
        zeitzone: str,
        zeit: datetime,
        gebiet: Gebiet | None = None,
    ) -> Spiel:
        if modus not in modi.alle():
            raise Abgelehnt("regeln_ungueltig")
        ZoneInfo(zeitzone)
        spiel = cls(gebiet=gebiet)
        spiel._gebiet_pruefen(regeln)
        spiel._jetzt = (zeit, zeit, zeit)
        daten = {"modus": modus, "zeitzone": zeitzone, "regeln": regeln.als_json()}
        spiel._melde("spiel_angelegt", spieler=gastgeber, daten=daten)
        return spiel

    @classmethod
    def aus_verlauf(cls, ereignisse: Iterable[Ereignis], gebiet: Gebiet | None = None) -> Spiel:
        spiel = cls(gebiet=gebiet)
        for e in ereignisse:
            spiel.z.anwenden(e)
        return spiel

    @property
    def modus(self) -> modi.Modus:
        return modi.modus(self.z.modus)

    # --- entry points ---

    def ausfuehren(self, a: Aktion) -> None:
        """Raises `Abgelehnt` without changing anything, except that due events before it stay in `neu`.
        Clocks and permission follow the server time, whether or not the scheduler came first (S-40)."""
        zeit = min(a.zeit, a.empfangen)
        self.fortschreiben(a.empfangen)
        regelung = _AKTIONEN.get(a.art)
        if regelung is None or (regelung.wer == "system") != (a.spieler is None):
            raise Abgelehnt("aktion_unbekannt")
        team = self._berechtigt(regelung.wer, a)
        if self.z.phase not in regelung.phasen:
            raise Abgelehnt("falsche_phase")
        if regelung.abschnitt and self.z.abschnitt_ab is not None and zeit < self.z.abschnitt_ab:
            raise Abgelehnt("veraltet")
        nur_standort = regelung.standort_fehlt and self.z.stopps == {zs.KEIN_STANDORT}
        im_notfall = self.z.notfall is not None and a.art in _NICHT_IM_NOTFALL
        if im_notfall or (regelung.laufend and not self.z.laeuft() and not nur_standort):
            raise Abgelehnt("uhr_steht")
        self._jetzt, self._aktion_id = (zeit, a.empfangen, a.empfangen), a.id
        try:
            regelung.tun(self, a, team)
        finally:
            self._aktion_id = None
        self.fortschreiben(a.empfangen)

    def fortschreiben(self, bis: datetime) -> None:
        """Makes up for everything due until `bis`, each at its due time (S-41)."""
        while (naechstes := self._naechstes()) is not None and naechstes[0] <= bis:
            self._jetzt = (naechstes[0], bis, naechstes[0])
            naechstes[2]()

    def faellig(self) -> datetime | None:
        """When `fortschreiben` has to be called next; to be stored."""
        naechstes = self._naechstes()
        return naechstes[0] if naechstes else None

    # --- helpers ---

    def _melde(
        self,
        art: str,
        team: str | None = None,
        spieler: str | None = None,
        daten: dict[str, Any] | None = None,
        ort: Ort | None = None,
    ) -> None:
        zeit, empfangen, wirksam = self._jetzt
        daten, ort = deepcopy(daten or {}), deepcopy(ort)  # the sender may still change its own
        runde = self.z.runde.nr if self.z.runde else daten.get("nr") if art == "runde_begonnen" else None
        e = Ereignis(
            seq=self.z.seq + 1,
            art=art,
            zeit=zeit,
            empfangen=empfangen,
            runde=runde,
            team=team,
            spieler=spieler,
            daten=daten,
            ort=ort,
            aktion_id=self._aktion_id,
            wirksam=wirksam,
            folge=naechste_reihe(self.z.folge, empfangen),
        )
        self._aktion_id = None  # one action, one id: the first event carries it
        self.z.anwenden(e)
        self.neu.append(e)

    def _berechtigt(self, wer: str, a: Aktion) -> str | None:
        z = self.z
        if wer == "system":
            if a.team is not None and (a.team not in z.teams or not z.teams[a.team].aktiv):
                raise Abgelehnt("team_unbekannt")
            return a.team
        spieler = z.spieler.get(a.spieler)
        if a.art == "beitreten":
            return None
        if spieler is None or not spieler.aktiv:
            raise Abgelehnt("nicht_dabei")
        if wer == "gastgeber" and a.spieler != z.gastgeber:
            raise Abgelehnt("nur_gastgeber")
        if wer in ("team", "verstecker", "sucher"):
            if spieler.team is None:
                raise Abgelehnt("kein_team")
            versteckt = z.runde is not None and z.runde.team == spieler.team
            if wer == "verstecker" and not versteckt:
                raise Abgelehnt("nur_verstecker")
            if wer == "sucher" and versteckt:
                raise Abgelehnt("nur_sucher")
        return spieler.team

    def _gebiet_pruefen(self, regeln: Regeln) -> None:
        if self.gebiet is not None:
            pruefe_gebiet(regeln, self.gebiet.flaeche_m2)

    def _zeit(self) -> datetime:
        """When the running action takes effect, never before what has already happened (S-40)."""
        return max(self._jetzt[2], self.z.zeit)

    def _nach(self, anlass: datetime) -> None:
        """An answer to something counts only if it was given after it: an old one may arrive late (S-94)."""
        if self._jetzt[0] < anlass:
            raise Abgelehnt("veraltet")
