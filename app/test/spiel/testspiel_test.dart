import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/live/live_verbindung.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  KartenAnsicht karte(WidgetTester tester) =>
      tester.widget<KartenAnsicht>(find.byType(KartenAnsicht));

  /// From the start page into a running test game.
  Future<SpielUmgebung> beginnen(
    WidgetTester tester,
    Map<String, Object?> felder, {
    String rolle = 'Suchen',
    String knopf = 'In Leipzig starten',
  }) async {
    final u = rundenUmgebung();
    await u.start(tester);
    await tippe(tester, 'Allein ausprobieren');
    await tippe(tester, rolle);
    await tippe(tester, knopf);
    u.begruesse(felder, takt: 10);
    await echt(tester);
    return u;
  }

  testWidgets('started with one tap, at the example place without location', (
    tester,
  ) async {
    final u = await beginnen(tester, runde());
    expect(u.gesendet, [
      paar('/v1/testspiel', {'rolle': 'sucher'}),
    ]);
    expect(u.geraet.gefragt, 0);
    expect(
      find.text('Testspiel: Zeit läuft 10-mal so schnell'),
      findsOneWidget,
    );
    expect(find.textContaining('Stell deine erste Frage'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('at the own place, as hider', (tester) async {
    final u = await beginnen(
      tester,
      runde(versteckt: true, phase: 'verstecken', mitte: null, spielzeit: 60),
      rolle: 'Verstecken',
      knopf: 'Hier bei mir starten',
    );
    expect(u.gesendet, [
      paar('/v1/testspiel', {
        'rolle': 'verstecker',
        'ort': {'lat': 47.66, 'lon': 9.17, 'genauigkeit_m': 5.0},
      }),
    ]);
    expect(find.textContaining('Gefällt dir der Platz'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('no location allowed: said in words, nothing started', (
    tester,
  ) async {
    final u = rundenUmgebung();
    u.geraet
      ..erlaubt = LocationPermission.denied
      ..antwort = LocationPermission.deniedForever;
    await u.start(tester);
    await tippe(tester, 'Allein ausprobieren');
    await tippe(tester, 'Hier bei mir starten');
    expect(find.textContaining('oder spiel in Leipzig'), findsOneWidget);
    expect(u.gesendet, isEmpty);
    await u.ende(tester);
  });

  testWidgets('a tap on the map moves the figure; the phone is never located', (
    tester,
  ) async {
    final u = await beginnen(tester, runde());
    const start = Ort(9.17, 47.66);
    expect(karte(tester).figur, start);
    expect(u.geraet.quelle, isNull);
    // 280 m to the north: 20 s at walking speed and a tenfold clock
    karte(tester).onTippen!(const Ort(9.17, 47.66 + 280 / 111194.9));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await echt(tester);
    expect(entfernung(start, karte(tester).figur!), closeTo(140, 15));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await echt(tester);
    expect(entfernung(start, karte(tester).figur!), closeTo(280, 1));
    final orte = u.aktionen.where((a) => a.$1 == 'standort');
    expect(orte, isNotEmpty);
    expect(u.geraet.quelle, isNull);
    await u.ende(tester);
  });

  testWidgets('the tips can be switched off, for good', (tester) async {
    final u = await beginnen(tester, runde());
    await tester.tap(find.byTooltip('Keine Tipps mehr'));
    await echt(tester);
    expect(find.textContaining('Stell deine erste Frage'), findsNothing);
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(find.byTooltip('Keine Tipps mehr'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('after the end: marked, and no tips in the next one', (
    tester,
  ) async {
    final u = await beginnen(tester, runde());
    await u.aendere(tester, nachSpiel());
    await tester.pump(const Duration(seconds: 5));
    await echt(tester);
    expect(find.text('Testspiel'), findsOneWidget);
    expect(u.umgebung.merker.lesen('test_tipps_aus'), 'ja');
    await u.ende(tester);
  });

  testWidgets('a real game has no figure and asks the phone', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    expect(karte(tester).figur, isNull);
    expect(karte(tester).onTippen, isNull);
    expect(u.geraet.ortet, isTrue);
    expect(find.byTooltip('Keine Tipps mehr'), findsNothing);
    await u.ende(tester);
  });

  test('the clock of the game runs faster than the phone', () {
    final vorhin = DateTime.now().subtract(const Duration(seconds: 6));
    LiveStand stand(int takt) => LiveStand(takt: takt, gemessen: vorhin);
    final eine = stand(10).jetzt().difference(vorhin);
    expect(eine.inSeconds, inInclusiveRange(60, 62));
    expect(stand(1).jetzt().difference(vorhin).inSeconds, 6);
  });

  testWidgets('boards change once a second, in steps of the clock', (
    tester,
  ) async {
    var jetzt = DateTime.utc(2027);
    final ende = jetzt.add(const Duration(minutes: 10));
    await tester.pumpWidget(
      rahmen(Countdown(ende: ende, jetzt: () => jetzt, takt: 10)),
    );
    Duration rest() => tester.widget<Zeittafel>(find.byType(Zeittafel)).rest;
    final gesehen = <int>[];
    for (var i = 0; i < 30; i++) {
      gesehen.add(rest().inSeconds);
      jetzt = jetzt.add(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(gesehen.every((s) => s % 10 == 0), isTrue);
    expect(gesehen.toSet().length, inInclusiveRange(4, 5));
    await tester.pumpWidget(const SizedBox());
  });
}
