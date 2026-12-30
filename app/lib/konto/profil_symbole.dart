import 'package:flutter/material.dart';

/// Symbols for a person; the server knows the same names (`konto.py`, a test compares them).
/// None of them looks like the symbol of a team.
const profilSymbole = <String, (IconData, String)>{
  'pfote': (Icons.pets, 'Pfote'),
  'hase': (Icons.cruelty_free, 'Hase'),
  'vogel': (Icons.flutter_dash, 'Vogel'),
  'kaefer': (Icons.bug_report, 'Käfer'),
  'baum': (Icons.park, 'Baum'),
  'blume': (Icons.local_florist, 'Blume'),
  'rakete': (Icons.rocket_launch, 'Rakete'),
  'anker': (Icons.anchor, 'Anker'),
  'blitz': (Icons.bolt, 'Blitz'),
  'fahrrad': (Icons.pedal_bike, 'Fahrrad'),
  'zelt': (Icons.festival, 'Zelt'),
  'kompass': (Icons.explore, 'Kompass'),
};
