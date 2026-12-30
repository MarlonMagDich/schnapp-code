import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/galerie/galerie_teile.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bildzeit.dart';
import 'package:schnapp/gestaltung/buehne.dart';

import 'bildzeit_hilfe.dart';
import 'hilfe.dart';

void main() {
  Bildzeiten ms(List<double> werte) => Bildzeiten([
    for (final w in werte) Duration(microseconds: (w * 1000).round()),
  ]);

  test('the limit counts late frames, not the average', () {
    expect(ms(List.filled(100, 5)).fluessig, isTrue);
    expect(ms([...List.filled(97, 2), 40, 40, 40]).fluessig, isFalse);
    expect(
      ms([...List.filled(85, 2), ...List.filled(15, 13)]).fluessig,
      isFalse,
    );
    expect(ms(List.filled(20, 1)).fluessig, isFalse, reason: 'too few frames');
    expect(ms([]).fluessig, isFalse);
  });

  test('exactly 90 and 99 of 100 frames within the limits are enough', () {
    List<double> bilder(int schnell, int mittel, int spaet) => [
      ...List.filled(schnell, 12),
      ...List.filled(mittel, 16.7),
      ...List.filled(spaet, 40),
    ];
    expect(ms(bilder(90, 9, 1)).fluessig, isTrue);
    expect(ms(bilder(89, 10, 1)).fluessig, isFalse);
    expect(ms(bilder(90, 8, 2)).fluessig, isFalse);
  });

  testWidgets('big moment over a full page stays light', (tester) async {
    telefon(tester);
    final leitung = BuehnenLeitung();
    addTearDown(leitung.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [buehneProvider.overrideWithValue(leitung)],
        child: rahmen(
          const Buehne(child: SingleChildScrollView(child: GalerieTeile())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final zeiten = await messeAufbau(
      tester,
      start: () async {
        leitung
          ..leeren()
          ..zeigen(proben.first.auftritt(() {}));
        await tester.pump();
      },
    );
    erwarteLeicht(zeiten);
    leitung.leeren();
    await tester.pumpAndSettle();
  });

  testWidgets('five eyes at once stay light', (tester) async {
    final zeiten = await messeAufbau(
      tester,
      start: () => tester.pumpWidget(
        rahmen(
          Wrap(
            key: UniqueKey(),
            children: [for (final art in AugenArt.values) Auge(art: art)],
          ),
        ),
      ),
    );
    erwarteLeicht(zeiten);
    await tester.pumpWidget(const SizedBox());
  });
}
