import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/offline_plan.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/karte/zeichnung.dart';
import 'package:schnapp/karte/zone_seite.dart';

import 'hilfe.dart';

const quadrat = [Ort(9, 47), Ort(9.1, 47), Ort(9.1, 47.1), Ort(9, 47.1)];

void main() {
  test('circles are round on the ground everywhere', () {
    for (final mitte in const [
      Ort(9, 47),
      Ort(-122, 64),
      Ort(179.99, -17),
      Ort(37, 0),
    ]) {
      for (final p in kreis(mitte, 5000)) {
        expect(entfernung(mitte, p), closeTo(5000, 1));
        expect((p.laenge - mitte.laenge).abs(), lessThan(1));
      }
    }
  });

  test('crossing and touching lines', () {
    expect(kreuztSich(quadrat), isFalse);
    expect(
      kreuztSich([quadrat[0], quadrat[2], quadrat[1], quadrat[3]]),
      isTrue,
    );
    expect(
      kreuztSich([...quadrat, const Ort(9.05, 47)]),
      isTrue,
      reason: 'corner on a line',
    );
    expect(
      kreuztSich([quadrat[0], quadrat[1], const Ort(9.05, 47)]),
      isTrue,
      reason: 'back on itself',
    );
    expect(
      kreuztSich([quadrat[0], const Ort(9.05, 47), ...quadrat.skip(1)]),
      isFalse,
      reason: 'straight on',
    );
  });

  test('inside, with a hole, across the date line', () {
    const loch = [
      Ort(9.04, 47.04),
      Ort(9.06, 47.04),
      Ort(9.06, 47.06),
      Ort(9.04, 47.06),
    ];
    const form = [
      [quadrat, loch],
    ];
    expect(enthaelt(form, const Ort(9.02, 47.02)), isTrue);
    expect(enthaelt(form, const Ort(369.02, 47.02)), isTrue);
    expect(enthaelt(form, const Ort(9.05, 47.05)), isFalse);
    final insel = [
      [kreis(const Ort(180, -17), 5000)],
    ];
    expect(enthaelt(insel, const Ort(-179.98, -17)), isTrue);
    expect(enthaelt(insel, const Ort(179.98, -17)), isTrue);
    expect(enthaelt(insel, const Ort(0, -17)), isFalse);
  });

  group('drawing', () {
    Zeichnung zeichne(List<Ort> ecken) =>
        ecken.fold(const Zeichnung(), (z, o) => z.setzen(o)!);

    test('corners in order, undone one by one', () {
      var z = zeichne(quadrat);
      expect(z.punkte, quadrat);
      expect(z.gewaehlt, 3);
      z = z.verschieben(0, const Ort(8.9, 46.9))!.waehlen(1).loeschen()!;
      expect(z.punkte, const [Ort(8.9, 46.9), Ort(9.1, 47.1), Ort(9, 47.1)]);
      z = z.zurueck();
      expect(z.punkte.length, 4);
      z = z.zurueck();
      expect(z.punkte, quadrat);
      for (var i = 0; i < 4; i++) {
        z = z.zurueck();
      }
      expect(z.punkte, isEmpty);
      expect(z.kannZurueck, isFalse);
    });

    test('a corner that would cross goes to the nearest line', () {
      final z = zeichne(quadrat).setzen(const Ort(9.15, 47.05))!;
      expect(z.punkte[2], const Ort(9.15, 47.05));
      expect(z.gewaehlt, 2);
      expect(kreuztSich(z.punkte), isFalse);
    });

    test('moving across another line is refused', () {
      expect(zeichne(quadrat).verschieben(0, const Ort(9.2, 47.05)), isNull);
    });

    test('never crosses, whatever is tapped', () {
      final zufall = Random(8);
      for (var runde = 0; runde < 200; runde++) {
        var z = const Zeichnung();
        for (var i = 0; i < 15; i++) {
          final ort = Ort(9 + zufall.nextDouble(), 47 + zufall.nextDouble());
          z =
              switch (zufall.nextInt(4)) {
                0 when z.punkte.isNotEmpty => z.verschieben(
                  zufall.nextInt(z.punkte.length),
                  ort,
                ),
                1 when z.gewaehlt != null => z.loeschen(),
                _ => z.setzen(ort),
              } ??
              z;
          expect(z.punkte.length < 3 || !kreuztSich(z.punkte), isTrue);
        }
      }
    });

    test('across the date line in one piece', () {
      final z = zeichne(const [
        Ort(179.9, -17),
        Ort(-179.9, -17),
        Ort(-179.9, -16.8),
      ]);
      expect(z.punkte[1].laenge, closeTo(180.1, 1e-9));
    });
  });

  test('outside is dark, holes too', () {
    final g = Spielgebiet.vonJson(
      gebietAntwort(
        [for (final o in quadrat) o.alsJson],
        loecher: [
          [
            [9.04, 47.04],
            [9.06, 47.04],
            [9.06, 47.06],
          ],
        ],
      ),
    );
    final quellen = KartenInhalt(gebiet: g.form).quellen();
    final teile = quellen['aussen']!.geojson['features']! as List;
    expect(teile, hasLength(2));
    final ringe =
        ((teile.first as Map)['geometry'] as Map)['coordinates'] as List;
    expect(ringe, hasLength(2), reason: 'the world with the area as a hole');
    // Nothing changed: nothing is sent again
    final neu = KartenInhalt(
      gebiet: g.form,
      zeichnung: quadrat,
    ).quellen(quellen);
    expect(identical(neu['aussen'], quellen['aussen']), isTrue);
    expect(identical(neu['punkte'], quellen['punkte']), isFalse);
  });

  test('the example of the zone starts inside, whatever the shape', () {
    // A horseshoe: the middle of its rectangle lies outside
    const huf = [
      Ort(9, 47), Ort(9.3, 47), Ort(9.3, 47.2), Ort(9.25, 47.2), //
      Ort(9.25, 47.05), Ort(9.05, 47.05), Ort(9.05, 47.2), Ort(9, 47.2),
    ];
    final g = Spielgebiet.vonJson(
      gebietAntwort([for (final o in huf) o.alsJson]),
    );
    expect(enthaelt(g.form, g.grenzen.mitte), isFalse);
    expect(enthaelt(g.form, g.innen), isTrue);
    expect(zonenStufen(g).last, lessThanOrEqualTo(g.zoneHoechstens));
    expect(zonenStufen(g), contains(g.zoneStandard));
  });

  group('offline plan', () {
    const e = KartenEinstellungen(stilHell: 'h', stilDunkel: 'd', nennung: '');
    Grenzen um(Ort mitte, double km) => Grenzen.um(kreis(mitte, km * 1000));

    test('a city completely, a country with less', () {
      expect(OfflinePlan.fuer(um(const Ort(9.17, 47.66), 5), e).stufe, 14);
      expect(
        OfflinePlan.fuer(um(const Ort(13.4, 52.5), 20), e).genauigkeit,
        Genauigkeit.voll,
      );
      expect(
        OfflinePlan.fuer(um(const Ort(10, 51), 60), e).genauigkeit,
        Genauigkeit.weniger,
      );
      expect(
        OfflinePlan.fuer(um(const Ort(10, 51), 1000), e).genauigkeit,
        Genauigkeit.vielWeniger,
      );
    });

    test('never above the limit', () {
      for (final km in [1, 10, 50, 100, 300, 1000]) {
        for (final mitte in const [
          Ort(10, 51),
          Ort(37, 0),
          Ort(179.9, -17),
          Ort(20, 69),
        ]) {
          final plan = OfflinePlan.fuer(um(mitte, km.toDouble()), e);
          expect(plan.kacheln, lessThanOrEqualTo(3000));
          expect(plan.stufe, greaterThan(4));
        }
      }
    });
  });
}
