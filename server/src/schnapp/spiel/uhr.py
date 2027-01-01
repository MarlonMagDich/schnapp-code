"""Local times of the game area as moments: night rest and the end of a day, across clock changes."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass
from datetime import UTC, date, datetime, time, timedelta
from zoneinfo import ZoneInfo

Uhr = Callable[[], datetime]


def serverzeit() -> datetime:
    """The only clock of the server; tests pass their own."""
    return datetime.now(UTC)


@dataclass(frozen=True)
class Takt:
    """The clock of one game. That of a test game runs `faktor` times as fast from `ab` on; the engine knows
    nothing of it, all its moments are by this clock."""

    ab: datetime | None = None
    faktor: int = 1

    def um(self, echt: datetime) -> datetime:
        return echt if self.ab is None else self.ab + (echt - self.ab) * self.faktor

    def echt(self, zeit: datetime) -> datetime:
        return zeit if self.ab is None else self.ab + (zeit - self.ab) / self.faktor


def moment(tag: date, uhrzeit: time, zone: ZoneInfo, *, zweites: bool = False) -> datetime:
    """Moment (UTC) at which the clocks show `uhrzeit`. Twice in that night: the first or `zweites`;
    never: the moment of the clock change."""
    lokal = datetime.combine(tag, uhrzeit, zone)
    vor, nach = (lokal.replace(fold=f).astimezone(UTC) for f in (0, 1))
    if vor <= nach:  # equal on a normal day, both valid in an autumn night
        return nach if zweites else vor
    # Spring gap: `nach` lies before and `vor` after the change; find it to the second
    versatz = nach.astimezone(zone).utcoffset()
    while vor - nach > timedelta(seconds=1):
        mitte = (nach + (vor - nach) / 2).replace(microsecond=0)
        if mitte.astimezone(zone).utcoffset() == versatz:
            nach = max(mitte, nach + timedelta(seconds=1))
        else:
            vor = mitte
    return vor


def nacht(jetzt: datetime, beginn: time, ende: time, zone: ZoneInfo) -> tuple[datetime, datetime]:
    """The running night rest or else the next one, as (start, end) with end > `jetzt`."""
    tag = jetzt.astimezone(zone).date() - timedelta(days=2)
    while True:
        bis_tag = tag if beginn < ende else tag + timedelta(days=1)
        bis = moment(bis_tag, ende, zone, zweites=True)
        if bis > jetzt:
            return moment(tag, beginn, zone), bis
        tag += timedelta(days=1)


def tagesende(
    erster_tag: date, tage: int, beginn: time | None, ende: time | None, zone: ZoneInfo
) -> datetime:
    """End of the last day: start of the night rest, else midnight."""
    letzter = erster_tag + timedelta(days=tage - 1)
    if beginn is None or ende is None:
        return moment(letzter + timedelta(days=1), time(0), zone)
    # A night rest from 1 to 8 still belongs to the evening before
    return moment(letzter if beginn > ende else letzter + timedelta(days=1), beginn, zone)
