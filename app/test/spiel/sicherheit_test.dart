import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/spiel/notfall.dart';
import 'package:schnapp/spiel/spiel_seite.dart';

import '../konto/hilfe.dart' show FalscherServer;
import 'hilfe.dart';
import 'notfall_test.dart' show halten, rufe;
import 'runde_hilfe.dart';

void main() {
  /// The app is closed completely and opened again; storage of the phone and server stay.
  Future<void> neuStarten(WidgetTester tester, SpielUmgebung u) async {
    await tester.pumpWidget(const SizedBox());
    await echt(tester);
    await u.start(tester);
  }

  int bestaetigt(SpielUmgebung u) => u.server.anfragen
      .where((a) => a.startsWith('PUT /v1/konto/hinweis'))
      .length;

  Future<void> wiederNetz(WidgetTester tester, SpielUmgebung u) async {
    final vorher = u.spielserver.leitungen.length;
    u.server.netz = true;
    u.spielserver.erreichbar = true;
    for (var i = 0; i < 40 && u.spielserver.leitungen.length == vorher; i++) {
      await tester.pump(const Duration(seconds: 2));
      await echt(tester);
    }
    expect(u.spielserver.leitungen.length, greaterThan(vorher));
  }

  testWidgets('new disclaimer during a game, app restarted: button first', (
    tester,
  ) async {
    final u = rundenUmgebung();
    u.server
      ..bestaetigt = 1
      ..imSpiel = true;
    await u.imSpiel(tester, runde());
    u.server.version = 2;
    await neuStarten(tester, u);
    u.begruesse(runde());
    await echt(tester);
    expect(find.text('Verstanden'), findsNothing);
    await halten(tester, const Duration(milliseconds: 2050));
    expect(rufe(u), 1);
    // Brought back from the background
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await echt(tester);
    expect(find.byType(NotfallKnopf), findsOneWidget);
    expect(find.text('Verstanden'), findsNothing);

    u.server.imSpiel = false;
    await u.aendere(tester, {'phase': 'ende', 'runde': null});
    expect(find.text('Verstanden'), findsOneWidget);
    await tippe(tester, 'Verstanden');
    await echt(tester);
    expect(find.text('Verstanden'), findsNothing);
    expect(bestaetigt(u), 1);
    await u.ende(tester);
  });

  testWidgets('last stored as due, restarted without network: button first', (
    tester,
  ) async {
    final u = rundenUmgebung();
    u.server
      ..bestaetigt = 1
      ..imSpiel = true;
    await u.imSpiel(tester, runde());
    // FE-08: the phone last heard „due“ and cannot ask now
    u.umgebung.merker.merken(
      'konto',
      jsonEncode(FalscherServer.fertig(hinweis: true)),
    );
    u.server
      ..version = 2
      ..netz = false;
    u.spielserver.erreichbar = false;
    await u.spielserver.leitung.schliessen();
    await neuStarten(tester, u);
    expect(find.text('Verstanden'), findsNothing);
    // The own game is within reach, through the button too
    await tippe(tester, 'Dieses Handy ortet dein Team');
    expect(find.byType(SpielSeite), findsOneWidget);
    await halten(tester, const Duration(milliseconds: 2050));
    expect(find.textContaining('Ruf bei Gefahr sofort 112 an'), findsWidgets);
    await wiederNetz(tester, u);
    u.begruesse(runde());
    await echt(tester);
    expect(u.spielserver.leitung.aktionen.first['was'], 'notfall_ausloesen');
    expect(find.text('Verstanden'), findsNothing);

    u.server.imSpiel = false;
    await u.aendere(tester, {'phase': 'ende', 'runde': null});
    expect(find.text('Verstanden'), findsOneWidget);
    await tippe(tester, 'Verstanden');
    await echt(tester);
    expect(find.text('Verstanden'), findsNothing);
    expect(bestaetigt(u), 1);
    await u.ende(tester);
  });

  testWidgets('the game ended while the phone was offline: asked then', (
    tester,
  ) async {
    final u = rundenUmgebung();
    u.server
      ..bestaetigt = 1
      ..imSpiel = true;
    await u.imSpiel(tester, runde());
    u.umgebung.merker.merken(
      'konto',
      jsonEncode(FalscherServer.fertig(hinweis: true)),
    );
    u.server
      ..version = 2
      ..netz = false;
    u.spielserver.erreichbar = false;
    await u.spielserver.leitung.schliessen();
    await neuStarten(tester, u);
    expect(find.text('Verstanden'), findsNothing);
    u.server.imSpiel = false;
    await wiederNetz(tester, u);
    u.begruesse({...lobby(), 'phase': 'ende'});
    await echt(tester);
    expect(find.text('Verstanden'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('due and no running game: the disclaimer stands in front', (
    tester,
  ) async {
    final u = SpielUmgebung();
    u.server.bestaetigt = 1;
    await u.imSpiel(tester, lobby());
    u.umgebung.merker.merken(
      'konto',
      jsonEncode(FalscherServer.fertig(hinweis: true)),
    );
    u.server
      ..version = 2
      ..netz = false;
    u.spielserver.erreichbar = false;
    await neuStarten(tester, u);
    expect(find.text('Neues Spiel'), findsNothing);
    await u.ende(tester);
  });

  testWidgets(
    'one line before the game, all notes behind it and in the rules',
    (tester) async {
      final u = SpielUmgebung();
      await u.imSpiel(tester, lobby());
      const eigene = ['Gleise', 'gefährliche Orte', 'Verkehr', '112'];
      await tippe(tester, 'Handy nur im Stand. Passt auf euch auf!');
      // The text of the disclaimer comes from the server, nothing to confirm
      expect(find.text('Bleib von Privatgrundstücken weg.'), findsOneWidget);
      for (final wort in eigene) {
        expect(find.textContaining(wort), findsWidgets, reason: wort);
      }
      expect(find.text('Verstanden'), findsNothing);
      Navigator.of(tester.element(find.text('Sicher spielen'))).pop();
      await echt(tester);
      // Without network the words of the app stand there
      u.server.netz = false;
      u.umgebung.merker.merken('hinweis', null);
      await tippe(tester, 'Regeln');
      await tester.scrollUntilVisible(
        find.textContaining('Gleise'),
        400,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Bleibt von Privatgrundstücken weg.'), findsOneWidget);
      await u.ende(tester);
    },
  );
}
