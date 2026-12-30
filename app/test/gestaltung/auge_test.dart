import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';

import 'hilfe.dart';

void main() {
  test('every cycle ends where it began, without a jump on repeat', () {
    for (final art in AugenArt.values) {
      final (a, b) = (AugenPose.bei(art, 0), AugenPose.bei(art, 1));
      expect((a.blick - b.blick).distance, lessThan(0.01), reason: art.name);
      expect(a.lid, closeTo(b.lid, 0.01), reason: art.name);
      expect(a.auge, closeTo(b.auge, 0.01), reason: art.name);
      expect(a.pupille, closeTo(b.pupille, 0.01), reason: art.name);
    }
  });

  test('the pupil always stays inside the eye', () {
    for (final art in AugenArt.values) {
      for (var i = 0; i <= 200; i++) {
        final p = AugenPose.bei(art, i / 200);
        expect(p.blick.distance + p.pupille, lessThanOrEqualTo(p.auge + 0.01));
      }
    }
  });

  testWidgets('rests between cycles; only searching runs on', (tester) async {
    for (final art in AugenArt.values) {
      await tester.pumpWidget(rahmen(Auge(key: ValueKey(art), art: art)));
      await tester.pump();
      await tester.pump(
        AugenZeit.zyklus(art) + const Duration(milliseconds: 1),
      );
      expect(
        tester.hasRunningAnimations,
        art == AugenArt.suchen,
        reason: art.name,
      );
    }
    await tester.pumpWidget(
      rahmen(ruhig: true, const Auge(art: AugenArt.suchen)),
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('changes its mood while running', (tester) async {
    for (final art in [...AugenArt.values, ...AugenArt.values.reversed]) {
      await tester.pumpWidget(rahmen(Auge(art: art)));
      await tester.pump(const Duration(milliseconds: 90));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(rahmen(const SizedBox()));
    await tester.pumpAndSettle();
  });

  test('drawing commands of one frame take well under a millisecond', () {
    var t = 0.0;
    final maler = AugenMaler(
      pose: () => AugenPose.bei(AugenArt.suchen, t),
      farben: Farben.hell,
    );
    void bild() {
      final aufnahme = PictureRecorder();
      maler.paint(Canvas(aufnahme), const Size.square(148));
      aufnahme.endRecording().dispose();
    }

    for (var i = 0; i < 500; i++) {
      bild();
    }
    final uhr = Stopwatch()..start();
    for (var i = 0; i < 2000; i++) {
      t = i / 2000;
      bild();
    }
    final us = uhr.elapsedMicroseconds / 2000;
    debugPrint('eye: ${us.toStringAsFixed(1)} µs per frame');
    expect(us, lessThan(1000));
  });
}
