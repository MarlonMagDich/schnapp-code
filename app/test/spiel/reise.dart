import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/app.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/einstellungen/einstellungen_seite.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/karte/gebiet_seite.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/push_anmeldung.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/mitteilung/buch.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/spiel/fluch_teile.dart';

import '../gestaltung/hilfe.dart';
import '../karte/hilfe.dart';
import '../konto/hilfe.dart';
import '../prototyp/falsches_geraet.dart';
import 'fragen_hilfe.dart';
import 'hilfe.dart';

class _Angemeldet extends FalscheAnmeldung {
  new(this._token) : super(angemeldet: true);

  final String _token;

  @override
  Future<String> token({bool erneuern = false}) async => _token;
}

/// The whole app, signed in with [token], against the real server of the journey.
Widget reiseApp({
  required String token,
  required Speicher speicher,
  required Lautsprecher lautsprecher,
  required FalschesGeraet geraet,
  FalscheKarte? karte,
}) => ProviderScope(
  overrides: [
    anmeldungProvider.overrideWithValue(_Angemeldet(token)),
    merkerProvider.overrideWithValue(
      FluechtigerMerker({'einfuehrung_gesehen': 'ja'}),
    ),
    speicherProvider.overrideWithValue(speicher),
    motorProvider.overrideWithValue(StillerMotor()),
    mitteilungsAusgabeProvider.overrideWithValue(FalscheAusgabe()),
    mitteilungsBuchProvider.overrideWithValue(
      MitteilungsBuch(FluechtigeBuchAblage()),
    ),
    lautsprecherProvider.overrideWithValue(lautsprecher),
    versionProvider.overrideWith((_) async => '1.2.3 (45)'),
    pushProvider.overrideWithValue(
      PushAnmeldung(
        dienst: StillerPush(),
        token: ({erneuern = false}) async => 't',
        anfrage: (_, _, _, _) async => 204,
      ),
    ),
    kartenFlaecheProvider.overrideWithValue((karte ?? FalscheKarte()).bauen),
    geraetProvider.overrideWithValue(geraet),
  ],
  child: const SchnappApp(),
);

/// One of the two phones of `code/server/tests/reise.py`, which starts it: the whole app against a real
/// server, from the invitation to the start and to the end of the game.
void reise(String rolle) {
  final u = Platform.environment;

  testWidgets('journey of the $rolle', (tester) async {
    HttpOverrides.global = null; // a real connection
    final ordner = Directory(u['REISE_ORDNER']!);
    final speicher = Speicher(NativeDatabase.memory());
    final lautsprecher = HorchenderLautsprecher();
    telefon(tester);

    var geduld = const Duration(seconds: 90);
    Future<void> bis(String was, bool Function() fertig) async {
      final uhr = Stopwatch()..start();
      while (!fertig()) {
        // Long enough for the other phone to be compiled
        if (uhr.elapsed > geduld) {
          final texte = tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data)
              .join(' | ');
          fail('$rolle waits for: $was. On the page: $texte');
        }
        await echt(tester);
      }
    }

    Future<void> seite(String text) =>
        bis(text, () => find.text(text).evaluate().isNotEmpty);
    // Renamed, so nobody reads half a file
    void melde(String name, [String text = '']) => (File(
      '${ordner.path}/$name.neu',
    )..writeAsStringSync(text)).renameSync('${ordner.path}/$name');

    Future<String> warte(String name) async {
      final datei = File('${ordner.path}/$name');
      await bis('file $name', datei.existsSync);
      return datei.readAsStringSync();
    }

    Future<void> gruende(String team, String farbe) async {
      await seite('Neues Team');
      await tippe(tester, 'Neues Team');
      await tester.enterText(find.byType(TextField), team);
      await tippe(tester, farbe);
      await tippe(tester, 'Team anlegen');
      await seite(team);
    }

    final host = rolle == 'host';
    if (!host) {
      // The app is closed and the link opens it
      final link = Uri.parse(await warte('link'));
      tester.platformDispatcher.defaultRouteNameTestValue = link.path;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    }
    final geraet = FalschesGeraet(ordner);
    await tester.pumpWidget(
      reiseApp(
        token: u['REISE_TOKEN_${rolle.toUpperCase()}']!,
        speicher: speicher,
        lautsprecher: lautsprecher,
        geraet: geraet,
      ),
    );

    if (host) {
      await seite('Neues Spiel');
      await tippe(tester, 'Neues Spiel');
      await tippe(tester, 'Gebiet wählen');
      final gebiet = find.byType(GebietSeite);
      final eingabe = (jsonDecode(u['REISE_GEBIET']!) as Map)
          .cast<String, Object?>();
      final dienst = ProviderScope.containerOf(tester.element(gebiet))
          .read(kartenDienstProvider);
      final geprueft = await tester.runAsync(() => dienst.pruefen(eingabe));
      tester.widget<GebietSeite>(gebiet).onFertig((
        eingabe: eingabe,
        gebiet: geprueft!,
      ));
      await echt(tester);
      // With a ride; the test game alone plays „Sofort“
      await tippe(tester, 'Regeln');
      await tippe(tester, 'Sucher absetzen');
      await tippe(tester, 'Regeln übernehmen');
      await tippe(tester, 'Freunde einladen');
      await seite('Link teilen');
      await tippe(tester, 'Link teilen');
      final text = (ProviderScope.containerOf(
        tester.element(find.text('Teams')),
      ).read(geraetProvider) as FalschesGeraet).texte.single;
      await gruende('Füchse', 'Team Rot, Kreis');
      await tippe(tester, 'Ich bin bereit');
      melde('link', text.split(' ').last);
      // The guest turns up live, with name and team
      await seite('Dachse');
      await bis(
        'guest ready',
        () => find.textContaining('Bereit').evaluate().length >= 2,
      );
      expect(find.text('Ben'), findsOneWidget);
      await tippe(tester, 'Spiel starten');
    } else {
      await seite('Bevor es losgeht');
      melde('hinweis_gezeigt');
      await warte('draussen');
      await tippe(tester, 'Verstanden');
      await seite('Mia lädt dich ein');
      await tippe(tester, 'Mitspielen');
      await seite('Füchse');
      await gruende('Dachse', 'Team Blau, Quadrat');
      // The host starts at once
      await tippe(tester, 'Ich bin bereit');
    }
    await bis(
      'the running game',
      () => find.text('Gemeinsam unterwegs').evaluate().isNotEmpty,
    );
    await bis('all signals', () => lautsprecher.gehoert.length >= 4);
    melde(
      '${rolle}_gestartet',
      jsonEncode([for (final s in lautsprecher.gehoert) s.name]),
    );

    // Both teams are located; the hiders set their zone and see how far the seekers are
    await warte('orten');
    await bis('location', () => geraet.ortet);
    final versteckt = find.text('Hier absetzen').evaluate().isNotEmpty;
    // Riding along: both sides look at the map and the rules
    expect(find.byType(KartenAnsicht), findsOneWidget);
    await tippe(tester, 'Regeln');
    await seite('Sucher absetzen');
    await tester.tap(find.byType(BackButton));
    await echt(tester);
    await seite('Gemeinsam unterwegs');
    melde('${rolle}_fahrt', versteckt ? 'versteckt' : 'sucht');
    await warte('absetzen');
    if (versteckt) {
      geraet.ort = (47.66, 9.17);
      await tippe(tester, 'Hier absetzen');
      await seite('Sucher hier absetzen?');
      await tippe(tester, 'Ja, absetzen');
      await seite('Zeit zum Verstecken');
    } else {
      await bis(
        'the drop',
        () => find.textContaining('versteckt sich noch').evaluate().isNotEmpty,
      );
    }
    geraet.punkt(DateTime.now().toUtc(), breite: versteckt ? 47.66 : 47.665);
    if (versteckt) {
      await seite('Hier verstecken');
      await tippe(tester, 'Hier verstecken');
      await seite('Zone hierher verlegen');
      await bis(
        'distance of the seekers',
        () => find.textContaining('Sucher: 5').evaluate().isNotEmpty,
      );
    }
    melde('${rolle}_geortet', versteckt ? 'versteckt' : 'sucht');

    // The search begins: a question answered early, then a photo
    await warte('fragen');
    geraet.punkt(
      DateTime.now().toUtc().add(const Duration(minutes: 2)),
      breite: versteckt ? 47.66 : 47.665,
    );
    if (versteckt) {
      await seite('Jetzt senden');
      expect(find.text('Eure Antwort: „Nein“'), findsOneWidget);
      await warte('frage_laeuft');
      await tippe(tester, 'Jetzt senden');
      await seite('Foto aufnehmen');
      geraet.foto = File('${ordner.path}/bild.png')..writeAsBytesSync(winzig);
      await tippe(tester, 'Foto aufnehmen');
      await tippe(tester, 'Foto senden');
      await seite('Foto ist da');
      // Draw, keep a curse and play it; the proof comes back
      await warte('reichweite_da');
      final ziehen = find.textContaining('Karten ansehen');
      await bis('the drawn cards', () => ziehen.evaluate().isNotEmpty);
      await tester.tap(ziehen);
      await seite('Neue Karten');
      await tester.pump(const Duration(seconds: 2));
      await tippe(tester, 'Touristenfluch');
      await tippe(tester, '1 Karte behalten');
      await bis(
        'the next draw',
        () => find.text('Keine behalten').evaluate().isNotEmpty,
      );
      await tester.tap(find.byType(BackButton));
      await echt(tester);
      await seite('Eure Karten');
      await tippe(tester, 'Touristenfluch');
      await tippe(tester, 'Ausspielen');
      await seite('Beweisfotos');
    } else {
      geraet.ort = (47.665, 9.17);
      // Shorter than the hider's: the one who asks reports first what is missing
      geduld = const Duration(seconds: 45);
      await seite('Frage stellen');
      await bis(
        'the running clock',
        () =>
            tester
                .widget<Knopf>(find.widgetWithText(Knopf, 'Frage stellen'))
                .onPressed !=
            null,
      );
      await tippe(tester, 'Frage stellen');
      await seite('Radar 100 m fragen');
      await tippe(tester, '250 m');
      await tippe(tester, 'Radar 250 m fragen');
      await seite('Eure Frage läuft');
      melde('frage_laeuft');
      await seite('Nein');
      await bis(
        'the area on the map',
        () => find.textContaining('Noch möglich').evaluate().isNotEmpty,
      );
      await tippe(tester, 'Frage stellen');
      await seite('Radar 100 m fragen');
      await tippe(tester, 'Foto');
      await tippe(tester, 'Foto Himmel fragen');
      await seite('Foto ist da');
      await bis(
        'the photo',
        () => find
            .bySemanticsLabel(RegExp('Foto: Der Himmel'))
            .evaluate()
            .isNotEmpty,
      );
      await tippe(tester, 'Frage stellen');
      await seite('Radar 100 m fragen');
      await tippe(tester, 'Reichweite');
      await tippe(tester, 'Reichweite fragen');
      await seite('Auf der Karte');
      melde('reichweite_da');
      await seite('Touristenfluch');
      await bis('the end of the curse moment', () {
        return find.byType(FluchBild).evaluate().isEmpty;
      });
      geraet.foto = File('${ordner.path}/beweis.png')..writeAsBytesSync(winzig);
      await tippe(tester, 'Foto aufnehmen');
      await tippe(tester, 'Foto senden');
      await bis(
        'the end of the curse',
        () => find.text('Touristenfluch').evaluate().isEmpty,
      );
    }
    geduld = const Duration(seconds: 90);
    // Both sides agree on the find; the result comes from the server
    if (versteckt) {
      await seite('Ja, sie haben uns');
      await tippe(tester, 'Ja, sie haben uns');
    } else {
      await seite('Gefunden!');
      await tippe(tester, 'Gefunden!');
      await tippe(tester, 'Ja, wir haben sie');
    }
    await bis(
      'the result of the round',
      () => find.textContaining('war versteckt').evaluate().isNotEmpty,
    );
    await seite('Stand bisher');
    expect(find.text('3 Fragen gestellt'), findsOneWidget);
    expect(find.text('Touristenfluch'), findsOneWidget);
    // What stands on the page; `reise.py` compares it with the result of the server
    melde(
      '${rolle}_ergebnis',
      jsonEncode([
        for (final text in tester.widgetList<Text>(find.byType(Text)))
          ?text.data,
      ]),
    );
    melde('${rolle}_gefragt');

    // The app stays open; meanwhile the disclaimer gets a new version, which must not stand in front
    await warte('neue_fassung');
    await echt(tester);
    expect(find.text('Verstanden'), findsNothing);
    melde('${rolle}_geprueft');
    if (host) {
      await warte('gast_geprueft'); // once the game is over it does appear
      await tippe(tester, 'Spiel für alle beenden');
      await tippe(tester, 'Beenden');
    }
    await seite('Verstanden');
    expect(geraet.ortet, isFalse);
    await tippe(tester, 'Verstanden');
    for (var i = 0; i < 3; i++) {
      await echt(tester);
      expect(find.text('Verstanden'), findsNothing);
    }
    melde('${rolle}_fertig');

    await tester.pumpWidget(const SizedBox());
    await echt(tester);
    await tester.runAsync(speicher.close);
    await tester.pump(const Duration(seconds: 61));
  }, skip: u['REISE_ORDNER'] == null);
}
