import 'dart:convert';
import 'dart:typed_data';

import 'package:schnapp/karte/ort.dart';

/// Catalogue as the server sends it for a small area. [grund]: the same reason for every choice.
List<Object?> katalog({
  (String, String)? grund,
  bool thermometer = false,
  int radarFaktor = 1,
  (String, String)? reichweite,
}) {
  Map<String, Object?> v(
    Map<String, Object?> parameter,
    int ziehen,
    int behalten, {
    int faktor = 1,
    (String, String)? eigen,
  }) => {
    'parameter': parameter,
    'faktor': faktor,
    'ziehen': ziehen * faktor,
    'behalten': behalten * faktor,
    'grund': (grund ?? eigen)?.$1,
    'meldung': (grund ?? eigen)?.$2,
  };
  const wenige = ('orte_fehlen', 'Davon gibt es in eurem Gebiet zu wenige.');
  const klein = (
    'nicht_im_kleinen',
    'Diese Frage gibt es im kleinen Spiel nicht.',
  );
  const start = ('thermometer_start', 'Startet zuerst das Thermometer.');
  const arten = ['museum', 'park', 'zoo', 'flughafen'];
  Map<String, Object?> frage(
    String art,
    List<Object?> varianten, [
    List<String> vorbehalt = const ['ort_ungenau'],
  ]) => {
    'art': art,
    'titel': art,
    'foto': art == 'foto',
    'varianten': varianten,
    'vorbehalt': [
      for (final g in vorbehalt) {'grund': g, 'meldung': g},
    ],
  };
  return [
    for (final art in ['vergleich', 'entfernung'])
      frage(art, [
        for (final o in arten)
          v({'ortsart': o}, 3, 1, eigen: arten.indexOf(o) > 1 ? wenige : null),
      ]),
    frage('radar', [
      for (final r in [100, 250, 500, 1000, 2000])
        v({'radius_m': r}, 2, 1, faktor: r == 500 ? radarFaktor : 1),
    ]),
    frage('thermometer', [
      for (final s in [100, 500])
        v({'strecke_m': s}, 2, 1, eigen: thermometer ? null : start),
    ]),
    frage('tentakel', [
      for (final o in arten)
        v({'ortsart': o, 'reichweite_m': 2000}, 4, 2, eigen: klein),
    ]),
    frage('foto', [
      for (final m in [
        'himmel',
        'boden',
        'baum',
        'gebaeude',
        'weg',
        'aussicht',
      ])
        v({'motiv': m}, 1, 1),
    ], const []),
    frage('reichweite', [v({}, 4, 2, eigen: reichweite)], const []),
    // From a newer server
    frage('gedankenlesen', [v({}, 1, 1)]),
  ];
}

Map<String, Object?> antwort(
  String art,
  Object? antwort, {
  int nummer = 1,
  String team = 't1',
  Map<String, Object?> parameter = const {},
  String? ziel,
  bool gueltig = true,
}) => {
  'art': art,
  'team': team,
  'nummer': nummer,
  'antwort': antwort,
  'gueltig': gueltig,
  'parameter': parameter,
  'ziel': ziel == null ? null : {'nr': 1, 'name': ziel},
  'faktor': 1,
  'ziehen': 2,
  'behalten': 1,
};

Map<String, Object?> flaeche(Ort mitte, double radius, {int ecken = 96}) {
  final ring = [for (final o in kreis(mitte, radius, ecken: ecken)) o.alsJson];
  return {
    'type': 'MultiPolygon',
    'coordinates': [
      [
        [...ring, ring.first],
      ],
    ],
  };
}

/// What the server answers for [antworten] of `ausgeschlossen`.
Map<String, Object?> flaechen(
  List<(int, Map<String, Object?>?, Ort)> antworten, {
  Map<String, Object?>? gesamt,
  double anteil = 0.4,
  Ort? start,
  bool mitOrt = true,
}) => {
  'runde': 1,
  'gesamt': gesamt ?? antworten.lastOrNull?.$2,
  'anteil': anteil,
  'rand': flaeche(const Ort(9.17, 47.66), 1200),
  'antworten': [
    for (final (nummer, form, ort) in antworten)
      {
        'runde': 1,
        'team': 't1',
        'nummer': nummer,
        'flaeche': form,
        'anteil': form == null ? 0 : anteil,
        'ort': mitOrt ? ort.alsJson : null,
        'start': start?.alsJson,
      },
  ],
};

/// Two museums and a park in the area of the tests.
const Map<String, Object?> kartendatenMitOrten = {
  'halte': <Object?>[],
  'linien': <Object?>[],
  'orte': [
    {
      'art': 'museum',
      'name': 'Stadtmuseum',
      'ort': [9.165, 47.662],
    },
    {
      'art': 'museum',
      'name': 'Seemuseum',
      'ort': [9.182, 47.657],
    },
    {
      'art': 'park',
      'name': 'Stadtpark',
      'ort': [9.175, 47.664],
    },
    {
      'art': 'park',
      'name': 'Uferpark',
      'ort': [9.16, 47.654],
    },
  ],
  'umfang': {'halte': 'alle', 'linien': 'alle', 'orte': 'alle'},
};

/// The smallest picture there is.
final Uint8List winzig = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);
