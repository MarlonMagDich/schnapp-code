import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/live/leitung.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';

import 'falscher_server.dart';

void main() {
  late FalscherServer server;
  late Speicher speicher;
  late LiveVerbindung live;
  late List<bool> geholt;
  var jetzt = DateTime.utc(2027, 6, 1, 12);

  LiveVerbindung neu({Duration frist = const Duration(seconds: 20)}) =>
      LiveVerbindung(
        quittungFrist: frist,
        spiel: 'g1',
        speicher: speicher,
        token: ({erneuern = false}) async {
          geholt.add(erneuern);
          return 't';
        },
        oeffnen: server.oeffnen,
        uhr: () => jetzt,
      );

  /// Waits in real time until [bedingung] holds.
  Future<void> bis(FutureOr<bool> Function() bedingung) async {
    for (var i = 0; !await bedingung(); i++) {
      if (i > 1000) fail('waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<FalscheLeitung> verbunden({bool begruessen = true}) async {
    final vorher = server.leitungen.length;
    live.jetztVersuchen();
    await bis(() {
      live.jetztVersuchen();
      return server.leitungen.length > vorher &&
          server.leitung.bekommen.isNotEmpty;
    });
    if (begruessen) {
      server.leitung.begruesse();
      await bis(() => live.stand.value.netz == Netz.verbunden);
    }
    return server.leitung;
  }

  Future<List<Wartend>> wartend() => speicher.nachzuegler('g1').first;

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    jetzt = DateTime.utc(2027, 6, 1, 12);
    server = FalscherServer();
    speicher = Speicher(NativeDatabase.memory());
    geholt = [];
    live = neu();
  });

  tearDown(() async {
    await live.schliessen();
    await speicher.close();
  });

  test('signs in, stores messages and names the last one again', () async {
    unawaited(live.starten());
    var l = await verbunden();
    expect(l.bekommen.single, {
      'art': 'anmelden',
      'protokoll': protokoll,
      'token': 't',
      'spiel': 'g1',
      'chat': <String, Object?>{},
    });
    l.melde([1, 2, 3]);
    await bis(() async => await speicher.letzteNr('g1') == 3);
    await l.schliessen();
    l = await verbunden();
    expect(
      l.bekommen.first,
      allOf(containsPair('nr', 3), containsPair('strom', 's1')),
    );
    // Another numbering: everything anew
    await l.schliessen();
    l = (await verbunden(begruessen: false))
      ..begruesse(strom: 's2', vonVorn: true)
      ..melde([1]);
    await bis(() async => await speicher.letzteNr('g1') == 1);
    expect((await speicher.verlauf('g1').first).single['nr'], 1);
  });

  test('parts of the view change, the rest stays, also offline', () async {
    unawaited(live.starten());
    final l = await verbunden(begruessen: false);
    l
      ..begruesse(felder: {'phase': 'suchen', 'stopps': <String>[]})
      ..sage({
        'art': 'sicht',
        'voll': false,
        'felder': {
          'stopps': ['pause'],
        },
      });
    await bis(() => live.stand.value.sicht?.stopps.length == 1);
    expect(live.stand.value.sicht!.phase, 'suchen');
    await live.schliessen();
    server.erreichbar = false;
    live = neu();
    unawaited(live.starten());
    await bis(() => live.stand.value.netz == Netz.offline);
    expect(live.stand.value.sicht!.stopps, ['pause']);
    expect(live.stand.value.konto, 'k1');
  });

  test('actions wait without network, survive a restart, keep order', () async {
    final ordner = Directory.systemTemp.createTempSync('schnapp');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final datei = File('${ordner.path}/db.sqlite');
    speicher = Speicher(NativeDatabase(datei));
    server.erreichbar = false;
    live = neu();
    unawaited(live.starten());
    await live.tun(AktionArt.fundMelden);
    jetzt = jetzt.add(const Duration(minutes: 1));
    await live.tun(AktionArt.fundZurueckziehen);
    await live.tun(AktionArt.pausieren);
    expect(await wartend(), hasLength(3));

    // The app is closed and opened again
    await live.schliessen();
    await speicher.close();
    speicher = Speicher(NativeDatabase(datei));
    server.erreichbar = true;
    live = neu();
    jetzt = jetzt.add(const Duration(minutes: 9));
    unawaited(live.starten());
    final l = await verbunden();
    await bis(() => l.aktionen.length == 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(l.aktionen, hasLength(1), reason: 'the next one after the receipt');
    final erste = l.aktionen.single;
    expect(erste['was'], 'fund_melden');
    expect(
      DateTime.parse(erste['gesendet'] as String)
          .difference(DateTime.parse(erste['zeit'] as String)),
      const Duration(minutes: 10),
    );
    l.quittiere(erste['id'] as String);
    await bis(() => l.aktionen.length == 2);
    l.quittiere(l.aktionen.last['id'] as String);
    await bis(() => l.aktionen.length == 3);
    l.quittiere(l.aktionen.last['id'] as String);
    await bis(() async => (await wartend()).isEmpty);
    expect(l.aktionen.map((a) => a['was']), [
      'fund_melden',
      'fund_zurueckziehen',
      'pausieren',
    ]);
  });

  test('lost receipt: the same id again', () async {
    unawaited(live.starten());
    var l = await verbunden();
    await live.tun(AktionArt.pausieren);
    await bis(() => l.aktionen.isNotEmpty);
    final id = l.aktionen.single['id'];
    await l.schliessen();
    l = await verbunden();
    await bis(() => l.aktionen.isNotEmpty);
    expect(l.aktionen.single['id'], id);
    l.quittiere(id as String);
    await bis(() async => (await wartend()).isEmpty);
  });

  test('refused: stays with the reason until read, the next goes on', () async {
    unawaited(live.starten());
    final l = await verbunden();
    await live.tun(AktionArt.pausieren);
    await live.tun(AktionArt.fortsetzen);
    await bis(() => l.aktionen.length == 1);
    l.quittiere(l.aktionen.last['id'] as String, fehler: 'uhr_steht');
    await bis(() => l.aktionen.length == 2);
    l.quittiere(l.aktionen.last['id'] as String);
    await bis(() async => (await wartend()).length == 1);
    final a = (await wartend()).single;
    expect((a.was, a.abgelehnt), ('pausieren', 'Text zu uhr_steht'));
    await live.gelesen(a.id);
    expect(await wartend(), isEmpty);
  });

  test('not possible right now: kept for later', () async {
    unawaited(live.starten());
    final l = await verbunden();
    await live.tun(AktionArt.pausieren);
    await bis(() => l.aktionen.length == 1);
    l.quittiere(
      l.aktionen.last['id'] as String,
      fehler: 'nicht_verfuegbar',
      endgueltig: false,
    );
    await bis(() async => (await wartend()).single.versuche == 1);
    expect((await wartend()).single.abgelehnt, isNull);
  });

  test('of several waiting locations only the newest is sent', () async {
    server.erreichbar = false;
    unawaited(live.starten());
    for (final lat in [1.0, 2.0, 3.0]) {
      await live.tun(AktionArt.standort, ort: {'lat': lat, 'lon': 0});
      if (lat == 1) await live.tun(AktionArt.fundMelden);
    }
    expect((await wartend()).single.was, 'fund_melden');
    server.erreichbar = true;
    final l = await verbunden();
    await bis(() => l.aktionen.length == 1);
    l.quittiere(l.aktionen.last['id'] as String);
    await bis(() => l.aktionen.length == 2);
    expect(l.aktionen.last['ort'], {'lat': 3.0, 'lon': 0});
    // A refused location bothers nobody
    l.quittiere(l.aktionen.last['id'] as String, fehler: 'uhr_steht');
    await bis(() async => await speicher.naechste('g1') == null);
    expect(await wartend(), isEmpty);
  });

  test('emergency overtakes everything, chat waits for the game', () async {
    server.erreichbar = false;
    unawaited(live.starten());
    await live.tun(AktionArt.chatSenden, daten: {'an': 'alle', 'text': 'x'});
    await live.tun(AktionArt.fundMelden);
    await live.tun(AktionArt.notfallAusloesen);
    server.erreichbar = true;
    final l = await verbunden();
    for (var i = 1; i <= 3; i++) {
      await bis(() => l.aktionen.length == i);
      l.quittiere(l.aktionen.last['id'] as String);
    }
    expect(l.aktionen.map((a) => a['was']), [
      'notfall_ausloesen',
      'fund_melden',
      'chat_senden',
    ]);
  });

  test('chat: stored, replaced, last change named per chat', () async {
    Map<String, Object?> n(String id, int stand, String? text, String? team) =>
        {
          'id': id,
          'team': team,
          'spieler': 'k2',
          'nr': 1,
          'stand': stand,
          'text': text,
          'zeit': '2027-06-01T10:00:00Z',
        };
    unawaited(live.starten());
    var l = await verbunden();
    l
      ..sage({
        'art': 'chat',
        'liste': [n('a', 1, 'eins', null), n('b', 4, 'Team', 't1')],
      })
      ..sage({
        'art': 'chat',
        'liste': [n('a', 2, null, null)],
      });
    await bis(() async => (await speicher.chatStaende('g1'))['alle'] == 2);
    final chat = await speicher.chatVerlauf('g1').first;
    expect(
      {for (final x in chat) x.id: (x.inhalt, x.gelesen)},
      {'a': (null, true), 'b': ('Team', false)},
    );
    await l.schliessen();
    l = await verbunden();
    expect(l.bekommen.first['chat'], {'alle': 2, 't1': 4});
    // Whoever is no longer in the game keeps no messages
    l.sage({'art': 'fehler', 'fehler': 'nicht_dabei', 'meldung': 'M'});
    await bis(() => live.stand.value.netz == Netz.beendet);
    expect(await speicher.chatStaende('g1'), isEmpty);
  });

  test('storage of the version before gets the chat, keeps the rest', () async {
    final ordner = Directory.systemTemp.createTempSync('schnapp');
    addTearDown(() => ordner.deleteSync(recursive: true));
    final datei = File('${ordner.path}/db.sqlite');
    speicher = Speicher(NativeDatabase(datei));
    server.erreichbar = false;
    live = neu();
    unawaited(live.starten());
    await live.tun(AktionArt.fundMelden);
    await live.schliessen();
    await speicher.customStatement('DROP TABLE nachrichten');
    await speicher.customStatement('PRAGMA user_version = 1');
    await speicher.close();

    speicher = Speicher(NativeDatabase(datei));
    live = neu();
    expect((await wartend()).single.was, 'fund_melden');
    expect(await speicher.chatStaende('g1'), isEmpty);
  });

  test(
    'dead line: no receipt, never closed; delivered over the next',
    () async {
      live = neu(frist: const Duration(milliseconds: 100));
      unawaited(live.starten());
      final l = await verbunden();
      l.schliesst = false;
      await live.tun(AktionArt.fundBestaetigen);
      await bis(() => l.aktionen.length == 1);
      // Nothing ends the old line here: the app has to give it up by itself
      final neue = await verbunden();
      await bis(() => neue.aktionen.length == 1);
      expect(neue.aktionen.single['id'], l.aktionen.first['id']);
      neue.quittiere(neue.aktionen.single['id'] as String);
      await bis(() async => (await wartend()).isEmpty);
      expect(l.aktionen, hasLength(1));
    },
  );

  test(
    'line closed while sending: no error, delivered over the next',
    () async {
      live = neu(frist: const Duration(milliseconds: 100));
      unawaited(live.starten());
      final l = await verbunden();
      l.zu = true;
      await live.tun(AktionArt.fundBestaetigen);
      final neue = await verbunden();
      await bis(() => neue.aktionen.length == 1);
      expect(l.aktionen, isEmpty);
    },
  );

  test('clock of the phone set back in between', () async {
    server.erreichbar = false;
    unawaited(live.starten());
    await live.tun(AktionArt.fundMelden);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    jetzt = jetzt.subtract(const Duration(days: 3));
    server.erreichbar = true;
    final l = await verbunden();
    await bis(() => l.aktionen.isNotEmpty);
    final a = l.aktionen.single;
    final alter = DateTime.parse(a['gesendet'] as String)
        .difference(DateTime.parse(a['zeit'] as String));
    expect(alter, greaterThanOrEqualTo(const Duration(milliseconds: 60)));
    expect(alter, lessThan(const Duration(seconds: 10)));
  });

  test('time of the server despite a wrong clock', () async {
    jetzt = DateTime.utc(2030);
    unawaited(live.starten());
    await verbunden();
    expect(jetzt.add(live.stand.value.versatz), DateTime.utc(2027, 6, 1, 10));
  });

  for (final code in endgueltigeFehler) {
    test('final error ${code.code}: no further attempt', () async {
      unawaited(live.starten());
      final l = await verbunden();
      l.melde([1]);
      await bis(() async => await speicher.letzteNr('g1') == 1);
      l.sage({'art': 'fehler', 'fehler': code.code, 'meldung': 'M'});
      await bis(() => live.stand.value.netz == Netz.beendet);
      expect((live.stand.value.ende, live.stand.value.meldung), (code, 'M'));
      live.jetztVersuchen();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.leitungen, hasLength(1));
      // Whoever is no longer in the game keeps nothing of it
      expect(
        await speicher.stand('g1'),
        code == FehlerCode.nichtDabei ? isNull : isNotNull,
      );
    });
  }

  test('sign-in refused: once again with a fresh one, then the end', () async {
    unawaited(live.starten());
    for (var i = 0; i < 2; i++) {
      final l = await verbunden(begruessen: false);
      l.sage({'art': 'fehler', 'fehler': 'anmeldung_ungueltig'});
      await l.schliessen();
    }
    await bis(() => live.stand.value.netz == Netz.beendet);
    expect(geholt, [false, true]);
  });

  test('unknown things from a newer server do no harm', () async {
    unawaited(live.starten());
    final l = await verbunden();
    l
      ..sage({'art': 'neuheit'})
      ..sage({'art': 'fehler', 'fehler': 'neuer_fehler'})
      ..melde([1]);
    await bis(() async => await speicher.letzteNr('g1') == 1);
    expect(live.stand.value.netz, Netz.verbunden);
    expect(EreignisArt.von('neuheit'), EreignisArt.unbekannt);
  });

  test('ids are random UUIDs', () {
    final ids = {for (var i = 0; i < 500; i++) neueKennung()};
    expect(ids, hasLength(500));
    final muster = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    expect(ids.every(muster.hasMatch), isTrue);
  });
}
