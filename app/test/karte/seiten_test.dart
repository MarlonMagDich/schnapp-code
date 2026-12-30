import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/gebiet_seite.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/offline_zeile.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/karte/zone_seite.dart';
import 'package:schnapp/konto/server.dart';

import '../gestaltung/hilfe.dart';
import 'hilfe.dart';

void main() {
  late KartenUmgebung u;
  final fertig = <GebietWahl>[];

  Future<void> start(
    WidgetTester tester,
    Widget seite, {
    double text = 1,
    double breite = 390,
  }) async {
    telefon(tester, breite: breite);
    await tester.pumpWidget(
      ProviderScope(
        overrides: u.ersatz,
        child: rahmen(ruhig: true, text: text, seite),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> gebiet(WidgetTester tester) =>
      start(tester, GebietSeite(onFertig: fertig.add));

  Future<void> tippe(WidgetTester tester, Finder ziel) async {
    await tester.ensureVisible(ziel);
    await tester.pumpAndSettle();
    await tester.tap(ziel);
    await tester.pumpAndSettle();
  }

  Future<void> karte(WidgetTester tester, List<Ort> orte) async {
    for (final o in orte) {
      u.karte.auftrag!.onTippen!(o);
      await tester.pump();
    }
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }

  bool bereit(WidgetTester tester, String text) =>
      tester.widget<Knopf>(find.widgetWithText(Knopf, text)).onPressed != null;

  setUp(() {
    u = KartenUmgebung();
    fertig.clear();
  });

  testWidgets('place: search, boundary, take over', (tester) async {
    await gebiet(tester);
    expect(find.text('© OpenStreetMap, OpenMapTiles'), findsOneWidget);
    expect(find.textContaining('Satellit'), findsNothing);
    expect(bereit(tester, 'Gebiet übernehmen'), isFalse);
    await tester.enterText(find.byType(TextField), 'Muster');
    expect(u.gesucht, isEmpty, reason: 'never while typing');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(u.gesucht, ['Muster']);
    await tippe(tester, find.text('Musterstadt'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('9 km²'), findsOneWidget);
    expect(find.text('Passt für 2 bis 4 Stunden'), findsOneWidget);
    expect(u.karte.fahrten.last, isA<Grenzen>());
    expect(u.karte.inhalt.gebiet, isNotEmpty);
    await tippe(tester, find.text('Gebiet übernehmen'));
    expect(fertig.single.eingabe, {
      'art': 'ort',
      'osm': 'R1',
      'name': 'Musterstadt',
    });
  });

  testWidgets('a place without boundary becomes a circle, and says so', (
    tester,
  ) async {
    await gebiet(tester);
    await tester.enterText(find.byType(TextField), 'Muster');
    await tippe(tester, find.byTooltip('Suchen'));
    await tippe(tester, find.text('Musterhof'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(
      find.textContaining('Für „Musterhof“ gibt es keine Grenze'),
      findsOneWidget,
    );
    expect(u.geprueft.single['art'], 'umkreis');
    expect(u.karte.inhalt.kreisMitte, const Ort(9.2, 47.1));
  });

  testWidgets('circle: tap, drag, slider', (tester) async {
    await gebiet(tester);
    await tippe(tester, find.text('Umkreis'));
    await karte(tester, const [Ort(9, 47)]);
    expect(u.geprueft.last, {
      'art': 'umkreis',
      'mitte': [9.0, 47.0],
      'radius_m': 3000,
    });
    u.karte.auftrag!.onZiehen!('mitte', const Ort(9.01, 47), ende: false);
    await tester.pump();
    expect(u.karte.inhalt.kreisMitte, const Ort(9.01, 47));
    expect(u.geprueft, hasLength(1), reason: 'only when let go');
    u.karte.auftrag!.onZiehen!('mitte', const Ort(9.02, 47), ende: true);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(4);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(u.geprueft, hasLength(2), reason: 'one check for both changes');
    expect(u.geprueft.last['mitte'], [9.02, 47.0]);
    expect(u.geprueft.last['radius_m'], 1000);
  });

  testWidgets('drawing with undo, refusing crossed lines', (tester) async {
    await gebiet(tester);
    await tippe(tester, find.text('Zeichnen'));
    final hoehe = tester.getSize(find.byType(KartenAnsicht)).height;
    await karte(tester, const [Ort(9, 47)]);
    expect(find.text('Noch 2 Ecken, dann ist es ein Gebiet.'), findsOneWidget);
    await karte(tester, const [Ort(9.1, 47)]);
    expect(
      find.text('Noch eine Ecke, dann ist es ein Gebiet.'),
      findsOneWidget,
    );
    expect(u.geprueft, isEmpty);
    await karte(tester, const [Ort(9.1, 47.1), Ort(9, 47.1)]);
    expect((u.geprueft.last['punkte']! as List).length, 4);
    expect(
      tester.getSize(find.byType(KartenAnsicht)).height,
      hoehe,
      reason: 'the map stays where the finger is',
    );
    u.karte.auftrag!.onZiehen!('0', const Ort(9.2, 47.05), ende: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('kreuzen'), findsOneWidget);
    expect(
      u.karte.inhalt.zeichnung.first,
      const Ort(9, 47),
      reason: 'the corner goes back',
    );
    await tippe(tester, find.byTooltip('Rückgängig'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect((u.geprueft.last['punkte']! as List).length, 3);
    u.karte.auftrag!.onPunkt!('1');
    await tester.pumpAndSettle();
    expect(u.karte.inhalt.gewaehlt, 1);
    await tippe(tester, find.byTooltip('Ecke löschen'));
    expect(u.karte.inhalt.zeichnung, hasLength(2));
    expect(bereit(tester, 'Gebiet übernehmen'), isFalse);
  });

  testWidgets('blocked area: draw, see, remove', (tester) async {
    await gebiet(tester);
    await tippe(tester, find.text('Umkreis'));
    await karte(tester, const [Ort(9, 47)]);
    await tippe(tester, find.text('Bereich ausschließen'));
    expect(find.text('Gebiet übernehmen'), findsNothing);
    expect(bereit(tester, 'Bereich ausschließen'), isFalse);
    await karte(tester, const [Ort(9, 47), Ort(9.01, 47), Ort(9.01, 47.01)]);
    expect(u.karte.inhalt.sperrt, isTrue);
    expect(u.geprueft, hasLength(1));
    await tippe(tester, find.widgetWithText(Knopf, 'Bereich ausschließen'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(u.geprueft.last['ohne'], [
      [
        [9.0, 47.0],
        [9.01, 47.0],
        [9.01, 47.01],
      ],
    ]);
    expect(u.karte.inhalt.gesperrt, hasLength(1));
    await tippe(
      tester,
      find.byTooltip('Ausgeschlossenen Bereich 1 wieder erlauben'),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(u.geprueft.last.containsKey('ohne'), isFalse);
  });

  testWidgets('no network and refused areas in words, with a way on', (
    tester,
  ) async {
    await gebiet(tester);
    await tippe(tester, find.text('Umkreis'));
    u.fehler = const KeinNetz();
    await karte(tester, const [Ort(9, 47)]);
    expect(find.textContaining('Kein Netz'), findsOneWidget);
    expect(bereit(tester, 'Gebiet übernehmen'), isFalse);
    u.fehler = const ServerFehler(
      'gebiet_zu_klein',
      'Das Gebiet ist zu klein.',
    );
    await tippe(tester, find.text('Noch einmal versuchen'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Das Gebiet ist zu klein.'), findsOneWidget);
    u.fehler = null;
    await karte(tester, const [Ort(9, 47.1)]);
    expect(bereit(tester, 'Gebiet übernehmen'), isTrue);
  });

  final muster = Spielgebiet.vonJson(
    gebietAntwort([
      [9.0, 47.0],
      [9.04, 47.0],
      [9.04, 47.03],
      [9.0, 47.03],
    ]),
  );

  testWidgets('zone: slider, example circle, centre', (tester) async {
    final wahl = <ZonenWahl>[];
    await start(tester, ZoneSeite(gebiet: muster, onFertig: wahl.add));
    expect(find.text('Beispiel: Verschieb den Kreis'), findsOneWidget);
    expect(find.text('400 m'), findsOneWidget);
    expect(u.karte.inhalt.kreisRadius, 400);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(
      zonenStufen(muster).length - 1,
    );
    await tester.pumpAndSettle();
    expect(u.karte.inhalt.kreisRadius, 1000);
    expect(find.text('1 km'), findsOneWidget);
    u.karte.auftrag!.onZiehen!('mitte', const Ort(9.01, 47.01), ende: true);
    await tester.pump();
    expect(u.karte.inhalt.kreisMitte, const Ort(9.01, 47.01));
    u.karte.auftrag!.onTippen!(const Ort(9.5, 47));
    await tester.pump();
    expect(
      u.karte.inhalt.kreisMitte,
      const Ort(9.01, 47.01),
      reason: 'outside the area',
    );
    await tippe(tester, find.text('Bahnhof'));
    await tippe(tester, find.text('Zone übernehmen'));
    expect(wahl.single, (radius: 1000, mitte: Zonenmitte.bahnhof));
  });

  Kartendaten netz(String halte, String linien) => Kartendaten(
    halte: const [
      Halt('Markt', Ort(9.02, 47.02), ['bus']),
    ],
    linien: const [
      Linie('1', 'bus', [
        [Ort(9, 47), Ort(9.02, 47.02)],
      ]),
    ],
    orte: const [],
    umfangHalte: halte,
    umfangLinien: linien,
  );

  testWidgets('lines and stops are off until somebody wants them', (
    tester,
  ) async {
    Widget ansicht(Kartendaten? netz) => KartenAnsicht(
      steuerung: Kartensteuerung(),
      start: muster.grenzen,
      mitNetz: true,
      netz: netz,
    );
    await start(tester, ansicht(netz('alle', 'alle')));
    expect(u.karte.inhalt.netz, isNull);
    await tippe(tester, find.byTooltip('Karte anpassen'));
    await tippe(tester, find.text('Linien und Haltestellen'));
    expect(u.karte.inhalt.netz, isNotNull);
    await tippe(tester, find.text('Linien und Haltestellen'));
    expect(u.karte.inhalt.netz, isNull);
    for (final (daten, text) in [
      (null, 'Wird noch geladen'),
      (netz('bahn', 'bahn'), 'nur Bahnen und Fähren'),
      (netz('bahn', 'keine'), 'nur Haltestellen'),
      (netz('fern', 'ubahn'), 'nur bekannte Bahnhöfe und U-Bahnen'),
      (netz('fern', 'keine'), 'nur bekannte Bahnhöfe und keine Linien'),
      (netz('keine', 'ubahn'), 'nur Linien'),
      (netz('bahn', 'fehlt'), 'gerade nicht vollständig'),
      (netz('fehlt', 'fehlt'), 'gerade nicht vollständig'),
      (netz('keine', 'keine'), 'zu groß'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await start(tester, ansicht(daten));
      await tippe(tester, find.byTooltip('Karte anpassen'));
      expect(find.textContaining(text), findsOneWidget);
    }
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
      isNull,
    );
  });

  testWidgets('the map opens anywhere, with one switch and no satellite', (
    tester,
  ) async {
    for (final mitte in const [
      Ort(36.82, -1.29), // Nairobi
      Ort(139.76, 35.68), // Tokyo
      Ort(179.99, -17), // across the date line
    ]) {
      final gebiet = Grenzen(
        mitte.laenge - 0.05,
        mitte.breite - 0.05,
        mitte.laenge + 0.05,
        mitte.breite + 0.05,
      );
      await tester.pumpWidget(const SizedBox());
      await start(
        tester,
        KartenAnsicht(
          steuerung: Kartensteuerung(),
          start: gebiet,
          mitNetz: true,
        ),
      );
      expect(u.karte.auftrag!.start, gebiet);
      expect(u.karte.fahrten, isEmpty, reason: 'nothing moves it elsewhere');
      await tippe(tester, find.byTooltip('Karte anpassen'));
      expect(find.byType(SwitchListTile), findsOneWidget);
      expect(
        find.textContaining(RegExp('satellit', caseSensitive: false)),
        findsNothing,
      );
    }
  });

  testWidgets('without network the last style, without any a way on', (
    tester,
  ) async {
    u.umgebung.server.netz = false;
    await start(tester, GebietSeite(onFertig: fertig.add));
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.textContaining('Ohne Netz lässt sich die Karte nicht laden'),
      findsOneWidget,
    );
    u.umgebung.server.netz = true;
    await tippe(
      tester,
      find.descendant(
        of: find.byType(KartenAnsicht),
        matching: find.byType(Knopf),
      ),
    );
    expect(u.karte.auftrag!.stil, endsWith('/karte/stil/hell_1.json'));
    // Next start in a dead zone
    await tester.pumpWidget(const SizedBox());
    u.umgebung.server.netz = false;
    u.karte.auftrag = null;
    await start(tester, GebietSeite(onFertig: fertig.add));
    expect(u.karte.auftrag!.stil, endsWith('/karte/stil/hell_1.json'));
  });

  group('offline map', () {
    /// The stand-in takes 100 ms per download, and nothing moves meanwhile.
    Future<void> warte(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> zeile(WidgetTester tester, Grenzen grenzen) => start(
      tester,
      SingleChildScrollView(
        child: OfflineZeile(name: 'spiel', grenzen: grenzen),
      ),
    );

    testWidgets('light and dark, then delete', (tester) async {
      await zeile(tester, muster.grenzen);
      expect(find.textContaining('Euer Gebiet ist'), findsNothing);
      await tester.tap(find.text('Karte laden'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Karte wird geladen: 45 %'), findsOneWidget);
      await warte(tester);
      expect(find.text('Die Karte ist auf deinem Handy.'), findsOneWidget);
      expect({for (final k in u.speicher.karten) k.dunkel}, {true, false});
      expect(u.speicher.stufen, [14, 14]);
      await tippe(tester, find.text('Vom Handy löschen'));
      expect(u.speicher.karten, isEmpty);
      expect(find.text('Karte laden'), findsOneWidget);
    });

    testWidgets('large areas say that detail is missing', (tester) async {
      await zeile(tester, Grenzen.um(kreis(const Ort(10, 51), 60000)));
      expect(
        find.textContaining('Viele kleine Wege und Häuser fehlen'),
        findsOneWidget,
      );
    });

    testWidgets('more bytes than allowed: less detail, and it says so', (
      tester,
    ) async {
      u.speicher.passtBis = 12;
      await zeile(tester, muster.grenzen);
      await tippe(tester, find.text('Karte laden'));
      await warte(tester);
      expect(u.speicher.stufen, [14, 13, 12, 12]);
      expect(
        find.textContaining('Viele kleine Wege und Häuser fehlen'),
        findsOneWidget,
      );
      expect(find.text('Die Karte ist auf deinem Handy.'), findsOneWidget);
    });

    testWidgets('failed: words and another try', (tester) async {
      u.speicher.kaputt = true;
      await zeile(tester, muster.grenzen);
      await tippe(tester, find.text('Karte laden'));
      await warte(tester);
      expect(
        find.textContaining('Das Laden hat nicht geklappt'),
        findsOneWidget,
      );
      u.speicher.kaputt = false;
      await tippe(tester, find.text('Karte laden'));
      await warte(tester);
      expect(find.text('Die Karte ist auf deinem Handy.'), findsOneWidget);
    });
  });
}
