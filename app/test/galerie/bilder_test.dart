import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/galerie/galerie_teile.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/spiel/fluch_teile.dart';
import 'package:schnapp/spiel/karten.dart';

import '../gestaltung/hilfe.dart';

/// Comparison pictures of all parts: light, dark, large text. Renew after a wanted change:
/// flutter test --update-goldens test/galerie/bilder_test.dart
void main() {
  setUpAll(schriftenLaden);

  for (final (name, dunkel, text) in [
    ('hell', false, 1.0),
    ('dunkel', true, 1.0),
    ('gross', false, 2.0),
  ]) {
    Future<void> bild(
      WidgetTester tester,
      String teil,
      double hoehe,
      Widget inhalt,
    ) async {
      telefon(tester, hoehe: hoehe);
      await tester.pumpWidget(rahmen(dunkel: dunkel, text: text, inhalt));
      // Long enough for „Zeit“, tabs and the way out of loading
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Scaffold),
        matchesGoldenFile('bilder/$teil-$name.png'),
      );
      await tester.pumpWidget(const SizedBox());
    }

    Widget seite(Widget teile) => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: Abstand.seite),
      child: teile,
    );

    testWidgets('$name: parts', (tester) async {
      await bild(
        tester,
        'teile',
        text > 1 ? 4240 : 2720,
        seite(const GalerieTeile()),
      );
    });

    // Without any colour: on and off must differ by shape and position
    testWidgets('$name: switches in greyscale', (tester) async {
      await bild(
        tester,
        'schalter-grau',
        text > 1 ? 520 : 300,
        ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0.2126, 0.7152, 0.0722, 0, 0, //
            0, 0, 0, 1, 0, //
          ]),
          child: Column(
            children: [
              SchalterZeile('Vibration', an: true, onChanged: (_) {}),
              SchalterZeile('Ton', an: false, onChanged: (_) {}),
              const SchalterZeile('Gesperrt an', an: true, onChanged: null),
              const SchalterZeile('Gesperrt aus', an: false, onChanged: null),
            ],
          ),
        ),
      );
    });

    testWidgets('$name: eyes and states', (tester) async {
      await bild(
        tester,
        'zustaende',
        text > 1 ? 2900 : 1900,
        seite(const Column(children: [GalerieAugen(), GalerieZustaende()])),
      );
    });

    testWidgets('$name: cards', (tester) async {
      await bild(
        tester,
        'karten',
        text > 1 ? 9800 : 5120,
        seite(const GalerieKarten()),
      );
    });

    // Falling, turning; the end is `moment-fluch`
    testWidgets('$name: curse on its way', (tester) async {
      await bild(
        tester,
        'fluch-weg',
        1000,
        Column(
          children: [
            for (final t in [0.12, 0.25, 0.31])
              Expanded(
                child: FluchBild(
                  lauf: AlwaysStoppedAnimation(t),
                  karte: const Karte('treppenfluch-1'),
                ),
              ),
          ],
        ),
      );
    });

    // Shutting, just shut, opening again; the middle is `moment-gefunden`
    testWidgets('$name: find and ceremony on their way', (tester) async {
      await bild(
        tester,
        'schnapp-weg',
        1500,
        Column(
          children: [
            for (final (i, t) in [
              (0, 0.09),
              (0, 0.16),
              (0, 0.95),
              (3, 0.35),
              (2, 0.12),
            ])
              Expanded(
                child: Builder(
                  builder: (context) =>
                      proben[i].bauen(context, AlwaysStoppedAnimation(t)),
                ),
              ),
          ],
        ),
      );
    });

    testWidgets('$name: connection', (tester) async {
      await bild(
        tester,
        'verbindung',
        text > 1 ? 1900 : 900,
        seite(const GalerieVerbindung()),
      );
    });

    testWidgets('$name: stage with the way out', (tester) async {
      final leitung = BuehnenLeitung();
      addTearDown(leitung.dispose);
      telefon(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [buehneProvider.overrideWithValue(leitung)],
          child: rahmen(
            dunkel: dunkel,
            text: text,
            const Buehne(child: SizedBox()),
          ),
        ),
      );
      leitung.zeigen(proben.first.auftritt(() {}));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(Scaffold),
        matchesGoldenFile('bilder/buehne-$name.png'),
      );
      leitung.leeren();
      await tester.pumpWidget(const SizedBox());
    });

    for (final probe in proben) {
      testWidgets('$name: ${probe.name}', (tester) async {
        await bild(
          tester,
          'moment-${probe.name.toLowerCase()}',
          844,
          Builder(
            builder: (context) => probe.bauen(
              context,
              AlwaysStoppedAnimation(probe.name == 'Siegerehrung' ? 0.85 : 0.5),
            ),
          ),
        );
      });
    }
  }
}
