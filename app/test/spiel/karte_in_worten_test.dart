import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte_de.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/karte_in_worten.dart';

void main() {
  final t = TexteDe();
  const hier = Ort(9.17, 47.66);
  // About 4.5 km wide and high
  const gebiet = [
    [
      [Ort(9.14, 47.64), Ort(9.2, 47.64), Ort(9.2, 47.68), Ort(9.14, 47.68)],
    ],
  ];

  Map<String, Object?> rechteck(double w, double s, double o, double n) => {
    'type': 'MultiPolygon',
    'coordinates': [
      [
        [
          [w, s],
          [o, s],
          [o, n],
          [w, n],
          [w, s],
        ],
      ],
    ],
  };

  Flaechen flaechen(
    Map<String, Object?>? gesamt,
    double anteil, {
    Map<String, Object?>? rand,
    List<Ort> teile = const [],
  }) => Flaechen(
    runde: 1,
    gesamt: gesamt,
    anteil: anteil,
    rand: rand,
    teile: teile,
    antworten: const [],
  );

  test('nothing ruled out', () {
    final k = KarteInWorten(
      gebiet: gebiet,
      flaechen: flaechen(null, 0),
      hier: hier,
    );
    expect(k.saetze(t), [t.worteAlles]);
  });

  test('west ruled out: only directions to the east are left', () {
    final k = KarteInWorten(
      gebiet: gebiet,
      flaechen: flaechen(rechteck(9.14, 47.64, 9.175, 47.68), 0.583),
      hier: hier,
    );
    expect([for (final (r, _, _) in k.weiten) r], ['n', 'no', 'o', 'so', 's']);
    expect(k.hierMoeglich, isFalse);
    final (_, nah, fern) = k.weiten[2];
    expect(nah, closeTo(400, 80));
    expect(fern, inInclusiveRange(2000, 2500));
    expect(k.saetze(t).first, contains('noch in 42 % des Gebiets'));
    expect(k.saetze(t).last, contains('im Osten'));
  });

  test('a tiny rest is still found', () {
    // Everything is dark but about 40 m in the northeast
    final dunkel = {
      'type': 'MultiPolygon',
      'coordinates': [
        [
          ((rechteck(9.14, 47.64, 9.2, 47.68)['coordinates']! as List).first
                  as List)
              .first,
          ((rechteck(9.19, 47.67, 9.1905, 47.67035)['coordinates']! as List)
                      .first
                  as List)
              .first,
        ],
      ],
    };
    final k = KarteInWorten(
      gebiet: gebiet,
      flaechen: flaechen(
        dunkel,
        0.999,
        rand: rechteck(9.1895, 47.6697, 9.191, 47.6707),
      ),
      hier: hier,
    );
    expect(k.weiten.single.$1, 'no');
    expect(k.saetze(t).first, contains('<1 %'));
  });

  /// Everything is dark but [frei], each west, south, east, north.
  Map<String, Object?> ausser(List<(double, double, double, double)> frei) => {
    'type': 'MultiPolygon',
    'coordinates': [
      [
        for (final (w, s, o, n) in [(9.14, 47.64, 9.2, 47.68), ...frei])
          ((rechteck(w, s, o, n)['coordinates']! as List).first as List).first,
      ],
    ],
  };

  test('separated spots between the lines are still named', () {
    final k = KarteInWorten(
      gebiet: gebiet,
      flaechen: flaechen(
        ausser([
          (9.1501, 47.6599, 9.1503, 47.66),
          (9.1951, 47.6599, 9.1953, 47.66),
        ]),
        0.999,
        teile: const [Ort(9.1502, 47.65995), Ort(9.1952, 47.65995)],
      ),
      hier: hier,
    );
    expect([for (final (r, _, _) in k.weiten) r], ['o', 'w']);
  });

  test('strips narrower than the lines are apart are still named', () {
    final k = KarteInWorten(
      gebiet: gebiet,
      flaechen: flaechen(
        ausser([
          (9.15, 47.66005, 9.1605, 47.6602),
          (9.17005, 47.67, 9.1702, 47.679),
        ]),
        0.99,
      ),
      hier: hier,
    );
    expect([for (final (r, _, _) in k.weiten) r], ['n', 'w']);
  });

  test('without the own place seen from the middle of the area', () {
    final k = KarteInWorten(
      gebiet: gebiet,
      flaechen: flaechen(rechteck(9.14, 47.64, 9.175, 47.68), 0.583),
      hier: null,
    );
    expect(k.hierMoeglich, isNull);
    expect(k.saetze(t).last, startsWith('Von der Mitte des Gebiets aus:'));
  });
}
