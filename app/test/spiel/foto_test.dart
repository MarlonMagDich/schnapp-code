import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/spiel/foto.dart';

import '../prototyp/falsches_geraet.dart';

void main() {
  const frage = FotoFrage(spiel: 'g1', fuer: 't2', runde: 1, nr: 4);
  const notiz = '{"spiel":"g1","fuer":"t2","runde":1,"nr":4}';
  late Directory ordner;
  late FalschesGeraet geraet;
  late Directory eigen;
  late Merker merker;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('foto');
    eigen = Directory('${ordner.path}/fotos/s1')..createSync(recursive: true);
    geraet = FalschesGeraet(ordner)
      ..kamera = (Directory('${ordner.path}/kamera')..createSync());
    merker = FluechtigerMerker()..merken('foto_ordner', 's1');
  });
  tearDown(() => ordner.deleteSync(recursive: true));

  FotoAusgang start() {
    final c = ProviderContainer(
      overrides: [
        merkerProvider.overrideWithValue(merker),
        geraetProvider.overrideWithValue(geraet),
      ],
    );
    addTearDown(c.dispose);
    return c.read(fotoAusgangProvider.notifier);
  }

  File lege(Directory wo, String name) =>
      File('${wo.path}/$name')..writeAsBytesSync([1]);

  test('recovery fails at the end of the game: all photos go anyway', () async {
    final wartend = lege(eigen, 'a.jpg');
    final original = lege(geraet.kamera!, 'b.jpg');
    merker.merken('foto_kamera', notiz);
    geraet.kameraFehler = PlatformException(code: 'kaputt');
    await start().leeren();
    expect(wartend.existsSync(), isFalse);
    expect(original.existsSync(), isFalse);
  });

  test('ended while the original was moved: gone at the end', () async {
    // The note on the question is already deleted, only the files are left
    lege(geraet.kamera!, 'b.jpg');
    lege(geraet.kamera!, 'scaled_b.jpg');
    final fremd = lege(geraet.kamera!, 'messung.csv');
    await start().leeren();
    expect(geraet.kamera!.listSync().map((f) => f.path), [fremd.path]);
  });

  test('the move fails: the original goes at the end', () async {
    eigen.deleteSync();
    final imWeg = File(eigen.path)..writeAsBytesSync([1]);
    geraet.foto = lege(geraet.kamera!, 'b.jpg');
    // Clearing before the capture would take the picture of the fake camera
    geraet.beimAufnehmen = () => lege(geraet.kamera!, 'b.jpg');
    final ausgang = start();
    await expectLater(
      ausgang.aufnehmen(frage),
      throwsA(isA<FileSystemException>()),
    );
    expect(geraet.kamera!.listSync(), hasLength(1));
    await ausgang.leeren();
    expect(geraet.kamera!.listSync(), isEmpty);
    imWeg.deleteSync();
  });

  Future<void> warten() async {
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  test('clearing up interrupted: finished at the next start', () async {
    lege(eigen, 'a.jpg');
    final original = lege(geraet.kamera!, 'b.jpg');
    merker
      ..merken('foto_ordner', null)
      ..merken('foto_aufraeumen', '{"ordner":["s1"],"kamera":true}');
    start();
    await warten();
    expect(eigen.existsSync(), isFalse);
    expect(original.existsSync(), isFalse);
    expect(merker.lesen('foto_aufraeumen'), isNull);
  });

  test(
    'clearing up fails: the retry leaves the photos of a later game',
    () async {
      final alt = lege(eigen, 'a.jpg');
      geraet
        ..ordnerFehler = const FileSystemException('kaputt')
        ..kameraFehler = PlatformException(code: 'kaputt');
      await start().leeren();
      expect(alt.existsSync(), isTrue);
      expect(merker.lesen('foto_aufraeumen'), isNotNull);

      // Later game: one photo waits without network, the app was ended behind the camera for another
      geraet
        ..ordnerFehler = null
        ..kameraFehler = null;
      final neu = Directory('${ordner.path}/fotos/s2')..createSync();
      final wartend = lege(neu, 'c.jpg');
      final verloren = lege(geraet.kamera!, 'd.jpg');
      geraet.verloren = verloren;
      merker
        ..merken('foto_ordner', 's2')
        ..merken('foto_kamera', notiz)
        ..merken(
          'foto_ausgang',
          jsonEncode([
            {'id': 'c', ...frage.json},
          ]),
        );
      final ausgang = start();
      await warten();
      expect(alt.existsSync(), isFalse);
      expect(wartend.existsSync(), isTrue);
      expect(verloren.existsSync(), isTrue);
      final geholt = await ausgang.verlorenes(frage);
      expect(geholt!.parent.path, neu.path);

      // Now nothing of the later game is in the camera folder any more
      start();
      await warten();
      expect(merker.lesen('foto_aufraeumen'), isNull);
      expect(wartend.existsSync(), isTrue);
      expect(geholt.existsSync(), isTrue);
    },
  );

  test('the game ends behind the camera: its photo does not stay', () async {
    final foto = lege(ordner, 'b.jpg');
    final ausgang = start();
    geraet
      ..foto = foto
      ..beimAufnehmen = ausgang.leeren;
    expect(await ausgang.aufnehmen(frage), isNull);
    expect(foto.existsSync(), isFalse);
  });

  test('the game ends while the capture waits for clearing up', () async {
    merker.merken('foto_aufraeumen', '{"ordner":["s0"],"kamera":true}');
    final foto = lege(ordner, 'b.jpg');
    var geoeffnet = false;
    geraet
      ..foto = foto
      ..beimAufnehmen = () => geoeffnet = true;
    final ausgang = start();
    final aufnahme = ausgang.aufnehmen(frage);
    final ende = ausgang.leeren();
    // The next game has its folder already
    merker.merken('foto_ordner', 's2');
    expect(await aufnahme, isNull);
    await ende;
    expect(geoeffnet, isFalse);
    expect(merker.lesen('foto_kamera'), isNull);
    expect(merker.lesen('foto_ordner'), 's2');
  });

  test('sent only after the end of its game: deleted, not kept', () async {
    final foto = lege(eigen, 'a.jpg');
    final ausgang = start();
    merker.merken('foto_ordner', 's2');
    await ausgang.senden(frage, foto);
    expect(foto.existsSync(), isFalse);
    expect(ausgang.state, isEmpty);
  });

  const naechste = FotoFrage(spiel: 'g2', fuer: 't2', runde: 1, nr: 1);

  test('captures of two games overlap: the later photo stays', () async {
    // The old request hangs in the recovery of an earlier photo
    merker.merken('foto_kamera', notiz);
    final haengt = Completer<void>();
    geraet.verlorenWartet = haengt.future;
    final ausgang = start();
    final alt = ausgang.aufnehmen(frage);
    await pumpEventQueue();
    final ende = ausgang.leeren();
    var geoeffnet = 0;
    final offen = Completer<void>();
    geraet
      ..kameraWartet = offen.future
      ..beimAufnehmen = () {
        geoeffnet++;
        geraet.foto = lege(geraet.kamera!, 'neu.jpg');
      };
    final neu = ausgang.aufnehmen(naechste);
    await warten();
    // The photo of the next game may lie in the camera folder when the old request goes on
    haengt.complete();
    expect(await alt, isNull);
    await ende;
    await warten();
    expect(geoeffnet, 1);
    expect(geraet.foto!.existsSync(), isTrue);
    offen.complete();
    final foto = await neu;
    expect(foto!.existsSync(), isTrue);
    expect(foto.parent.path, isNot(eigen.path));
    expect(geraet.kamera!.listSync(), isEmpty);
  });

  test('the old camera is still open: folders go, the new one waits', () async {
    final wartend = lege(eigen, 'a.jpg');
    final offen = Completer<void>();
    var geoeffnet = 0;
    geraet
      ..kameraWartet = offen.future
      ..beimAufnehmen = () {
        geoeffnet++;
        geraet.foto = lege(geraet.kamera!, '$geoeffnet.jpg');
      };
    final ausgang = start();
    final alt = ausgang.aufnehmen(frage);
    await warten();
    expect(geoeffnet, 1);
    final ende = ausgang.leeren();
    final neu = ausgang.aufnehmen(naechste);
    await warten();
    expect(wartend.existsSync(), isFalse);
    expect(geoeffnet, 1);
    offen.complete();
    expect(await alt, isNull);
    await ende;
    expect((await neu)!.existsSync(), isTrue);
    expect(geraet.kamera!.listSync(), isEmpty);
  });

  test('a camera error does not block the next capture', () async {
    final ausgang = start();
    geraet.kameraFehler = PlatformException(code: 'kaputt');
    await expectLater(
      ausgang.aufnehmen(frage),
      throwsA(isA<PlatformException>()),
    );
    geraet
      ..kameraFehler = null
      ..beimAufnehmen = () => geraet.foto = lege(geraet.kamera!, 'b.jpg');
    expect(await ausgang.aufnehmen(frage), isNotNull);
  });

  group('update from the version without folders', () {
    late Directory alle;
    setUp(() {
      alle = eigen.parent;
      merker.merken('foto_ordner', null);
    });

    void wartet(String id) => merker.merken(
      'foto_ausgang',
      jsonEncode([
        {'id': id, ...frage.json},
      ]),
    );

    test(
      'clearing up was interrupted: finished, waiting photo stays',
      () async {
        final alt = lege(alle, 'a.jpg');
        final neu = lege(alle, 'c.jpg');
        wartet('c');
        merker.merken('foto_aufraeumen', 'ja');
        final ausgang = start();
        expect(ausgang.state.single.id, 'c');
        await warten();
        expect(alt.existsSync(), isFalse);
        expect(neu.existsSync(), isTrue);
        expect(merker.lesen('foto_aufraeumen'), isNull);
      },
    );

    test('interrupted, then the game ends at once', () async {
      final alt = lege(alle, 'a.jpg');
      merker.merken('foto_aufraeumen', 'ja');
      await start().leeren();
      expect(alt.existsSync(), isFalse);
      expect(merker.lesen('foto_aufraeumen'), isNull);
    });

    test(
      'update during a game: its photos go at the end, later ones stay',
      () async {
        final wartend = lege(alle, 'c.jpg');
        final vorschau = lege(alle, 'd.jpg');
        wartet('c');
        geraet.ordnerFehler = const FileSystemException('kaputt');
        await start().leeren();
        expect(wartend.existsSync(), isTrue);

        geraet.ordnerFehler = null;
        final spaeter = lege(
          Directory('${alle.path}/s2')..createSync(),
          'e.jpg',
        );
        merker.merken('foto_ordner', 's2');
        wartet('e');
        start();
        await warten();
        expect(wartend.existsSync(), isFalse);
        expect(vorschau.existsSync(), isFalse);
        expect(spaeter.existsSync(), isTrue);
        expect(merker.lesen('foto_aufraeumen'), isNull);
      },
    );
  });
}
