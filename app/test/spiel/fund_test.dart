import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/galerie/galerie_teile.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/ergebnis_teile.dart';
import 'package:schnapp/spiel/grosse_momente.dart';

import '../gestaltung/bildzeit_hilfe.dart';
import '../gestaltung/hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';

/// Final phase, find, dispute, result and award ceremony in the app (BA-15).
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  Map<String, Object?> mitFund(
    Map<String, Object?> f, {
    bool versteckt = false,
    String team = 't1',
    String phase = 'endphase',
    Map<String, Object?> mehr = const {},
  }) => {
    ...runde(
      versteckt: versteckt,
      phase: phase,
      mehr: {
        'funde': {team: f},
        ...mehr,
      },
    ),
    if (f['stand'] == 'streit') 'stopps': ['streit'],
  };

  testWidgets('final phase: moment once per round, words for both sides', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(find.byType(EndphaseBild), findsOneWidget);
    expect(u.motor.gefuehlt, [Signal.endphase]);
    await tester.pump(Dauer.auftrittMax);
    await echt(tester);
    expect(find.byType(EndphaseBild), findsNothing);
    expect(find.textContaining('Mindestens ein Team'), findsOneWidget);
    // A weaker signal is dropped while a stronger one still sounds, in real time
    await tester.runAsync(() => Future<void>.delayed(Signal.endphase.laenge));
    await u.aendere(tester, runde());
    expect(find.text('Endphase'), findsNothing);
    await u.aendere(tester, runde(phase: 'endphase'));
    expect(find.byType(EndphaseBild), findsNothing);
    expect(u.motor.gefuehlt, [
      Signal.endphase,
      Signal.hinweis,
      Signal.endphase,
    ]);
    await u.ende(tester);
  });

  testWidgets('hiders who leave their place are sent back', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(versteckt: true, phase: 'endphase'));
    expect(find.textContaining('Bleibt an eurem Platz'), findsOneWidget);
    expect(find.textContaining('euren Platz verlassen'), findsNothing);
    await u.aendere(
      tester,
      runde(versteckt: true, phase: 'endphase', mehr: {'vom_platz': true}),
    );
    expect(find.textContaining('euren Platz verlassen'), findsOneWidget);
    expect(u.motor.gefuehlt, [Signal.hinweis]);
    await u.ende(tester);
  });

  testWidgets('claim: asked first, sent once, waits in a dead zone', (
    tester,
  ) async {
    final u = rundenUmgebung()..spielserver.quittiert = false;
    await u.imSpiel(tester, runde(phase: 'endphase'));
    await tippe(tester, 'Gefunden!');
    expect(u.aktionen.where((a) => a.$1 == 'fund_melden'), isEmpty);
    await tippe(tester, 'Ja, wir haben sie');
    expect(u.aktionen.where((a) => a.$1 == 'fund_melden'), hasLength(1));
    // No receipt: the claim is kept, and nobody can tap a second time
    expect(find.text('Euer Fund ist gespeichert'), findsOneWidget);
    expect(find.text('Gefunden!'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('seekers: waiting, dispute, withdrawal', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, mitFund(fund(offen: true)));
    expect(find.text('Euer Fund ist gemeldet'), findsOneWidget);
    expect(find.text('Gefunden!'), findsNothing);
    // k1 is the host: knows from the start that there is a way out
    expect(find.textContaining('kannst du als Host'), findsOneWidget);
    expect(find.text('Nicht gefunden'), findsNothing);
    await u.aendere(tester, mitFund(fund(stand: 'streit', offen: true)));
    expect(find.text('Ihr seid euch nicht einig'), findsOneWidget);
    await tippe(tester, 'Meldung zurückziehen');
    expect(u.aktionen.last.$1, 'fund_zurueckziehen');
    await u.ende(tester);
  });

  testWidgets('hiders: confirm at once, object only after a question', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(versteckt: true, phase: 'endphase'));
    await u.aendere(
      tester,
      mitFund(fund(offen: true), versteckt: true, team: 't2'),
    );
    expect(u.motor.gefuehlt, [Signal.frage]);
    expect(find.text('Team Dachse sagt: Gefunden!'), findsOneWidget);
    await tippe(tester, 'Nein, noch nicht');
    expect(find.textContaining('steht das Spiel für alle still'), findsOne);
    expect(u.aktionen.where((a) => a.$1.startsWith('fund_')), isEmpty);
    await tippe(tester, 'Nein, noch nicht');
    expect(u.aktionen.last, paar('fund_bestreiten', {'von': 't2'}));
    await u.aendere(
      tester,
      mitFund(fund(stand: 'streit', offen: true), versteckt: true, team: 't2'),
    );
    await tippe(tester, 'Doch, sie haben uns');
    expect(u.aktionen.last, paar('fund_bestaetigen', {'von': 't2'}));
    await u.ende(tester);
  });

  testWidgets('host decides after the waiting time, others only see it', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, mitFund(fund(stand: 'streit')));
    await tippe(tester, 'Nicht gefunden');
    await tippe(tester, 'Nicht gefunden');
    expect(
      u.aktionen.last,
      paar('fund_entscheiden', {'von': 't1', 'gefunden': false}),
    );
    await u.aendere(tester, {'gastgeber': 'k2'});
    expect(find.text('Nicht gefunden'), findsNothing);
    expect(find.text('Der Host kann jetzt entscheiden.'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('Versus: another team has a minute to claim as well', (
    tester,
  ) async {
    final u = rundenUmgebung();
    Map<String, Object?> spiel({bool wir = false}) => {
      ...runde(
        phase: 'gefunden',
        mehr: {
          'fund_bis_s': 2460,
          'funde': {
            't3': fund(stand: 'bestaetigt'),
            if (wir) 't1': fund(offen: true),
          },
        },
      ),
      'teams': nachRunde()['teams'],
    };
    await u.imSpiel(tester, spiel());
    expect(find.text('Team Igel hat sie gefunden'), findsOneWidget);
    expect(find.textContaining('Seid ihr auch da?'), findsOneWidget);
    expect(find.text('Gefunden!'), findsOneWidget);
    await u.aendere(tester, spiel(wir: true));
    expect(find.textContaining('Seid ihr auch da?'), findsNothing);
    expect(find.text('Euer Fund ist gemeldet'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('„Schnapp!“ from three points of view, once per round', (
    tester,
  ) async {
    for (final (konto, satz) in [
      ('t1', 'Ihr habt Team Die schnellen Dachse gefunden.'),
      ('t2', 'Team Füchse hat euch gefunden.'),
      ('t4', 'Team Füchse hat Team Die schnellen Dachse gefunden.'),
    ]) {
      final u = rundenUmgebung();
      final danach = nachRunde();
      final spieler = {
        ...danach['spieler']! as Map<String, Object?>,
        'k1': {'team': konto},
      };
      await u.imSpiel(tester, {
        ...runde(phase: 'endphase'),
        'teams': danach['teams'],
        'spieler': spieler,
      });
      await u.aendere(tester, {...danach, 'spieler': spieler});
      expect(find.byType(SchnappBild), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SchnappBild),
          matching: find.text(satz),
        ),
        findsOneWidget,
      );
      expect(u.motor.gefuehlt.last, Signal.gefunden);
      await tester.pump(Dauer.auftrittMax);
      await u.aendere(tester, {'stopps': <String>[]});
      expect(find.byType(SchnappBild), findsNothing);
      await u.ende(tester);
    }
  });

  testWidgets('result: times, cards, questions, points as sent', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, nachRunde());
    for (final text in [
      'Team Die schnellen Dachse war versteckt',
      'Gefunden von: Füchse',
      '1 Std. 10 Min. 5 Sek.',
      '+ 15 Min.',
      '1 Std. 25 Min. 5 Sek.',
      '3 Min. 0 Sek.',
      '1 Frage gestellt',
      '4 Fragen gestellt',
      'Veto, 2 × Treppenfluch',
      '+10 Minuten, +5 Minuten, Veto',
      '100 Punkte',
      '50 Punkte',
      'Verstecken: 100 · Suchen: noch offen',
      'Füchse (ihr)',
    ]) {
      expect(find.text(text), findsAtLeast(1), reason: text);
    }
    await u.ende(tester);
  });

  testWidgets('next round: started with the place, only by who may', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, {...nachRunde(), 'gastgeber': 'k2'});
    expect(find.textContaining('Ihr seid dran!'), findsOneWidget);
    u.geraet.ort = null;
    await tippe(tester, 'Nächste Runde starten');
    expect(find.textContaining('Die Runde braucht ihn'), findsOneWidget);
    u.geraet.ort = (47.66, 9.17);
    await tippe(tester, 'Nächste Runde starten');
    final a = u.spielserver.leitung.aktionen.last;
    expect(a['was'], 'runde_starten');
    expect(a['ort'], {'lat': 47.66, 'lon': 9.17, 'genauigkeit_m': 5.0});
    await u.aendere(tester, {'naechstes_team': 't3'});
    expect(find.text('Nächste Runde starten'), findsNothing);
    await u.aendere(tester, {'gastgeber': 'k1'});
    expect(find.text('Nächste Runde starten'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('end: find, then ceremony, then everything to read', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, {
      ...runde(phase: 'endphase'),
      'teams': nachRunde()['teams'],
    });
    await u.aendere(tester, nachSpiel());
    expect(find.byType(SchnappBild), findsOneWidget);
    await tester.pump(Dauer.auftrittMax);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(EhrungBild), findsOneWidget);
    expect(u.motor.gefuehlt.last, Signal.sieg);
    await tester.pump(Dauer.auftrittMax);
    await echt(tester);
    expect(find.byType(EhrungBild), findsNothing);
    expect(find.text('Team Die schnellen Dachse gewinnt!'), findsOneWidget);
    expect(find.text('Endstand'), findsOneWidget);
    expect(find.text('87,5 Punkte'), findsOneWidget);
    expect(find.text('Verstecken: 100 · Suchen: 75'), findsOneWidget);
    await tippe(tester, 'Zur Startseite');
    expect(find.text('Neues Spiel'), findsOneWidget);
    await u.ende(tester);
  });

  /// Written by `test_versus_by_hand` of the server: nothing in it is made up here.
  Map<String, Object?> vomServer() {
    final sicht = (jsonDecode(
      File('test/spiel/versus_ende.json').readAsStringSync(),
    ) as Map).cast<String, Object?>();
    return {
      ...lobby(),
      ...sicht,
      'spieler': {
        ...sicht['spieler']! as Map<String, Object?>,
        'k1': {'team': 'b'},
      },
    };
  }

  testWidgets('points of a whole game exactly as the server sent them', (
    tester,
  ) async {
    final u = rundenUmgebung();
    final sicht = vomServer();
    await u.imSpiel(tester, sicht);
    final t = lookupTexte(const Locale('de'));
    // Calculated by hand in the test of the server
    for (final (gesamt, teile) in [
      ('83,5 Punkte', 'Verstecken: 67 · Suchen: 100'),
      ('75 Punkte', 'Verstecken: 100 · Suchen: 50'),
      ('54 Punkte', 'Verstecken: 33 · Suchen: 75'),
    ]) {
      expect(find.text(gesamt), findsOneWidget, reason: gesamt);
      expect(find.text(teile), findsOneWidget, reason: teile);
    }
    final runden = (sicht['ergebnisse']! as List).cast<Map<String, Object?>>();
    expect(runden, hasLength(3));
    for (final r in runden) {
      final zeile = find
          .descendant(
            of: find.byType(ZeilenGruppe).last,
            matching: find.byType(Zeile),
          )
          .at((r['nr']! as int) - 1);
      await tester.ensureVisible(zeile);
      await tester.tap(zeile);
      await echt(tester);
      final bericht = find.byType(RundenBericht);
      expect(find.text('Runde ${r['nr']}'), findsOneWidget);
      final punkte = (r['suchpunkte']! as Map).cast<String, int>();
      final teams = sicht['teams']! as Map;
      for (final MapEntry(key: team, value: zahl) in punkte.entries) {
        final sucher = tester.widget<Zeile>(
          find.descendant(
            of: bericht,
            matching: find.widgetWithText(
              Zeile,
              (teams[team] as Map)['name'] as String,
            ),
          ),
        );
        expect(sucher.wert, t.punkte(zahl), reason: '${r['nr']} $team');
        expect(
          sucher.untertitel,
          t.ergebnisFragen((r['fragen']! as Map)[team] as int? ?? 0),
        );
      }
      Navigator.pop(tester.element(bericht));
      await echt(tester);
    }
    await u.ende(tester);
  });

  testWidgets('the last round stays readable in full after the game', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, nachSpiel());
    final zeile = find
        .descendant(
          of: find.byType(ZeilenGruppe).last,
          matching: find.byType(Zeile),
        )
        .first;
    await tester.ensureVisible(zeile);
    await tester.tap(zeile);
    await echt(tester);
    for (final text in [
      '3 Min. 0 Sek.',
      '+ 15 Min.',
      '4 Fragen gestellt',
      'Veto, 2 × Treppenfluch',
      '+10 Minuten, +5 Minuten, Veto',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await u.ende(tester);
  });

  testWidgets('rounds that do not count open with all their details too', (
    tester,
  ) async {
    for (final (ende, satz) in [
      ('abgebrochen', 'Die Runde wurde abgebrochen und zählt nicht.'),
      ('wiederholt', 'Die letzte Runde zählt nicht und wird wiederholt.'),
    ]) {
      final u = rundenUmgebung();
      final spiel = nachSpiel();
      final [erste as Map<String, Object?>, ...rest] =
          spiel['ergebnisse']! as List;
      await u.imSpiel(tester, {
        ...spiel,
        'ergebnisse': [
          {
            ...erste,
            'ende': ende,
            'finder': <String>[],
            'gestanden_s': 125,
            'zeit_s': null,
            'suchpunkte': null,
          },
          ...rest,
        ],
      });
      final zeile = find
          .descendant(
            of: find.byType(ZeilenGruppe).last,
            matching: find.byType(Zeile),
          )
          .first;
      await tester.ensureVisible(zeile);
      await tester.tap(zeile);
      await echt(tester);
      final bericht = find.byType(RundenBericht);
      for (final text in [
        satz,
        '2 Min. 5 Sek.',
        '4 Fragen gestellt',
        'Veto, 2 × Treppenfluch',
        '+10 Minuten, +5 Minuten, Veto',
      ]) {
        expect(
          find.descendant(of: bericht, matching: find.text(text)),
          findsOneWidget,
          reason: '$ende: $text',
        );
      }
      expect(
        find.descendant(of: bericht, matching: find.text('Zusammen')),
        findsNothing,
      );
      await u.ende(tester);
    }
  });

  testWidgets('ended early: standing without winner and ceremony', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, nachRunde());
    await u.aendere(tester, {'phase': 'ende', 'ende_grund': 'abgebrochen'});
    expect(find.byType(EhrungBild), findsNothing);
    expect(find.text('Das Spiel ist vorbei'), findsOneWidget);
    expect(find.textContaining('keinen Sieger'), findsOneWidget);
    expect(find.textContaining('noch offen'), findsNothing);
    expect(find.textContaining('keine Runde'), findsWidgets);
    await u.ende(tester);
  });

  test('podium: three places, but all winners', () {
    Platz p(int? platz) => (
      team: (
        id: '',
        name: '',
        zeichen: beteiligt(SpielSicht(lobby()), 't1').zeichen,
      ),
      platz: platz,
      zeit: null,
      verstecken: null,
      suchen: null,
      gesamt: null,
    );
    expect(aufsTreppchen([p(1), p(2), p(3), p(4)]), hasLength(3));
    expect(aufsTreppchen([p(1), p(1), p(1), p(1), p(5)]), hasLength(4));
    expect(aufsTreppchen([p(1), p(null)]), hasLength(1));
  });

  test('words for points and times', () {
    final t = lookupTexte(const Locale('de'));
    expect([0, 0.5, 1, 1.5, 100].map(t.punkte), [
      '0 Punkte',
      '0,5 Punkte',
      '1 Punkt',
      '1,5 Punkte',
      '100 Punkte',
    ]);
    expect(zeitGenau(t, const Duration(seconds: 3600)), '1 Std. 0 Min. 0 Sek.');
    expect(zeitGenau(t, const Duration(seconds: 59)), '59 Sek.');
  });

  testWidgets('the big moments stay within the frame time', (tester) async {
    telefon(tester);
    final lauf = AnimationController(
      vsync: tester,
      duration: Dauer.auftrittMax,
    );
    for (final name in ['Gefunden', 'Endphase', 'Siegerehrung']) {
      final probe = proben.firstWhere((p) => p.name == name);
      await tester.pumpWidget(
        rahmen(Builder(builder: (context) => probe.bauen(context, lauf))),
      );
      final zeiten = await messeAufbau(
        tester,
        dauer: Dauer.auftrittMax,
        start: () async {
          lauf.stop();
          unawaited(lauf.forward(from: 0).orCancel.catchError((_) {}));
        },
      );
      debugPrint(name);
      erwarteLeicht(zeiten);
    }
    await tester.pumpWidget(const SizedBox());
    lauf.dispose();
  });
}
