import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/spiel/chat_seite.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';

Map<String, Object?> nachricht(
  String id,
  String? text, {
  String? team,
  String von = 'k2',
  int nr = 1,
  int? stand,
  String zeit = '2027-06-01T09:58:00Z',
}) => {
  'id': id,
  'team': team,
  'spieler': von,
  'nr': nr,
  'stand': stand ?? nr,
  'text': text,
  'zeit': zeit,
};

void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await schriftenLaden();
  });

  Future<void> bringt(
    WidgetTester tester,
    SpielUmgebung u,
    List<Map<String, Object?>> liste,
  ) async {
    u.spielserver.leitung.sage({'art': 'chat', 'liste': liste});
    await echt(tester);
  }

  Future<void> schreibt(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.tap(find.byTooltip('Nachricht senden'));
    await echt(tester);
  }

  testWidgets('unread messages: badge, signal, read once opened', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    expect(find.byTooltip('Chat'), findsOneWidget);
    u.motor.gefuehlt.clear();
    await bringt(tester, u, [
      nachricht('a', 'Hallo Füchse', team: 't1'),
      nachricht('b', 'Hallo alle'),
      nachricht('c', 'von mir', von: 'k1', nr: 2),
    ]);
    expect(find.byTooltip('Chat, 2 neue Nachrichten'), findsOneWidget);
    expect(u.motor.gefuehlt, [Signal.hinweis]);

    await tester.tap(find.byTooltip('Chat, 2 neue Nachrichten'));
    await echt(tester);
    // Opens with the news for the team; the other chat keeps its number
    expect(find.text('Hallo Füchse'), findsOneWidget);
    expect(find.text('Hallo alle'), findsNothing);
    expect(find.text('Dein Team'), findsOneWidget);
    await tippe(tester, 'Alle (1)');
    expect(find.text('Hallo alle'), findsOneWidget);
    expect(find.text('Hallo Füchse'), findsNothing);
    expect(find.text('Alle'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await echt(tester);
    expect(find.byTooltip('Chat'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('each chat has its own draft and says who reads it', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    await tester.tap(find.byTooltip('Chat'));
    await echt(tester);
    expect(find.text('Nur an dein Team'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'geheim');
    await tippe(tester, 'Alle');
    expect(find.text('An alle im Spiel'), findsOneWidget);
    expect(find.text('geheim'), findsNothing);
    await schreibt(tester, ' Guten Tag ');
    await tippe(tester, 'Dein Team');
    expect(find.text('geheim'), findsOneWidget);
    await tester.tap(find.byTooltip('Nachricht senden'));
    await echt(tester);
    u.spielserver.leitung.quittiere(
      u.spielserver.leitung.aktionen.firstWhere(
            (a) => a['was'] == 'chat_senden',
          )['id']
          as String,
    );
    await echt(tester);
    expect(
      [
        for (final (was, daten) in u.aktionen)
          if (was == 'chat_senden') daten,
      ],
      [
        {'an': 'alle', 'text': 'Guten Tag'},
        {'an': 'team', 'text': 'geheim'},
      ],
    );
    await u.ende(tester);
  });

  testWidgets('dead zone: waits visibly, arrives once, refusal is explained', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    await tester.tap(find.byTooltip('Chat'));
    await echt(tester);
    u.spielserver.erreichbar = false;
    await u.spielserver.leitung.schliessen();
    await echt(tester);
    await schreibt(tester, 'im Funkloch');
    expect(find.text('im Funkloch'), findsOneWidget);
    expect(find.text('Wird gesendet, sobald du Netz hast'), findsOneWidget);

    u.spielserver.erreichbar = true;
    for (var i = 0; i < 40 && u.spielserver.leitungen.length < 2; i++) {
      await tester.pump(const Duration(seconds: 2));
      await echt(tester);
    }
    u.begruesse(lobby());
    await echt(tester);
    final aktion = u.spielserver.leitung.aktionen.firstWhere(
      (a) => a['was'] == 'chat_senden',
    );
    final id = aktion['id'] as String;
    await bringt(tester, u, [
      nachricht(id, 'im Funkloch', von: 'k1', team: 't1'),
    ]);
    expect(find.text('im Funkloch'), findsOneWidget);
    u.spielserver.leitung.quittiere(id);
    await echt(tester);
    expect(find.text('im Funkloch'), findsOneWidget);

    await schreibt(tester, 'zu viel');
    u.spielserver.leitung.quittiere(
      u.spielserver.leitung.aktionen.last['id'] as String,
      fehler: 'chat_voll',
    );
    await echt(tester);
    expect(find.textContaining('Nicht gesendet.'), findsOneWidget);
    await tippe(tester, 'Verwerfen');
    expect(find.text('zu viel'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('removed text disappears, links are plain, length is limited', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    await tester.tap(find.byTooltip('Chat'));
    await echt(tester);
    await bringt(tester, u, [
      nachricht('a', 'https://boese.example', team: 't1'),
    ]);
    final link = tester.widget<Text>(find.text('https://boese.example'));
    expect(link.textSpan, isNull);
    await bringt(tester, u, [nachricht('a', null, team: 't1', stand: 2)]);
    expect(find.text('https://boese.example'), findsNothing);
    expect(find.text('Nachricht entfernt'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'x' * 600);
    await tester.pump();
    final feld = tester.widget<TextField>(find.byType(TextField));
    expect(feld.controller!.text.length, 500);
    expect(find.text('Nur an dein Team · noch 0 Zeichen'), findsOneWidget);
    expect(feld.inputFormatters, contains(isA<TextInputFormatter>()));
    await u.ende(tester);
  });

  for (final (art, dunkel, text) in [
    ('hell', false, 1.0),
    ('dunkel', true, 1.0),
    ('gross', false, 2.0),
  ]) {
    testWidgets('picture $art', (tester) async {
      final gross = text > 1;
      telefon(tester, breite: gross ? 320 : 390, hoehe: gross ? 1900 : 1000);
      final u = SpielUmgebung();
      await tester.pumpWidget(
        ProviderScope(
          overrides: u.ersatz,
          child: rahmen(
            dunkel: dunkel,
            text: text,
            ruhig: true,
            const ChatSeite(spiel),
          ),
        ),
      );
      await echt(tester);
      u.begruesse(lobby());
      await bringt(tester, u, [
        nachricht('a', 'Sind alle da?'),
        nachricht('b', 'Ja, wir stehen am Brunnen.', von: 'k1', nr: 2),
        nachricht('c', null, nr: 3),
        nachricht(
          'd',
          'Donaudampfschifffahrtsgesellschaftskapitänsmützenabzeichen '
              'https://beispiel.example/ein/sehr/langer/pfad/ohne/ende/${'x' * 60} ${'und noch ein Satz. ' * 8}',
          nr: 4,
          zeit: '2027-06-02T08:00:00Z',
        ),
      ]);
      await schreibt(tester, 'Bis gleich!');
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('bilder/chat-$art.png'),
      );
      await u.ende(tester);
    });
  }
}
