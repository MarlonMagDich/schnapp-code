import 'dart:ui';

import 'package:flutter/material.dart' show FilledButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bildzeit.dart';
import 'package:schnapp/karte/karten_test_seite.dart';
import 'package:schnapp/spiel/mess_effekte.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';

/// Frame [nummer], which builds and draws for the given milliseconds, after waiting [warten] for its turn.
FrameTiming _bild(int nummer, int bauen, int zeichnen, {int warten = 0}) {
  final los = warten * 1000;
  final gebaut = los + bauen * 1000;
  return FrameTiming(
    vsyncStart: 0,
    buildStart: los,
    buildFinish: gebaut,
    rasterStart: gebaut,
    rasterFinish: gebaut + zeichnen * 1000,
    rasterFinishWallTime: gebaut + zeichnen * 1000,
    frameNumber: nummer,
  );
}

/// [anzahl] equal frames from number [ab] on.
List<FrameTiming> _bilder(int ab, int anzahl, int ms) => [
  for (var i = 0; i < anzahl; i++) _bild(ab + i, 2, ms),
];

void main() {
  late int nummer;
  late FalscheKarte karte;

  setUp(() => nummer = 100);

  Future<void> oeffnen(WidgetTester tester) async {
    telefon(tester);
    final umgebung = KartenUmgebung();
    karte = umgebung.karte;
    await tester.pumpWidget(
      ProviderScope(
        overrides: umgebung.ersatz,
        child: rahmen(ruhig: true, KartenTestSeite(bildnummer: () => nummer)),
      ),
    );
    await tester.pumpAndSettle();
  }

  void melde(WidgetTester tester, List<FrameTiming> bilder) =>
      tester.binding.platformDispatcher.onReportTimings!(bilder);

  Future<void> beginnen(WidgetTester tester) async {
    await tester.tap(find.text('Runde starten'));
    await tester.pump();
    expect(find.text('Runde läuft …'), findsOneWidget);
  }

  /// The map alone ends with frame [ende], [antworten] are the frames after it; [spaet] arrives only after that.
  Future<void> beenden(
    WidgetTester tester,
    int ende, {
    List<FrameTiming> spaet = const [],
    List<FrameTiming> antworten = const [],
  }) async {
    nummer = ende;
    await tester.pump(Messrunden.laenge);
    await tester.pump();
    // The first tick only starts the clock of the effects
    await tester.pump();
    expect(karte.inhalt.dunkel.neu, isNotNull);
    if (antworten.isNotEmpty) {
      karte.auftrag!.onAngenommen!(const Duration(milliseconds: 7));
      melde(tester, antworten);
      nummer = antworten.last.frameNumber + 1;
    }
    await tester.pump(MessEffekte.laenge + const Duration(milliseconds: 1));
    await tester.pump();
    await tester.pump();
    if (spaet.isNotEmpty) melde(tester, spaet);
    expect(find.text('Runde läuft …'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Runde starten'), findsOneWidget);
  }

  Future<void> runde(WidgetTester tester, List<FrameTiming> bilder) async {
    await oeffnen(tester);
    await beginnen(tester);
    melde(tester, bilder);
    await beenden(tester, bilder.last.frameNumber + 1);
  }

  testWidgets('the map page judges by the limit of docs/gestaltung.md', (
    tester,
  ) async {
    // 8 ms each for building and drawing run in parallel: in time, although the span is 20 ms
    await runde(tester, [
      for (var i = 101; i <= 200; i++) _bild(i, 8, 8, warten: 4),
    ]);
    expect(
      find.text(
        'Runde 1, nur Karte: 100 Bilder, 90 % bis 8,0 ms, 99 % bis 8,0 ms: flüssig',
      ),
      findsOneWidget,
    );
  });

  testWidgets('two late frames in a hundred are too slow', (tester) async {
    await runde(tester, [..._bilder(101, 98, 8), ..._bilder(199, 2, 30)]);
    expect(find.textContaining('99 % bis 30,0 ms: zu langsam'), findsOneWidget);
  });

  testWidgets('a short pan says nothing', (tester) async {
    await runde(tester, _bilder(101, 59, 2));
    expect(
      find.textContaining(
        'nur Karte: 59 Bilder, 90 % bis 2,0 ms, 99 % bis 2,0 ms: zu wenig Bilder',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a round has all its frames, the late ones too, and no others', (
    tester,
  ) async {
    await oeffnen(tester);
    melde(tester, _bilder(1, 50, 90)); // before the first round
    await beginnen(tester);
    // 30 s at 120 Hz. Slow at the beginning: looking only at the last 1,200 frames would miss it
    melde(tester, [
      ..._bilder(
        90,
        11,
        90,
      ), // up to frame 100, reported late: not of this round
      ..._bilder(101, 100, 40),
      ..._bilder(201, 3400, 5),
    ]);
    await beenden(
      tester,
      3701,
      spaet: [..._bilder(3601, 100, 5), ..._bilder(3701, 20, 90)],
    );
    const erste =
        'Runde 1, nur Karte: 3600 Bilder, 90 % bis 5,0 ms, 99 % bis 40,0 ms: zu langsam';
    expect(find.text(erste), findsOneWidget);

    // Between the rounds nothing counts; the second one starts from zero
    melde(tester, _bilder(3721, 80, 90));
    nummer = 3800;
    await beginnen(tester);
    melde(tester, _bilder(3801, 1800, 6));
    await beenden(tester, 5601);
    expect(find.text(erste), findsOneWidget);
    expect(
      find.text(
        'Runde 2, nur Karte: 1800 Bilder, 90 % bis 6,0 ms, 99 % bis 6,0 ms: flüssig',
      ),
      findsOneWidget,
    );

    // A time that arrives even later still goes to its round
    nummer = 5700;
    melde(tester, [_bild(5600, 2, 7), _bild(3700, 2, 7)]);
    await tester.pump();
    expect(
      find.textContaining('Runde 1, nur Karte: 3601 Bilder'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Runde 2, nur Karte: 1801 Bilder'),
      findsOneWidget,
    );
  });

  testWidgets('no second round while one is running', (tester) async {
    await oeffnen(tester);
    await beginnen(tester);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await beenden(tester, 101);
    expect(find.textContaining('Runde 1, nur Karte: 0 Bilder'), findsOneWidget);
  });

  testWidgets('two taps before the next frame start one round', (tester) async {
    await oeffnen(tester);
    await tester.tap(find.text('Runde starten'));
    await tester.tap(find.text('Runde starten'));
    await tester.pump();
    expect(find.text('Runde läuft …'), findsOneWidget);
    melde(tester, _bilder(101, 1800, 5));
    await beenden(tester, 1901);
    expect(
      find.textContaining('Runde 1, nur Karte: 1800 Bilder'),
      findsOneWidget,
    );
    expect(find.textContaining('Runde 2'), findsNothing);
  });

  testWidgets('the answers count on their own, not with the map alone', (
    tester,
  ) async {
    await oeffnen(tester);
    await beginnen(tester);
    melde(tester, _bilder(101, 1800, 5));
    await beenden(tester, 1901, antworten: _bilder(1902, 700, 20));
    for (final zeile in [
      'Runde 1, nur Karte: 1800 Bilder, 90 % bis 5,0 ms, 99 % bis 5,0 ms: flüssig',
      'Runde 1, mit 30 Antworten: 700 Bilder, 90 % bis 20,0 ms, 99 % bis 20,0 ms: zu langsam',
      'Runde 1, Änderungen auf der Karte: 1, 90 % bis 7,0 ms, 99 % bis 7,0 ms',
    ]) {
      expect(find.text(zeile), findsOneWidget);
    }
    // Afterwards the map alone again, ready for the next round
    expect(karte.inhalt.dunkel.vorher, isNull);
    expect(karte.auftrag!.onAngenommen, isNull);
  });
}
