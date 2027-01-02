import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/gebiet_seite.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/spiel/begleiter.dart';

import '../karte/hilfe.dart' hide KartenUmgebung;
import 'hilfe.dart';

const _ring = [
  [9.0, 47.0],
  [9.1, 47.0],
  [9.1, 47.1],
];

void main() {
  testWidgets('new game: area, rules, invitation', (tester) async {
    final u = SpielUmgebung();
    await u.start(tester);
    await tippe(tester, 'Neues Spiel');
    expect(find.text('Dauer'), findsNothing, reason: 'first the area');
    await tippe(tester, 'Gebiet wählen');
    const eingabe = {'art': 'umkreis'};
    tester.widget<GebietSeite>(find.byType(GebietSeite)).onFertig((
      eingabe: eingabe,
      gebiet: Spielgebiet.vonJson(gebietAntwort(_ring)),
    ));
    await echt(tester);
    expect(find.text('Eigenes Gebiet, 9 km²'), findsOneWidget);
    expect(find.text('4 Stunden'), findsOneWidget);
    await tippe(tester, 'Versus');

    await tippe(tester, 'Regeln');
    await tippe(tester, 'Nur draußen');
    expect(find.textContaining('Du hast 1 Regel geändert.'), findsOneWidget);
    await tippe(tester, 'Regeln übernehmen');
    expect(find.text('Standard, 1 geändert'), findsOneWidget);

    await tippe(tester, 'Freunde einladen');
    final (_, inhalt) = u.gesendet.firstWhere((g) => g.$1 == '/v1/spiele');
    expect(inhalt!['modus'], 'versus');
    expect(inhalt['gebiet'], eingabe);
    expect(inhalt['regeln'], {...regeln(), 'versteckort': 'draussen'});
    u.begruesse(lobby(spieler: {'k1': person()}, teams: {}));
    await echt(tester);
    expect(find.text('ABCD-2345'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('rule editor: short set, ticket, night rest', (tester) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    await tippe(tester, 'Regeln');
    expect(find.text('Geändert'), findsNothing);
    await tippe(tester, 'Regeln ändern');
    await tippe(tester, 'Kurz');
    await tippe(tester, 'Verkehrsmittel');
    await tippe(tester, 'Deutschlandticket');
    await tippe(tester, 'Fertig');
    await tippe(tester, 'Nachtruhe');
    await tester.tap(find.byType(Switch).last);
    await echt(tester);
    await tippe(tester, 'Fertig');
    expect(find.text('Geändert'), findsNWidgets(2));
    await tippe(tester, 'Für alle ändern');
    final (was, daten) = u.aktionen.last;
    expect(was, 'regeln_aendern');
    final neu = (daten! as Map)['regeln'] as Map;
    expect(neu['verkehrsmittel'], hasLength(5));
    expect(neu['nachtruhe'], {'beginn': '22:00:00', 'ende': '08:00:00'});
    expect(neu['handkarten'], 4);
    await u.ende(tester);
  });

  testWidgets('rules: everybody reads them, only the host changes them', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(
      tester,
      lobby(gastgeber: 'k2')..['regeln'] = {...regeln(), 'handkarten': 9},
    );
    await tippe(tester, 'Regeln');
    expect(find.text('Geändert'), findsOneWidget);
    expect(find.text('Regeln ändern'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('invitation link: signs in first, then on to the invitation', (
    tester,
  ) async {
    final u = SpielUmgebung();
    u.server
      ..bestaetigt = 0
      ..konto = {...u.server.konto!, 'hinweis_faellig': true};
    await u.start(tester, ort: '/e/$code');
    expect(find.text('Bevor es losgeht'), findsOneWidget);
    expect(u.gesendet, isEmpty);
    await tippe(tester, 'Verstanden');
    expect(find.text('Ben lädt dich ein'), findsOneWidget);
    await tippe(tester, 'Mitspielen');
    expect(u.gesendet.last, paar('/v1/einladung/annehmen', {'code': code}));
    u.begruesse(lobby(gastgeber: 'k2'));
    await echt(tester);
    expect(find.text('Teams'), findsOneWidget);
    // Used up: the start page does not lead back to it
    await tester.tap(find.byType(BackButton));
    await echt(tester);
    expect(find.text('Neues Spiel'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('new version of the disclaimer turns up only at the invitation', (
    tester,
  ) async {
    final u = SpielUmgebung();
    u.server.bestaetigt = 1;
    await u.start(tester);
    u.server.version = 2;
    u.einladungFehler = const ServerFehler('hinweis_fehlt', 'Hinweis fehlt.');
    await tippe(tester, 'Mit Code mitspielen');
    await tester.enterText(find.byType(TextField), 'abcd');
    await tippe(tester, 'Weiter');
    expect(find.textContaining('Ein Code hat 8 Zeichen'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' abcd-2345 ');
    await tippe(tester, 'Weiter');
    expect(find.text('Bevor es losgeht'), findsOneWidget);
    u.einladungFehler = null;
    await tippe(tester, 'Verstanden');
    expect(find.text('Ben lädt dich ein'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('invitation: wrong code, already in', (tester) async {
    final u = SpielUmgebung()
      ..einladungFehler = const ServerFehler(
        'einladung_ungueltig',
        'Diese Einladung gilt nicht.',
      );
    await u.start(tester, ort: '/e/$code');
    expect(find.text('Diese Einladung gilt nicht.'), findsOneWidget);
    await tippe(tester, 'Zur Startseite');
    u
      ..einladungFehler = null
      ..dabei = true;
    await tippe(tester, 'Mit Code mitspielen');
    await tester.enterText(
      find.byType(TextField),
      'https://schnapp.marlonmagdich.de/e/$code',
    );
    await tippe(tester, 'Weiter');
    expect(u.gesendet.map((g) => g.$1), isNot(contains(endsWith('annehmen'))));
    expect(u.spielserver.leitungen, isNotEmpty);
    await u.ende(tester);
  });

  testWidgets('lobby: create a team, join another one, be ready', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(
      tester,
      lobby(
        gastgeber: 'k2',
        teams: {'t2': team('Dachse', 'blau', 'quadrat')},
        spieler: {
          'k1': person(),
          'k2': person(team: 't2', fehlt: ['standort']),
        },
      ),
    );
    expect(
      find.text('Host · Noch nicht bereit · Standort fehlt'),
      findsOneWidget,
    );
    expect(
      find.text('Zum Starten braucht ihr mindestens 2 Teams.'),
      findsOneWidget,
    );
    expect(find.text('Spiel starten'), findsNothing);

    await tippe(tester, 'Neues Team');
    expect(find.text('Team Blau, Quadrat'), findsNothing, reason: 'taken');
    await tester.enterText(find.byType(TextField), 'dachse');
    await tippe(tester, 'Team anlegen');
    expect(
      find.text('Diesen Namen hat schon ein anderes Team.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), 'Füchse');
    await tippe(tester, 'Team Gelb, Stern');
    await tippe(tester, 'Team anlegen');
    final (was, daten) = u.aktionen.last;
    expect(was, 'team_anlegen');
    // Nothing else: the server refuses unknown fields
    expect(daten, {'name': 'Füchse', 'farbe': 'gelb', 'symbol': 'stern'});
    u.spielserver.leitung.quittiere(
      u.spielserver.leitung.aktionen.last['id'] as String,
    );
    await echt(tester);

    await tippe(tester, '„Dachse“ beitreten');
    expect(u.aktionen.last, paar('beitreten', {'team': 't2'}));
    u.spielserver.leitung.quittiere(
      u.spielserver.leitung.aktionen.last['id'] as String,
    );
    await u.aendere(tester, {
      'spieler': {'k1': person(team: 't2'), 'k2': person(team: 't2')},
    });
    await tippe(tester, 'Ich bin bereit');
    expect(
      u.aktionen.last,
      paar('bereit_melden', {'bereit': true, 'fehlt': <String>[]}),
    );
    await u.ende(tester);
  });

  testWidgets('missing permissions are reported and can be allowed', (
    tester,
  ) async {
    final u = SpielUmgebung();
    u.geraet
      ..erlaubt = LocationPermission.denied
      ..gemeldetWerden = false;
    await u.imSpiel(tester, lobby(gastgeber: 'k2'));
    expect(
      u.aktionen.last,
      paar('bereit_melden', {
        'bereit': true,
        'fehlt': ['standort', 'mitteilungen'],
      }),
    );
    await tippe(tester, 'Standort erlauben');
    await tippe(tester, 'Mitteilungen erlauben');
    expect(find.text('Dein Handy ist noch nicht so weit'), findsNothing);
    await u.ende(tester);
  });

  testWidgets('versus needs three teams', (tester) async {
    final u = SpielUmgebung()..mindestTeams = 3;
    await u.imSpiel(tester, lobby());
    expect(find.text('Versus braucht 3 Teams.'), findsOneWidget);
    final knopf = find.widgetWithText(Knopf, 'Spiel starten');
    expect(tester.widget<Knopf>(knopf).onPressed, isNull);
    await u.ende(tester);
  });

  testWidgets('start: asks if somebody is not ready, needs a place', (
    tester,
  ) async {
    final u = SpielUmgebung()..geraet.ort = null;
    await u.imSpiel(
      tester,
      lobby(
        spieler: {
          'k1': person(team: 't1', bereit: true),
          'k2': person(team: 't2'),
        },
      ),
    );
    await tippe(tester, 'Spiel starten');
    expect(find.text('Noch nicht so weit: Ben'), findsOneWidget);
    await tippe(tester, 'Starten');
    expect(find.textContaining('ließ sich nicht bestimmen'), findsOneWidget);
    expect(u.aktionen, isEmpty);

    u.geraet.ort = (47.66, 9.17);
    await tippe(tester, 'Spiel starten');
    await tippe(tester, 'Starten');
    final a = u.spielserver.leitung.aktionen.last;
    expect(a['was'], 'spiel_starten');
    expect(a['ort'], containsPair('lat', 47.66));
    await u.ende(tester);
  });

  testWidgets('with a ride: chosen in the rules, started without a place', (
    tester,
  ) async {
    final u = SpielUmgebung()
      ..geraet.ort = null
      ..spielserver.quittiert = true;
    await u.imSpiel(tester, lobby());
    await tippe(tester, 'Regeln');
    await tippe(tester, 'Regeln ändern');
    await tippe(tester, 'Sucher absetzen');
    expect(find.textContaining('Das Spielende bleibt fest'), findsNothing);
    await tippe(tester, 'Mehrere Tage');
    expect(find.textContaining('Das Spielende bleibt fest'), findsOneWidget);
    await tippe(tester, 'Für alle ändern');
    final neu = (u.aktionen.last.$2! as Map)['regeln'] as Map;
    expect(neu['rundenstart'], 'absetzen');
    await u.aendere(tester, {'regeln': neu});
    await tester.tap(find.byType(BackButton));
    await echt(tester);
    await tippe(tester, 'Spiel starten');
    expect(u.spielserver.leitung.aktionen.last['was'], 'spiel_starten');
    expect(u.spielserver.leitung.aktionen.last['ort'], isNull);
    // Later rounds as well
    await u.aendere(tester, {
      'phase': 'wechsel',
      'naechstes_team': 't1',
      'reihenfolge': ['t1', 't2'],
    });
    expect(find.textContaining('fahrt ihr alle zusammen los'), findsOneWidget);
    await tippe(tester, 'Nächste Runde starten');
    expect(u.spielserver.leitung.aktionen.last['was'], 'runde_starten');
    expect(u.spielserver.leitung.aktionen.last['ort'], isNull);
    await u.ende(tester);
  });

  Map<String, Object?> gestartet({required Duration vor}) => {
    'phase': 'verstecken',
    'gestartet': DateTime.now().toUtc().subtract(vor).toIso8601String(),
    'runde': {'nr': 1, 'team': 't2'},
  };

  testWidgets('everybody sees the countdown, on any page', (tester) async {
    final u = SpielUmgebung();
    await u.oeffnen(tester);
    u.spielserver.leitung.begruesse(
      zeit: DateTime.now().toUtc().toIso8601String(),
      felder: lobby(),
    );
    await echt(tester);
    await tester.tap(find.byType(BackButton));
    await echt(tester);
    expect(find.text('Neues Spiel'), findsOneWidget);
    await u.aendere(tester, gestartet(vor: const Duration(seconds: 1)));
    expect(find.byType(Startzahlen), findsOneWidget);
    for (var i = 0; i < 36; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Los geht’s!'), findsOneWidget);
    expect(u.lautsprecher.gehoert, [
      Signal.countdown,
      Signal.countdown,
      Signal.countdown,
      Signal.rundenstart,
    ]);
    expect(find.text('Team Dachse versteckt sich'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await u.ende(tester);
  });

  testWidgets('a phone that comes back later does not count down', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.oeffnen(tester);
    u.spielserver.leitung.begruesse(
      zeit: DateTime.now().toUtc().toIso8601String(),
      felder: lobby(),
    );
    await echt(tester);
    await u.aendere(tester, gestartet(vor: const Duration(minutes: 5)));
    expect(find.byType(Startzahlen), findsNothing);
    expect(find.text('Team Dachse versteckt sich noch'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('host: pass on, remove, renew the code', (tester) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    await tippe(tester, 'Ben');
    await tippe(tester, 'Aus dem Spiel entfernen');
    await tippe(tester, 'Entfernen');
    expect(u.aktionen.last, paar('spieler_entfernen', {'spieler': 'k2'}));
    u.spielserver.leitung.quittiere(
      u.spielserver.leitung.aktionen.last['id'] as String,
    );
    await echt(tester);
    await tippe(tester, 'Ben');
    await tippe(tester, 'Zum Host machen');
    await tippe(tester, 'Weitergeben');
    expect(u.aktionen.last, paar('gastgeber_weitergeben', {'spieler': 'k2'}));
    await tippe(tester, 'Code erneuern');
    await tippe(tester, 'Erneuern');
    expect(u.gesendet.last.$1, '/v1/spiele/$spiel/einladung');
    await u.ende(tester);
  });

  testWidgets('host away: taking over only after ten minutes', (tester) async {
    final u = SpielUmgebung();
    String seit(int minuten) => DateTime.now()
        .toUtc()
        .subtract(Duration(minutes: minuten))
        .toIso8601String();
    await u.oeffnen(tester);
    u.spielserver.leitung.begruesse(
      zeit: DateTime.now().toUtc().toIso8601String(),
      felder: lobby(gastgeber: 'k2')..['gastgeber_weg_seit'] = seit(3),
    );
    await echt(tester);
    expect(find.textContaining('Nach 10 Minuten'), findsOneWidget);
    expect(find.text('Ich werde Host'), findsNothing);
    await u.aendere(tester, {'gastgeber_weg_seit': seit(11)});
    await tippe(tester, 'Ich werde Host');
    expect(u.aktionen.last.$1, 'gastgeber_uebernehmen');
    await u.ende(tester);
  });

  testWidgets('joining: a team name with an article stays as entered', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(
      tester,
      lobby(
        spieler: {
          'k1': person(),
          'k2': person(team: 't2'),
        },
        teams: {'t2': team('Die schnellen Dachse', 'blau', 'quadrat')},
      ),
    );
    await tippe(tester, '„Die schnellen Dachse“ beitreten');
    expect(u.aktionen.last, paar('beitreten', {'team': 't2'}));
    await u.ende(tester);
  });

  testWidgets('late: joins a team in the running game', (tester) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, {
      ...lobby(
        gastgeber: 'k2',
        spieler: {
          'k1': person(),
          'k2': person(team: 't2'),
        },
      ),
      'phase': 'suchen',
      'runde': {'nr': 1, 'team': 't2'},
    });
    expect(find.text('Neues Team'), findsNothing);
    await tippe(tester, '„Dachse“ beitreten');
    expect(u.aktionen.last, paar('beitreten', {'team': 't2'}));
    await u.ende(tester);
  });

  testWidgets('unknown players: names are fetched once', (tester) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby());
    int fragen() =>
        u.server.anfragen.where((a) => a == 'GET /v1/spiele/$spiel').length;
    final vorher = fragen();
    final neu = {
      'spieler': {
        ...lobby()['spieler']! as Map<String, Object?>,
        'k3': person(),
      },
    };
    await u.aendere(tester, neu);
    expect(find.text('Neue Person'), findsOneWidget);
    expect(fragen(), vorher + 1);
    u.namen = {
      ...u.namen,
      'k4': {'name': 'Kim', 'symbol': 'baum'},
    };
    await u.aendere(tester, {
      'spieler': {...neu['spieler']!, 'k4': person()},
    });
    expect(find.text('Kim'), findsOneWidget);
    expect(fragen(), vorher + 2);
    await u.ende(tester);
  });

  testWidgets('between the rounds everybody sees what is new', (tester) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, {
      ...lobby(gastgeber: 'k2'),
      'phase': 'wechsel',
      'naechstes_team': 't1',
      'regeln': {...regeln(), 'handkarten': 8},
      'regeln_vorher': regeln(),
    });
    expect(find.text('Neu seit der letzten Runde'), findsOneWidget);
    expect(find.text('6 → 8'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('removed: no way back into the game, start page is free', (
    tester,
  ) async {
    final u = SpielUmgebung();
    await u.imSpiel(tester, lobby(gastgeber: 'k2'));
    u.spielserver.leitung.sage({
      'art': 'fehler',
      'fehler': 'nicht_dabei',
      'meldung': 'Nicht dabei.',
    });
    await echt(tester);
    expect(find.text('Du bist nicht mehr dabei'), findsOneWidget);
    await tippe(tester, 'Zur Startseite');
    expect(find.text('Neues Spiel'), findsOneWidget);
    expect(u.umgebung.merker.lesen('offenes_spiel'), isNull);
    await u.ende(tester);
  });

  testWidgets('real end of a game: the new disclaimer is asked exactly once', (
    tester,
  ) async {
    final u = SpielUmgebung();
    u.server.bestaetigt = 1;
    await u.imSpiel(tester, lobby());
    int fragen() =>
        u.server.anfragen.where((a) => a.startsWith('GET /v1/konto')).length;
    // From the lobby into the game, then to another page of the app: nothing of the game is open there
    u.server.imSpiel = true;
    await u.aendere(tester, gestartet(vor: const Duration(minutes: 5)));
    await tester.tap(find.byType(BackButton));
    await echt(tester);
    final vorher = fragen();
    u.server.version = 2;
    await u.aendere(tester, {'phase': 'wechsel'});
    expect(find.text('Verstanden'), findsNothing);
    expect(fragen(), vorher);

    u.server.imSpiel = false;
    await u.aendere(tester, {'phase': 'ende'});
    expect(find.text('Verstanden'), findsOneWidget);
    await tippe(tester, 'Verstanden');
    expect(find.text('Neues Spiel'), findsOneWidget);
    await echt(tester);
    expect(find.text('Verstanden'), findsNothing);
    expect(
      u.server.anfragen.where((a) => a.startsWith('PUT /v1/konto/hinweis')),
      hasLength(1),
    );
    await u.ende(tester);
  });
}
