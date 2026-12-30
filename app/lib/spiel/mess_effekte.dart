import 'dart:math';

import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/spiel/effekt.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fragen.dart';

/// Only to measure: the last five of 30 answers, each with its effect, one after the other as in a game. As large
/// as the server ever sends them (`flaechen.py`): 12,000 corners together, 4,000 at the edge.
class MessEffekte {
  new(this._gebiet);

  static const antworten = 30;
  static const int _ecken = 12000 ~/ antworten;

  /// One effect, then the map as it stays.
  static final Duration _je = Dauer.auftritt + Dauer.ruhig;
  static final Duration laenge = _je * _fragen.length;

  static const _fragen = <Map<String, Object?>>[
    {
      'art': 'radar',
      'antwort': 'nein',
      'parameter': {'radius_m': 1000},
    },
    {
      'art': 'thermometer',
      'antwort': 'waermer',
      'parameter': {'strecke_m': 500},
    },
    {
      'art': 'vergleich',
      'antwort': 'ja',
      'parameter': {'ortsart': 'museum'},
      'ziel': {'nr': 1, 'name': 'Ort 0'},
    },
    {
      'art': 'entfernung',
      'antwort': 'naeher',
      'parameter': {'ortsart': 'museum'},
    },
    {
      'art': 'tentakel',
      'antwort': {'ort': 'Ort 20'},
      'parameter': {'ortsart': 'museum', 'reichweite_m': 10000},
    },
  ];

  final Grenzen _gebiet;

  Ort _anteil(double x, double y) => Ort(
    _gebiet.west + (_gebiet.ost - _gebiet.west) * x,
    _gebiet.sued + (_gebiet.nord - _gebiet.sued) * y,
  );

  static List<Object?> _ring(Ort mitte, double radius, int ecken) {
    final ring = [
      for (final o in kreis(mitte, radius, ecken: ecken)) o.alsJson,
    ];
    return [
      [...ring, ring.first],
    ];
  }

  late final double _breite = entfernung(_anteil(0, 0.5), _anteil(1, 0.5));

  late final List<Object?> _kreise = () {
    final w = Random(4);
    return [
      for (var i = 0; i < antworten; i++)
        _ring(_anteil(w.nextDouble(), w.nextDouble()), _breite * 0.035, _ecken),
    ];
  }();

  /// All areas before the first effect, then after each one.
  late final List<GeoJson> _gesamt = [
    for (var i = antworten - _fragen.length; i <= antworten; i++)
      {'type': 'MultiPolygon', 'coordinates': _kreise.sublist(0, i)},
  ];

  GeoJson get gesamt => _gesamt.last;

  late final GeoJson rand = {
    'type': 'MultiPolygon',
    'coordinates': [_ring(_anteil(0.5, 0.5), _breite * 0.45, 4000)],
  };

  late final List<AntwortEffekt> effekte = [
    for (final (i, frage) in _fragen.indexed)
      AntwortEffekt(
        frage: Frage(frage),
        flaeche: AntwortFlaeche(
          team: 't1',
          nummer: antworten - _fragen.length + 1 + i,
          flaeche: _gesamt[i + 1],
          anteil: 0.1,
          ort: _anteil(0.5, 0.5),
          start: _anteil(0.3, 0.25),
        ),
        vorher: _gesamt[i],
        orte: [
          for (var o = 0; o < 40; o++)
            Spielort('museum', 'Ort $o', _anteil(0.04 + o * 0.02, 0.44)),
        ],
        gebiet: _gebiet,
      ),
  ];

  /// The map at [t] from 0 to 1 of [laenge], put together like in a game (`runde_ansicht.dart`).
  KartenInhalt bei(
    double t, {
    required List<Vieleck> gebiet,
    List<KartenMarke> marken = const [],
  }) {
    final zeit = laenge * t.clamp(0, 1);
    final i = min(
      zeit.inMicroseconds ~/ _je.inMicroseconds,
      effekte.length - 1,
    );
    final lauf =
        (zeit - _je * i).inMicroseconds / Dauer.auftritt.inMicroseconds;
    if (lauf >= 1) {
      return KartenInhalt(
        gebiet: gebiet,
        marken: marken,
        dunkel: Verdunkelung(vorher: _gesamt[i + 1], grenze: rand),
      );
    }
    final e = effekte[i];
    return KartenInhalt(
      gebiet: gebiet,
      marken: marken,
      dunkel: Verdunkelung(
        vorher: e.vorher,
        neu: _gesamt[i + 1],
        blende: e.blende(lauf),
      ),
      skizze: e.formen(lauf),
      stellen: e.stellen(lauf),
    );
  }
}
