import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/app.dart';
import 'package:schnapp/galerie/galerie_teile.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/spiel/grosse_momente.dart';

import '../konto/hilfe.dart';

class _Mitschrift implements Motor, Lautsprecher {
  final vibriert = <Signal>[];
  final gespielt = <Signal>[];

  @override
  Future<void> vibrieren(Signal signal) async => vibriert.add(signal);

  @override
  Future<void> spielen(Signal signal, double laut) async =>
      gespielt.add(signal);

  @override
  Future<void> verstummen() async {}

  @override
  Future<void> schliessen() async {}
}

void main() {
  late _Mitschrift geraet;

  Future<void> oeffnen(WidgetTester tester) async {
    geraet = _Mitschrift();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...(fertigeUmgebung()..motor = geraet).ersatz,
          lautsprecherProvider.overrideWithValue(geraet),
        ],
        child: const SchnappApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Galerie öffnen'));
    await tester.tap(find.text('Galerie öffnen'));
    await tester.pumpAndSettle();
  }

  Future<void> zeigen(WidgetTester tester, Finder was) async {
    await tester.scrollUntilVisible(
      was,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(Dauer.ruhig);
  }

  testWidgets('dark and less motion act on the whole app', (tester) async {
    await oeffnen(tester);
    await tester.tap(find.text('Dunkel'));
    await tester.tap(find.text('Weniger Bewegung'));
    await tester.pumpAndSettle();
    final ort = tester.element(find.text('Galerie'));
    expect(Theme.of(ort).brightness, Brightness.dark);
    expect(bewegungReduziert(ort), isTrue);
  });

  testWidgets('a moment starts with vibration and sound, a tap ends it', (
    tester,
  ) async {
    await oeffnen(tester);
    await tester.tap(find.text('Gefunden').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(SchnappBild), findsOneWidget);
    expect(find.text('Schnapp!'), findsOneWidget);
    expect(geraet.vibriert, [Signal.gefunden]);
    expect(geraet.gespielt, [Signal.gefunden]);
    await tester.tapAt(const Offset(200, 300));
    await tester.pumpAndSettle();
    expect(find.byType(SchnappBild), findsNothing);
  });

  testWidgets('without sound and vibration a moment still says it in words', (
    tester,
  ) async {
    await oeffnen(tester);
    ProviderScope.containerOf(tester.element(find.text('Galerie')))
        .read(signalEinstellungProvider.notifier)
        .setzen(const SignalEinstellung(ton: false, vibration: false));
    await tester.pump();
    for (final probe in proben) {
      final knopf = find.widgetWithText(Knopf, probe.name);
      await tester.ensureVisible(knopf);
      await tester.tap(knopf);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text(probe.titel), findsOneWidget);
      expect(find.text(probe.text), findsOneWidget);
      await tester.tap(find.text('Überspringen'));
      await tester.pumpAndSettle();
      expect(find.byType(Moment), findsNothing);
    }
    expect(geraet.vibriert, isEmpty);
    expect(geraet.gespielt, isEmpty);
  });

  testWidgets('every signal can be tried; hiding is silent', (tester) async {
    await oeffnen(tester);
    await zeigen(tester, find.text('Mein Team versteckt sich'));
    await tester.tap(find.text('Mein Team versteckt sich'));
    await tester.pumpAndSettle();
    final zeile = find.widgetWithText(Zeile, 'Neue Frage');
    await zeigen(tester, zeile);
    await tester.tap(zeile);
    expect(geraet.vibriert, [Signal.frage]);
    expect(geraet.gespielt, isEmpty);
  });
}
