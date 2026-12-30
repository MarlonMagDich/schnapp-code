import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bildzeit.dart';

/// Time for building, layout and painting per frame at 60 Hz, without a phone. Finds views
/// that rebuild too much. The raster time and the limit for users only show on a phone:
/// `messeBilder`, gallery → „Bildzeiten messen“.
///
/// [start] begins the same motion anew. It runs three times and each frame keeps its best
/// time: other programs on the machine only ever make a frame slower.
Future<Bildzeiten> messeAufbau(
  WidgetTester tester, {
  required Future<void> Function() start,
  Duration dauer = const Duration(milliseconds: 1500),
}) async {
  const bild = Duration(microseconds: 16667);
  final beste = List.filled(
    dauer.inMicroseconds ~/ bild.inMicroseconds,
    const Duration(days: 1),
  );
  final uhr = Stopwatch();
  for (var runde = 0; runde < 3; runde++) {
    await start();
    for (var i = 0; i < beste.length; i++) {
      uhr
        ..reset()
        ..start();
      await tester.pump(bild);
      if (uhr.elapsed < beste[i]) beste[i] = uhr.elapsed;
    }
  }
  return Bildzeiten(beste);
}

/// Debug builds are many times slower than what users get: this only catches gross mistakes.
void erwarteLeicht(Bildzeiten zeiten) {
  debugPrint('$zeiten');
  expect(zeiten.genug, isTrue, reason: '$zeiten');
  expect(zeiten.p90, lessThan(Bildzeiten.grenze99), reason: '$zeiten');
}
