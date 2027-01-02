import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/einstellungen/einstellungen_seite.dart';
import 'package:schnapp/einstellungen/konto_loeschen_seite.dart';
import 'package:schnapp/einstellungen/mitteilungen_seite.dart';
import 'package:schnapp/einstellungen/wege_seite.dart';
import 'package:schnapp/konto/anfang_seiten.dart';
import 'package:schnapp/konto/anmelden_seite.dart';
import 'package:schnapp/konto/einfuehrung_seite.dart';
import 'package:schnapp/konto/hinweis_seite.dart';
import 'package:schnapp/konto/profil_seite.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';

/// Comparison pictures: light, dark, and 200 % text on a narrow phone. Renew after a wanted change:
/// flutter test --update-goldens test/konto/bilder_test.dart
void main() {
  setUpAll(schriftenLaden);

  final seiten = <String, (Widget, double)>{
    'willkommen': (const WillkommenSeite(), 844),
    'alter': (const AlterSeite(), 844),
    'zu-jung': (const ZuJungSeite(), 844),
    'anmelden': (const AnmeldenSeite(neu: false), 844),
    'konto-erstellen': (const AnmeldenSeite(neu: true), 844),
    'hinweis': (const HinweisSeite(), 844),
    'profil': (const ProfilSeite(), 844),
    'einfuehrung': (const EinfuehrungSeite(), 844),
    'einstellungen': (const EinstellungenSeite(), 1500),
    'mitteilungen': (const MitteilungenSeite(), 1300),
    'wege': (const WegeSeite(), 844),
    'konto-loeschen': (const KontoLoeschenSeite(), 844),
    'hilfe': (const HilfeSeite(), 844),
  };

  for (final MapEntry(key: name, value: (seite, hoehe)) in seiten.entries) {
    for (final (art, dunkel, text) in [
      ('hell', false, 1.0),
      ('dunkel', true, 1.0),
      ('gross', false, 2.0),
    ]) {
      testWidgets('$name $art', (tester) async {
        final gross = text > 1;
        telefon(
          tester,
          breite: gross ? 320 : 390,
          hoehe: gross ? hoehe * 2.2 : hoehe,
        );
        final u = Umgebung(angemeldet: name != 'zu-jung');
        u.anmeldung.wege = {...u.anmeldung.wege};
        u.server
          ..konto = FalscherServer.fertig()
          ..spiele = [
            for (final (id, titel, frei) in [
              ('a', 'Ostertour durch Köln', true),
              ('b', null, true),
              ('c', 'Silvester', false),
            ])
              {
                'id': id,
                'name': titel,
                'beginn': '2026-12-01T10:00:00+00:00',
                'orte': 312,
                'loeschbar': frei,
              },
          ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: u.ersatz,
            child: rahmen(dunkel: dunkel, text: text, ruhig: true, seite),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('bilder/$name-$art.png'),
        );
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
