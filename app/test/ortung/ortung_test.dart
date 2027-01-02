import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';

import '../spiel/hilfe.dart';
import '../spiel/runde_hilfe.dart';

void main() {
  /// Places sent to the server.
  List<Map<Object?, Object?>> orte(SpielUmgebung u) => [
    for (final l in u.spielserver.leitungen)
      for (final a in l.aktionen)
        if (a['was'] == 'standort') a,
  ];

  Future<void> punkt(
    WidgetTester tester,
    SpielUmgebung u,
    int sekunde, {
    double nord = 0,
    double genau = 5,
  }) async {
    u.geraet.punkt(
      DateTime.utc(2027, 1, 2, 10).add(Duration(seconds: sekunde)),
      genauigkeit: genau,
      breite: 47.66 + nord / 111194.9,
    );
    await echt(tester);
  }

  Future<void> leben(WidgetTester tester, AppLifecycleState zustand) async {
    tester.binding.handleAppLifecycleStateChanged(zustand);
    await echt(tester);
  }

  testWidgets('located only in a running game, visible all the time', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, lobby());
    expect(u.geraet.ortet, isFalse);

    await u.aendere(tester, runde());
    expect(u.geraet.ortet, isTrue);
    expect(find.text('Dieses Handy ortet dein Team'), findsOneWidget);
    final system = u.geraet.einstellungen! as AndroidSettings;
    expect(
      system.foregroundNotificationConfig!.notificationTitle,
      'Schnapp ortet dieses Handy',
    );
    await punkt(tester, u, 1);
    expect(orte(u).single['daten'], {'akku': 80, 'laedt': false});
    expect((orte(u).single['ort']! as Map)['genauigkeit_m'], 5);

    for (final grund in ['pause', 'nachtruhe']) {
      await u.aendere(tester, {
        'stopps': [grund],
      });
      expect(u.geraet.ortet, isFalse, reason: grund);
      expect(find.text('Dieses Handy ortet dein Team'), findsNothing);
      await u.aendere(tester, {'stopps': <String>[]});
      expect(u.geraet.ortet, isTrue);
    }
    // Waiting for a place or in a dispute it goes on
    await u.aendere(tester, {
      'stopps': ['unterbrochen', 'streit'],
    });
    expect(u.geraet.ortet, isTrue);

    await u.aendere(tester, {'phase': 'ende', 'runde': null});
    expect(u.geraet.ortet, isFalse);
    expect(find.text('Dieses Handy ortet dein Team'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('goes on without network and sends nothing from before a pause', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    await punkt(tester, u, 1);
    expect(orte(u), hasLength(1));
    u.spielserver.leitung.quittiert = false;
    await punkt(tester, u, 60);
    await punkt(tester, u, 120);
    expect(orte(u), hasLength(2), reason: 'one on its way, one waiting');
    await u.aendere(tester, {
      'stopps': ['pause'],
    });
    final wartend = await tester.runAsync(
      () => u.speicher.select(u.speicher.ausgang).get(),
    );
    expect(wartend, hasLength(1), reason: 'only the one on its way');
    await u.ende(tester);
  });

  testWidgets('one phone per team: switching on and off by the choice', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(handy: 'k3'));
    expect(u.geraet.ortet, isFalse);
    expect(find.text('Handy von Kim'), findsOneWidget);
    expect(find.text('Mit meinem Handy orten'), findsNothing);

    await u.aendere(tester, {
      'ortung': {'handy': 'k3', 'akku': 12, 'still': false},
    });
    expect(find.textContaining('Kim ist fast leer'), findsOneWidget);
    await u.aendere(tester, {
      'ortung': {'handy': 'k3', 'akku': null, 'still': true},
    });
    expect(find.textContaining('Kim meldet sich nicht'), findsOneWidget);
    await tippe(tester, 'Mit meinem Handy orten');
    expect(u.aktionen.last, paar('ortung_uebernehmen', {'spieler': 'k1'}));
    await u.aendere(tester, {
      'ortung': {'handy': 'k1', 'akku': null, 'still': false},
    });
    expect(u.geraet.ortet, isTrue);

    // Any member for any phone of the team
    await tippe(tester, 'Dein Handy');
    await tippe(tester, 'Handy von Kim');
    expect(u.aktionen.last, paar('ortung_uebernehmen', {'spieler': 'k3'}));
    await u.aendere(tester, {
      'ortung': {'handy': 'k3', 'akku': null, 'still': false},
    });
    expect(u.geraet.ortet, isFalse);
    await u.ende(tester);
  });

  testWidgets(
    'without permission or in the background: says so, starts later',
    (tester) async {
      final u = rundenUmgebung();
      u.geraet.erlaubt = LocationPermission.denied;
      await u.imSpiel(tester, runde());
      expect(u.geraet.ortet, isFalse);
      expect(find.text('Dein Team wird gerade nicht geortet'), findsOneWidget);
      u.geraet.erlaubt = LocationPermission.whileInUse;
      await leben(tester, AppLifecycleState.inactive);
      await leben(tester, AppLifecycleState.resumed);
      expect(u.geraet.ortet, isTrue);

      // A pause ends while the phone is in the pocket
      await u.aendere(tester, {
        'stopps': ['pause'],
      });
      await leben(tester, AppLifecycleState.inactive);
      await leben(tester, AppLifecycleState.hidden);
      await u.aendere(tester, {'stopps': <String>[]});
      expect(u.geraet.ortet, isFalse);
      await leben(tester, AppLifecycleState.inactive);
      await leben(tester, AppLifecycleState.resumed);
      expect(u.geraet.ortet, isTrue);
      await u.ende(tester);
    },
  );

  testWidgets('interval: rarer at rest, at once at the edge of the zone', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(versteckt: true));
    for (var s = 0; s <= 180; s += 5) {
      await punkt(tester, u, s);
    }
    expect(orte(u), hasLength(12), reason: 'every 15 s');
    final vorher = orte(u).length;
    for (var s = 185; s <= 270; s += 5) {
      await punkt(tester, u, s);
    }
    expect(orte(u).length - vorher, 2, reason: 'every 45 s');
    // Walks to the edge: every 5 s, and the first one without waiting
    final still = orte(u).length;
    for (final (i, nord) in [370.0, 380.0, 420.0].indexed) {
      await punkt(tester, u, 275 + 5 * i, nord: nord);
    }
    expect(orte(u).length - still, 3);
    expect(find.textContaining('außerhalb eurer Zone'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('warning before the edge and outside, in the pocket too', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(versteckt: true));
    final motor = u.motor.gefuehlt;
    await punkt(tester, u, 0);
    await leben(tester, AppLifecycleState.inactive);
    await leben(tester, AppLifecycleState.hidden);
    await punkt(tester, u, 15, nord: 370);
    expect(motor, [Signal.hinweis]);
    await punkt(tester, u, 30, nord: 430);
    // Outside is told by the notification, which vibrates itself
    final ausgabe = u.umgebung.ausgabe;
    expect(motor, [Signal.hinweis]);
    expect(ausgabe.verlauf, ['zeigen Ihr seid außerhalb eurer Zone']);
    expect(ausgabe.gezeigt[Thema.zone]!.leise, isTrue);
    // The server says the same a little later: no second warning
    await u.aendere(tester, {
      'runde': {
        ...runde(versteckt: true)['runde']! as Map,
        'ausserhalb_seit_s': 2000,
      },
    });
    expect(ausgabe.verlauf, hasLength(1));
    // Rough places change nothing
    await punkt(tester, u, 45, nord: 300, genau: 200);
    expect(motor, hasLength(1));
    expect(ausgabe.verlauf, hasLength(1));
    expect(u.lautsprecher.gehoert, isEmpty, reason: 'silent while hiding');
    await leben(tester, AppLifecycleState.inactive);
    await leben(tester, AppLifecycleState.resumed);
    await u.ende(tester);
  });

  testWidgets('leaving the game ends the location', (tester) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde());
    expect(u.geraet.ortet, isTrue);
    u.spielserver.leitung.sage({
      'art': 'fehler',
      'fehler': 'nicht_dabei',
      'meldung': 'Du bist in diesem Spiel nicht dabei.',
    });
    await echt(tester);
    expect(u.geraet.ortet, isFalse);
    await u.ende(tester);
  });

  testWidgets('silent from the hiding place on, heard again when seeking', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(
      tester,
      runde(versteckt: true, phase: 'verstecken', mitte: null),
    );
    final signale = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    bool versteckt() => signale.read(signalEinstellungProvider).versteckt;
    expect(versteckt(), isFalse, reason: 'on the way');
    await u.aendere(tester, runde(versteckt: true, phase: 'verstecken'));
    expect(versteckt(), isTrue);
    await u.aendere(tester, runde(versteckt: true));
    expect(versteckt(), isTrue);
    await u.aendere(tester, runde());
    expect(versteckt(), isFalse);
    await u.ende(tester);
  });
}
