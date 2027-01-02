import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/spiel/effekt.dart';
import 'package:schnapp/spiel/flaechen.dart' as f;
import 'package:schnapp/spiel/karte_in_worten.dart';
import 'package:schnapp/spiel/mess_effekte.dart';

import '../gestaltung/bildzeit_hilfe.dart';
import '../gestaltung/hilfe.dart';

/// The worst the server sends (`flaechen.py`): 30 answers, 12,000 corners together, 4,000 at the edge.
void main() {
  const hier = Ort(9.17, 47.66);
  const gebiet = Grenzen(9.05, 47.58, 9.29, 47.74);
  const form = [
    [
      [Ort(9.05, 47.58), Ort(9.29, 47.58), Ort(9.29, 47.74), Ort(9.05, 47.74)],
    ],
  ];
  final mess = MessEffekte(gebiet);
  final gesamt = mess.gesamt;
  final flaechen = f.Flaechen(
    runde: 1,
    gesamt: gesamt,
    anteil: 0.7,
    rand: mess.rand,
    antworten: const [],
  );

  final arten = {for (final e in mess.effekte) e.frage.art.name: e};

  KartenInhalt inhalt(AntwortEffekt e, double t) => KartenInhalt(
    gebiet: form,
    dunkel: Verdunkelung(vorher: e.vorher, neu: gesamt, blende: e.blende(t)),
    skizze: e.formen(t),
    stellen: e.stellen(t),
  );

  for (final MapEntry(key: name, value: e) in arten.entries) {
    test('$name: own picture, ends in the last state', () {
      expect(e.formen(0.5), isNotEmpty);
      expect(e.formen(1), isEmpty);
      expect((e.blende(0), e.blende(0.5), e.blende(1)), (0, 0, 1));
      for (final teil in e.formen(0.5)) {
        expect(
          teil.punkte.every((o) => o.laenge.isFinite && o.breite.isFinite),
          isTrue,
        );
      }
    });

    test('$name: a frame sends only the sketch, never the large areas', () {
      final erst = inhalt(e, 0.4).quellen();
      final dann = inhalt(e, 0.41).quellen(erst);
      expect(
        [
          for (final q in dann.entries)
            if (!identical(q.value, erst[q.key])) q.key,
        ],
        ['skizze'],
      );
      final punkte = e.formen(0.5).fold(0, (n, teil) => n + teil.punkte.length);
      expect(punkte, lessThan(1000));
    });
  }

  test('the measurement is as large as the largest answer of the server', () {
    int ecken(Map<String, Object?> g) => (g['coordinates']! as List)
        .expand((teil) => teil as List)
        .fold(0, (n, ring) => n + (ring as List).length - 1);
    expect(arten.keys, [
      'radar',
      'thermometer',
      'vergleich',
      'entfernung',
      'tentakel',
    ]);
    expect((gesamt['coordinates']! as List).length, 30);
    expect((ecken(gesamt), ecken(mess.rand)), (12000, 4000));
    final ende = mess.bei(1, gebiet: form);
    expect(ende.dunkel.vorher, same(gesamt));
    expect(ende.dunkel.grenze, same(mess.rand));
    expect(ende.skizze, isEmpty);
  });

  testWidgets('30 answers: the effect stays within the frame time', (
    tester,
  ) async {
    telefon(tester);
    final e = arten['entfernung']!;
    final lauf = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 1500),
    );
    Map<String, KartenQuelle>? quellen;
    await tester.pumpWidget(
      rahmen(
        AnimatedBuilder(
          animation: lauf,
          builder: (_, _) {
            quellen = inhalt(e, lauf.value).quellen(quellen);
            return const SizedBox.expand();
          },
        ),
      ),
    );
    final zeiten = await messeAufbau(
      tester,
      start: () async {
        lauf.stop();
        lauf.forward(from: 0).ignore();
      },
    );
    await tester.pumpWidget(const SizedBox());
    lauf.dispose();
    erwarteLeicht(zeiten);
  });

  test('30 answers: the map in words is quick', () {
    const grenze = Duration(milliseconds: 60);
    Duration messen() {
      final uhr = Stopwatch()..start();
      KarteInWorten(gebiet: form, flaechen: flaechen, hier: hier);
      return uhr.elapsed;
    }

    for (var i = 0; i < 5; i++) {
      messen(); // warm-up
    }
    // A busy machine slows many tries down, slower code all of them: the fastest quarter has to be
    // within the limit, so that no single outlier decides
    final zeiten = [for (var i = 0; i < 40; i++) messen()]..sort();
    final viertel = zeiten[9];
    debugPrint(
      'Map in words: best ${zeiten.first.inMicroseconds / 1000} ms, '
      'quarter ${viertel.inMicroseconds / 1000} ms, '
      'median ${zeiten[20].inMicroseconds / 1000} ms',
    );
    expect(viertel, lessThan(grenze));
  });
}
