import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/app/app.dart';
import 'package:schnapp/prototyp/geraet.dart';

import '../konto/hilfe.dart';
import 'falsches_geraet.dart';

void main() {
  late Directory ordner;
  late FalschesGeraet geraet;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('schnapp');
    geraet = FalschesGeraet(ordner);
  });
  tearDown(() => ordner.deleteSync(recursive: true));

  Future<void> oeffnen(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fertigeUmgebung().ersatz,
          geraetProvider.overrideWithValue(geraet),
        ],
        child: const SchnappApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ortung testen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ortung testen'));
    await tester.pumpAndSettle();
  }

  /// The end of a stream arrives outside the simulated time.
  Future<void> stoppen(WidgetTester tester) async {
    await tester.tap(find.text('Stoppen'));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
  }

  testWidgets('a screen reader reaches „Stoppen“', (tester) async {
    final lesbar = tester.ensureSemantics();
    await oeffnen(tester);
    await tester.tap(find.text('Messung starten'));
    await tester.pumpAndSettle();
    expect(find.semantics.byLabel('Stoppen'), findsOne);
    expect(find.semantics.byLabel('Zurück'), findsAny);
    await stoppen(tester);
    lesbar.dispose();
  });

  testWidgets('explains before the system asks', (tester) async {
    geraet.erlaubt = LocationPermission.denied;
    await oeffnen(tester);
    expect(find.text('Schnapp braucht deinen Standort'), findsOneWidget);
    expect(geraet.gefragt, 0);

    await tester.tap(find.text('Weiter'));
    await tester.pumpAndSettle();
    expect(geraet.gefragt, 1);
    expect(find.text('Messung starten'), findsOneWidget);
    expect(
      find.textContaining('nur beim Verwenden der App erlaubt'),
      findsOneWidget,
    );
  });

  testWidgets('refused: asks again, then leads to the settings', (
    tester,
  ) async {
    geraet
      ..erlaubt = LocationPermission.denied
      ..antwort = LocationPermission.denied;
    await oeffnen(tester);
    await tester.tap(find.text('Weiter'));
    await tester.pumpAndSettle();
    expect(find.text('Ohne Standort geht es nicht'), findsOneWidget);

    geraet.antwort = LocationPermission.deniedForever;
    await tester.tap(find.text('Noch einmal fragen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstellungen öffnen'));
    expect(geraet.einstellungenOffen, 1);

    // Back from the settings with consent
    geraet.erlaubt = LocationPermission.whileInUse;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Messung starten'), findsOneWidget);
  });

  testWidgets('imprecise: asks for the precise location', (tester) async {
    geraet.genau = false;
    await oeffnen(tester);
    expect(find.text('Der Standort ist zu ungenau'), findsOneWidget);
    await tester.tap(find.text('Genauen Standort erlauben'));
    await tester.pumpAndSettle();
    expect(geraet.einstellungenOffen, 1);
  });

  testWidgets('location of the phone switched off', (tester) async {
    geraet.dienst = false;
    await oeffnen(tester);
    expect(find.text('Die Ortung am Handy ist aus'), findsOneWidget);
  });

  testWidgets('without notifications nothing is located', (tester) async {
    geraet.mitteilungen = false;
    await oeffnen(tester);
    await tester.tap(find.text('Messung starten'));
    await tester.pumpAndSettle();
    expect(geraet.ortet, isFalse);
    expect(ordner.listSync(), isEmpty);
    expect(find.text('Ortung läuft'), findsNothing);
    expect(find.textContaining('Bitte erlaube Mitteilungen'), findsOneWidget);
    await tester.tap(find.text('Einstellungen öffnen'));
    expect(geraet.einstellungenOffen, 1);

    geraet.mitteilungen = true;
    await tester.tap(find.text('Messung starten'));
    await tester.pumpAndSettle();
    expect(find.text('Ortung läuft'), findsOneWidget);
    await stoppen(tester);
  });

  testWidgets('the bar stays on every page until stopped; then sharing', (
    tester,
  ) async {
    await oeffnen(tester);
    await tester.tap(find.text('Sparsam'));
    await tester.tap(find.text('Messung starten'));
    await tester.pumpAndSettle();
    expect(find.text('Ortung läuft'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(
      find.text('Verstecken und Fangen, draußen mit Freunden'),
      findsOneWidget,
    );
    expect(find.text('Ortung läuft'), findsOneWidget);

    await stoppen(tester);
    expect(find.text('Ortung läuft'), findsNothing);
    expect(geraet.ortet, isFalse);

    await tester.ensureVisible(find.text('Ortung testen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ortung testen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Uhr, Sparsam'), findsOneWidget);
    await tester.tap(find.byTooltip('Teilen'));
    expect(geraet.geteilt, hasLength(1));
  });

  testWidgets('fits a small phone with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fertigeUmgebung().ersatz,
          geraetProvider.overrideWithValue(geraet),
        ],
        child: const SchnappApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ortung testen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ortung testen'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Messung starten'));
    await tester.tap(find.text('Messung starten'));
    await tester.pumpAndSettle();
    await stoppen(tester);
  });
}
