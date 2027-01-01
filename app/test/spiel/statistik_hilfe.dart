import 'fragen_hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';

final leereStatistik = <String, Object?>{
  'spiele': 0,
  'gewonnen': 0,
  'gefunden': 0,
  'laengste': null,
  'beste': <Object?>[],
  'letzte': <Object?>[],
};

/// Numbers of the draft „Statistik“.
final volleStatistik = <String, Object?>{
  'spiele': 12,
  'gewonnen': 5,
  'gefunden': 17,
  'laengste': {
    'spiel': spiel,
    'name': null,
    'gebiet': 'Freiburg',
    'am': '2025-11-14T10:00:00Z',
    'versteckt_s': 11520,
  },
  'beste': [
    {'name': 'Mia', 'ich': true, 'farbe': 'rot', 'versteckt_s': 11520},
    {'name': 'Leo', 'ich': false, 'farbe': 'blau', 'versteckt_s': 9900},
    {'name': 'Jonas', 'ich': false, 'farbe': 'gruen', 'versteckt_s': 5040},
    {'name': 'Kim', 'ich': false, 'farbe': 'gelb', 'versteckt_s': 1500},
  ],
  'letzte': [
    {
      'spiel': spiel,
      'name': null,
      'gebiet': 'Freiburg',
      'am': '2025-11-14T10:00:00Z',
      'teams': 3,
      'platz': 1,
    },
    {
      'spiel': 'g2',
      'name': 'Geburtstag von Leo',
      'gebiet': 'Musterstadt',
      'am': '2025-10-03T10:00:00Z',
      'teams': 2,
      'platz': null,
    },
  ],
};

Map<String, Object?> rueckblick({bool test = false}) => {
  'name': null,
  'gebiet': 'Freiburg',
  'am': '2025-11-14T10:00:00Z',
  'test': test,
  'team': 't1',
  'sicht': nachSpiel(),
  'fragen': {
    '1': [
      antwort('radar', 'nein', parameter: {'radius_m': 500}),
      antwort('foto', {'foto': 'f1'}, nummer: 2, parameter: {'motiv': 'baum'}),
    ],
    '2': <Object?>[],
  },
};
