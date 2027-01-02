import 'dart:async';
import 'dart:convert';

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
import 'package:schnapp/mitteilung/buch.dart';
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
    late MitteilungsBuch buch;
    setUp(() => buch = MitteilungsBuch(FluechtigeBuchAblage()));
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
      await verarbeiten(frage, ausgabe, FluechtigerMerker(), buch);
      expect(ausgabe.gezeigt.keys, [1]);
      // Twice the same message: still one notification
      await verarbeiten(frage, ausgabe, FluechtigerMerker(), buch);
      expect(ausgabe.gezeigt.keys, [1]);
    });

    test('not what is switched off on this phone', () async {
      final ausgabe = FalscheAusgabe();
      final merker = FluechtigerMerker({'mitteilungen_aus': 'frage,notfall'});
      await verarbeiten(frage, ausgabe, merker, buch);
      expect(ausgabe.gezeigt, isEmpty);
      final notfall = {...frage, 'nr': '13', 'schalter': 'notfall'};
      await verarbeiten(notfall, ausgabe, merker, buch);
      expect(ausgabe.gezeigt.keys, [13]);
    });

    Map<String, String> neu(int folge, Map<String, String> mehr) => {
      'spiel': 's1',
      'folge': '$folge',
      ...mehr,
    };
    Map<String, String> alarm(int folge, String marke) => neu(folge, {
      'nr': '4',
      'schalter': 'zone',
      'titel': marke,
      'text': 'X',
      'marke': marke,
    });

    test('in reverse order: only the newest of a subject counts', () async {
      final ausgabe = FalscheAusgabe();
      Future<void> kommt(Map<String, String> daten) =>
          verarbeiten(daten, ausgabe, FluechtigerMerker(), buch);
      // A late cleanup does not take away the newer alert
      await kommt(alarm(5, 'e5'));
      await kommt(neu(4, {'weg': '4'}));
      expect(ausgabe.gezeigt[4]!.titel, 'e5');
      // A late alert neither replaces it …
      await kommt(alarm(3, 'e3'));
      expect(ausgabe.gezeigt[4]!.titel, 'e5');
      // … nor comes back after the cleanup
      await kommt(neu(7, {'weg': '4'}));
      await kommt(alarm(6, 'e6'));
      expect(ausgabe.gezeigt, isEmpty);
      await kommt(alarm(8, 'e8'));
      expect(ausgabe.gezeigt[4]!.titel, 'e8');
      // Other games and subjects have their own order
      await kommt({...alarm(2, 'x'), 'nr': '5'});
      await kommt({...alarm(1, 'y'), 'spiel': 's2'});
      expect(ausgabe.gezeigt[5]!.titel, 'x');
      expect(ausgabe.gezeigt[4]!.titel, 'y');
    });

    test('not what the app has told already', () async {
      final ausgabe = FalscheAusgabe();
      await buch.gesagt((spiel: 's1', thema: 4, marke: 'e1'));
      await verarbeiten(alarm(1, 'e1'), ausgabe, FluechtigerMerker(), buch);
      expect(ausgabe.gezeigt, isEmpty);
      await verarbeiten(alarm(2, 'e2'), ausgabe, FluechtigerMerker(), buch);
      expect(ausgabe.gezeigt.keys, [4]);
      expect(await buch.kennt((spiel: 's1', thema: 4, marke: 'e2')), isTrue);
    });

    test('a message about several events: shown if one is new', () async {
      final ausgabe = FalscheAusgabe();
      await buch.gesagt((spiel: 's1', thema: 4, marke: 'e1'));
      await verarbeiten(alarm(1, 'e1,e2'), ausgabe, FluechtigerMerker(), buch);
      expect(ausgabe.gezeigt.keys, [4]);
      expect(await buch.kennt((spiel: 's1', thema: 4, marke: 'e2')), isTrue);
      ausgabe.gezeigt.clear();
      await verarbeiten(alarm(2, 'e1,e2'), ausgabe, FluechtigerMerker(), buch);
      expect(ausgabe.gezeigt, isEmpty);
    });

    test('a cleanup during an older alert waits for it', () async {
      final ausgabe = LangsameAusgabe();
      final alt = verarbeiten(
        alarm(1, 'e1'),
        ausgabe,
        FluechtigerMerker(),
        buch,
      );
      await ausgabe.zeigt.future;
      final weg = verarbeiten(
        neu(2, {'weg': '4'}),
        ausgabe,
        FluechtigerMerker(),
        buch,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      ausgabe.weiter.complete();
      await Future.wait([alt, weg]);
      expect(ausgabe.gezeigt, isEmpty);
      // The other way round the alert is too old
      await Future.wait([
        verarbeiten(neu(4, {'weg': '4'}), ausgabe, FluechtigerMerker(), buch),
        verarbeiten(alarm(3, 'e3'), ausgabe, FluechtigerMerker(), buch),
      ]);
      expect(ausgabe.gezeigt, isEmpty);
    });

    test('old games are forgotten', () async {
      final ablage = FluechtigeBuchAblage();
      var jetzt = DateTime(2027);
      final b = MitteilungsBuch(ablage, jetzt: () => jetzt);
      await b.gesagt((spiel: 's1', thema: 4, marke: 'a'));
      await b.angewandt('s1', [4], jetzt.microsecondsSinceEpoch);
      jetzt = jetzt.add(const Duration(days: 10));
      await b.gesagt((spiel: 's2', thema: 4, marke: 'b'));
      await b.aufraeumen();
      expect(ablage.werte, hasLength(3));
      jetzt = jetzt.add(const Duration(days: 5));
      await b.aufraeumen();
      expect(ablage.werte.keys, ['mitteilung/s2/4/m']);
    });

    test('an iPhone has shown it itself', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final ausgabe = FalscheAusgabe()
        ..geplant[20] = (Mitteilung.von(frage)!, DateTime(2027));
      await verarbeiten(frage, ausgabe, FluechtigerMerker(), buch);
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

    test('every question has its own, a photo earlier', () {
      Map<String, Object?> offen(Map<String, Object?> fragen) =>
          runde(versteckt: true, spielzeit: 0, mehr: {'fragen': fragen});
      final radar = {'nr': 1, 'art': 'radar', 'faellig_s': 600};
      final foto = {'nr': 2, 'art': 'foto', 'foto': true, 'faellig_s': 900};
      final p = plan(offen({'t2': radar, 't3': foto}), 0);
      expect(p, hasLength(2));
      final r = Thema.nummer('s1', 1, 't2', 1);
      final f = Thema.nummer('s1', 1, 't3', 2);
      expect(p[r], etwa(const Duration(minutes: 9)));
      expect(p[f], etwa(const Duration(minutes: 13)));
      expect(plan(offen({'t3': foto}), 0).keys, [f]);
    });

    test('number of a question as on the server', () {
      // The same in `test_mitteilungen.py`
      expect(Thema.nummer('s1', 1, 't2', 3), 321788492);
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

  testWidgets('two questions: only the settled one loses its reminder', (
    tester,
  ) async {
    final u = rundenUmgebung();
    final ausgabe = u.umgebung.ausgabe;
    // Left over from before the app was started again
    final alt = Thema.nummer(spiel, 1, 't9', 9);
    ausgabe.geplant[alt] = (
      Mitteilung.von(const {'nr': '1', 'schalter': 'zeit'})!,
      DateTime(2028),
    );
    Map<String, Object?> offen(Map<String, Object?> fragen) => {
      ...runde(versteckt: true, mehr: {'fragen': fragen}),
      'spieluhr': {'stand_s': 2400, 'seit': '2027-06-01T10:00:00Z'},
    };
    final eins = {'nr': 1, 'art': 'radar', 'faellig_s': 3000};
    final zwei = {'nr': 2, 'art': 'radar', 'faellig_s': 3300};
    await u.imSpiel(tester, offen({'t2': eins, 't3': zwei}));
    final ids = [
      Thema.nummer(spiel, 1, 't2', 1),
      Thema.nummer(spiel, 1, 't3', 2),
    ];
    expect(ausgabe.geplant.keys, unorderedEquals(ids));
    await u.aendere(tester, offen({'t3': zwei}));
    expect(ausgabe.geplant.keys, [ids[1]]);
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

    // Opening the app clears them
    ausgabe.gezeigt[5] = Mitteilung.von(const {
      'spiel': spiel,
      'nr': '5',
      'schalter': 'sucher',
    })!;
    await leben(tester, vorn: true);
    expect(ausgabe.gezeigt, isEmpty);
    await u.ende(tester);
  });

  testWidgets('a view from before the pause plans nothing', (tester) async {
    final u = rundenUmgebung();
    final ausgabe = u.umgebung.ausgabe;
    Future<void> sicht(int folge, Map<String, Object?> felder) async {
      u.spielserver.leitung.sage({
        'art': 'sicht',
        'voll': false,
        'felder': felder,
        'folge': folge,
      });
      await echt(tester);
      await echt(tester);
    }

    Future<void> pause(int folge) => tester.runAsync(
      () => verarbeiten(
        {'spiel': spiel, 'folge': '$folge', 'weg': '20,21'},
        ausgabe,
        FluechtigerMerker(),
        u.umgebung.buch,
      ),
    );
    final verstecken = {
      ...runde(versteckt: true, phase: 'verstecken'),
      'spieluhr': {'stand_s': 0, 'seit': '2027-06-01T10:00:00Z'},
    };
    await u.imSpiel(tester, runde(versteckt: true));
    // The message about the pause overtakes the view from before it
    await pause(20);
    await sicht(10, verstecken);
    expect(ausgabe.geplant, isEmpty);
    // The view after the game went on plans again
    await sicht(30, {...verstecken, 'eigener_standort_fehlt': false});
    expect(ausgabe.geplant.keys, [Thema.zeitVersteck]);
    // A late message does not take it away, a new one does
    await pause(25);
    expect(ausgabe.geplant.keys, [Thema.zeitVersteck]);
    await pause(40);
    expect(ausgabe.geplant, isEmpty);
    await u.ende(tester);
  });

  group('caught up on after opening', () {
    var nr = 0;
    setUp(() => nr = 0);

    /// The event and the view after it, as the server sends them.
    Future<void> geschieht(
      SpielUmgebung u,
      WidgetTester tester,
      String art,
      String marke,
      Map<String, Object?> sicht,
    ) async {
      u.spielserver.leitung.sage({
        'art': 'ereignisse',
        'liste': [
          {'nr': ++nr, 'art': art, 'marke': marke},
        ],
      });
      await u.aendere(tester, sicht);
      await echt(tester);
    }

    Future<void> ruhe(WidgetTester tester) =>
        tester.runAsync(() => Future<void>.delayed(Signal.endphase.laenge));

    testWidgets('silent only about what a notification has told', (
      tester,
    ) async {
      final u = rundenUmgebung();
      final buch = u.umgebung.buch;
      await u.imSpiel(tester, runde());
      await leben(tester, vorn: false);
      await buch.gesagt((spiel: spiel, thema: Thema.sucher, marke: 'e1'));
      await leben(tester, vorn: true);
      await geschieht(
        u,
        tester,
        'endphase_begonnen',
        'e1',
        runde(phase: 'endphase'),
      );
      expect(u.motor.gefuehlt, isEmpty, reason: 'told by the notification');
      // At once after opening, and its message never came
      await geschieht(u, tester, 'endphase_vorbei', 'e2', runde());
      expect(u.motor.gefuehlt, [Signal.hinweis]);
      await ruhe(tester);
      u.motor.gefuehlt.clear();
      await geschieht(
        u,
        tester,
        'endphase_begonnen',
        'e3',
        runde(phase: 'endphase'),
      );
      expect(u.motor.gefuehlt, [Signal.endphase]);
      // A late message about it stays away
      const e3 = (spiel: spiel, thema: Thema.sucher, marke: 'e3');
      expect(await buch.kennt(e3), isTrue);
      await u.ende(tester);
    });

    testWidgets('two questions at once, only the second was announced', (
      tester,
    ) async {
      final u = rundenUmgebung();
      final buch = u.umgebung.buch;
      Map<String, Object?> offen(Map<String, int> fragen) => runde(
        versteckt: true,
        mehr: {
          'fragen': {
            for (final MapEntry(:key, :value) in fragen.entries)
              key: {'nr': value, 'art': 'radar', 'faellig_s': 99999},
          },
        },
      );
      Future<void> fragen(
        List<(String, int, String)> neue,
        Map<String, int> sicht,
      ) async {
        u.spielserver.leitung.sage({
          'art': 'ereignisse',
          'liste': [
            for (final (team, nummer, marke) in neue)
              {
                'nr': ++nr,
                'art': 'frage_gestellt',
                'marke': marke,
                'daten': {'team': team, 'nr': nummer},
              },
          ],
        });
        await u.aendere(tester, offen(sicht));
        await echt(tester);
      }

      Future<void> angesagt(String marke) =>
          buch.gesagt((spiel: spiel, thema: Thema.frage, marke: marke));
      await u.imSpiel(tester, offen({}));
      await angesagt('e2');
      await fragen([('t2', 1, 'e1'), ('t3', 2, 'e2')], {'t2': 1, 't3': 2});
      expect(u.motor.gefuehlt, [Signal.frage], reason: 'nobody told e1');
      await ruhe(tester);
      u.motor.gefuehlt.clear();
      // Both announced
      await fragen([], {});
      await angesagt('e3');
      await angesagt('e4');
      await fragen([('t2', 3, 'e3'), ('t3', 4, 'e4')], {'t2': 3, 't3': 4});
      expect(u.motor.gefuehlt, isEmpty);
      // One that is settled already does not count
      await fragen([], {});
      await angesagt('e6');
      await fragen([('t2', 5, 'e5'), ('t3', 6, 'e6')], {'t3': 6});
      expect(u.motor.gefuehlt, isEmpty);
      await u.ende(tester);
    });

    testWidgets('the message arrives while the app opens: told once', (
      tester,
    ) async {
      final u = rundenUmgebung();
      await u.imSpiel(tester, runde());
      await leben(tester, vorn: false);
      late Future<void> push;
      late LangsameAusgabe ausgabe;
      await tester.runAsync(() async {
        // Made here: its futures belong to the real time
        ausgabe = LangsameAusgabe();
        push = verarbeiten(
          {
            'spiel': spiel,
            'nr': '5',
            'schalter': 'sucher',
            'folge': '1',
            'marke': 'e1',
          },
          ausgabe,
          FluechtigerMerker(),
          u.umgebung.buch,
        );
        await ausgabe.zeigt.future;
      });
      // The background part has looked it up but not written it down yet
      await leben(tester, vorn: true);
      final endphase = runde(phase: 'endphase');
      await geschieht(u, tester, 'endphase_begonnen', 'e1', endphase);
      await tester.runAsync(() async {
        ausgabe.weiter.complete();
        await push;
      });
      await echt(tester);
      expect(ausgabe.gezeigt.keys, [5]);
      expect(u.motor.gefuehlt, isEmpty);
      await u.ende(tester);
    });

    testWidgets('an iPhone is asked what it has shown by itself', (
      tester,
    ) async {
      final u = rundenUmgebung();
      await u.imSpiel(tester, runde());
      await leben(tester, vorn: false);
      u.umgebung.ausgabe.pushs = [
        {'spiel': spiel, 'nr': '5', 'marke': 'e1'},
      ];
      await leben(tester, vorn: true);
      await geschieht(
        u,
        tester,
        'endphase_begonnen',
        'e1',
        runde(phase: 'endphase'),
      );
      expect(u.motor.gefuehlt, isEmpty);
      await u.ende(tester);
    });

    group('on an iPhone, the message is still under way', () {
      const art = 'endphase_begonnen';
      final endphase = runde(phase: 'endphase');

      /// Caught up on over a new connection.
      Future<SpielUmgebung> nachgeholt(WidgetTester tester) async {
        final u = rundenUmgebung();
        await u.imSpiel(tester, runde());
        u.spielserver.leitung
          ..sage({
            'art': 'ereignisse',
            'liste': [
              {'nr': ++nr, 'art': art, 'marke': 'e1'},
            ],
          })
          ..sage({'art': 'sicht', 'voll': true, 'felder': endphase});
        await echt(tester);
        expect(u.motor.gefuehlt, isEmpty, reason: 'waits for the message');
        return u;
      }

      testWidgets('left before it arrives: only the system tells', (
        tester,
      ) async {
        final u = await nachgeholt(tester);
        await leben(tester, vorn: false);
        await tester.pump(const Duration(seconds: 3));
        await echt(tester);
        expect(u.motor.gefuehlt, isEmpty);
        u.umgebung.ausgabe.pushs = [
          {'spiel': spiel, 'nr': '5', 'marke': 'e1'},
        ];
        await leben(tester, vorn: true);
        await echt(tester);
        await tester.pump(const Duration(seconds: 3));
        await echt(tester);
        expect(u.motor.gefuehlt, isEmpty);
        await u.ende(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('left and back, no message: the app tells, once', (
        tester,
      ) async {
        final u = await nachgeholt(tester);
        for (var n = 0; n < 2; n++) {
          await leben(tester, vorn: false);
          await tester.pump(const Duration(seconds: 3));
          await echt(tester);
          await leben(tester, vorn: true);
          await echt(tester);
          expect(u.motor.gefuehlt, isEmpty, reason: 'waits once more');
        }
        await tester.pump(const Duration(seconds: 2));
        await echt(tester);
        expect(u.motor.gefuehlt, [Signal.endphase]);
        await leben(tester, vorn: false);
        await leben(tester, vorn: true);
        await tester.pump(const Duration(seconds: 3));
        await echt(tester);
        expect(u.motor.gefuehlt, [Signal.endphase]);
        await u.ende(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('left and back, then it arrives: the app tells at once', (
        tester,
      ) async {
        final u = await nachgeholt(tester);
        await leben(tester, vorn: false);
        await leben(tester, vorn: true);
        await echt(tester);
        u.umgebung.push.ankunft.add({'spiel': spiel, 'nr': '5', 'marke': 'e1'});
        await echt(tester);
        expect(u.motor.gefuehlt, [Signal.endphase]);
        await u.ende(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('arrives in front: the app tells at once', (tester) async {
        final u = await nachgeholt(tester);
        u.umgebung.push.ankunft.add({'spiel': spiel, 'nr': '5', 'marke': 'e1'});
        await echt(tester);
        expect(u.motor.gefuehlt, [Signal.endphase]);
        await u.ende(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('never arrives: the app tells after 2 s', (tester) async {
        final u = await nachgeholt(tester);
        await tester.pump(const Duration(seconds: 2));
        await echt(tester);
        expect(u.motor.gefuehlt, [Signal.endphase]);
        await u.ende(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    });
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
      frage: null,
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

  testWidgets('„Foto aufnehmen“ opens the camera once, for that question', (
    tester,
  ) async {
    final u = rundenUmgebung();
    Map<String, Object?> foto(int nr) => {
      'nr': nr,
      'art': 'foto',
      'foto': true,
      'faellig_s': 99999,
      'parameter': {'motiv': 'baum'},
    };
    await u.imSpiel(
      tester,
      runde(
        versteckt: true,
        mehr: {
          'fragen': {'t2': foto(1), 't3': foto(2)},
        },
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    final geraet = u.geraet;
    final vorher = geraet.kameraGeoeffnet;
    String? gemerkt;
    geraet.beimAufnehmen = () =>
        gemerkt = container.read(merkerProvider).lesen('foto_kamera');
    Future<void> tippen(int? frage) async {
      u.umgebung.ausgabe.getippt!((
        spiel: spiel,
        aktion: MitteilungsAktion.foto,
        thema: 1,
        frage: frage,
        text: null,
      ));
      await echt(tester);
      await echt(tester);
    }

    // Answered meanwhile, or of an older server: no camera for another question
    await tippen(Thema.nummer(spiel, 1, 't2', 7));
    await tippen(null);
    expect(find.byType(SpielSeite), findsOneWidget);
    expect(geraet.kameraGeoeffnet, vorher);

    await tippen(Thema.nummer(spiel, 1, 't3', 2));
    expect(geraet.kameraGeoeffnet, vorher + 1);
    expect(jsonDecode(gemerkt!), containsPair('fuer', 't3'));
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

/// Android takes its time to show something.
class LangsameAusgabe extends FalscheAusgabe {
  final zeigt = Completer<void>();
  final weiter = Completer<void>();

  @override
  Future<void> zeigen(Texte t, Mitteilung m, SignalEinstellung e) async {
    if (!zeigt.isCompleted) zeigt.complete();
    await weiter.future;
    await super.zeigen(t, m, e);
  }
}
