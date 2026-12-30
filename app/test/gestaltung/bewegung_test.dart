import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bewegung.dart';

import 'hilfe.dart';

void main() {
  test('durations, curves and springs are written in one place only', () {
    final eigene = RegExp(
      r'Duration\(milliseconds: \d|Curves\.|Cubic\(|SpringDescription',
    );
    final fremd = [
      for (final datei in Directory('lib').listSync(recursive: true))
        if (datei is File &&
            datei.path.endsWith('.dart') &&
            !datei.path.startsWith('lib/prototyp/') &&
            datei.path != 'lib/gestaltung/bewegung.dart' &&
            eigene.hasMatch(datei.readAsStringSync()))
          datei.path,
    ];
    expect(fremd, isEmpty);
  });

  Future<bool> reduziert(WidgetTester tester, {bool eigene = false}) async {
    late bool wert;
    await tester.pumpWidget(
      rahmen(
        ruhig: eigene,
        Builder(
          builder: (context) {
            wert = bewegungReduziert(context);
            return const SizedBox();
          },
        ),
      ),
    );
    return wert;
  }

  testWidgets('reduced motion from Android, iOS and the own setting', (
    tester,
  ) async {
    final geraet = tester.platformDispatcher;
    addTearDown(geraet.clearAccessibilityFeaturesTestValue);
    expect(await reduziert(tester), isFalse);
    expect(await reduziert(tester, eigene: true), isTrue);
    geraet.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    await tester.pump();
    expect(await reduziert(tester), isTrue);
    geraet.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      reduceMotion: true,
    );
    await tester.pump();
    expect(await reduziert(tester), isTrue);
  });

  testWidgets('reduced: pages only fade, buttons do not shrink', (
    tester,
  ) async {
    for (final ruhig in [false, true]) {
      await tester.pumpWidget(
        rahmen(
          ruhig: ruhig,
          const Einblendung(
            key: ValueKey('teil'),
            animation: AlwaysStoppedAnimation(0.5),
            child: Text('Seite'),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('teil')),
          matching: find.byType(SlideTransition),
        ),
        ruhig ? findsNothing : findsOneWidget,
      );

      await tester.pumpWidget(
        rahmen(ruhig: ruhig, Knopf('Weiter', onPressed: () {})),
      );
      final finger = await tester.press(find.text('Weiter'));
      await tester.pump();
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        ruhig ? 1 : lessThan(1),
      );
      await finger.up();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('counting up reads out the final value at once', (tester) async {
    await tester.pumpWidget(
      rahmen(Hochzaehlen(wert: 120, text: (w) => '$w Punkte')),
    );
    expect(find.text('0 Punkte'), findsOneWidget);
    expect(find.bySemanticsLabel('120 Punkte'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('120 Punkte'), findsOneWidget);
  });
}
