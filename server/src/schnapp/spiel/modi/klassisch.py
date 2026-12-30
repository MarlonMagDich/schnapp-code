"""Klassisch: all other teams search together."""

from schnapp.spiel.modi import Modus, anmelden


@anmelden
class Klassisch(Modus):
    name = "klassisch"
    titel = "Klassisch"
