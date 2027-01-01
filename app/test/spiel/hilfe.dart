import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/app.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/speicher.dart';

import '../gestaltung/hilfe.dart';
import '../karte/hilfe.dart';
import '../konto/hilfe.dart';
import '../live/falscher_server.dart' as live;
import '../prototyp/falsches_geraet.dart';

const spiel = 'g1';
const code = 'ABCD2345';

Map<String, Object?> regeln([String groesse = 'klein']) =>
    ((vorlagen()[groesse]! as Map)['standard']! as Map).cast();

Map<String, Object?> person({
  String? team,
  bool bereit = false,
  List<String> fehlt = const [],
}) => {'team': team, 'bereit': bereit, 'fehlt': fehlt};

Map<String, Object?> team(String name, String farbe, String symbol) => {
  'name': name,
  'farbe': farbe,
  'symbol': symbol,
  'aktiv': true,
};

/// View of a lobby as the server sends it; `k1` is this phone and the host.
Map<String, Object?> lobby({
  Map<String, Object?>? spieler,
  Map<String, Object?>? teams,
  String gastgeber = 'k1',
}) => {
  'modus': 'klassisch',
  'zeitzone': 'Europe/Berlin',
  'gastgeber': gastgeber,
  'gastgeber_weg_seit': null,
  'regeln': regeln(),
  'regeln_version': 1,
  'regeln_vorher': null,
  'phase': 'lobby',
  'teams':
      teams ??
      {
        't1': team('Füchse', 'rot', 'kreis'),
        't2': team('Dachse', 'blau', 'quadrat'),
      },
  'spieler':
      spieler ??
      {
        'k1': person(team: 't1', bereit: true),
        'k2': person(team: 't2', bereit: true),
      },
  'reihenfolge': <String>[],
  'naechstes_team': null,
  'gestartet': null,
  'ende_grund': null,
  'stopps': <String>[],
  'eigener_standort_fehlt': false,
  'ohne_treppen': false,
  'notfall': null,
  'spieluhr': {'laeuft': false},
  'orte': <String, Object?>{},
  'runde': null,
  'ergebnisse': <Object?>[],
};

class HorchenderMotor implements Motor {
  final List<Signal> gefuehlt = [];

  @override
  Future<void> vibrieren(Signal signal) async => gefuehlt.add(signal);
}

class HorchenderLautsprecher implements Lautsprecher {
  final List<Signal> gehoert = [];

  @override
  Future<void> spielen(Signal signal, double lautstaerke) async =>
      gehoert.add(signal);

  @override
  Future<void> verstummen() async {}

  @override
  Future<void> schliessen() async {}
}

/// Area of the game as it is stored: without the sets of rules.
Map<String, Object?> spielGebiet() => gebietAntwort(const [
  [9.15, 47.65],
  [9.19, 47.65],
  [9.19, 47.67],
  [9.15, 47.67],
])..remove('regeln');

/// The app with a played server: requests, connection, map and phone.
class SpielUmgebung {
  new() {
    final karte = _karten.umgebung.server.weiteres!;
    server.weiteres = (methode, pfad, inhalt) {
      final antwort = _antwort(methode, pfad, inhalt);
      return antwort ?? karte(methode, pfad, inhalt);
    };
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    _karten.umgebung
      ..echterSpeicher = speicher
      ..motor = motor;
  }

  final KartenUmgebung _karten = KartenUmgebung();
  Umgebung get umgebung => _karten.umgebung;
  FalscherServer get server => umgebung.server;
  final spielserver = live.FalscherServer();
  final speicher = Speicher(NativeDatabase.memory());
  FalschesGeraet get geraet => _karten.geraet;
  final lautsprecher = HorchenderLautsprecher();
  final motor = HorchenderMotor();

  /// Bodies of the requests that change something.
  final List<(String, Map<String, Object?>?)> gesendet = [];
  Map<String, Object?> namen = {
    'k1': {'name': 'Mia', 'symbol': 'hase'},
    'k2': {'name': 'Ben', 'symbol': 'anker'},
  };
  Map<String, Object?>? statistik;
  Map<String, Object?>? rueckblick;
  List<Map<String, Object?>> meine = [];
  int mindestTeams = 2;
  bool mitEinladung = true;
  bool dabei = false;

  /// Stops and lines of the game; null: the server is still loading them.
  Map<String, Object?>? kartendaten = const {
    'halte': <Object?>[],
    'linien': <Object?>[],
    'umfang': {'halte': 'alle', 'linien': 'alle'},
  };

  /// Answers of the questions; the catalogue comes from `fragen_hilfe.dart`.
  List<Object?> katalog = [];
  Map<String, Object?> flaechen = {
    'runde': 1,
    'gesamt': null,
    'anteil': 0,
    'rand': null,
    'antworten': <Object?>[],
  };

  /// Pictures sent, with their address.
  final List<(String, Uint8List)> bilder = [];
  Uint8List foto = Uint8List(0);
  Exception? bildFehler;

  Future<Uint8List> _bild(
    String methode,
    String pfad, {
    Uint8List? bild,
    String? token,
  }) async {
    if (!server.netz) throw const KeinNetz();
    if (bildFehler case final f?) throw f;
    if (methode == 'GET') return foto;
    bilder.add((pfad, bild!));
    return Uint8List(0);
  }

  /// Thrown for the invitation instead of an answer.
  ServerFehler? einladungFehler;

  Object _blockiert(String methode, String pfad) {
    if (methode != 'GET') {
      final id = pfad.split('/').last;
      namen[id] = {...namen[id]! as Map, 'blockiert': methode == 'PUT'};
    }
    return <String, Object?>{
      'blockiert': [
        for (final MapEntry(:key, :value) in namen.entries)
          if ((value! as Map)['blockiert'] == true)
            {'id': key, 'name': (value as Map)['name']},
      ],
    };
  }

  Object? _antwort(String methode, String pfad, Map<String, Object?>? inhalt) {
    if (methode == 'POST' && !pfad.startsWith('/v1/konto')) {
      gesendet.add((pfad, inhalt));
    }
    if (pfad.startsWith('/v1/konto/blockiert')) {
      return _blockiert(methode, pfad);
    }
    switch ('$methode $pfad') {
      case 'GET /v1/spiele':
        return <String, Object?>{'spiele': meine};
      case 'POST /v1/spiele':
        return <String, Object?>{'spiel': spiel};
      case 'GET /v1/statistik':
        return statistik;
      case 'GET /v1/spiele/$spiel/rueckblick':
        return rueckblick;
      case 'POST /v1/testspiel':
        return <String, Object?>{'spiel': spiel, 'takt': 10};
      case 'GET /v1/spiele/$spiel':
        return <String, Object?>{
          'spiel': spiel,
          'name': null,
          'modus': 'klassisch',
          'mindest_teams': mindestTeams,
          'gebiet': {
            'name': 'Musterstadt',
            'flaeche_m2': 9e6,
            'zone': {'standard': 370, 'hoechstens': 1196},
          },
          'vorlagen': vorlagen(),
          'spieler': namen,
          'einladung': mitEinladung
              ? {
                  'code': code,
                  'link': 'https://schnapp.marlonmagdich.de/e/$code',
                  'gueltig_bis': '2099-06-08T10:00:00Z',
                }
              : null,
        };
      case 'POST /v1/spiele/$spiel/meldungen':
        return <String, Object?>{};
      case 'GET /v1/spiele/$spiel/karte':
        return <String, Object?>{'gebiet': spielGebiet(), 'daten': kartendaten};
      case 'GET /v1/spiele/$spiel/fragen':
        return <String, Object?>{'fragen': katalog};
      case 'GET /v1/spiele/$spiel/ausgeschlossen':
        return flaechen;
      case 'POST /v1/spiele/$spiel/einladung':
        mitEinladung = true;
        return <String, Object?>{};
      case 'POST /v1/einladung':
        if (einladungFehler case final f?) throw f;
        return <String, Object?>{
          'spiel': spiel,
          'name': null,
          'modus': 'klassisch',
          'gebiet': 'Musterstadt',
          'gastgeber': 'Ben',
          'spieler': 2,
          'laeuft': false,
          'dabei': dabei,
        };
      case 'POST /v1/einladung/annehmen':
        if (einladungFehler case final f?) throw f;
        return <String, Object?>{'spiel': spiel};
    }
    return null;
  }

  List<Override> get ersatz => [
    ..._karten.ersatz,
    leitungProvider.overrideWithValue(spielserver.oeffnen),
    bildServerProvider.overrideWithValue(_bild),
    lautsprecherProvider.overrideWithValue(lautsprecher),
  ];

  /// Actions the phone has sent, with their data.
  List<(String, Object?)> get aktionen => [
    for (final l in spielserver.leitungen)
      for (final a in l.aktionen) (a['was'] as String, a['daten']),
  ];

  Future<void> start(WidgetTester tester, {String? ort}) async {
    telefon(tester);
    if (ort != null) {
      tester.platformDispatcher.defaultRouteNameTestValue = ort;
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    }
    await tester.pumpWidget(
      ProviderScope(overrides: ersatz, child: const SchnappApp()),
    );
    await echt(tester);
  }

  /// Opens the game and greets the phone with [felder].
  Future<void> imSpiel(WidgetTester tester, Map<String, Object?> felder) async {
    await oeffnen(tester);
    begruesse(felder);
    await echt(tester);
  }

  /// From the start page into the game, not yet connected.
  Future<void> oeffnen(WidgetTester tester) async {
    meine = [
      {
        'spiel': spiel,
        'name': null,
        'gebiet': 'Musterstadt',
        'modus': 'klassisch',
        'stand': 'lobby',
        'gastgeber': true,
        'spieler': 2,
      },
    ];
    await start(tester);
    await tippe(tester, 'Musterstadt');
  }

  void begruesse(Map<String, Object?> felder, {int takt = 1}) =>
      spielserver.leitung.begruesse(felder: felder, takt: takt);

  Future<void> aendere(WidgetTester tester, Map<String, Object?> felder) async {
    spielserver.leitung.sage({'art': 'sicht', 'voll': false, 'felder': felder});
    await echt(tester);
  }

  /// Everything closed before the test ends, or timers stay behind.
  Future<void> ende(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The connection first ends its own work with the database
    await echt(tester);
    await tester.runAsync(speicher.close);
    await tester.pump(const Duration(seconds: 61));
  }
}

/// Records compare their parts only by identity.
Matcher paar(Object? erstes, Object? zweites) => isA<(Object?, Object?)>()
    .having((p) => p.$1, 'first', erstes)
    .having((p) => p.$2, 'second', zweites);

/// Database and connection run in real time. No settling: the eye and the stage may still move.
Future<void> echt(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
}

/// Real files take as long as the machine needs: wait for the result, not for a time.
Future<void> bis(WidgetTester tester, bool Function() fertig) async {
  for (var i = 0; i < 40 && !fertig(); i++) {
    await echt(tester);
  }
  expect(fertig(), isTrue, reason: 'still not there');
}

Future<void> tippe(WidgetTester tester, String text) async {
  final ziel = find.text(text).last;
  await tester.ensureVisible(ziel);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(ziel);
  await echt(tester);
}
