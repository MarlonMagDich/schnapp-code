import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/spiel/melden.dart';

import '../gestaltung/hilfe.dart';
import 'chat_test.dart' show nachricht;
import 'hilfe.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await schriftenLaden();
  });

  Future<SpielUmgebung> mitNachricht(WidgetTester tester) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    u.spielserver.leitung.sage({
      'art': 'chat',
      'liste': [
        nachricht('a', 'Etwas Gemeines'),
        nachricht('b', 'von mir', von: 'k1', nr: 2),
      ],
    });
    await echt(tester);
    await tester.tap(find.byTooltip('Chat, eine neue Nachricht'));
    await echt(tester);
    return u;
  }

  testWidgets('a message is reported with a reason, then the person blocked', (
    tester,
  ) async {
    final u = await mitNachricht(tester);
    // The own message offers nothing
    await tippe(tester, 'von mir');
    expect(find.text('Nachricht melden'), findsNothing);
    await tippe(tester, 'Etwas Gemeines');
    await tippe(tester, 'Nachricht melden');
    // Nothing without a reason
    await tippe(tester, 'Meldung senden');
    expect(u.gesendet, isEmpty);
    await tippe(tester, 'Beleidigung oder Hass');
    // Without network the sheet stays and says so
    u.server.netz = false;
    await tippe(tester, 'Meldung senden');
    expect(find.textContaining('Danke'), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    u.server.netz = true;
    await tippe(tester, 'Meldung senden');
    expect(u.gesendet.single.$1, '/v1/spiele/$spiel/meldungen');
    expect(u.gesendet.single.$2, {
      'art': 'nachricht',
      'id': 'a',
      'grund': 'beleidigung',
    });

    await tippe(tester, 'Ben blockieren');
    await tippe(tester, 'Blockieren');
    expect(find.text('Etwas Gemeines'), findsNothing);
    await tippe(tester, 'Nachricht einer blockierten Person');
    await tippe(tester, 'Blockierung aufheben');
    await tippe(tester, 'Blockierung aufheben');
    expect(find.text('Etwas Gemeines'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('everybody can report a person, only the host does more', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby(gastgeber: 'k2'));
    await tippe(tester, 'Mia');
    expect(find.text('Person melden'), findsNothing);
    await tippe(tester, 'Ben');
    expect(find.text('Aus dem Spiel entfernen'), findsNothing);
    await tippe(tester, 'Person melden');
    await tippe(tester, 'Bringt jemanden in Gefahr');
    await tester.enterText(find.byType(TextField).last, ' Läuft auf Gleisen ');
    await tippe(tester, 'Meldung senden');
    expect(u.gesendet.single.$2, {
      'art': 'person',
      'id': 'k2',
      'grund': 'gefahr',
      'text': 'Läuft auf Gleisen',
    });
    await tippe(tester, 'Fertig');
    await u.ende(tester);
  });

  testWidgets('a refusal of the server is shown', (tester) async {
    final u = await mitNachricht(tester);
    await tippe(tester, 'Etwas Gemeines');
    await tippe(tester, 'Nachricht melden');
    await tippe(tester, 'Etwas anderes');
    u.server.fehler = const ServerFehler('nicht_gefunden', 'Das ist weg.');
    await tippe(tester, 'Meldung senden');
    expect(find.text('Das ist weg.'), findsOneWidget);
    u.server.fehler = null;
    await u.ende(tester);
  });

  testWidgets('blocked people are listed in the settings', (tester) async {
    final u = SpielUmgebung();
    u.namen['k2'] = {'name': 'Ben', 'symbol': 'anker', 'blockiert': true};
    await u.start(tester);
    await tester.tap(find.text('Einstellungen'));
    await echt(tester);
    await tippe(tester, 'Blockierte Personen');
    await tippe(tester, 'Ben');
    expect(find.text('Niemand blockiert'), findsOneWidget);
    await u.ende(tester);
  });

  for (final (art, dunkel, text) in [
    ('hell', false, 1.0),
    ('dunkel', true, 1.0),
    ('gross', false, 2.0),
  ]) {
    testWidgets('picture $art', (tester) async {
      final gross = text > 1;
      telefon(tester, breite: gross ? 320 : 390, hoehe: gross ? 1500 : 850);
      final u = SpielUmgebung();
      await tester.pumpWidget(
        ProviderScope(
          overrides: u.ersatz,
          child: rahmen(
            dunkel: dunkel,
            text: text,
            ruhig: true,
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => zeigeMelden(context, (
                      spiel: spiel,
                      id: 'k2',
                      name: 'Ben',
                    )),
                    child: const Text('auf'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tippe(tester, 'auf');
      await tippe(tester, 'Belästigung oder Drohung');
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('bilder/melden-$art.png'),
      );
      await u.ende(tester);
    });
  }
}
