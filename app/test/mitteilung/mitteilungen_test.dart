import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/einstellungen/mitteilungen_seite.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/mitteilung/erinnerungen.dart';
import 'package:schnapp/mitteilung/hintergrund.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/spiel/chat_seite.dart';
import 'package:schnapp/spiel/spiel_seite.dart';

import '../gestaltung/hilfe.dart';
import '../konto/hilfe.dart';
import '../spiel/hilfe.dart';
import '../spiel/runde_hilfe.dart';

void main() {
  final t = lookupTexte(const Locale('de'));

  group('in the background', () {
    final frage = {
      'spiel': 's1',
      'nr': '1',
      'schalter': 'frage',
      'aktion': 'frage',
      'titel': 'Neue Frage',
      'text': 'X',
      'weg': '2,20',
    };

    test('shows the message and takes away what is out of date', () async {
      final ausgabe = FalscheAusgabe()
        ..gezeigt[2] = Mitteilung.von({...frage, 'nr': '2'})!;
      await verarbeiten(frage, ausgabe, FluechtigerMerker());
      expect(ausgabe.gezeigt.keys, [1]);
      // Twice the same message: still one notification
      await verarbeiten(frage, ausgabe, FluechtigerMerker());
      expect(ausgabe.gezeigt.keys, [1]);
    });

    test('not what is switched off on this phone', () async {
      final ausgabe = FalscheAusgabe();
      final merker = FluechtigerMerker({'mitteilungen_aus': 'frage,notfall'});
      await verarbeiten(frage, ausgabe, merker);
      expect(ausgabe.gezeigt, isEmpty);
      final notfall = {...frage, 'nr': '13', 'schalter': 'notfall'};
      await verarbeiten(notfall, ausgabe, merker);
      expect(ausgabe.gezeigt.keys, [13]);
    });

    test('an iPhone has shown it itself', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final ausgabe = FalscheAusgabe()
        ..geplant[20] = (Mitteilung.von(frage)!, DateTime(2027));
      await verarbeiten(frage, ausgabe, FluechtigerMerker());
      expect(ausgabe.gezeigt, isEmpty);
      expect(ausgabe.geplant, isEmpty);
    });
  });

  group('reminders', () {
    final beginn = DateTime.utc(2027, 6, 1, 10);

    /// Worked out at [minute] of the game clock.
    Map<int, Duration> plan(
      Map<String, Object?> sicht,
      double minute, {
      int takt = 1,
    }) {
      final jetzt = DateTime.now();
      final server = beginn.add(
        Duration(milliseconds: (minute * 60000).round()),
      );
      final erg = erinnerungen(
        t,
        's1',
        LiveStand(
          sicht: SpielSicht({...sicht}),
          konto: 'k1',
          versatz: server.difference(jetzt),
          takt: takt,
        ),
        jetzt: jetzt,
        leise: false,
      );
      return {
        for (final e in erg.entries) e.key: e.value.wann.difference(jetzt),
      };
    }

    Map<String, Object?> verstecken({bool versteckt = true}) =>
        runde(versteckt: versteckt, phase: 'verstecken', spielzeit: 0);
    Matcher etwa(Duration soll) => predicate<Duration?>(
      (ist) => ist != null && (ist - soll).abs() < const Duration(seconds: 1),
      'about $soll',
    );

    test('5 min before the search, only for the hiders', () {
      final p = plan(verstecken(), 10);
      expect(p[Thema.zeitVersteck], etwa(const Duration(minutes: 15)));
      expect(plan(verstecken(versteckt: false), 10), isEmpty);
      // In a test game time runs faster
      expect(
        plan(verstecken(), 10, takt: 10)[Thema.zeitVersteck],
        etwa(const Duration(seconds: 90)),
      );
    });

    test('one that has come stays until the time is over', () {
      expect(plan(verstecken(), 27)[Thema.zeitVersteck]!.isNegative, isTrue);
      expect(plan(verstecken(), 31), isEmpty);
    });

    test('questions: the next one, a photo earlier', () {
      Map<String, Object?> offen(Map<String, Object?> fragen) =>
          runde(versteckt: true, spielzeit: 0, mehr: {'fragen': fragen});
      final radar = {'nr': 1, 'art': 'radar', 'faellig_s': 600};
      final foto = {'nr': 2, 'art': 'foto', 'foto': true, 'faellig_s': 900};
      expect(
        plan(offen({'t2': radar, 't3': foto}), 0)[Thema.zeitFrage],
        etwa(const Duration(minutes: 9)),
      );
      expect(
        plan(offen({'t3': foto}), 0)[Thema.zeitFrage],
        etwa(const Duration(minutes: 13)),
      );
    });

    test('nothing while the clock stands', () {
      expect(
        plan({
          ...verstecken(),
          'stopps': ['pause'],
          'spieluhr': {'stand_s': 600, 'seit': null},
        }, 10),
        isEmpty,
      );
    });
  });

  /// The system never leaves out a state in between.
  Future<void> leben(WidgetTester tester, {required bool vorn}) async {
    const weg = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    (vorn ? [...weg.reversed.skip(1), AppLifecycleState.resumed] : weg).forEach(
      tester.binding.handleAppLifecycleStateChanged,
    );
    await echt(tester);
  }

  testWidgets('planned in the game and taken away by a pause', (tester) async {
    final u = rundenUmgebung();
    final ausgabe = u.umgebung.ausgabe;
    await u.imSpiel(tester, {
      ...runde(versteckt: true, phase: 'verstecken'),
      'spieluhr': {'stand_s': 0, 'seit': '2027-06-01T10:00:00Z'},
    });
    expect(ausgabe.geplant.keys, [Thema.zeitVersteck]);
    await u.aendere(tester, {
      'stopps': ['pause'],
      'spieluhr': {'stand_s': 60, 'seit': null},
    });
    expect(ausgabe.geplant, isEmpty);
    await u.ende(tester);
  });

  testWidgets('in front the app speaks, else the notification', (tester) async {
    final u = rundenUmgebung();
    final ausgabe = u.umgebung.ausgabe;
    await u.imSpiel(tester, runde());
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(u.motor.gefuehlt, [Signal.endphase]);
    u.motor.gefuehlt.clear();

    await leben(tester, vorn: false);
    await tester.runAsync(() => Future<void>.delayed(Signal.endphase.laenge));
    await u.aendere(tester, runde());
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(u.motor.gefuehlt, isEmpty, reason: 'the server notifies');

    // Opening the app clears them, and what is caught up on is not heard again
    ausgabe.gezeigt[5] = Mitteilung.von(const {
      'spiel': spiel,
      'nr': '5',
      'schalter': 'sucher',
    })!;
    await leben(tester, vorn: true);
    expect(ausgabe.gezeigt, isEmpty);
    await u.aendere(tester, runde());
    expect(u.motor.gefuehlt, isEmpty);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 5)),
    );
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(u.motor.gefuehlt, [Signal.endphase]);
    await u.ende(tester);
  });

  testWidgets('without the permission the app vibrates and stays playable', (
    tester,
  ) async {
    final u = rundenUmgebung();
    u.geraet.gemeldetWerden = false;
    await u.imSpiel(tester, runde());
    expect(find.text('Mitteilungen erlauben'), findsWidgets);
    await leben(tester, vorn: false);
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(u.motor.gefuehlt, [Signal.endphase]);
    expect(u.umgebung.ausgabe.gezeigt, isEmpty);
    await leben(tester, vorn: true);
    await u.ende(tester);
  });

  testWidgets('leaving the zone: the located phone shows it itself', (
    tester,
  ) async {
    final u = rundenUmgebung();
    final ausgabe = u.umgebung.ausgabe;
    await u.imSpiel(tester, runde(versteckt: true));
    await leben(tester, vorn: false);
    final draussen = runde(versteckt: true, mehr: {'ausserhalb_seit_s': 2400});
    await u.aendere(tester, draussen);
    expect(ausgabe.gezeigt[Thema.zone]!.leise, isTrue);
    expect(u.motor.gefuehlt, isEmpty);
    await u.aendere(tester, runde(versteckt: true));
    expect(ausgabe.gezeigt, isEmpty);
    // Another phone is located: the server tells this one
    await u.aendere(tester, runde(versteckt: true, handy: 'k3'));
    await u.aendere(
      tester,
      runde(versteckt: true, handy: 'k3', mehr: {'ausserhalb_seit_s': 2400}),
    );
    expect(ausgabe.gezeigt, isEmpty);
    await leben(tester, vorn: true);
    await u.ende(tester);
  });

  testWidgets('an answer written in the notification goes into that chat', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    u.umgebung.ausgabe.getippt!((
      spiel: spiel,
      aktion: MitteilungsAktion.chat,
      thema: Thema.chatTeam,
      text: ' Komme gleich ',
    ));
    await echt(tester);
    await echt(tester);
    expect(find.byType(ChatSeite), findsOneWidget);
    expect(u.aktionen.where((a) => a.$1 == 'chat_senden').single.$2, {
      'an': 'team',
      'text': 'Komme gleich',
    });
    await u.ende(tester);
  });

  testWidgets('„Foto aufnehmen“ opens the camera once', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(
      tester,
      runde(
        versteckt: true,
        mehr: {
          'fragen': {
            't2': {
              'nr': 1,
              'art': 'foto',
              'foto': true,
              'faellig_s': 99999,
              'parameter': {'motiv': 'baum'},
            },
          },
        },
      ),
    );
    final geraet = u.geraet;
    final vorher = geraet.kameraGeoeffnet;
    u.umgebung.ausgabe.getippt!((
      spiel: spiel,
      aktion: MitteilungsAktion.foto,
      thema: 1,
      text: null,
    ));
    await echt(tester);
    await echt(tester);
    expect(find.byType(SpielSeite), findsOneWidget);
    expect(geraet.kameraGeoeffnet, vorher + 1);
    await u.aendere(tester, {'eigener_standort_fehlt': false});
    expect(geraet.kameraGeoeffnet, vorher + 1);
    await u.ende(tester);
  });

  testWidgets('every kind has a switch, the emergency stays on', (
    tester,
  ) async {
    telefon(tester, hoehe: 1600);
    final u = Umgebung(angemeldet: true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: u.ersatz,
        child: rahmen(const MitteilungenSeite()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final schalter = tester
        .widgetList<SwitchListTile>(find.byType(SwitchListTile))
        .toList();
    expect(schalter, hasLength(Schalter.values.length));
    expect(schalter.where((s) => s.onChanged == null), hasLength(1));
    await tester.tap(find.text('Chat'));
    await tester.pump();
    expect(u.merker.werte['mitteilungen_aus'], 'chat');
    await tester.tap(find.text('Notfall'));
    await tester.pump();
    expect(u.merker.werte['mitteilungen_aus'], 'chat');
    await tester.tap(find.text('Chat'));
    await tester.pump();
    expect(u.merker.werte['mitteilungen_aus'], '');
  });
}
