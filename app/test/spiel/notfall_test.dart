import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/spiel/notfall.dart';

import 'hilfe.dart';
import 'runde_hilfe.dart';

const ausgeloest = 'notfall_ausloesen';

Future<void> halten(WidgetTester tester, Duration dauer) async {
  final finger = await tester.startGesture(
    tester.getCenter(find.byType(NotfallKnopf)),
  );
  await tester.pump();
  await tester.pump(dauer);
  await finger.up();
  await echt(tester);
}

int rufe(SpielUmgebung u) => u.aktionen.where((a) => a.$1 == ausgeloest).length;

void main() {
  testWidgets('held it triggers in under 3 s, anything shorter does not', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    expect(NotfallKnopf.dauer, lessThan(const Duration(seconds: 3)));

    await halten(tester, const Duration(milliseconds: 1900));
    expect(rufe(u), 0);
    expect(find.text('Notfall? 2 Sekunden gedrückt halten'), findsOneWidget);
    // Several short taps never add up
    for (var i = 0; i < 6; i++) {
      await halten(tester, const Duration(milliseconds: 400));
    }
    expect(rufe(u), 0);
    // Slipping away means letting go
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(NotfallKnopf)),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await finger.moveBy(const Offset(0, 80));
    await tester.pump(const Duration(seconds: 3));
    await finger.up();
    expect(rufe(u), 0);
    // Nor does a hold the system interrupts, e.g. for its own gesture
    final gestoert = await tester.startGesture(
      tester.getCenter(find.byType(NotfallKnopf)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    await gestoert.cancel();
    await tester.pump(const Duration(seconds: 3));
    expect(rufe(u), 0);

    u.motor.gefuehlt.clear();
    await halten(tester, const Duration(milliseconds: 2050));
    expect(rufe(u), 1);
    expect(u.motor.gefuehlt, contains(Signal.notfall));
    await u.ende(tester);
  });

  testWidgets('there in every view of a running game, only then', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, lobby());
    expect(find.byType(NotfallKnopf), findsNothing);
    for (final phase in ['verstecken', 'suchen', 'endphase', 'gefunden']) {
      await u.aendere(tester, runde(phase: phase));
      expect(find.byType(NotfallKnopf), findsOneWidget, reason: phase);
    }
    await u.aendere(tester, {
      ...lobby(),
      'phase': 'wechsel',
      'naechstes_team': 't1',
      'runde': null,
    });
    expect(find.byType(NotfallKnopf), findsOneWidget);
    for (final stopp in ['pause', 'nachtruhe', 'streit', 'unterbrochen']) {
      await u.aendere(tester, {
        ...runde(),
        'stopps': [stopp],
      });
      expect(find.byType(NotfallKnopf), findsOneWidget, reason: stopp);
    }
    await u.aendere(tester, runde());

    // Above other pages, a dialog and the keyboard
    final kontext = tester.element(find.byType(Scaffold).last);
    showDialog<void>(
      context: kontext,
      builder: (_) => const AlertDialog(title: Text('Davor')),
    ).ignore();
    await echt(tester);
    expect(find.text('Davor'), findsOneWidget);
    await halten(tester, const Duration(milliseconds: 2050));
    expect(rufe(u), 1);
    Navigator.of(kontext, rootNavigator: true).pop();
    await echt(tester);
    await tester.tap(find.byTooltip('Chat'));
    await echt(tester);
    await tester.showKeyboard(find.byType(TextField));
    await halten(tester, const Duration(milliseconds: 2050));
    expect(rufe(u), 2);

    await u.aendere(tester, {'phase': 'ende', 'runde': null});
    expect(find.byType(NotfallKnopf), findsNothing);
    await u.ende(tester);
  });

  testWidgets('screen reader and keyboard: two activations', (tester) async {
    final griff = tester.ensureSemantics();
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    final knopf = find.semantics.byLabel('Notfall');
    tester.semantics.tap(knopf);
    await echt(tester);
    expect(rufe(u), 0);
    expect(
      find.text('Noch einmal aktivieren löst den Notfall aus'),
      findsOneWidget,
    );
    // Too late: the first one no longer counts
    await tester.pump(NotfallKnopf.frist + const Duration(seconds: 1));
    tester.semantics.tap(knopf);
    await echt(tester);
    expect(rufe(u), 0);
    tester.semantics.tap(knopf);
    await echt(tester);
    expect(rufe(u), 1);

    Focus.of(
      tester.element(
        find
            .descendant(
              of: find.byType(NotfallKnopf),
              matching: find.byType(Listener),
            )
            .first,
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await echt(tester);
    expect(rufe(u), 2);
    griff.dispose();
    await u.ende(tester);
  });

  testWidgets('without network it waits, says so, and leaves first', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    u.spielserver.erreichbar = false;
    await u.spielserver.leitung.schliessen();
    await echt(tester);
    await halten(tester, const Duration(milliseconds: 2050));
    expect(find.textContaining('Ruf bei Gefahr sofort 112 an'), findsWidgets);
    u.spielserver.erreichbar = true;
    for (var i = 0; i < 40 && u.spielserver.leitungen.length < 2; i++) {
      await tester.pump(const Duration(seconds: 2));
      await echt(tester);
    }
    u.begruesse(runde());
    await echt(tester);
    expect(u.spielserver.leitung.aktionen.first['was'], ausgeloest);
    expect(find.textContaining('Ruf bei Gefahr sofort 112 an'), findsNothing);
    await u.ende(tester);
  });
}
