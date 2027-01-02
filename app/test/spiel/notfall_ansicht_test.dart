import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/prototyp/ortungs_leiste.dart';
import 'package:schnapp/spiel/notfall_ansicht.dart';
import 'package:schnapp/spiel/spiel_seite.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';

/// The same round in an emergency that `k2` has called.
Map<String, Object?> notfall({
  Map<String, Object?>? grund,
  Map<String, Object?> wahl = const {},
  Map<String, Object?> rufe = const {'k2': '2027-06-01T09:58:00Z'},
}) => {
  ...grund ?? runde(laeuft: false),
  'stopps': ['notfall'],
  'orte': {
    't1': {
      'ort': {'lat': 47.6605, 'lon': 9.171},
      'zeit': '2027-06-01T09:59:50Z',
    },
    't2': {
      'ort': {'lat': 47.654, 'lon': 9.178},
      'zeit': '2027-06-01T09:57:00Z',
    },
  },
  'notfall': {
    'rufe': rufe,
    'orte': {
      'k2': {
        'ort': {'lat': 47.6545, 'lon': 9.1785},
        'zeit': '2027-06-01T09:59:40Z',
      },
      'k3': {
        'ort': {'lat': 47.6605, 'lon': 9.171},
        'zeit': '2027-06-01T09:59:50Z',
      },
    },
    'wahl': wahl,
  },
};

void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await schriftenLaden();
  });

  testWidgets('everybody sees who needs help, 112, all places; then closed', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    expect(find.text('Notfall'), findsOneWidget, reason: 'only the button');
    u.motor.gefuehlt.clear();
    await u.aendere(tester, notfall());
    expect(find.byType(NotfallAnsicht), findsOneWidget);
    expect(
      find.textContaining('Ben hat den Notfall ausgelöst'),
      findsOneWidget,
    );
    expect(find.textContaining('Ruf sofort 112 an'), findsOneWidget);
    expect(find.text('Ben'), findsWidgets);
    expect(find.text('Kim'), findsWidgets);
    expect(u.motor.gefuehlt, contains(Signal.notfall));
    final marken = tester
        .widget<KartenAnsicht>(find.byType(KartenAnsicht))
        .inhalt
        .marken;
    expect({for (final m in marken) m.id}, {'k2', 'k3', 't2'});

    // The end is told as well, once the long signal of the call is over (real time)
    await tester.runAsync(() => Future<void>.delayed(Signal.notfall.laenge));
    u.motor.gefuehlt.clear();
    await u.aendere(tester, runde());
    expect(find.byType(NotfallAnsicht), findsNothing);
    expect(u.motor.gefuehlt, [Signal.hinweis]);
    await u.ende(tester);
  });

  testWidgets('from another page the bar leads there; own call is no alarm', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    await tester.tap(find.byTooltip('Chat'));
    await echt(tester);
    u.motor.gefuehlt.clear();
    await u.aendere(tester, notfall(rufe: {'k1': '2027-06-01T09:59:50Z'}));
    expect(u.motor.gefuehlt, isEmpty);
    expect(find.byType(NotfallAnsicht).hitTestable(), findsNothing);
    await tester.tap(find.text('Notfall! Alle Standorte ansehen'));
    await echt(tester);
    expect(find.byType(NotfallAnsicht), findsOneWidget);
    expect(
      find.textContaining('Du hast den Notfall ausgelöst'),
      findsOneWidget,
    );
    await u.ende(tester);
  });

  testWidgets('teams choose how to go on; without a round nothing to repeat', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, notfall(wahl: {'t2': 'wiederholen'}));
    for (final wie in ['Weiterspielen', 'Runde wiederholen']) {
      // The first one is the choice, a second one says what a team has chosen
      final wahl = find.text(wie).first;
      await tester.ensureVisible(wahl);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(wahl);
      await echt(tester);
    }
    expect(
      [
        for (final (was, daten) in u.aktionen)
          if (was == 'notfall_zustimmen') (daten! as Map)['wie'],
      ],
      ['weiter', 'wiederholen'],
    );
    await u.aendere(
      tester,
      notfall(grund: {...lobby(), 'phase': 'wechsel', 'naechstes_team': 't2'}),
    );
    expect(find.text('Runde wiederholen'), findsNothing);
    expect(find.text('Spiel beenden'), findsOneWidget);

    await u.aendere(tester, {
      ...lobby(),
      'phase': 'wechsel',
      'naechstes_team': 't2',
      'ergebnisse': [
        {'nr': 1, 'team': 't2', 'ende': 'wiederholt'},
      ],
    });
    expect(
      find.text('Die letzte Runde zählt nicht und wird wiederholt.'),
      findsOneWidget,
    );
    await u.aendere(tester, {
      ...runde(),
      'ergebnisse': [
        {'nr': 1, 'team': 't2', 'ende': 'wiederholt'},
      ],
      'runde': {...runde()['runde']! as Map<String, Object?>, 'nr': 2},
    });
    expect(find.text('Runde 1 von 2'), findsOneWidget);
    await u.aendere(tester, {
      'phase': 'ende',
      'runde': null,
      'ende_grund': 'notfall',
    });
    expect(find.textContaining('nach dem Notfall beendet'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('every phone sends its place, only while the emergency lasts', (
    tester,
  ) async {
    final u = rundenUmgebung();
    List<Object?> orte() => [
      for (final (was, daten) in u.aktionen)
        if (was == 'notfall_standort' || was == 'standort') (was, daten),
    ];
    // Somebody else's phone locates the team, and the own team hides
    await u.imSpiel(tester, runde(versteckt: true, handy: 'k3'));
    expect(u.geraet.ortet, isFalse);
    final signale = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    expect(signale.read(signalEinstellungProvider).versteckt, isTrue);

    await u.aendere(
      tester,
      notfall(grund: runde(versteckt: true, handy: 'k3', laeuft: false)),
    );
    expect(u.geraet.ortet, isTrue);
    // Only the call itself sounds: everything else still gives the place away
    expect(signale.read(signalEinstellungProvider).versteckt, isTrue);
    u.geraet.punkt(DateTime.utc(2027, 1, 2, 10));
    await echt(tester);
    expect(orte().single, paar('notfall_standort', isEmpty));

    // Also in a pause and at night
    await u.aendere(tester, {
      'stopps': ['notfall', 'pause'],
    });
    expect(u.geraet.ortet, isTrue);
    await u.aendere(tester, runde(versteckt: true, handy: 'k3'));
    expect(u.geraet.ortet, isFalse);
    await u.ende(tester);
  });

  for (final (art, dunkel, text) in [
    ('hell', false, 1.0),
    ('dunkel', true, 1.0),
    ('gross', false, 2.0),
  ]) {
    testWidgets('picture $art', (tester) async {
      final gross = text > 1;
      telefon(tester, breite: gross ? 320 : 390, hoehe: gross ? 6200 : 2300);
      final u = rundenUmgebung();
      await tester.pumpWidget(
        ProviderScope(
          overrides: u.ersatz,
          child: rahmen(
            dunkel: dunkel,
            text: text,
            ruhig: true,
            OrtungsLeiste(zumSpiel: (_) {}, child: const SpielSeite(spiel)),
          ),
        ),
      );
      await echt(tester);
      u.begruesse(notfall(wahl: {'t1': 'weiter'}));
      await echt(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('bilder/notfall-$art.png'),
      );
      await u.ende(tester);
    });
  }
}
