import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/mitteilung/buch.dart';

/// Takes the lock in an isolate of its own, as the background part of the app does.
Future<void> _andere((SendPort, bool) auftrag) async {
  final (an, stirbt) = auftrag;
  await Tuer.allein(() async {
    an.send('drin');
    if (stirbt) Isolate.exit();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    an.send('fertig');
  });
}

void main() {
  test('one after the other, also between isolates', () async {
    final post = ReceivePort();
    final verlauf = <Object?>[];
    final drin = Completer<void>();
    post.listen((was) {
      verlauf.add(was);
      if (!drin.isCompleted) drin.complete();
    });
    await Isolate.spawn(_andere, (post.sendPort, false));
    await drin.future;
    await Future.wait([
      for (final n in [1, 2])
        Tuer.allein(() async {
          verlauf.add('an $n');
          await Future<void>.delayed(const Duration(milliseconds: 30));
          verlauf.add('ab $n');
        }),
    ]);
    post.close();
    expect(verlauf.take(2), ['drin', 'fertig']);
    final rest = verlauf.skip(2).map((x) => '$x'.split(' ')).toList();
    expect(rest.map((x) => x[0]), ['an', 'ab', 'an', 'ab']);
    expect(rest[0][1], rest[1][1]);
  });

  test('an isolate that has ended does not block for ever', () async {
    final post = ReceivePort();
    await Isolate.spawn(_andere, (post.sendPort, true));
    await post.first;
    expect(await Tuer.allein(() async => 1), 1);
    expect(IsolateNameServer.lookupPortByName('schnapp/mitteilung'), isNull);
  });

  test(
    'a hanging one keeps it until it ends, those who wait give up',
    () async {
      const kurz = Duration(milliseconds: 100);
      final haengt = Completer<void>();
      final verlauf = <String>[];
      await expectLater(
        Tuer.allein(() async {
          await haengt.future;
          verlauf.add('alt');
        }, laengstens: kurz),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        Tuer.allein(() async => verlauf.add('zu früh'), laengstens: kurz),
        throwsA(isA<TimeoutException>()),
      );
      final neu = Tuer.allein(() async => verlauf.add('neu'));
      await Future<void>.delayed(kurz);
      expect(verlauf, isEmpty);
      haengt.complete();
      await neu;
      expect(verlauf, ['alt', 'neu']);
    },
  );

  test(
    'several find the ended one at once: still one after the other',
    () async {
      final post = ReceivePort();
      await Isolate.spawn(_andere, (post.sendPort, true));
      await post.first;
      final verlauf = <Object?>[];
      final alle = ReceivePort();
      final fertig = Completer<void>();
      alle.listen((was) {
        verlauf.add(was);
        if (verlauf.length == 8) fertig.complete();
      });
      for (var n = 0; n < 4; n++) {
        await Isolate.spawn(_andere, (alle.sendPort, false));
      }
      await fertig.future;
      alle.close();
      expect(verlauf, [
        for (var n = 0; n < 4; n++) ...['drin', 'fertig'],
      ]);
    },
  );

  test('a failure opens it again', () async {
    await expectLater(
      Tuer.allein<void>(() async => throw StateError('x')),
      throwsStateError,
    );
    expect(await Tuer.allein(() async => 2), 2);
  });
}
