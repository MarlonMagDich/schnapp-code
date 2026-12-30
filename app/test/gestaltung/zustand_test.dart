import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/bewegung.dart';

import 'hilfe.dart';

void main() {
  testWidgets('empty, offline and error: words and a way out', (tester) async {
    var weg = 0;
    for (final (zustand, titel, knopf) in [
      (
        Zustand.leer(
          titel: 'Noch leer',
          text: 'Fang an.',
          weg: 'Los',
          onWeg: () => weg++,
        ),
        'Noch leer',
        'Los',
      ),
      (
        Zustand.offline(onWeg: () => weg++),
        'Kein Netz',
        'Noch einmal versuchen',
      ),
      (
        Zustand.fehler(onWeg: () => weg++),
        'Das hat nicht geklappt',
        'Noch einmal versuchen',
      ),
    ]) {
      await tester.pumpWidget(rahmen(zustand));
      expect(find.text(titel), findsOneWidget);
      await tester.tap(find.text(knopf));
    }
    expect(weg, 3);
    await tester.pumpWidget(rahmen(const SizedBox()));
    await tester.pumpAndSettle();
  });

  testWidgets('loading offers a way out when it takes long', (tester) async {
    var weg = 0;
    await tester.pumpWidget(rahmen(Zustand.laden(onWeg: () => weg++)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Abbrechen'), findsNothing);
    await tester.pump(Dauer.geduld);
    expect(find.text('Das dauert länger als sonst.'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    expect(weg, 1);
    // Back to loading after another state: patience starts anew
    await tester.pumpWidget(rahmen(Zustand.fehler(onWeg: () {})));
    await tester.pumpWidget(rahmen(Zustand.laden(onWeg: () {})));
    expect(find.text('Abbrechen'), findsNothing);
    await tester.pumpWidget(rahmen(const SizedBox()));
    await tester.pumpAndSettle();
  });

  testWidgets('fits at triple text size on a small, low screen', (
    tester,
  ) async {
    telefon(tester, breite: 320, hoehe: 480);
    await tester.pumpWidget(rahmen(text: 3, Zustand.fehler(onWeg: () {})));
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Noch einmal versuchen'));
    await tester.pumpWidget(rahmen(const SizedBox()));
    await tester.pumpAndSettle();
  });
}
