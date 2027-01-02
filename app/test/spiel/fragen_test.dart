import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/spiel/fragen_seite.dart';

import 'fragen_hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';

void main() {
  setUpAll(() => initializeDateFormatting('de'));

  KartenInhalt inhalt(WidgetTester tester) =>
      tester.widget<KartenAnsicht>(find.byType(KartenAnsicht).last).inhalt;

  const hier = Ort(9.17, 47.66);
  final ort1 = {
    't1': {
      'ort': {'lat': 47.66, 'lon': 9.17},
      'zeit': '2027-06-01T09:59:50Z',
    },
  };

  Future<SpielUmgebung> sucher(
    WidgetTester tester, {
    Map<String, Object?> mehr = const {},
    List<Object?>? fragen,
  }) async {
    final u = rundenUmgebung()
      ..katalog = fragen ?? katalog()
      ..kartendaten = kartendatenMitOrten;
    await u.imSpiel(tester, {...runde(mehr: mehr), 'orte': ort1});
    return u;
  }

  testWidgets('menu: cost, reasons, circle on the map, question sent', (
    tester,
  ) async {
    final u = await sucher(tester, fragen: katalog(radarFaktor: 2));
    await tippe(tester, 'Frage stellen');
    expect(
      find.text('Für jede Antwort zieht Team Dachse Karten.'),
      findsOneWidget,
    );
    // Radar is open at once, with its circle around the own place
    expect(inhalt(tester).skizze.single.flaeche, isTrue);
    expect(
      find.textContaining('Team Dachse zieht 2 Karten und behält 1.'),
      findsOneWidget,
    );
    expect(find.textContaining('Antwort kommt nach 5 Minuten'), findsOneWidget);
    // The smallest one offers itself; the reason for a whole kind stands in its row
    expect(find.text('Radar 100 m fragen'), findsOneWidget);
    expect(
      find.text('Diese Frage gibt es im kleinen Spiel nicht.'),
      findsOneWidget,
    );
    expect(find.text('Frage'), findsNothing); // nothing of the unknown kind

    await tippe(tester, '500 m');
    expect(find.textContaining('zieht 4 Karten und behält 2.'), findsOneWidget);
    expect(find.textContaining('Sie zählt jetzt 2-fach'), findsOneWidget);
    final kreisNord = inhalt(tester).skizze.single.punkte.first;
    expect(entfernung(hier, kreisNord), closeTo(500, 1));

    await tippe(tester, 'Radar 500 m fragen');
    expect(
      u.aktionen.last,
      paar('frage_stellen', {
        'art': 'radar',
        'parameter': {'radius_m': 500},
      }),
    );
    expect(u.spielserver.leitung.aktionen.last['ort'], isNotNull);
    expect(find.byType(FragenSeite), findsNothing); // back on the map
    await u.ende(tester);
  });

  testWidgets('the game ends while the questions are open: award ceremony', (
    tester,
  ) async {
    final u = await sucher(tester);
    await tippe(tester, 'Frage stellen');
    expect(find.byType(FragenSeite), findsOneWidget);
    await u.aendere(tester, {...nachSpiel(), 'runde': null});
    await bis(tester, () => find.byType(FragenSeite).evaluate().isEmpty);
    await tester.pump(Dauer.auftrittMax);
    await tester.pump(Dauer.auftrittMax);
    await echt(tester);
    expect(find.text('Endstand'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('without a place nothing is asked and the page says why', (
    tester,
  ) async {
    final u = await sucher(tester);
    await tippe(tester, 'Frage stellen');
    u.geraet.ort = null;
    await tippe(tester, 'Radar 100 m fragen');
    expect(find.textContaining('ließ sich nicht bestimmen'), findsOneWidget);
    expect(u.aktionen.where((a) => a.$1 == 'frage_stellen'), isEmpty);
    await u.ende(tester);
  });

  testWidgets('places: nearest one, line, kinds without places in words', (
    tester,
  ) async {
    final u = await sucher(tester);
    await tippe(tester, 'Frage stellen');
    await tippe(tester, 'Vergleich');
    expect(
      find.textContaining('Euer nächster Ort ist „Stadtmuseum“'),
      findsOneWidget,
    );
    expect(
      find.text('Zoo, Flughafen: Davon gibt es in eurem Gebiet zu wenige.'),
      findsOneWidget,
    );
    expect(
      [
        for (final s in inhalt(tester).stellen)
          if (s.hervor) s.name,
      ],
      ['Stadtmuseum', ''],
    );
    await tippe(tester, 'Park');
    expect(find.textContaining('„Stadtpark“'), findsOneWidget);
    await tippe(tester, 'Vergleich Park fragen');
    expect(
      u.aktionen.last,
      paar('frage_stellen', {
        'art': 'vergleich',
        'parameter': {'ortsart': 'park'},
      }),
    );
    await u.ende(tester);
  });

  testWidgets(
    'the clock stands: one reason above all kinds, nothing to press',
    (tester) async {
      const steht = 'Gerade steht die Uhr.';
      final u = await sucher(
        tester,
        fragen: katalog(grund: ('uhr_steht', steht)),
      );
      await tippe(tester, 'Frage stellen');
      expect(find.text(steht), findsOneWidget);
      expect(find.textContaining(' fragen'), findsNothing);
      await u.aendere(tester, {
        'stopps': ['pause'],
      });
      await u.ende(tester);
    },
  );

  testWidgets('thermometer: start, way on the map, what is still missing', (
    tester,
  ) async {
    final u = await sucher(tester);
    await tippe(tester, 'Frage stellen');
    await tippe(tester, 'Thermometer');
    expect(find.textContaining('fragen'), findsNothing);
    await tippe(tester, 'Thermometer starten');
    expect(u.aktionen.last.$1, 'thermometer_beginnen');

    u.katalog = katalog(thermometer: true);
    await u.aendere(tester, {
      ...runde(
        mehr: {
          'thermometer': {
            't1': {'lat': 47.6573, 'lon': 9.17}, // 300 m further south
          },
        },
      ),
      'orte': ort1,
    });
    expect(find.text('Thermometer läuft'), findsOneWidget);
    expect(inhalt(tester).skizze.single.punkte, hasLength(2));
    await tippe(tester, 'Frage stellen');
    await tippe(tester, 'Thermometer');
    expect(find.text('Du bist 300 m vom Start entfernt.'), findsOneWidget);
    expect(find.text('Das reicht für 100 m.'), findsOneWidget);
    await tippe(tester, '500 m');
    expect(find.text('Für 500 m fehlen noch 200 m.'), findsOneWidget);
    await u.ende(tester);
  });

  group('Reichweite', () {
    const weg = 'POST /v1/spiele/$spiel/reichweite';

    testWidgets('timetables first, then the question, without a place', (
      tester,
    ) async {
      final u = await sucher(tester);
      final antwort = Completer<Object?>();
      u.server.langsam[weg] = antwort;
      await tippe(tester, 'Frage stellen');
      u.geraet.ort = null;
      await tippe(tester, 'Reichweite');
      expect(find.textContaining('zieht 4 Karten und behält 2.'), findsOne);
      expect(find.textContaining('nur einmal pro Runde'), findsOne);
      expect(find.textContaining('https://transitous.org/sources/'), findsOne);
      await tippe(tester, 'Reichweite fragen');
      expect(find.text('Fahrpläne werden durchsucht'), findsOne);
      expect(tester.widget<Auge>(find.byType(Auge)).art, AugenArt.suchen);
      expect(u.aktionen.where((a) => a.$1 == 'frage_stellen'), isEmpty);
      antwort.complete(<String, Object?>{'bereit': true});
      await echt(tester);
      expect(
        u.aktionen.last,
        paar('frage_stellen', {
          'art': 'reichweite',
          'parameter': <String, Object?>{},
        }),
      );
      expect(u.spielserver.leitung.aktionen.last['ort'], isNull);
      expect(find.byType(FragenSeite), findsNothing);
      await u.ende(tester);
    });

    testWidgets('no timetables: the reason stands there, nothing is asked', (
      tester,
    ) async {
      final u = await sucher(tester);
      final antwort = Completer<Object?>();
      u.server.langsam[weg] = antwort;
      await tippe(tester, 'Frage stellen');
      await tippe(tester, 'Reichweite');
      await tippe(tester, 'Reichweite fragen');
      u.katalog = katalog(
        reichweite: ('fahrplan_unvollstaendig', 'Dafür fehlen Fahrpläne.'),
      );
      antwort.completeError(
        const ServerFehler('fahrplan_unvollstaendig', 'Es fehlen Fahrpläne.'),
      );
      await echt(tester);
      expect(find.text('Es fehlen Fahrpläne.'), findsOne);
      expect(find.text('Dafür fehlen Fahrpläne.'), findsOne);
      await tippe(tester, 'Reichweite fragen'); // now without effect
      expect(u.server.anfragen.where((a) => a == weg), hasLength(1));
      expect(u.aktionen.where((a) => a.$1 == 'frage_stellen'), isEmpty);
      await u.ende(tester);
    });

    testWidgets('cancelled while loading: not asked any more', (tester) async {
      final u = await sucher(tester);
      final antwort = Completer<Object?>();
      u.server.langsam[weg] = antwort;
      await tippe(tester, 'Frage stellen');
      await tippe(tester, 'Reichweite');
      await tippe(tester, 'Reichweite fragen');
      await tester.pump(Dauer.geduld);
      await tippe(tester, 'Abbrechen');
      expect(find.text('Fahrpläne werden durchsucht'), findsNothing);
      antwort.complete(<String, Object?>{'bereit': true});
      await echt(tester);
      expect(u.aktionen.where((a) => a.$1 == 'frage_stellen'), isEmpty);
      await u.ende(tester);
    });

    testWidgets('rings from the start point, then the area gets dark', (
      tester,
    ) async {
      final u = await sucher(tester);
      u.flaechen = flaechen([(1, flaeche(hier, 490), hier)], mitOrt: false);
      u.spielserver.leitung.sage({
        'art': 'sicht',
        'voll': false,
        'felder': runde(
          mehr: {
            'antworten': [antwort('reichweite', 'gezeigt')],
          },
        ),
      });
      await echt(tester);
      expect(find.text('Auf der Karte'), findsOne);
      expect(find.textContaining('nicht zu erreichen'), findsOne);
      expect(inhalt(tester).skizze, isNotEmpty);
      expect(inhalt(tester).dunkel.neu, isNotNull);
      // The round ends in the middle of it: its page goes, the stage above runs on
      await u.aendere(
        tester,
        runde()
          ..['runde'] = null
          ..['phase'] = 'ende',
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await u.ende(tester);
    });
  });

  testWidgets('seekers wait with a clock, then words at once and the wave', (
    tester,
  ) async {
    final u = await sucher(
      tester,
      mehr: {
        'fragen': {
          't1': {
            'art': 'radar',
            'parameter': {'radius_m': 500},
            'foto': false,
            'faellig_s': 2700,
          },
        },
      },
    );
    expect(find.text('Eure Frage läuft'), findsOneWidget);
    expect(find.text('Seid ihr höchstens 500 m von uns weg?'), findsOneWidget);
    expect(find.text('Frage stellen'), findsNothing);
    expect(inhalt(tester).dunkel.vorher, isNull);

    final weg = flaeche(hier, 490);
    u.flaechen = flaechen([(1, weg, hier)]);
    u.spielserver.leitung.sage({
      'art': 'sicht',
      'voll': false,
      'felder': runde(
        mehr: {
          'antworten': [
            antwort('radar', 'nein', parameter: {'radius_m': 500}),
          ],
        },
      ),
    });
    await echt(tester);
    // The words do not wait for the effect
    expect(find.text('Nein'), findsOneWidget);
    expect(
      find.textContaining('weiter als 500 m vom Ort der Frage'),
      findsOneWidget,
    );
    expect(find.text('Überspringen'), findsOneWidget);
    expect(inhalt(tester).dunkel.neu, isNotNull);
    expect(inhalt(tester).dunkel.blende, lessThan(1));
    expect(inhalt(tester).skizze, isNotEmpty);
    expect(u.motor.gefuehlt, contains(Signal.antwort));

    // A touch anywhere ends it: the last state stands at once
    await tester.tapAt(const Offset(120, 28));
    await tester.pump();
    expect(find.text('Überspringen'), findsNothing);
    expect(inhalt(tester).dunkel.vorher, weg);
    expect(inhalt(tester).dunkel.neu, isNull);
    expect(inhalt(tester).dunkel.grenze, isNotNull);
    expect(inhalt(tester).skizze, isEmpty);
    expect(find.text('Noch möglich: 60 %'), findsOneWidget);
    await u.ende(tester);
  });

  testWidgets('reduced motion shows the last state without a stage', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final u = await sucher(tester);
    u.flaechen = flaechen([(1, flaeche(hier, 490), hier)]);
    await u.aendere(
      tester,
      runde(
        mehr: {
          'antworten': [
            antwort('radar', 'nein', parameter: {'radius_m': 500}),
          ],
        },
      ),
    );
    expect(find.text('Nein'), findsOneWidget);
    expect(find.text('Überspringen'), findsNothing);
    expect(inhalt(tester).dunkel.vorher, isNotNull);
    expect(inhalt(tester).skizze, isEmpty);
    // The screen reader hears the map in words
    expect(
      tester.widget<KartenAnsicht>(find.byType(KartenAnsicht)).beschreibung,
      contains('Die Mitte der Zone kann noch in 60 % des Gebiets liegen.'),
    );
    await u.ende(tester);
  });

  testWidgets('hiders see question and answer and send it early', (
    tester,
  ) async {
    final u = rundenUmgebung();
    await u.imSpiel(tester, runde(versteckt: true));
    await u.aendere(
      tester,
      runde(
        versteckt: true,
        mehr: {
          'fragen': {
            't2': {
              'art': 'radar',
              'parameter': {'radius_m': 1000},
              'foto': false,
              'faellig_s': 2700,
              'nr': 1,
              'antwort': 'ja',
            },
          },
        },
      ),
    );
    expect(find.text('Frage von Team Dachse'), findsOneWidget);
    expect(find.text('Seid ihr höchstens 1 km von uns weg?'), findsOneWidget);
    expect(find.text('Eure Antwort: „Ja“'), findsOneWidget);
    expect(u.motor.gefuehlt, contains(Signal.frage));
    await tippe(tester, 'Jetzt senden');
    expect(u.aktionen.last, paar('antwort_senden', {'fuer': 't2'}));
    await u.ende(tester);
  });

  group('photo', () {
    Map<String, Object?> gefragt({int nr = 4}) => runde(
      versteckt: true,
      mehr: {
        'fragen': {
          't2': {
            'art': 'foto',
            'parameter': {'motiv': 'baum'},
            'foto': true,
            'faellig_s': 2700,
            'nr': nr,
            'antwort': null,
          },
        },
      },
    );

    late Directory ordner;
    setUp(() => ordner = Directory.systemTemp.createTempSync('foto'));
    tearDown(() => ordner.deleteSync(recursive: true));

    List<File> dateien() => ordner.listSync().whereType<File>().toList();
    List<File> eigene(SpielUmgebung u) => u.geraet.fotos.existsSync()
        ? u.geraet.fotos.listSync(recursive: true).whereType<File>().toList()
        : const [];
    bool pruefend() => find.text('Passt das Foto?').evaluate().isNotEmpty;

    testWidgets('taken, checked and sent from a dead zone', (tester) async {
      final u = rundenUmgebung();
      final bild = File('${ordner.path}/bild.jpg')..writeAsBytesSync(winzig);
      u.geraet.foto = bild;
      await u.imSpiel(tester, gefragt());
      expect(
        find.text('Zeigt uns: Der nächste Baum oder Strauch'),
        findsOneWidget,
      );
      u.server.netz = false;
      await tippe(tester, 'Foto aufnehmen');
      await bis(tester, pruefend);
      expect(u.bilder, isEmpty);
      await tippe(tester, 'Foto senden');
      await bis(
        tester,
        () => find
            .textContaining('Dein Foto wird gesendet')
            .evaluate()
            .isNotEmpty,
      );
      expect(u.bilder, isEmpty);

      u.server.netz = true;
      await tester.pump(const Duration(seconds: 11));
      await bis(tester, () => u.bilder.isNotEmpty && eigene(u).isEmpty);
      await echt(tester);
      final (pfad, bytes) = u.bilder.single;
      expect(pfad, startsWith('/v1/spiele/g1/fotos?fuer=t2&runde=1&nr=4&id='));
      expect(bytes, winzig);
      expect(find.textContaining('Dein Foto wird gesendet'), findsNothing);
      await u.ende(tester);
    });

    testWidgets('no copy stays after sending, again or closing', (
      tester,
    ) async {
      final u = rundenUmgebung();
      File neu(String name) =>
          u.geraet.foto = File('${ordner.path}/$name')
            ..writeAsBytesSync(winzig);
      neu('eins.jpg');
      await u.imSpiel(tester, gefragt());
      await tippe(tester, 'Foto aufnehmen');
      await bis(tester, pruefend);
      expect(dateien(), isEmpty);
      final erstes = eigene(u).single.path;
      neu('zwei.jpg');
      await tippe(tester, 'Noch einmal aufnehmen');
      await bis(
        tester,
        () => pruefend() && eigene(u).every((f) => f.path != erstes),
      );
      expect(dateien(), isEmpty);
      expect(eigene(u), hasLength(1));
      await tester.binding.handlePopRoute();
      await bis(tester, () => eigene(u).isEmpty);
      neu('drei.jpg');
      await tippe(tester, 'Foto aufnehmen');
      await bis(tester, pruefend);
      await tippe(tester, 'Foto senden');
      await bis(tester, () => u.bilder.isNotEmpty && eigene(u).isEmpty);
      expect(u.bilder, hasLength(1));
      expect(dateien(), isEmpty);
      await u.ende(tester);
    });

    testWidgets('after a restart the photo returns to its own question', (
      tester,
    ) async {
      final u = rundenUmgebung();
      await u.imSpiel(tester, runde(versteckt: true));
      final merker =
          ProviderScope.containerOf(tester.element(find.byType(Scaffold).last))
              .read(merkerProvider)
            ..merken(
              'foto_kamera',
              '{"spiel":"g1","fuer":"t3","runde":1,"nr":5}',
            );
      u.geraet.verloren = File('${ordner.path}/bild.jpg')
        ..writeAsBytesSync(winzig);
      final zwei = gefragt();
      final r = zwei['runde']! as Map<String, Object?>;
      final fragen = r['fragen']! as Map<String, Object?>;
      fragen['t3'] = {...fragen['t2']! as Map<String, Object?>, 'nr': 5};
      await u.aendere(tester, zwei);
      await bis(tester, pruefend);
      await tippe(tester, 'Foto senden');
      await bis(tester, () => u.bilder.isNotEmpty);
      expect(u.bilder.single.$1, contains('fuer=t3&runde=1&nr=5'));
      expect(dateien(), isEmpty);
      expect(merker.lesen('foto_kamera'), isNull);
      await u.ende(tester);
    });

    testWidgets('refused: the reason stays until it is read', (tester) async {
      final u = rundenUmgebung()
        ..bildFehler = const ServerFehler(
          'keine_frage',
          'Diese Frage ist nicht mehr offen.',
        );
      u.geraet.foto = File('${ordner.path}/bild.jpg')..writeAsBytesSync(winzig);
      await u.imSpiel(tester, gefragt());
      await tippe(tester, 'Foto aufnehmen');
      await bis(tester, pruefend);
      await tippe(tester, 'Foto senden');
      await bis(
        tester,
        () => find.textContaining('kam nicht an').evaluate().isNotEmpty,
      );
      expect(
        find.text('Dein Foto kam nicht an: Diese Frage ist nicht mehr offen.'),
        findsOneWidget,
      );
      await tippe(tester, 'Verstanden');
      expect(find.textContaining('kam nicht an'), findsNothing);
      await u.ende(tester);
    });

    testWidgets('camera not allowed: said in words', (tester) async {
      final u = rundenUmgebung();
      u.geraet.kameraFehler = PlatformException(code: 'camera_access_denied');
      await u.imSpiel(tester, gefragt());
      await tippe(tester, 'Foto aufnehmen');
      expect(
        find.textContaining('darf die Kamera nicht benutzen'),
        findsOneWidget,
      );
      await u.ende(tester);
    });
  });

  testWidgets('list: every answer with its meaning and effect, map in words', (
    tester,
  ) async {
    final u = rundenUmgebung()
      ..kartendaten = kartendatenMitOrten
      ..foto = winzig;
    final eine = flaeche(hier, 490);
    u.flaechen = flaechen([(1, eine, hier), (2, null, hier), (3, null, hier)]);
    await u.imSpiel(
      tester,
      runde(
        mehr: {
          'antworten': [
            antwort('radar', 'nein', parameter: {'radius_m': 500}),
            antwort(
              'vergleich',
              'ja',
              nummer: 2,
              parameter: {'ortsart': 'museum'},
              ziel: 'Stadtmuseum',
              gueltig: false,
            ),
            antwort(
              'foto',
              {'foto': 'f1'},
              nummer: 3,
              parameter: {'motiv': 'himmel'},
            ),
          ],
        },
      ),
    );
    await tippe(tester, 'Alle Fragen (3)');
    expect(
      find.text('Museum: Ist „Stadtmuseum“ auch für euch am nächsten?'),
      findsOneWidget,
    );
    expect(find.textContaining('Gilt nicht mehr'), findsOneWidget);
    expect(find.text('Schließt 40 % des Gebiets aus'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Foto: Der Himmel')), findsOneWidget);
    expect(find.text('Karte in Worten'), findsOneWidget);
    expect(find.textContaining('kann noch in 60 % des Gebiets'), findsWidgets);
    await tippe(tester, 'Seid ihr höchstens 500 m von uns weg?');
    expect(inhalt(tester).dunkel.vorher, eine);
    expect(inhalt(tester).dunkel.grenze, isNull);
    await tippe(tester, 'Alle zusammen zeigen');
    expect(inhalt(tester).dunkel.grenze, isNotNull);
    await u.ende(tester);
  });
}
