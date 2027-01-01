import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/live/speicher.dart';

import '../gestaltung/hilfe.dart';
import '../karte/hilfe.dart';
import '../prototyp/falsches_geraet.dart';
import 'hilfe.dart';
import 'reise.dart';

/// The phone of the second journey in `code/server/tests/reise.py`: one person alone plays a whole test game
/// against the simulated players of a real server, seeking first and then hiding.
void main() {
  final u = Platform.environment;

  testWidgets(
    'a whole test game alone',
    (tester) async {
      HttpOverrides.global = null; // a real connection
      final ordner = Directory(u['REISE_ORDNER']!);
      final speicher = Speicher(NativeDatabase.memory());
      final karte = FalscheKarte();
      final geraet = FalschesGeraet(ordner);
      telefon(tester);

      bool da(String text) => find.text(text).evaluate().isNotEmpty;
      String seite() => tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .join(' | ');
      Future<void> bis(String was, bool Function() fertig) async {
        final uhr = Stopwatch()..start();
        while (!fertig()) {
          if (uhr.elapsed > const Duration(seconds: 60)) {
            fail('waits for: $was. On the page: ${seite()}');
          }
          await echt(tester);
        }
      }

      /// Only if the button is there and can be used just now.
      Future<bool> druecke(String text) async {
        final knopf = find.widgetWithText(Knopf, text);
        if (knopf.evaluate().isEmpty ||
            tester.widget<Knopf>(knopf.last).onPressed == null) {
          return false;
        }
        await tippe(tester, text);
        return true;
      }

      await tester.pumpWidget(
        reiseApp(
          token: u['REISE_TOKEN']!,
          speicher: speicher,
          lautsprecher: HorchenderLautsprecher(),
          geraet: geraet,
          karte: karte,
        ),
      );
      await bis('start page', () => da('Allein ausprobieren'));
      await tippe(tester, 'Allein ausprobieren');
      await tippe(tester, 'Hier bei mir starten');

      final gesehen = <String>{};
      final wo = File('${ordner.path}/mitte');
      final uhr = Stopwatch()..start();
      var fragen = 0;
      var unterwegs = false;
      var versteckt = false;
      while (!da('Endstand')) {
        if (uhr.elapsed > const Duration(seconds: 240)) {
          fail('not over. Seen: $gesehen. On the page: ${seite()}');
        }
        await echt(tester);
        for (final text in [
          'Testspiel: Zeit läuft 60-mal so schnell',
          'Ihr sucht',
          'Ihr seid versteckt seit',
          'Nächste Runde starten',
        ]) {
          if (da(text)) gesehen.add(text);
        }
        if (await druecke('Nächste Runde starten')) {
          unterwegs = false;
          continue;
        }
        // Hiding: walk a little, hide, and agree when they are there
        if (!versteckt && da('Hier verstecken')) {
          final ab = Ort(geraet.ort!.$2, geraet.ort!.$1);
          karte.auftrag!.onTippen!(kreis(ab, 300, ecken: 4).first);
          await bis('the figure', () => karte.inhalt.stellen.isEmpty);
          versteckt = await druecke('Hier verstecken');
          continue;
        }
        if (await druecke('Ja, sie haben uns')) {
          gesehen.add('bestaetigt');
          continue;
        }
        // Seeking: two questions, then to where the hiders are, and claim inside their zone
        if (find
            .textContaining('Du bist in ihrer Zone')
            .evaluate()
            .isNotEmpty) {
          if (await druecke('Gefunden!')) {
            await tippe(tester, 'Ja, wir haben sie');
            gesehen.add('gemeldet');
          }
        } else if (fragen < 2 && await druecke('Frage stellen')) {
          // The first radius offered, whatever fits this area
          final fragenKnopf = find.byWidgetPredicate(
            (w) => w is Knopf && RegExp(r'^Radar .* fragen$').hasMatch(w.text),
          );
          await bis('the questions', () => fragenKnopf.evaluate().isNotEmpty);
          await tippe(tester, tester.widget<Knopf>(fragenKnopf).text);
          fragen++;
        } else if (fragen == 2 && !unterwegs && wo.existsSync()) {
          final [lat, lon] = (jsonDecode(wo.readAsStringSync()) as List)
              .cast<double>();
          karte.auftrag!.onTippen!(Ort(lon, lat));
          unterwegs = true;
        }
      }
      expect(gesehen, {
        'Testspiel: Zeit läuft 60-mal so schnell',
        'Ihr sucht',
        'Ihr seid versteckt seit',
        'Nächste Runde starten',
        'bestaetigt',
        'gemeldet',
      });
      expect(find.text('Testspiel'), findsOneWidget);
      expect(geraet.quelle, isNull, reason: 'the phone was located');
      await tester.pump(const Duration(seconds: 5));
      await tippe(tester, 'Zur Startseite');
      await tippe(tester, 'Statistik');
      await bis('empty statistics', () => da('Noch kein Spiel zu Ende'));

      await tester.pumpWidget(const SizedBox());
      await echt(tester);
      await tester.runAsync(speicher.close);
      await tester.pump(const Duration(seconds: 61));
    },
    skip: u['REISE_TOKEN'] == null,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
