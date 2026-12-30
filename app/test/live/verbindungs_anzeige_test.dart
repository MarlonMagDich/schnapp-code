import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/l10n/texte_de.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';

import '../gestaltung/hilfe.dart';
import 'falscher_server.dart';

void main() {
  test('every action a person waits for has a name', () {
    final t = TexteDe();
    for (final art in AktionArt.values) {
      if (art == AktionArt.unbekannt || art == AktionArt.standort) continue;
      expect(t.aktionName(art.code), isNot('Aktion'), reason: art.code);
    }
  });

  testWidgets('nothing while everything works', (tester) async {
    await tester.pumpWidget(
      rahmen(
        VerbindungsAnzeige(
          stand: const LiveStand(netz: Netz.verbunden),
          nachzuegler: const [],
          gelesen: (_) {},
        ),
      ),
    );
    expect(tester.getSize(find.byType(VerbindungsAnzeige)).height, 0);
  });

  testWidgets('the reason of the server when the connection is over', (
    tester,
  ) async {
    await tester.pumpWidget(
      rahmen(
        VerbindungsAnzeige(
          stand: const LiveStand(
            netz: Netz.beendet,
            ende: FehlerCode.nichtDabei,
            meldung: 'Du bist in diesem Spiel nicht dabei.',
          ),
          nachzuegler: const [],
          gelesen: (_) {},
        ),
      ),
    );
    expect(find.text('Keine Verbindung zum Spiel'), findsOneWidget);
    expect(find.text('Du bist in diesem Spiel nicht dabei.'), findsOneWidget);
  });

  testWidgets('dead zone, delivered later, refused, read', (tester) async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final server = FalscherServer()..erreichbar = false;
    final behaelter = ProviderContainer(
      overrides: [
        speicherProvider.overrideWithValue(Speicher(NativeDatabase.memory())),
        tokenProvider.overrideWithValue(({erneuern = false}) async => 't'),
        leitungProvider.overrideWithValue(server.oeffnen),
      ],
    );

    /// Database and connection run in real time.
    Future<void> bis(bool Function() bedingung) async {
      for (var i = 0; !bedingung(); i++) {
        if (i > 400) fail('waited too long');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: behaelter,
        child: rahmen(const SpielVerbindung('g1')),
      ),
    );
    await bis(() => find.text('Kein Netz').evaluate().isNotEmpty);
    final live = behaelter.read(liveProvider('g1'));
    await tester.runAsync(() => live.tun(AktionArt.fundMelden));
    await bis(() => find.text('Fund melden').evaluate().isNotEmpty);
    expect(find.text('Wird nachgereicht'), findsOneWidget);

    server.erreichbar = true;
    live.jetztVersuchen();
    await bis(
      () => server.leitungen.isNotEmpty && server.leitung.bekommen.isNotEmpty,
    );
    server.leitung.begruesse();
    await bis(() => server.leitung.aktionen.isNotEmpty);
    await bis(() => find.text('Kein Netz').evaluate().isEmpty);
    server.leitung.quittiere(
      server.leitung.aktionen.single['id'] as String,
      fehler: 'fund_zu_spaet',
    );
    await bis(
      () => find.text('„Fund melden“ hat nicht geklappt').evaluate().isNotEmpty,
    );
    expect(find.text('Text zu fund_zu_spaet'), findsOneWidget);
    await tester.tap(find.text('Verstanden'));
    await bis(() => find.text('Verstanden').evaluate().isEmpty);

    await tester.pumpWidget(rahmen(const SizedBox()));
    behaelter.dispose();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 61));
  });
}
