import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/gebiet_seite.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/karte/zone_seite.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';

/// Comparison pictures: light, dark, and 200 % text on a narrow phone; the map itself is a stand-in without
/// streets. Renew after a wanted change: flutter test --update-goldens test/karte/bilder_test.dart
void main() {
  setUpAll(schriftenLaden);

  const ecken = [
    Ort(9, 47),
    Ort(9.04, 46.995),
    Ort(9.06, 47.02),
    Ort(9.03, 47.04),
    Ort(9.005, 47.03),
  ];
  final gebiet = Spielgebiet.vonJson(
    gebietAntwort([for (final o in ecken) o.alsJson]),
  );

  Future<void> waehle(WidgetTester tester, String art) async {
    await tester.ensureVisible(find.text(art));
    await tester.pump();
    await tester.tap(find.text(art));
    await tester.pump();
  }

  Future<void> setzen(
    WidgetTester tester,
    KartenUmgebung u,
    List<Ort> orte,
  ) async {
    for (final o in orte) {
      u.karte.auftrag!.onTippen!(o);
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
  }

  final bilder = <String, Future<void> Function(WidgetTester, KartenUmgebung)>{
    'ort': (tester, u) async {
      await tester.enterText(find.byType(TextField), 'Muster');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(seconds: 1));
    },
    'umkreis': (tester, u) async {
      await waehle(tester, 'Umkreis');
      await setzen(tester, u, const [Ort(9, 47)]);
      u.karte.auftrag!.steuerung.gehe(const Ort(9, 47));
    },
    'zeichnen': (tester, u) async {
      await waehle(tester, 'Zeichnen');
      await setzen(tester, u, ecken);
      u.karte.auftrag!.steuerung.zeige(gebiet.grenzen);
    },
    'ausschliessen': (tester, u) async {
      await waehle(tester, 'Zeichnen');
      await setzen(tester, u, ecken);
      u.karte.auftrag!.steuerung.zeige(gebiet.grenzen);
      await tester.pump(const Duration(seconds: 1));
      final knopf = find.text('Bereich ausschließen');
      await tester.ensureVisible(knopf);
      await tester.pump();
      await tester.tap(knopf);
      await setzen(tester, u, const [
        Ort(9.02, 47.01),
        Ort(9.03, 47.01),
        Ort(9.03, 47.02),
      ]);
    },
    'zone': (tester, u) async {},
  };

  for (final MapEntry(key: name, value: schritte) in bilder.entries) {
    for (final (art, dunkel, text) in [
      ('hell', false, 1.0),
      ('dunkel', true, 1.0),
      ('gross', false, 2.0),
    ]) {
      testWidgets('$name $art', (tester) async {
        final gross = text > 1;
        telefon(tester, breite: gross ? 320 : 390, hoehe: gross ? 700 : 844);
        final u = KartenUmgebung();
        await tester.pumpWidget(
          ProviderScope(
            overrides: u.ersatz,
            child: rahmen(
              dunkel: dunkel,
              text: text,
              ruhig: true,
              name == 'zone'
                  ? ZoneSeite(gebiet: gebiet, onFertig: (_) {})
                  : GebietSeite(onFertig: (_) {}),
            ),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await schritte(tester, u);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('bilder/$name-$art.png'),
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
