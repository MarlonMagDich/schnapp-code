import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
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
