import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/thema.dart';
import 'package:schnapp/l10n/texte.dart';

import 'hilfe.dart';

void main() {
  late BuehnenLeitung leitung;
  var getippt = 0;

  Future<void> oeffnen(WidgetTester tester, {bool ruhig = false}) async {
    getippt = 0;
    leitung = BuehnenLeitung();
    addTearDown(leitung.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [buehneProvider.overrideWithValue(leitung)],
        child: rahmen(
          ruhig: ruhig,
          Buehne(
            child: Center(child: Knopf('Weiter', onPressed: () => getippt++)),
          ),
        ),
      ),
    );
  }

  Auftritt auftritt(String name, {Duration dauer = Dauer.auftritt}) => Auftritt(
    ansage: name,
    dauer: dauer,
    bau: (_, lauf) =>
        Moment(lauf: lauf, farbe: const Color(0xff0d7a55), titel: name),
  );

  testWidgets('effects play one after the other and end by themselves', (
    tester,
  ) async {
    await oeffnen(tester);
    leitung
      ..zeigen(auftritt('Eins'))
      ..zeigen(auftritt('Zwei', dauer: const Duration(minutes: 1)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Eins'), findsOneWidget);
    expect(find.text('Zwei'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump();
    expect(find.text('Zwei'), findsOneWidget);
    // Never longer than the limit
    await tester.pump(Dauer.auftrittMax + const Duration(milliseconds: 1));
    await tester.pump();
    expect(leitung.jetzt, isNull);
    await tester.pumpAndSettle();
  });

  testWidgets('a tap on the page works during an effect and ends everything', (
    tester,
  ) async {
    await oeffnen(tester);
    for (final name in ['Eins', 'Zwei', 'Drei', 'Vier', 'Fünf']) {
      leitung.zeigen(auftritt(name));
    }
    expect(leitung.wartend, BuehnenLeitung.maxWartend);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final mitte = tester.getCenter(find.text('Weiter'));
    await tester.tapAt(mitte);
    await tester.pump();
    expect(leitung.jetzt, isNull);
    expect(getippt, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('„Überspringen“ ends everything and touches nothing else', (
    tester,
  ) async {
    await oeffnen(tester);
    leitung
      ..zeigen(auftritt('Eins'))
      ..zeigen(auftritt('Zwei'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final knopf = find.ancestor(
      of: find.text('Überspringen'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(knopf.first).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('Überspringen'));
    await tester.pump();
    expect(leitung.jetzt, isNull);
    expect(find.text('Überspringen'), findsNothing);
    expect(getippt, 0);
    await tester.pumpAndSettle();
  });

  testWidgets('a tap on blank page space ends everything', (tester) async {
    await oeffnen(tester);
    leitung
      ..zeigen(auftritt('Eins'))
      ..zeigen(auftritt('Zwei'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(const Offset(20, 500));
    await tester.pump();
    expect(leitung.jetzt, isNull);
    expect(leitung.wartend, 0);
    expect(getippt, 0);
    await tester.pumpAndSettle();
  });

  for (final taste in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('keyboard: Tab and ${taste.keyLabel} skip the effect', (
      tester,
    ) async {
      await oeffnen(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final vorher = FocusManager.instance.primaryFocus;
      leitung
        ..zeigen(auftritt('Eins'))
        ..zeigen(auftritt('Zwei'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // The effect itself takes no focus
      expect(FocusManager.instance.primaryFocus, vorher);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Überspringen');
      // A second Tab leads back to the page
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, vorher);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(taste);
      await tester.pump();
      expect(leitung.jetzt, isNull);
      expect(leitung.wartend, 0);
      expect(getippt, 0);
      expect(FocusManager.instance.primaryFocus, vorher);
      await tester.sendKeyEvent(taste);
      expect(getippt, 1);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('keyboard: Tab and Shift+Tab reach every control in an effect', (
    tester,
  ) async {
    leitung = BuehnenLeitung();
    addTearDown(leitung.dispose);
    // Like the app: the stage lies above the navigator
    await tester.pumpWidget(
      ProviderScope(
        overrides: [buehneProvider.overrideWithValue(leitung)],
        child: MaterialApp(
          theme: themaHell(),
          locale: const Locale('de'),
          supportedLocales: Texte.supportedLocales,
          localizationsDelegates: Texte.localizationsDelegates,
          builder: (_, seite) => Buehne(
            child: Column(
              children: [
                // Like the location bar, outside the page
                const SizedBox(height: 80),
                Material(child: Knopf('Leiste', onPressed: () {})),
                Expanded(child: seite!),
              ],
            ),
          ),
          home: Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final name in ['A', 'B', 'C'])
                  Knopf(name, onPressed: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    String ort() {
      final fokus = FocusManager.instance.primaryFocus!;
      if (fokus.debugLabel == 'Überspringen') return 'Überspringen';
      for (final name in ['A', 'B', 'C', 'Leiste']) {
        final knopf = find.widgetWithText(Knopf, name);
        final innen = find.descendant(
          of: knopf,
          matching: find.byElementPredicate((e) => e == fokus.context),
        );
        if (innen.evaluate().isNotEmpty) return name;
      }
      return '?';
    }

    Future<String> tab() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      return ort();
    }

    expect(await tab(), 'A');
    leitung.zeigen(auftritt('Eins', dauer: Dauer.auftrittMax));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final ring = ['A', 'B', 'C', 'Überspringen', 'Leiste'];
    final vor = [for (var i = 0; i < 10; i++) await tab()];
    expect(vor, [...ring.skip(1), ...ring, 'A']);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final zurueck = [for (var i = 0; i < 10; i++) await tab()];
    expect(zurueck, [...ring.reversed, ...ring.reversed]);
    // Skipping leads back to the control before
    expect(await tab(), 'Leiste');
    expect(await tab(), 'Überspringen');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(leitung.jetzt, isNull);
    expect(ort(), 'Leiste');
    // Without an effect the ring only lacks „Überspringen“
    expect(
      [for (var i = 0; i < 4; i++) await tab()],
      ['A', 'B', 'C', 'Leiste'],
    );
    await tester.pumpAndSettle();
  });

  /// The app with the location bar („Leiste“) between the stage and the navigator.
  Future<GlobalKey<NavigatorState>> mitLeiste(
    WidgetTester tester,
    Widget seite,
  ) async {
    leitung = BuehnenLeitung();
    addTearDown(leitung.dispose);
    final wege = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [buehneProvider.overrideWithValue(leitung)],
        child: MaterialApp(
          navigatorKey: wege,
          theme: themaHell(),
          locale: const Locale('de'),
          supportedLocales: Texte.supportedLocales,
          localizationsDelegates: Texte.localizationsDelegates,
          builder: (_, kind) => Buehne(
            child: Column(
              children: [
                const SizedBox(height: 80),
                Material(child: Knopf('Leiste', onPressed: () {})),
                Expanded(child: kind!),
              ],
            ),
          ),
          home: Scaffold(body: seite),
        ),
      ),
    );
    return wege;
  }

  /// Label of the control that has the focus.
  String ort() {
    final fokus = FocusManager.instance.primaryFocus!;
    if (fokus.debugLabel == 'Überspringen') return 'Überspringen';
    return fokus.context!.findAncestorWidgetOfExactType<Knopf>()?.text ?? '?';
  }

  Future<List<String>> tabs(WidgetTester tester, int anzahl) async {
    final orte = <String>[];
    for (var i = 0; i < anzahl; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      orte.add(ort());
    }
    return orte;
  }

  for (final effekt in [false, true]) {
    testWidgets('keyboard: a dialog locks out page and bar (effect: $effekt)', (
      tester,
    ) async {
      final wege = await mitLeiste(tester, Knopf('Unten', onPressed: () {}));
      expect(await tabs(tester, 3), ['Unten', 'Leiste', 'Unten']);
      showDialog<void>(
        context: wege.currentContext!,
        builder: (_) => Dialog(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Knopf('Ja', onPressed: () {}),
              Knopf('Nein', onPressed: () {}),
            ],
          ),
        ),
      ).ignore();
      await tester.pumpAndSettle();
      if (effekt) {
        leitung.zeigen(auftritt('Eins', dauer: Dauer.auftrittMax));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
      final ring = ['Ja', 'Nein', if (effekt) 'Überspringen'];
      expect(await tabs(tester, ring.length * 2), [...ring, ...ring]);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(ort(), 'Ja');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      final zurueck = ring.reversed;
      expect(await tabs(tester, ring.length * 2), [...zurueck, ...zurueck]);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      leitung.leeren();
      await tester.pumpAndSettle();
    });
  }

  for (final namen in [
    ['A', 'B1', 'B2', 'C'],
    ['B1', 'B2', 'C'],
    ['A', 'B1', 'B2'],
  ]) {
    // null: a plain FocusScope as Flutter makes it
    for (final art in [null, TraversalEdgeBehavior.parentScope]) {
      testWidgets(
        'keyboard: a scope inside the page is no boundary: $namen, ${art?.name}',
        (tester) async {
          FocusScopeNode? bereich;
          if (art != null) {
            bereich = FocusScopeNode(traversalEdgeBehavior: art);
            addTearDown(bereich.dispose);
          }
          Widget knopf(String name) => Knopf(name, onPressed: () {});
          await mitLeiste(
            tester,
            Column(
              children: [
                if (namen.contains('A')) knopf('A'),
                FocusScope(
                  node: bereich,
                  child: Column(children: [knopf('B1'), knopf('B2')]),
                ),
                if (namen.contains('C')) knopf('C'),
              ],
            ),
          );
          leitung.zeigen(auftritt('Eins', dauer: Dauer.auftrittMax));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final ring = [...namen, 'Überspringen', 'Leiste'];
          expect(await tabs(tester, ring.length * 2), [...ring, ...ring]);
          expect(await tabs(tester, 1), [ring.first]);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          final zurueck = ring.reversed;
          expect(await tabs(tester, ring.length * 2), [...zurueck, ...zurueck]);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          leitung.leeren();
          await tester.pumpAndSettle();
        },
      );
    }
  }

  testWidgets('the background ends effects and collects no new ones', (
    tester,
  ) async {
    await oeffnen(tester);
    void stand(AppLifecycleState s) =>
        tester.binding.handleAppLifecycleStateChanged(s);
    leitung
      ..zeigen(auftritt('Eins'))
      ..zeigen(auftritt('Zwei'));
    await tester.pump();
    stand(AppLifecycleState.inactive);
    expect(leitung.jetzt, isNotNull);
    stand(AppLifecycleState.hidden);
    expect(leitung.jetzt, isNull);
    leitung.zeigen(auftritt('Drei'));
    expect(leitung.jetzt, isNull);
    stand(AppLifecycleState.inactive);
    stand(AppLifecycleState.resumed);
    leitung.zeigen(auftritt('Vier'));
    expect(leitung.jetzt?.ansage, 'Vier');
    await tester.pump();
    leitung.leeren();
    await tester.pumpAndSettle();
  });

  testWidgets('the screen reader hears the moment and keeps the page', (
    tester,
  ) async {
    final lesbar = tester.ensureSemantics();
    await oeffnen(tester);
    leitung.zeigen(auftritt('Schnapp! Gefunden.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeAnnouncements().map((a) => a.message), [
      'Schnapp! Gefunden.',
    ]);
    expect(find.semantics.byLabel('Weiter'), findsOne);
    leitung.leeren();
    await tester.pumpAndSettle();
    lesbar.dispose();
  });

  testWidgets('reduced motion shows a still picture', (tester) async {
    await oeffnen(tester, ruhig: true);
    leitung.zeigen(auftritt('Eins'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      tester.widget<Moment>(find.byType(Moment)).lauf,
      isA<AlwaysStoppedAnimation<double>>(),
    );
    leitung.leeren();
    await tester.pumpAndSettle();
  });
}
