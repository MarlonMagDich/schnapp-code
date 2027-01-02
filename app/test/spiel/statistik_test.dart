import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/l10n/texte_de.dart';
import 'package:schnapp/statistik/statistik.dart';

import 'hilfe.dart';
import 'statistik_hilfe.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  testWidgets('from the start page to a round of a past game', (tester) async {
    final u = SpielUmgebung()
      ..statistik = volleStatistik
      ..rueckblick = rueckblick();
    await u.start(tester);
    await tippe(tester, 'Statistik');
    for (final text in ['3:12 Std.', '12', '5', '17', 'Mia (du)', 'Leo']) {
      expect(find.text(text), findsWidgets, reason: text);
    }
    expect(find.text('Freiburg, 14. November 2025'), findsOneWidget);
    expect(find.text('Ohne Sieger'), findsOneWidget);

    await tippe(tester, 'Freiburg');
    expect(find.text('Team Die schnellen Dachse gewinnt!'), findsOneWidget);
    expect(find.text('14. November 2025'), findsOneWidget);
    await tippe(tester, 'Die schnellen Dachse');
    expect(find.text('Ausgespielt'), findsOneWidget);
    expect(find.textContaining('500 m'), findsWidgets);
    expect(find.text('Foto ist da'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('a round without questions says so', (tester) async {
    final u = SpielUmgebung()
      ..statistik = volleStatistik
      ..rueckblick = rueckblick(test: true);
    await u.start(tester);
    await tippe(tester, 'Statistik');
    await tippe(tester, 'Freiburg');
    expect(find.text('Testspiel'), findsOneWidget);
    await tippe(tester, 'Füchse');
    expect(find.text('In dieser Runde wurde nichts gefragt.'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('nothing played yet, and no network', (tester) async {
    final u = SpielUmgebung()..statistik = leereStatistik;
    await u.start(tester);
    await tippe(tester, 'Statistik');
    expect(find.text('Noch kein Spiel zu Ende'), findsOneWidget);
    await u.ende(tester);
    final ohne = SpielUmgebung()..statistik = volleStatistik;
    await ohne.start(tester);
    ohne.server.netz = false;
    await tippe(tester, 'Statistik');
    expect(find.text('3:12 Std.'), findsNothing);
    ohne.server.netz = true;
    await tippe(tester, 'Noch einmal versuchen');
    expect(find.text('3:12 Std.'), findsWidgets);
    await ohne.ende(tester);
  });

  testWidgets('a game that ended before any round counted stays in reach', (
    tester,
  ) async {
    final u = SpielUmgebung()
      ..statistik = {
        ...leereStatistik,
        'letzte': [(volleStatistik['letzte']! as List).last],
      };
    await u.start(tester);
    await tippe(tester, 'Statistik');
    expect(find.text('Noch kein Spiel zu Ende'), findsNothing);
    expect(find.text('Geburtstag von Leo'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('rules: search, parts and the disclaimer', (tester) async {
    final u = SpielUmgebung();
    await u.start(tester);
    await tippe(tester, 'Regeln und Karten');
    expect(find.text('Start einer Runde: Sofort'), findsOneWidget);
    expect(find.textContaining('Radius der Versteckzone:'), findsNothing);
    await tester.enterText(find.byType(TextField), 'SELFIE');
    await echt(tester);
    expect(find.text('1 Treffer'), findsOneWidget);
    expect(find.text('Touristenfluch'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'xyz');
    await echt(tester);
    expect(find.textContaining('Nichts gefunden'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await echt(tester);
    await tippe(tester, 'Karten');
    expect(find.text('Start einer Runde: Sofort'), findsNothing);
    expect(find.text('Veto'), findsOneWidget);
    await tippe(tester, 'Ablauf');
    await tippe(tester, 'Bevor es losgeht');
    expect(find.byType(TextField), findsNothing);
    await u.ende(tester);
  });

  testWidgets('rules in a game: with the values valid there', (tester) async {
    final u = SpielUmgebung();
    final felder = lobby();
    felder['regeln'] = {
      ...felder['regeln']! as Map<String, Object?>,
      'versteckzeit_min': 15,
      'zonenradius_m': 250,
    };
    await u.imSpiel(tester, felder);
    await tippe(tester, 'Regeln');
    await tippe(tester, 'Regeln und Karten');
    expect(find.text('Versteckzeit: 15 Min.'), findsOneWidget);
    expect(find.text('Radius der Versteckzone: 250 m'), findsOneWidget);
    // Tentakel, +15 and +20 minutes
    expect(find.text('In eurem Spiel nicht dabei.'), findsNWidgets(3));
    await u.ende(tester);
  });

  test('times in short', () {
    final t = TexteDe();
    expect(kurzeZeit(t, const Duration(hours: 1, minutes: 5)), '1:05 Std.');
    expect(kurzeZeit(t, const Duration(minutes: 59, seconds: 59)), '59 Min.');
    expect(kurzeZeit(t, const Duration(seconds: 40)), '40 Sek.');
  });
}
