import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/spieluhr.dart';

import 'hilfe.dart';
import 'runde_hilfe.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  KartenInhalt inhalt(WidgetTester tester) =>
      tester.widget<KartenAnsicht>(find.byType(KartenAnsicht)).inhalt;

  Map<String, Object?> orte(double nord) => {
    't2': {
      'ort': {'lat': 47.66 + nord / 111194.9, 'lon': 9.17},
      'zeit': '2027-06-01T09:58:00Z',
    },
  };

  testWidgets('hiders: zone, distance and age of the seekers', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, {...runde(versteckt: true), 'orte': orte(820)});
    u.geraet.punkt(DateTime.utc(2027, 1, 2, 10), breite: 47.66);
    await echt(tester);
    expect(find.text('Ihr seid versteckt seit'), findsOneWidget);
    expect(find.text('Sucher: 820 m'), findsOneWidget);
    expect(find.text('vor 2 Minuten'), findsOneWidget);
    expect(inhalt(tester).zone, isNotNull);
    expect(inhalt(tester).zonenRadius, 400);
    expect(inhalt(tester).zonenName, 'Eure Zone');
    expect(find.textContaining('Satellit'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('seekers: no zone, and nothing tells how the centre was set', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(phase: 'verstecken'));
    expect(find.text('Team Dachse versteckt sich noch'), findsOneWidget);
    expect(find.text('Hier verstecken'), findsNothing);
    expect(inhalt(tester).zone, isNull);
    await u.aendere(tester, runde());
    expect(find.text('Team Dachse ist versteckt seit'), findsOneWidget);
    expect(find.text('Ihr sucht'), findsOneWidget);
    expect(inhalt(tester).zone, isNull);
    expect(find.textContaining('Zone'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('„Hier verstecken“: place sent, refusal shown, circle closes', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(
      tester,
      runde(versteckt: true, phase: 'verstecken', mitte: null, spielzeit: 600),
    );
    expect(inhalt(tester).zone, isNull);
    u.geraet.ort = null;
    await tippe(tester, 'Hier verstecken');
    expect(find.textContaining('ließ sich nicht bestimmen'), findsOneWidget);
    expect(u.aktionen.where((a) => a.$1 == 'hier_verstecken'), isEmpty);

    u.geraet.ort = (47.66, 9.17);
    await tippe(tester, 'Hier verstecken');
    final a = u.spielserver.leitung.aktionen.last;
    expect(a['was'], 'hier_verstecken');
    expect(a['ort'], {'lat': 47.66, 'lon': 9.17, 'genauigkeit_m': 5.0});

    u.spielserver.leitung.sage({
      'art': 'sicht',
      'voll': false,
      'felder': runde(versteckt: true, phase: 'verstecken', spielzeit: 600),
    });
    // The first moments of the animation: still wider than the zone
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(inhalt(tester).zonenRadius, greaterThan(400));
    await tester.pump(const Duration(seconds: 2));
    expect(inhalt(tester).zonenRadius, 400);
    expect(u.motor.gefuehlt, [Signal.hinweis]);
    expect(find.text('Hier verstecken'), findsNothing);
    expect(find.text('Zone hierher verlegen'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('still in a vehicle: said to the server, then the next stop', (
    tester,
  ) async {
    final u = rundenUmgebung();
    final start = runde(
      versteckt: true,
      phase: 'verstecken',
      mitte: null,
      spielzeit: 600,
    );
    await u.imSpiel(tester, start);
    await tippe(tester, 'Wir sitzen noch in Bus oder Bahn');
    expect(u.aktionen.last, paar('verkehrsmittel', {'drin': true}));
    await u.aendere(tester, {
      'runde': {
        ...start['runde']! as Map,
        'im_verkehrsmittel': true,
        'verlaengert': true,
      },
    });
    expect(find.textContaining('Steigt am nächsten Halt aus'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('outside the zone: 2 min run down, then the time stands', (
    tester,
  ) async {
    final u = rundenUmgebung();
    final start = runde(versteckt: true);
    await u.imSpiel(tester, start);
    expect(find.text('Bis eure Versteckzeit stillsteht'), findsNothing);
    await u.aendere(tester, {
      'runde': {...start['runde']! as Map, 'ausserhalb_seit_s': 2400},
    });
    expect(find.text('Bis eure Versteckzeit stillsteht'), findsOneWidget);
    expect(find.textContaining('frei bewegen'), findsNothing);
    expect(u.motor.gefuehlt, [Signal.zoneVerlassen]);
    await u.aendere(tester, {
      'runde': {
        ...start['runde']! as Map,
        'ausserhalb_seit_s': 2400,
        'steht_seit_s': 2520,
      },
    });
    expect(find.textContaining('Eure Versteckzeit steht still'), findsOne);
    await u.ende(tester);
  });

  testWidgets('hiding place not accessible: asked first, then reported', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(versteckt: true));
    await tippe(tester, 'Neuen Platz in eurer Zone melden');
    expect(u.aktionen.where((a) => a.$1 == 'versteck_wechseln'), isEmpty);
    await tippe(tester, 'Wir sind am neuen Platz');
    expect(u.spielserver.leitung.aktionen.last['was'], 'versteck_wechseln');
    expect(u.spielserver.leitung.aktionen.last['ort'], isNotNull);
    await u.ende(tester);
  });

  for (final (name, was, danach) in [
    ('pause', 'pause', false),
    ('pause that is over again', 'pause', true),
    ('night rest', 'nachtruhe', false),
    ('end', 'ende', false),
  ]) {
    testWidgets('a place that arrives after the $name is not sent', (
      tester,
    ) async {
      final u = rundenUmgebung();
      final spiel = runde(
        versteckt: true,
        phase: 'verstecken',
        mitte: null,
        spielzeit: 600,
      );
      await u.imSpiel(tester, spiel);
      final wartet = u.geraet.ortWartet = Completer<void>();
      await tester.tap(find.text('Hier verstecken'));
      await tester.pump();
      await u.aendere(
        tester,
        was == 'ende'
            ? {'phase': 'ende', 'runde': null}
            : {
                'stopps': [was],
              },
      );
      if (danach) await u.aendere(tester, {'stopps': <String>[]});
      wartet.complete();
      await echt(tester);
      expect(u.aktionen.where((a) => a.$1 == 'hier_verstecken'), isEmpty);
      final ausgang = await tester.runAsync(
        () => u.speicher.select(u.speicher.ausgang).get(),
      );
      expect(ausgang!.where((a) => a.was == 'hier_verstecken'), isEmpty);
      if (was != 'ende') {
        expect(find.textContaining('nicht gesendet'), findsOneWidget);
      }
      await u.ende(tester);
    });
  }

  testWidgets('says why the game stands still', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, {
      ...runde(laeuft: false),
      'stopps': ['unterbrochen'],
      'eigener_standort_fehlt': true,
    });
    expect(
      find.textContaining('Der Standort deines Teams fehlt'),
      findsOneWidget,
    );
    await u.aendere(tester, {
      'stopps': ['nachtruhe'],
    });
    expect(find.textContaining('Niemand wird geortet'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('without network the zone stays on the remembered area', (
    tester,
  ) async {
    final u = rundenUmgebung();
    u.umgebung.merker.merken(
      'spiel_gebiet',
      jsonEncode([spiel, spielGebiet()]),
    );
    final weiter = u.server.weiteres!;
    u.server.weiteres = (methode, pfad, inhalt) => pfad.endsWith('/karte')
        ? throw const KeinNetz()
        : weiter(methode, pfad, inhalt);
    await u.imSpiel(tester, runde(versteckt: true));
    expect(inhalt(tester).zone, isNotNull);
    await u.ende(tester);
  });

  test('clocks: running, standing, before the search', () {
    final um = DateTime.utc(2027, 6, 1, 10, 1);
    Duration zeit(Map<String, Object?> felder) =>
        versteckzeit(SpielSicht(felder), um);
    expect(zeit(runde()), const Duration(minutes: 11));
    expect(zeit(runde(laeuft: false)), const Duration(minutes: 10));
    expect(
      zeit(
        runde(versteckt: true, mehr: {'gestanden_s': 60, 'steht_seit_s': 2340}),
      ),
      const Duration(minutes: 8),
    );
    expect(zeit(runde(phase: 'verstecken')), Duration.zero);
  });
}
