import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/farben.dart';

double kontrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  final entwurf = jsonDecode(
    File('../../docs/entwuerfe/farben.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  for (final (name, f) in [('hell', Farben.hell), ('dunkel', Farben.dunkel)]) {
    test('$name: same colours as the draft', () {
      final soll = entwurf[name] as Map<String, dynamic>;
      Color farbe(Object? hex) => Color(
        0xff000000 | int.parse((hex! as String).substring(1), radix: 16),
      );
      expect(f.grund, farbe(soll['bg']));
      expect(f.flaeche, farbe(soll['sf']));
      expect(f.flaeche2, farbe(soll['sf2']));
      expect(f.tinte, farbe(soll['ink']));
      expect(f.gedaempft, farbe(soll['mu']));
      expect(f.rand, farbe(soll['bd']));
      expect(f.akzent, farbe(soll['ac']));
      expect(f.aufAkzent, farbe(soll['on']));
      expect(f.tafel, farbe(soll['board']));
      expect(f.teams, (soll['c'] as List).map(farbe));
      expect(f.aufTeam, farbe(soll['ci']));
      expect(f.schatten.withValues(alpha: 1), farbe(soll['sh']));
      expect(f.schatten.a, closeTo(soll['so'] as double, 0.01));
    });

    test('$name: every text on every ground has at least 4.5:1', () {
      final paare = {
        for (final (g, grund) in [f.grund, f.flaeche, f.flaeche2].indexed) ...{
          'tinte/$g': (f.tinte, grund),
          'gedaempft/$g': (f.gedaempft, grund),
          'akzent/$g': (f.akzent, grund),
          for (final (i, team) in f.teams.indexed) 'team $i/$g': (team, grund),
        },
        'aufAkzent': (f.aufAkzent, f.akzent),
        'aufTafel': (f.aufTafel, f.tafel),
        'card time': (f.aufTeam, f.gut),
        'card curse': (f.aufTeam, f.gefahr),
        'card unknown': (f.aufTeam, f.gedaempft),
        for (final (i, team) in f.teams.indexed)
          'aufTeam $i': (f.aufTeam, team),
      };
      for (final MapEntry(:key, value: (text, grund)) in paare.entries) {
        expect(kontrast(text, grund), greaterThanOrEqualTo(4.5), reason: key);
      }
    });
  }
}
