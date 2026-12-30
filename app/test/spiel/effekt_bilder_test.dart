import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/spiel/effekt.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fragen.dart';

import '../gestaltung/hilfe.dart';
import '../karte/hilfe.dart';
import 'fragen_hilfe.dart';

/// The five effects at three moments: in the middle, while the area gets dark, at the end. Renew with
/// flutter test --update-goldens test/spiel/effekt_bilder_test.dart
void main() {
  setUpAll(schriftenLaden);

  const hier = Ort(9.172, 47.658);
  const gebiet = Grenzen(9.15, 47.65, 9.19, 47.67);
  const orte = [
    Spielort('museum', 'A', Ort(9.165, 47.662)),
    Spielort('museum', 'B', Ort(9.182, 47.657)),
    Spielort('museum', 'C', Ort(9.158, 47.654)),
  ];
  // Half of the area, only to see it get dark; the server works out the real shapes
  const halb = <String, Object?>{
    'type': 'MultiPolygon',
    'coordinates': [
      [
        [
          [9.15, 47.65],
          [9.168, 47.65],
          [9.168, 47.67],
          [9.15, 47.67],
          [9.15, 47.65],
        ],
      ],
    ],
  };

  AntwortEffekt effekt(
    String art,
    Object antwort,
    Map<String, Object?> parameter, [
    Map<String, Object?>? neu,
  ]) => AntwortEffekt(
    frage: Frage({
      'art': art,
      'antwort': antwort,
      'parameter': parameter,
      'ziel': {'nr': 1, 'name': 'B'},
    }),
    flaeche: AntwortFlaeche(
      team: 't1',
      nummer: 1,
      flaeche: neu ?? halb,
      anteil: 0.4,
      ort: hier,
      start: const Ort(9.16, 47.655),
    ),
    vorher: null,
    orte: orte,
    gebiet: gebiet,
    startpunkt: const Ort(9.165, 47.658),
  );

  final effekte = {
    'Radar': effekt('radar', 'nein', {'radius_m': 500}, flaeche(hier, 490)),
    'Thermometer': effekt('thermometer', 'waermer', {'strecke_m': 500}),
    'Vergleich': effekt('vergleich', 'ja', {'ortsart': 'museum'}),
    'Entfernung': effekt('entfernung', 'weiter', {'ortsart': 'museum'}),
    'Tentakel': effekt(
      'tentakel',
      {'ort': 'B'},
      {'ortsart': 'museum', 'reichweite_m': 1000},
    ),
    'Reichweite': effekt('reichweite', 'gezeigt', {}),
  };

  for (final dunkel in [false, true]) {
    testWidgets('effects ${dunkel ? 'dark' : 'light'}', (tester) async {
      telefon(tester, breite: 780, hoehe: 1300);
      await tester.pumpWidget(
        rahmen(
          dunkel: dunkel,
          Column(
            children: [
              for (final MapEntry(key: name, value: e) in effekte.entries)
                Expanded(
                  child: Row(
                    children: [
                      SizedBox(width: 110, child: Text(name)),
                      for (final t in [0.5, 0.75, 1.0])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: FalscheKarte().bauen(
                              KartenAuftrag(
                                stil: '',
                                inhalt: KartenInhalt(
                                  gebiet: const [
                                    [
                                      [
                                        Ort(9.15, 47.65),
                                        Ort(9.19, 47.65),
                                        Ort(9.19, 47.67),
                                        Ort(9.15, 47.67),
                                      ],
                                    ],
                                  ],
                                  dunkel: Verdunkelung(
                                    vorher: e.vorher,
                                    neu: e.flaeche.flaeche,
                                    blende: e.blende(t),
                                  ),
                                  skizze: e.formen(t),
                                  stellen: e.stellen(t),
                                ),
                                steuerung: Kartensteuerung(),
                                start: gebiet,
                                ich: false,
                                ruhig: true,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('bilder/effekte-${dunkel ? 'dunkel' : 'hell'}.png'),
      );
    });
  }
}
