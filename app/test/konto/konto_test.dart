import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/app.dart';
import 'package:schnapp/app/darstellung.dart';
import 'package:schnapp/app/wege.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/profil_symbole.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/speicher.dart';

import '../gestaltung/hilfe.dart';
import '../live/falscher_server.dart' as live;
import 'hilfe.dart';

void main() {
  Future<void> start(WidgetTester tester, Umgebung u) async {
    telefon(tester);
    await tester.pumpWidget(
      ProviderScope(overrides: u.ersatz, child: const SchnappApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tippe(WidgetTester tester, String text) async {
    final ziel = find.text(text).last;
    await tester.ensureVisible(ziel);
    await tester.pumpAndSettle();
    await tester.tap(ziel);
    await tester.pumpAndSettle();
  }

  testWidgets('new account: age, sign-in, disclaimer, profile, introduction', (
    tester,
  ) async {
    final u = Umgebung();
    await start(tester, u);
    await tippe(tester, 'Neu anfangen');
    expect(u.server.anfragen, isEmpty);
    await tippe(tester, '16 oder älter');
    expect(u.anmeldung.angemeldet, isFalse, reason: 'age before the account');
    await tester.enterText(find.byType(TextField).first, ' mia@example.org ');
    await tester.enterText(find.byType(TextField).last, 'geheim123');
    await tippe(tester, 'Konto erstellen');
    expect(u.anmeldung.getan, ['neu mia@example.org geheim123']);
    expect(u.server.anfragen.first, 'POST /v1/konto');

    expect(find.text('Bevor es losgeht'), findsOneWidget);
    expect(find.text('Überspringen'), findsNothing);
    expect(find.byType(BackButton), findsNothing);
    await tippe(tester, 'Verstanden');

    await tippe(tester, 'Weiter');
    expect(find.text('Trag einen Namen ein.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Mia');
    await tester.tap(find.byIcon(Icons.anchor));
    await tippe(tester, 'Weiter');
    expect(u.server.konto, containsPair('symbol', 'anker'));

    var seiten = 1;
    while (find.text('Weiter').evaluate().isNotEmpty) {
      await tippe(tester, 'Weiter');
      seiten++;
    }
    expect(seiten, lessThanOrEqualTo(5));
    await tippe(tester, 'Los geht’s');
    expect(find.text('Einstellungen'), findsOneWidget);
  });

  testWidgets('younger than 16: friendly end, nothing stored', (tester) async {
    final u = Umgebung();
    await start(tester, u);
    await tippe(tester, 'Neu anfangen');
    await tippe(tester, 'Unter 16');
    expect(find.text('Bis bald!'), findsOneWidget);
    expect(u.server.anfragen, isEmpty);
    expect(u.anmeldung.getan, isEmpty);
    expect(u.merker.werte, isEmpty);
    await tippe(tester, 'Zum Anfang');
    expect(find.text('Neu anfangen'), findsOneWidget);
  });

  testWidgets('signed in first, then younger than 16: the sign-in goes', (
    tester,
  ) async {
    final u = Umgebung();
    await start(tester, u);
    await tippe(tester, 'Ich habe schon ein Konto');
    await tippe(tester, 'Weiter mit Google');
    expect(find.text('Wie alt bist du?'), findsOneWidget);
    u.server.netz = false;
    await tippe(tester, 'Unter 16');
    expect(find.textContaining('noch nicht gelöscht'), findsOneWidget);
    u.server.netz = true;
    await tippe(tester, 'Noch einmal versuchen');
    expect(u.server.anfragen.last, 'DELETE /v1/konto?laeuft=true');
    expect(u.anmeldung.angemeldet, isFalse);
    expect(find.textContaining('nichts über dich gespeichert'), findsOneWidget);
  });

  testWidgets('younger than 16, deletion not finished: nothing is claimed', (
    tester,
  ) async {
    final u = Umgebung();
    u.server.loeschenOffen = true;
    await start(tester, u);
    await tippe(tester, 'Ich habe schon ein Konto');
    await tippe(tester, 'Weiter mit Google');
    await tippe(tester, 'Unter 16');
    expect(find.textContaining('noch nicht ganz gelöscht'), findsOneWidget);
    expect(find.textContaining('nichts über dich gespeichert'), findsNothing);
    expect(u.anmeldung.angemeldet, isFalse);
    await tippe(tester, 'Zum Anfang');
    expect(find.text('Neu anfangen'), findsOneWidget);
  });

  testWidgets('Apple only on iPhones', (tester) async {
    for (final (system, da) in [
      (TargetPlatform.iOS, findsOneWidget),
      (TargetPlatform.android, findsNothing),
    ]) {
      debugDefaultTargetPlatformOverride = system;
      await start(tester, Umgebung());
      await tippe(tester, 'Ich habe schon ein Konto');
      expect(find.text('Weiter mit Apple'), da);
      await tester.pumpWidget(const SizedBox());
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('sign-in errors in German, password reset', (tester) async {
    final u = Umgebung();
    await start(tester, u);
    await tippe(tester, 'Ich habe schon ein Konto');
    for (final (fehler, text) in [
      (AnmeldeFehler.falsch, 'stimmt nicht'),
      (AnmeldeFehler.zuOft, 'Zu viele Versuche'),
      (AnmeldeFehler.keinNetz, 'Keine Verbindung'),
    ]) {
      u.anmeldung.fehler = fehler;
      await tippe(tester, 'Anmelden');
      expect(find.textContaining(text), findsOneWidget);
    }
    u.anmeldung.fehler = AnmeldeFehler.abgebrochen;
    await tippe(tester, 'Weiter mit Google');
    expect(find.byIcon(Icons.error_outline), findsNothing);
    u.anmeldung.fehler = null;
    await tester.enterText(find.byType(TextField).first, 'mia@example.org');
    await tippe(tester, 'Passwort vergessen?');
    expect(u.anmeldung.getan, ['vergessen mia@example.org']);
    expect(find.textContaining('Spam-Ordner'), findsOneWidget);
  });

  test('Firebase codes of both systems', () {
    expect(anmeldeFehler('invalid-credential'), AnmeldeFehler.falsch);
    expect(anmeldeFehler('INVALID_LOGIN_CREDENTIALS'), AnmeldeFehler.falsch);
    expect(anmeldeFehler('web-context-canceled'), AnmeldeFehler.abgebrochen);
    expect(anmeldeFehler('something-new'), AnmeldeFehler.unbekannt);
  });

  test('no way past the disclaimer', () {
    for (final ort in ['/', '/einstellungen', '/spiel/abc', '/einfuehrung']) {
      expect(umleitung(Schritt.hinweis, ort), '/hinweis', reason: ort);
    }
    expect(umleitung(Schritt.hinweis, '/hinweis'), isNull);
    expect(umleitung(Schritt.bereit, '/spiel/abc'), isNull);
    expect(umleitung(Schritt.bereit, '/hinweis'), '/');
    expect(umleitung(Schritt.abgemeldet, '/spiel/abc'), '/willkommen');
  });

  testWidgets('new version of the disclaimer is asked once', (tester) async {
    final u = fertigeUmgebung();
    u.server
      ..konto = FalscherServer.fertig(hinweis: true)
      ..version = 2;
    await start(tester, u);
    expect(find.text('Bevor es losgeht'), findsOneWidget);
    // Raised once more while the page is open
    u.server.version = 3;
    await tippe(tester, 'Verstanden');
    expect(find.text('Neue Fassung.'), findsOneWidget);
    await tippe(tester, 'Verstanden');
    expect(find.text('Einstellungen'), findsOneWidget);
  });

  Future<void> pause(WidgetTester tester) async {
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
  }

  int bestaetigungen(Umgebung u) =>
      u.server.anfragen.where((a) => a == 'PUT /v1/konto/hinweis').length;

  testWidgets(
    'a new version leaves the running game alone and is asked once after it',
    (tester) async {
      final u = fertigeUmgebung();
      u.server
        ..bestaetigt = 1
        ..imSpiel = true;
      await start(tester, u);
      // Stands for the view of the game with its emergency button (BA-10, BA-17)
      await tippe(tester, 'Einstellungen');
      final spiel = find.text('Lautstärke');
      expect(spiel, findsOneWidget);

      u.server.version = 2;
      await pause(tester);
      await pause(tester);
      expect(spiel, findsOneWidget);
      expect(find.text('Verstanden'), findsNothing);

      // Without network neither, whatever has happened meanwhile
      u.server
        ..imSpiel = false
        ..netz = false;
      await pause(tester);
      expect(spiel, findsOneWidget);

      u.server.netz = true;
      await pause(tester);
      expect(find.text('Verstanden'), findsOneWidget);
      await tippe(tester, 'Verstanden');
      expect(find.text('Einstellungen'), findsOneWidget);
      await pause(tester);
      expect(find.text('Verstanden'), findsNothing);
      expect(bestaetigungen(u), 1);
    },
  );

  testWidgets('the game ends while the app stays open: asked once', (
    tester,
  ) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final spielserver = live.FalscherServer();
    final speicher = Speicher(NativeDatabase.memory());
    final u = fertigeUmgebung()..echterSpeicher = speicher;
    u.server
      ..bestaetigt = 1
      ..imSpiel = true;
    telefon(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...u.ersatz,
          leitungProvider.overrideWithValue(spielserver.oeffnen),
        ],
        child: const SchnappApp(),
      ),
    );
    await tester.pumpAndSettle();

    /// Database and connection run in real time.
    Future<void> echt() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    int fragen() =>
        u.server.anfragen.where((a) => a.startsWith('GET /v1/konto')).length;
    void phase(String wert) => spielserver.leitung.sage({
      'art': 'sicht',
      'voll': false,
      'felder': {'phase': wert},
    });

    // Stands for the view of the game (BA-10), which keeps the connection open
    final spiel = ProviderScope.containerOf(
      tester.element(find.text('Einstellungen')),
    ).listen(liveProvider('g1'), (_, _) {});
    await echt();
    spielserver.leitung.begruesse();
    await echt();
    expect(spiel.read().stand.value.netz, Netz.verbunden);
    final vorher = fragen();

    // New version during the game; the next round is not the end
    u.server.version = 2;
    phase('wechsel');
    await echt();
    phase('verstecken');
    await echt();
    expect(find.text('Verstanden'), findsNothing);
    expect(fragen(), vorher);

    // Only the message of the server that the game is over, nothing else
    u.server.imSpiel = false;
    phase('ende');
    await echt();
    expect(find.text('Verstanden'), findsOneWidget);
    await tippe(tester, 'Verstanden');
    expect(find.text('Einstellungen'), findsOneWidget);
    phase('ende');
    await echt();
    expect(find.text('Verstanden'), findsNothing);
    expect(bestaetigungen(u), 1);

    spiel.close();
    await echt();
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(speicher.close);
    await tester.pump(const Duration(seconds: 61));
  });

  testWidgets('app started again in a running game: not asked', (tester) async {
    final u = fertigeUmgebung(
      gemerkt: {'konto': jsonEncode(FalscherServer.fertig())},
    );
    u.server
      ..bestaetigt = 1
      ..version = 2
      ..imSpiel = true;
    await start(tester, u);
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(find.text('Verstanden'), findsNothing);
  });

  testWidgets('the game starts while the new version is shown: way is free', (
    tester,
  ) async {
    final u = fertigeUmgebung();
    u.server
      ..bestaetigt = 1
      ..version = 2;
    await start(tester, u);
    expect(find.text('Verstanden'), findsOneWidget);
    u.server.imSpiel = true;
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('Verstanden'), findsNothing);
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(bestaetigungen(u), 0);
  });

  testWidgets('an answer overtaken by a newer one shows no disclaimer', (
    tester,
  ) async {
    final u = fertigeUmgebung();
    await start(tester, u);
    final antworten = <Completer<Object?>>[];
    u.server.weiteres = (methode, pfad, _) {
      if (methode != 'GET' || pfad != '/v1/konto') return null;
      antworten.add(Completer<Object?>());
      return antworten.last.future;
    };
    final leitung = ProviderScope.containerOf(
      tester.element(find.text('Einstellungen')),
    ).read(kontoProvider.notifier);
    final alt = leitung.hinweisPruefen();
    final neu = leitung.hinweisPruefen();
    await tester.pump();
    expect(antworten, hasLength(2));
    // Asked after the game had started: not due, as the app already believes
    antworten[1].complete(FalscherServer.fertig());
    await neu;
    antworten[0].complete(FalscherServer.fertig(hinweis: true));
    await alt;
    await tester.pumpAndSettle();
    expect(find.text('Verstanden'), findsNothing);
    expect(find.text('Einstellungen'), findsOneWidget);
  });

  testWidgets('without network the known account opens the app', (
    tester,
  ) async {
    final u = fertigeUmgebung(
      gemerkt: {'konto': jsonEncode(FalscherServer.fertig())},
    );
    u.server.netz = false;
    await start(tester, u);
    expect(find.text('Einstellungen'), findsOneWidget);
  });

  testWidgets('without network and unknown: says so, then goes on', (
    tester,
  ) async {
    final u = fertigeUmgebung()..server.netz = false;
    await start(tester, u);
    expect(find.text('Kein Netz'), findsOneWidget);
    u.server.netz = true;
    await tippe(tester, 'Noch einmal versuchen');
    expect(find.text('Einstellungen'), findsOneWidget);
  });

  testWidgets('revoked sign-in: out, with the reason', (tester) async {
    final u = fertigeUmgebung(
      gemerkt: {'konto': jsonEncode(FalscherServer.fertig())},
    );
    u.server.fehler = const ServerFehler('anmeldung_ungueltig', 'Abgelaufen.');
    await start(tester, u);
    expect(find.text('Abgelaufen.'), findsOneWidget);
    expect(
      // The start page also asks for the own games
      u.server.anfragen.where((a) => a.startsWith('GET /v1/konto')),
      ['GET /v1/konto', 'GET /v1/konto frisch'],
    );
    expect(u.merker.werte, isNot(contains('konto')));
    expect(u.speicher.leer, isTrue);
  });

  testWidgets('settings are kept', (tester) async {
    final u = fertigeUmgebung();
    await start(tester, u);
    await tippe(tester, 'Einstellungen');
    await tippe(tester, 'Dunkel');
    await tippe(tester, 'Vibration');
    await tippe(tester, 'Ton auch im Versteck');
    await tippe(tester, 'Weniger Bewegung');
    await tester.ensureVisible(find.byType(Slider));
    await tester.tapAt(
      tester.getTopLeft(find.byType(Slider)) + const Offset(20, 28),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('1.2.3 (45)'));

    // As after a new start
    final raum = ProviderContainer(overrides: u.ersatz);
    addTearDown(raum.dispose);
    final signal = raum.read(signalEinstellungProvider);
    expect(
      (signal.ton, signal.vibration, signal.tonImVersteck),
      (true, false, true),
    );
    expect(signal.lautstaerke, lessThan(0.2));
    final bild = raum.read(darstellungProvider);
    expect((bild.modus, bild.wenigerBewegung), (ThemeMode.dark, true));
  });

  testWidgets('introduction and disclaimer open again', (tester) async {
    await start(tester, fertigeUmgebung());
    await tippe(tester, 'Einstellungen');
    await tippe(tester, 'So geht Schnapp');
    expect(find.text('Ein Team versteckt sich'), findsOneWidget);
    await tippe(tester, 'Überspringen');
    await tippe(tester, 'Bevor es losgeht');
    expect(find.text('Verstanden'), findsNothing);
    expect(find.textContaining('Privatgrundstücken'), findsOneWidget);
    await tippe(tester, 'Zurück');
    for (final seite in ['Hilfe', 'Kontakt', 'Datenschutz', 'Impressum']) {
      await tippe(tester, seite);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('own ways: chosen games only, also on the phone', (tester) async {
    final u = fertigeUmgebung();
    Map<String, Object?> spiel(String id, String? name, {bool frei = true}) => {
      'id': id,
      'name': name,
      'beginn': '2026-12-01T10:00:00+00:00',
      'orte': 12,
      'loeschbar': frei,
    };
    u.server.spiele = [
      spiel('a', 'Köln'),
      spiel('b', null),
      spiel('c', 'Heute', frei: false),
    ];
    await start(tester, u);
    await tippe(tester, 'Einstellungen');
    await tippe(tester, 'Eigene Wege löschen');
    expect(find.text('1. Dezember 2026, 12 Orte'), findsNWidgets(2));
    await tippe(tester, 'Spiel ohne Namen');
    await tippe(tester, 'Heute');
    await tippe(tester, 'Wege aus 1 Spiel löschen');
    await tippe(tester, 'Abbrechen');
    expect(u.server.spiele, hasLength(3));
    await tippe(tester, 'Wege aus 1 Spiel löschen');
    await tippe(tester, 'Endgültig löschen');
    expect([for (final s in u.server.spiele) s['id']], ['b', 'c']);
    expect(u.speicher.vergessene, ['a']);
    expect(find.text('Deine Wege sind gelöscht.'), findsOneWidget);
  });

  testWidgets('deleting the account needs a new sign-in', (tester) async {
    final u = fertigeUmgebung();
    await start(tester, u);
    await tippe(tester, 'Einstellungen');
    await tippe(tester, 'Konto löschen');
    u.anmeldung.fehler = AnmeldeFehler.falsch;
    await tippe(tester, 'Konto endgültig löschen');
    await tippe(tester, 'Konto löschen');
    expect(find.textContaining('stimmt nicht'), findsOneWidget);
    expect(u.server.konto, isNotNull);
    u.anmeldung.fehler = null;
    await tester.enterText(find.byType(TextField), 'geheim123');
    await tippe(tester, 'Konto endgültig löschen');
    await tester.tap(find.text('Konto löschen').last);
    await tester.pump(const Duration(seconds: 1));
    // Ending the push subscription completes outside the simulated time
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(u.anmeldung.getan, ['nochmal email geheim123']);
    expect(u.server.anfragen.last, 'DELETE /v1/konto?laeuft=true frisch');
    expect(find.text('Dein Konto ist gelöscht.'), findsOneWidget);
    expect(u.anmeldung.angemeldet, isFalse);
    expect((u.push.abgemeldet, u.speicher.leer), (true, true));
    expect(u.merker.werte, isNot(contains('konto')));
  });

  testWidgets('deleting the account, not finished: says so', (tester) async {
    final u = fertigeUmgebung();
    u.server.loeschenOffen = true;
    await start(tester, u);
    await tippe(tester, 'Einstellungen');
    await tippe(tester, 'Konto löschen');
    await tester.enterText(find.byType(TextField), 'geheim123');
    await tippe(tester, 'Konto endgültig löschen');
    await tester.tap(find.text('Konto löschen').last);
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
    expect(find.textContaining('Dein Konto wird gelöscht.'), findsOneWidget);
    expect(find.text('Dein Konto ist gelöscht.'), findsNothing);
    expect(u.anmeldung.angemeldet, isFalse);
  });

  test('the server knows the same symbols', () {
    final text = File('../server/src/schnapp/konto.py')
        .readAsStringSync()
        .split('Symbol = Literal[')[1]
        .split(']')[0];
    expect(
      RegExp('"([a-z]+)"').allMatches(text).map((m) => m[1]),
      profilSymbole.keys,
    );
  });
}
