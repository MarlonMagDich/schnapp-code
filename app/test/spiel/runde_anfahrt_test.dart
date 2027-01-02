import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/karte/karten_ansicht.dart';

import 'hilfe.dart';
import 'runde_hilfe.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  Map<String, Object?> seeker(double nord, String zeit) => {
    't2': {
      'ort': {'lat': 47.66 + nord / 111194.9, 'lon': 9.17},
      'zeit': zeit,
    },
  };

  /// After the drop, as the hiders get it; the time of the fixture is 10:00.
  Map<String, Object?> abgesetzt({String? bis = '2027-06-01T10:01:30Z'}) {
    final danach = runde(
      versteckt: true,
      phase: 'verstecken',
      mitte: null,
      spielzeit: 0,
    );
    return {
      ...danach,
      'stopps': <String>[],
      'runde': {
        ...danach['runde']! as Map<String, Object?>,
        'zuruecknehmen_bis': bis,
      },
    };
  }

  testWidgets('seekers: riding along, map and rules open, nothing to do', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, anfahrt());
    expect(find.text('Gemeinsam unterwegs'), findsOneWidget);
    expect(
      find.textContaining('Team Dachse sucht den Startpunkt aus'),
      findsOneWidget,
    );
    expect(find.textContaining('Handy nur im Stand.'), findsOneWidget);
    expect(find.byType(KartenAnsicht), findsOneWidget);
    for (final text in [
      ...['Hier absetzen', 'Hier verstecken', 'Frage stellen'],
      ...['Gefunden!', 'Weiterspielen', 'Wo die Sucher sind'],
    ]) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(find.textContaining('steht still'), findsNothing);
    await tippe(tester, 'Regeln');
    expect(find.text('Sucher absetzen'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('hiders: map and rules open during the ride', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, anfahrt(versteckt: true));
    expect(find.text('Gemeinsam unterwegs'), findsOneWidget);
    expect(find.byType(KartenAnsicht), findsOneWidget);
    await tippe(tester, 'Regeln');
    expect(find.text('Sucher absetzen'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('drop: asked first, far teams named, place sent', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, {
      ...anfahrt(versteckt: true),
      'orte': seeker(1200, '2027-06-01T09:58:00Z'),
    });
    await tippe(tester, 'Hier absetzen');
    expect(
      find.textContaining('Team Dachse: 1,2 km, vor 2 Minuten'),
      findsOneWidget,
    );
    await tippe(tester, 'Doch noch nicht');
    expect(u.aktionen.where((a) => a.$1 == 'hier_absetzen'), isEmpty);

    await u.aendere(tester, {'orte': seeker(120, '2027-06-01T09:58:00Z')});
    await tippe(tester, 'Hier absetzen');
    expect(find.textContaining('Nicht in eurer Nähe'), findsNothing);
    await tippe(tester, 'Doch noch nicht');

    await u.aendere(tester, {'orte': seeker(120, '2027-06-01T09:49:00Z')});
    await tippe(tester, 'Hier absetzen');
    expect(
      find.textContaining('Team Dachse: kein aktueller Standort'),
      findsOneWidget,
    );
    await tippe(tester, 'Ja, absetzen');
    final a = u.spielserver.leitung.aktionen.last;
    expect(a['was'], 'hier_absetzen');
    expect(a['ort'], {'lat': 47.66, 'lon': 9.17, 'genauigkeit_m': 5.0});
    await u.ende(tester);
  });

  testWidgets('without network: says so, and the drop can be withdrawn', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, anfahrt(versteckt: true));
    u.spielserver.leitung.abreissen();
    await echt(tester);
    // A short break is no message yet
    await tester.pump(const Duration(seconds: 15));
    await echt(tester);
    await tippe(tester, 'Hier absetzen');
    await tippe(tester, 'Ja, absetzen');
    expect(find.text('Wartet auf Empfang'), findsOneWidget);
    expect(find.text('Hier absetzen'), findsNothing);
    await tippe(tester, 'Doch noch nicht');
    expect(find.text('Gemeinsam unterwegs'), findsOneWidget);
    expect(find.text('Hier absetzen'), findsOneWidget);
    expect(
      await tester.runAsync(() => u.speicher.select(u.speicher.ausgang).get()),
      isEmpty,
    );
    expect(u.aktionen.where((a) => a.$1 == 'hier_absetzen'), isEmpty);
    await u.ende(tester);
  });

  testWidgets('undo with the time that is left, gone afterwards', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, abgesetzt());
    expect(find.textContaining('Zu früh abgesetzt?'), findsOneWidget);
    await tippe(tester, 'Doch noch nicht');
    expect(u.aktionen.last.$1, 'absetzen_zuruecknehmen');
    await u.aendere(tester, abgesetzt(bis: '2027-06-01T09:59:59Z'));
    expect(find.text('Doch noch nicht'), findsNothing);
    await u.aendere(tester, abgesetzt(bis: null));
    expect(find.text('Doch noch nicht'), findsNothing);
    expect(find.text('Hier verstecken'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('pause after three hours: says why, only the host goes on', (
    tester,
  ) async {
    final u = rundenUmgebung();
    final pause = anfahrt(
      versteckt: true,
      stopps: ['anfahrt', 'pause'],
      mehr: {'fahrt_pause': true},
    );
    await u.imSpiel(tester, {...pause, 'gastgeber': 'k2'});
    expect(find.textContaining('seit 3 Stunden unterwegs'), findsOneWidget);
    expect(find.text('Weiterspielen'), findsNothing);
    await tippe(tester, 'Hier absetzen');
    expect(find.text('Sucher hier absetzen?'), findsNothing);
    await u.aendere(tester, {'gastgeber': 'k1'});
    await tippe(tester, 'Weiterspielen');
    expect(u.aktionen.last.$1, 'fortsetzen');
    await u.ende(tester);
  });

  testWidgets('everybody is told of the drop, the hiders of the undo too', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, anfahrt(versteckt: true));
    await u.aendere(tester, abgesetzt());
    expect(find.text('Abgesetzt!'), findsOneWidget);
    expect(find.text('Ab jetzt läuft eure Zeit zum Verstecken'), findsOne);
    expect(u.motor.gefuehlt, [Signal.rundenstart]);
    // The hiders hear it as well: they are silent only from the hiding place on
    expect(u.lautsprecher.gehoert, [Signal.rundenstart]);
    await tester.pump(const Duration(seconds: 4));
    // A weaker signal waits for the end of the stronger one, in real time
    await tester.runAsync(
      () => Future<void>.delayed(Signal.rundenstart.laenge),
    );
    await u.aendere(tester, anfahrt(versteckt: true));
    expect(u.motor.gefuehlt, [Signal.rundenstart, Signal.hinweis]);
    await u.ende(tester);

    final s = rundenUmgebung();
    await s.imSpiel(tester, anfahrt());
    await s.aendere(tester, {
      ...runde(phase: 'verstecken', spielzeit: 0),
      'stopps': <String>[],
    });
    expect(find.text('Team Dachse versteckt sich'), findsOneWidget);
    expect(s.motor.gefuehlt, [Signal.rundenstart]);
    await tester.pump(const Duration(seconds: 4));
    await s.ende(tester);
  });
}
