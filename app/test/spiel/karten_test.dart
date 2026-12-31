import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/fluch_teile.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/hand.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';
import 'package:schnapp/spiel/spieluhr.dart';

import '../gestaltung/bildzeit_hilfe.dart';
import '../gestaltung/hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  Map<String, Object?> ziehung(int nr, List<String> karten, int behalten) => {
    'nr': nr,
    'karten': karten,
    'behalten': behalten,
  };

  Future<SpielUmgebung> verstecker(
    WidgetTester tester, {
    List<String> hand = const [],
    Map<String, Object?> mehr = const {},
    Map<String, Object?> felder = const {},
  }) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, {
      ...runde(versteckt: true, mehr: {'hand': hand, ...mehr}),
      ...felder,
    });
    return u;
  }

  final offen = {
    't2': {
      'nr': 4,
      'art': 'radar',
      'parameter': {'radius_m': 500},
      'foto': false,
      'antwort': 'ja',
      'faellig_s': 2600,
    },
  };

  Finder karte(String titel) =>
      find.descendant(of: find.byType(Faecher), matching: find.text(titel));

  Future<void> antippen(WidgetTester tester, Finder ziel) async {
    await tester.ensureVisible(ziel);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(ziel);
    await echt(tester);
  }

  Future<void> zu(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(KartenTafel).first)).pop();
    await echt(tester);
  }

  List<String> namen(WidgetTester tester) => [
    for (final k in tester.widget<Faecher>(find.byType(Faecher)).karten) k.name,
  ];

  group('hand', () {
    testWidgets('Veto: the only open question needs no choice', (tester) async {
      final u = await verstecker(
        tester,
        hand: ['veto-1', 'zeit5-1'],
        mehr: {'fragen': offen},
      );
      expect(find.textContaining('2 von 6'), findsOneWidget);
      expect(find.textContaining('+5 Minuten'), findsWidgets);
      await antippen(tester, karte('Veto'));
      expect(find.text(kartenArten['veto']!.text), findsOneWidget);
      await tippe(tester, 'Ausspielen');
      final (was, daten) = u.aktionen.last;
      expect(was, 'karte_spielen');
      expect(daten, {'karte': 'veto-1', 'fuer': 't2', 'nr': 4});
      expect(find.text('Ausspielen'), findsNothing);
      await u.ende(tester);
    });

    testWidgets('a switched-off time bonus is not counted', (tester) async {
      final u = await verstecker(
        tester,
        hand: ['zeit10-1', 'zeit5-1'],
        mehr: {'zeitbonus_min': 5},
      );
      expect(
        find.textContaining('Zeitbonus gerade: +5 Minuten'),
        findsOneWidget,
      );
      await u.ende(tester);
    });

    testWidgets('without a question Veto says why it cannot be played', (
      tester,
    ) async {
      final u = await verstecker(tester, hand: ['veto-1']);
      await antippen(tester, karte('Veto'));
      expect(
        find.text('Das geht nur, solange eine Frage offen ist.'),
        findsOneWidget,
      );
      await tippe(tester, 'Ausspielen');
      expect(u.aktionen.where((a) => a.$1 == 'karte_spielen'), isEmpty);
      await u.ende(tester);
    });

    testWidgets('Kartentausch: up to three others, a time bonus only stays', (
      tester,
    ) async {
      final u = await verstecker(
        tester,
        hand: ['tausch-1', 'zeit5-1', 'reimfluch-1'],
      );
      await antippen(tester, karte('+5 Minuten'));
      expect(find.textContaining('Behaltet sie bis zum Ende'), findsOneWidget);
      expect(find.text('Ausspielen'), findsNothing);
      await zu(tester);
      await antippen(tester, karte('Kartentausch'));
      await tippe(tester, 'Reimfluch');
      await tippe(tester, '+5 Minuten');
      await tippe(tester, 'Ausspielen');
      expect(u.aktionen.last.$2, {
        'karte': 'tausch-1',
        'karten': ['reimfluch-1', 'zeit5-1'],
      });
      await u.ende(tester);
    });

    testWidgets('Umzug asks first; discarding asks too', (tester) async {
      final u = await verstecker(tester, hand: ['umzug-1']);
      await antippen(tester, karte('Umzug'));
      await tippe(tester, 'Ausspielen');
      expect(find.text('Jetzt umziehen?'), findsOneWidget);
      await tippe(tester, 'Abbrechen');
      expect(u.aktionen.where((a) => a.$1.startsWith('karte')), isEmpty);
      await tippe(tester, 'Ausspielen');
      await tippe(tester, 'Umziehen');
      expect(u.aktionen.last.$2, {'karte': 'umzug-1'});
      await antippen(tester, karte('Umzug'));
      await tippe(tester, 'Ablegen');
      await tippe(tester, 'Ablegen');
      expect(u.aktionen.last, paar('karte_abwerfen', {'karte': 'umzug-1'}));
      await u.ende(tester);
    });

    testWidgets('a curse in Versus needs a team, in Klassisch it hits all', (
      tester,
    ) async {
      final u = await verstecker(tester, hand: ['schweigefluch-1']);
      await antippen(tester, karte('Schweigefluch'));
      expect(
        find.text('Der Fluch trifft alle, die euch suchen.'),
        findsOneWidget,
      );
      await u.aendere(tester, {
        'modus': 'versus',
        'teams': {
          't1': team('Füchse', 'rot', 'kreis'),
          't2': team('Dachse', 'blau', 'quadrat'),
          't3': team('Eulen', 'gruen', 'dreieck'),
        },
        'spieler': {
          'k1': {'team': 't1'},
          'k2': {'team': 't2'},
          'k3': {'team': 't3'},
        },
      });
      expect(find.text('Welches Team trifft der Fluch?'), findsOneWidget);
      await tippe(tester, 'Ausspielen');
      expect(u.aktionen.where((a) => a.$1 == 'karte_spielen'), isEmpty);
      await tippe(tester, 'Eulen');
      await tippe(tester, 'Ausspielen');
      expect(u.aktionen.last.$2, {'karte': 'schweigefluch-1', 'fuer': 't3'});
      await u.ende(tester);
    });

    testWidgets('moved with buttons and by holding; the order stays', (
      tester,
    ) async {
      final u = await verstecker(
        tester,
        hand: ['veto-1', 'umzug-1', 'tasche-1'],
      );
      await antippen(tester, karte('Veto'));
      expect(find.text('Karte 1 von 3'), findsOneWidget);
      await tippe(tester, 'Nach rechts');
      expect(find.text('Karte 2 von 3'), findsOneWidget);
      await zu(tester);
      expect(namen(tester), ['umzug-1', 'veto-1', 'tasche-1']);

      await tester.ensureVisible(karte('Umzug'));
      await tester.pump(const Duration(milliseconds: 300));
      final finger = await tester.startGesture(
        tester.getCenter(karte('Umzug')),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(u.motor.gefuehlt, contains(Signal.karte));
      for (var i = 0; i < 6; i++) {
        await finger.moveBy(const Offset(50, 0));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await finger.up();
      await echt(tester);
      expect(namen(tester), ['veto-1', 'tasche-1', 'umzug-1']);
      // A new card comes at the end, the order of the others stays
      await u.aendere(tester, {
        'runde': runde(
          versteckt: true,
          mehr: {
            'hand': ['zeit5-1', 'umzug-1', 'veto-1', 'tasche-1'],
          },
        )['runde'],
      });
      expect(namen(tester), ['veto-1', 'tasche-1', 'umzug-1', 'zeit5-1']);
      await u.ende(tester);
    });

    testWidgets('played on another phone: the open card closes', (
      tester,
    ) async {
      final u = await verstecker(tester, hand: ['tasche-1']);
      await antippen(tester, karte('Große Tasche'));
      await u.aendere(tester, {'runde': runde(versteckt: true)['runde']});
      expect(find.text('Ausspielen'), findsNothing);
      expect(find.textContaining('Noch keine Karten'), findsOneWidget);
      await u.ende(tester);
    });

    testWidgets('pause and open claim: cards can be read, not played', (
      tester,
    ) async {
      final u = await verstecker(
        tester,
        hand: ['tasche-1', 'neu-1'],
        felder: {
          'stopps': ['pause'],
        },
      );
      await antippen(tester, karte('Große Tasche'));
      expect(find.textContaining('Solange das Spiel steht'), findsOneWidget);
      await tippe(tester, 'Ausspielen');
      expect(u.aktionen.where((a) => a.$1 == 'karte_spielen'), isEmpty);
      await zu(tester);
      // From a newer server
      await antippen(tester, karte('Unbekannte Karte'));
      expect(find.textContaining('kennt deine App noch nicht'), findsOneWidget);
      await u.ende(tester);
    });
  });

  group('draw', () {
    testWidgets('turn over, choose, discard when the hand is full', (
      tester,
    ) async {
      final u = await verstecker(
        tester,
        hand: ['zeit5-1', 'veto-1'],
        mehr: {'handlimit': 2},
      );
      final vorher = u.motor.gefuehlt.length;
      await u.aendere(tester, {
        'runde': runde(
          versteckt: true,
          mehr: {
            'hand': ['zeit5-1', 'veto-1'],
            'handlimit': 2,
            'ziehungen': [
              ziehung(3, ['umzug-1', 'zeit10-1'], 1),
            ],
          },
        )['runde'],
      });
      expect(u.motor.gefuehlt.skip(vorher), contains(Signal.karte));
      await tippe(tester, '2 Karten ansehen');
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(KartenRuecken), findsNothing);
      expect(find.text('Keine behalten'), findsOneWidget);
      await tippe(tester, 'Umzug');
      // Only one may be kept: the second choice replaces the first
      await tippe(tester, '+10 Minuten');
      expect(find.text('1 Karte behalten'), findsOneWidget);
      await tippe(tester, '1 Karte behalten');
      expect(u.aktionen.where((a) => a.$1 == 'karten_waehlen'), isEmpty);
      await tippe(tester, 'Veto');
      await tippe(tester, '1 Karte behalten');
      expect(
        u.aktionen.last,
        paar('karten_waehlen', {
          'nr': 3,
          'karten': ['zeit10-1'],
          'abwerfen': ['veto-1'],
        }),
      );
      await u.aendere(tester, {'runde': runde(versteckt: true)['runde']});
      await tippe(tester, 'Zurück zur Runde');
      expect(find.byType(KartenAnsicht), findsOneWidget);
      await u.ende(tester);
    });
  });

  group('curse', () {
    Map<String, Object?> mit(List<Object?> flueche) => {
      'runde': runde(mehr: {'flueche': flueche})['runde'],
    };

    testWidgets('moment with its own signal, then a reminder', (tester) async {
      final u = rundenUmgebung();
      await u.imSpiel(tester, runde());
      await u.aendere(tester, mit([fluch('schweigefluch', 't1', bis: 3000)]));
      expect(u.motor.gefuehlt, contains(Signal.fluch));
      expect(find.byType(FluchBild), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await echt(tester);
      expect(find.byType(FluchBild), findsNothing);
      expect(find.text('Schweigefluch'), findsOneWidget);
      expect(find.text('Vorbei in'), findsOneWidget);
      await u.ende(tester);
    });

    testWidgets('already there when the game opens: no moment', (tester) async {
      final u = rundenUmgebung();
      await u.imSpiel(
        tester,
        runde(
          mehr: {
            'flueche': [fluch('touristenfluch', 't1')],
          },
        ),
      );
      expect(find.byType(FluchBild), findsNothing);
      expect(u.motor.gefuehlt, isNot(contains(Signal.fluch)));
      expect(find.text('Foto aufnehmen'), findsOneWidget);
      // Over: the pocket tells it, the reminder is gone
      await u.aendere(tester, mit([]));
      expect(find.text('Touristenfluch'), findsNothing);
      expect(u.motor.gefuehlt, [Signal.hinweis]);
      await u.ende(tester);
    });

    testWidgets('the hiders see it, lift it and see the photo', (tester) async {
      final u = await verstecker(
        tester,
        mehr: {
          'flueche': [fluch('touristenfluch', 't2', nr: 7)],
          'beweise': [
            {'nr': 6, 'art': 'baumfluch', 'fuer': 't2', 'foto': 'f1'},
          ],
        },
      );
      expect(
        find.text('Trifft Team Dachse, bis das Foto da ist'),
        findsOneWidget,
      );
      expect(find.text('Beweisfotos'), findsOneWidget);
      await tippe(tester, 'Touristenfluch');
      await tippe(tester, 'Aufheben');
      expect(u.aktionen.last, paar('fluch_aufheben', {'nr': 7}));
      await u.ende(tester);
    });

    test('the photo goes to the address of the curse', () {
      const f = FotoFrage(spiel: 'g', fuer: 't1', runde: 2, nr: 7, fluch: true);
      expect(f.pfad('x'), '/v1/spiele/g/fotos/fluch?runde=2&nr=7&id=x');
      final wieder = FotoFrage.vonJson(f.json);
      expect(wieder.gleich(f), isTrue);
      expect(
        f.gleich(const FotoFrage(spiel: 'g', fuer: 't1', runde: 2, nr: 7)),
        isFalse,
      );
      Map<String, dynamic> r(Object? bis) => {
        'nr': 2,
        'flueche': [
          {'nr': 7, 'art': 'baumfluch', 'fuer': 't1', 'bis_s': bis},
        ],
      };
      expect(
        (f.offen(r(null)), f.offen(r(5)), f.offen(null)),
        (true, false, false),
      );
    });
  });

  testWidgets('Umzug: moment, own words and the old zone for the seekers', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    await u.aendere(tester, {
      'phase': 'verstecken',
      'runde': runde(
        phase: 'verstecken',
        umzug: true,
        mehr: {
          'versteck_ende_s': 3300,
          'alte_zonen': [
            {'lat': 47.66, 'lon': 9.17},
          ],
        },
      )['runde'],
    });
    expect(find.text('Umzug!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await echt(tester);
    expect(find.textContaining('zieht um'), findsWidgets);
    final inhalt = tester
        .widget<KartenAnsicht>(find.byType(KartenAnsicht))
        .inhalt;
    expect(inhalt.skizze.single.flaeche, isTrue);
    expect(inhalt.stellen.single.name, 'Alte Zone');
    await u.ende(tester);
  });

  testWidgets('no stairs: a switch without a reason', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, lobby());
    await tippe(tester, 'Keine Treppen für uns');
    expect(u.aktionen.last, paar('treppen_waehlen', {'ohne': true}));
    await u.ende(tester);
  });

  test('the hiding clock of the seekers leaves out the move', () {
    final sicht = SpielSicht({
      ...runde(spielzeit: 4000, laeuft: false, mehr: {'umzug_dauer_s': 900}),
    });
    expect(
      versteckzeit(sicht, DateTime.utc(2027)),
      const Duration(seconds: 4000 - 1800 - 900),
    );
  });

  test('every card has words and a symbol of its own', () {
    final icons = <IconData>{};
    for (final a in kartenArten.values) {
      final k = Karte('${a.code}-1');
      expect(a.text.length, greaterThan(20));
      if (k.sorte != KartenSorte.zeit) {
        expect(icons.add(k.icon), isTrue, reason: a.code);
      }
    }
  });

  testWidgets('hand and curse stay within the frame time', (tester) async {
    telefon(tester);
    final lauf = AnimationController(
      vsync: tester,
      duration: Dauer.auftrittMax,
    );
    await tester.pumpWidget(
      rahmen(
        Column(
          children: [
            Expanded(
              child: FluchBild(lauf: lauf, karte: const Karte('gaensefluch-1')),
            ),
            Faecher(
              karten: [for (final a in kartenArten.keys.take(8)) Karte('$a-1')],
              onTap: (_) {},
              onSchieben: (_, _) {},
              onHeben: () {},
            ),
          ],
        ),
      ),
    );
    expect(find.byType(Auge), findsWidgets);
    final zeiten = await messeAufbau(
      tester,
      dauer: Dauer.auftrittMax,
      start: () async {
        lauf.stop();
        unawaited(lauf.forward(from: 0).orCancel.catchError((_) {}));
      },
    );
    await tester.pumpWidget(const SizedBox());
    lauf.dispose();
    erwarteLeicht(zeiten);
  });
}
