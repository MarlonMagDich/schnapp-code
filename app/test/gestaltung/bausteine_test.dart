import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';

import 'hilfe.dart';

void main() {
  testWidgets('every part fits at double text size on a small phone', (
    tester,
  ) async {
    telefon(tester, breite: 320, hoehe: 2400);
    await tester.pumpWidget(
      rahmen(
        text: 2,
        ListView(
          children: [
            Knopf('Hier verstecken', icon: Icons.place, onPressed: () {}),
            Umschalter(
              werte: const {0: 'Stunden', 1: 'Ein Tag', 2: 'Mehrere Tage'},
              wert: 1,
              onChanged: (_) {},
            ),
            Zeile('Suchradius', wert: '500 Meter', onTap: () {}),
            const Eingabe(
              name: 'Name',
              hinweis: 'Den sehen alle',
              fehler: 'Fehlt',
            ),
            Regler(
              name: 'Lautstärke',
              wert: 0.5,
              text: (w) => '${(w * 100).round()} %',
              onChanged: (_) {},
            ),
            SchalterZeile('Vibration', an: true, onChanged: (_) {}),
            const Zeittafel(Duration(hours: 12, minutes: 3), knapp: true),
            const Plakette('1× pro Runde', icon: Icons.repeat),
            const TeamName(Team.gelb, 'Die Unsichtbaren vom Bodensee'),
            Reiterleiste(
              offen: 0,
              onChanged: (_) {},
              reiter: const [
                Reiter('Karte', Icons.map_outlined, Icons.map),
                Reiter('Fragen', Icons.help_outline, Icons.help, neu: 120),
              ],
            ),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a loading button keeps its text and takes no taps', (
    tester,
  ) async {
    var getippt = 0;
    await tester.pumpWidget(
      rahmen(Knopf('Weiter', laedt: true, onPressed: () => getippt++)),
    );
    await tester.tap(find.text('Weiter'));
    expect(getippt, 0);
    expect(find.bySemanticsLabel(RegExp('Lädt')), findsOneWidget);
  });

  testWidgets('dialog: only the yes button returns true', (tester) async {
    final antworten = <bool>[];
    await tester.pumpWidget(
      rahmen(
        Builder(
          builder: (context) => Knopf(
            'Los',
            onPressed: () async => antworten.add(
              await frageNach(
                context,
                titel: 'Spiel verlassen?',
                text: 'Dein Team spielt ohne dich weiter.',
                ja: 'Verlassen',
                gefahr: true,
              ),
            ),
          ),
        ),
      ),
    );
    for (final antwort in ['Verlassen', 'Abbrechen', null]) {
      await tester.tap(find.text('Los'));
      await tester.pumpAndSettle();
      antwort == null
          ? await tester.tapAt(const Offset(5, 5))
          : await tester.tap(find.text(antwort));
      await tester.pumpAndSettle();
    }
    expect(antworten, [true, false, false]);
  });

  testWidgets('sheet stays above the keyboard', (tester) async {
    telefon(tester);
    await tester.pumpWidget(
      rahmen(
        Builder(
          builder: (context) => Knopf(
            'Los',
            onPressed: () => zeigeBlatt<void>(
              context,
              titel: 'Name ändern',
              inhalt: (_) => const Eingabe(name: 'Name'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Los'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byType(TextField)).dy, lessThan(544));
  });

  testWidgets('countdown runs by the given clock and says the time in words', (
    tester,
  ) async {
    var jetzt = DateTime.utc(2027);
    await tester.pumpWidget(
      rahmen(
        Countdown(
          ende: jetzt.add(const Duration(minutes: 1, seconds: 1)),
          jetzt: () => jetzt,
        ),
      ),
    );
    expect(find.bySemanticsLabel('noch 1 Minute'), findsOneWidget);
    expect(find.byIcon(Icons.hourglass_bottom), findsNothing);
    jetzt = jetzt.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(find.bySemanticsLabel('noch 58 Sekunden'), findsOneWidget);
    expect(find.byIcon(Icons.hourglass_bottom), findsOneWidget);
    jetzt = jetzt.add(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.bySemanticsLabel('Zeit abgelaufen'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('team marks say colour, symbol and player', (tester) async {
    await tester.pumpWidget(
      rahmen(
        const Row(
          children: [
            TeamMarke(Team.rot),
            TeamMarke(Team.lila, spieler: 'mia'),
          ],
        ),
      ),
    );
    expect(find.bySemanticsLabel('Team Rot, Kreis'), findsOneWidget);
    expect(find.bySemanticsLabel('mia, Team Lila, Kreuz'), findsOneWidget);
    // Five different shapes
    final flaechen = {
      for (final t in Team.values)
        [
          for (var i = 0; i < 400; i++)
            t
                .symbol(Offset.zero, 10)
                .contains(Offset(i % 20 - 9.5, i ~/ 20 - 9.5)),
        ].where((innen) => innen).length,
    };
    expect(flaechen, hasLength(Team.values.length));
  });
}
