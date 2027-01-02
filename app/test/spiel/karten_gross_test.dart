import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';

import '../gestaltung/hilfe.dart';

void main() {
  setUpAll(schriftenLaden);

  testWidgets('200 % on a narrow phone: full size, no word torn apart', (
    tester,
  ) async {
    telefon(tester, breite: 320, hoehe: 1600);
    final zerrissen = <String>{};
    for (final code in kartenArten.keys) {
      await tester.pumpWidget(
        rahmen(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(child: KartenTafel(Karte(code), gewaehlt: true)),
          ),
          text: 2,
        ),
      );
      expect(tester.takeException(), isNull, reason: code);
      for (final text in tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.descendant(
            of: find.byType(KartenTafel),
            matching: find.byType(Text),
          ),
          matching: find.byType(RichText),
        ),
      )) {
        expect(text.textScaler.scale(10), 20, reason: code);
        // What must stay on one line: everything between spaces and hyphens
        for (final m in RegExp(
          r'[^\s–-]+',
        ).allMatches(text.text.toPlainText())) {
          final oben = {
            for (final b in text.getBoxesForSelection(
              TextSelection(baseOffset: m.start, extentOffset: m.end),
            ))
              b.top.round(),
          };
          if (oben.length > 1) zerrissen.add(m[0]!);
        }
      }
    }
    expect(zerrissen, isEmpty);
  });
}
