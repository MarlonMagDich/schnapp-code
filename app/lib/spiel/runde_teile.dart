import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/spieluhr.dart';
import 'package:schnapp/spiel/teams.dart';

/// Place in the form of the server.
Ort? ortAus(Object? json) => json is Map
    ? Ort((json['lon'] as num).toDouble(), (json['lat'] as num).toDouble())
    : null;

/// Where a team was seen last.
typedef TeamOrt = ({SpielTeam team, Ort ort, DateTime? zeit});

/// What every part of a running round reads and shows: its clocks and its head. One part per role; each gives
/// its lines to the frame (`runde_ansicht.dart`).
abstract class RundenTeil {
  const new(
    this.context,
    this.ref, {
    required this.spiel,
    required this.live,
    required this.stand,
    required this.sicht,
  });

  final BuildContext context;
  final WidgetRef ref;
  final String spiel;
  final LiveVerbindung live;
  final LiveStand stand;
  final SpielSicht sicht;

  Map<String, dynamic> get runde => sicht.runde!;
  Ort? get mitte => ortAus(runde['mitte']);
  DateTime jetzt() => stand.jetzt();

  String alter(Texte t, DateTime? zeit) {
    final her = zeit == null ? Duration.zero : jetzt().difference(zeit);
    return her < const Duration(minutes: 1)
        ? t.sucherJetzt
        : t.sucherVor(dauerInWorten(t, her));
  }

  /// Runs down to a moment of the game clock; stands still with it.
  Widget bis(Duration spielzeit) {
    final uhr = Spieluhr.von(sicht);
    final ende = uhr.wann(spielzeit);
    return Align(
      alignment: Alignment.centerLeft,
      child: ende == null
          ? Zeittafel(spielzeit - uhr.um(jetzt()), hoehe: 48)
          : Countdown(ende: ende, jetzt: jetzt, takt: stand.takt, hoehe: 48),
    );
  }

  /// The hiding clock.
  Widget get seitUhr => Align(
    alignment: Alignment.centerLeft,
    child: Stoppuhr(
      stand: () => versteckzeit(sicht, jetzt()),
      laeuft: Spieluhr.von(sicht).laeuft && runde['steht_seit_s'] == null,
      takt: stand.takt,
      hoehe: 48,
    ),
  );

  bool get umzug => runde['umzug'] == true;

  Duration get versteckEnde =>
      Spieluhr.sekunden(runde['versteck_ende_s']) ?? Duration.zero;

  List<Widget> kopf(Texte t, String titel, Widget? uhr, [String? rolle]) {
    final runden =
        (sicht.regeln['durchgaenge'] as num? ?? 1).toInt() *
        sicht.reihenfolge.length;
    // A repeated round counts for nobody (S-89)
    final wiederholt = sicht.ergebnisse
        .where((r) => (r as Map)['ende'] == 'wiederholt')
        .length;
    final nr = (runde['nr'] as num).toInt() - wiederholt;
    final leise = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Farben.of(context).gedaempft);
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: Abstand.l,
        children: [
          Text(t.rundeVon(nr, runden < nr ? nr : runden), style: leise),
          if (rolle != null) Text(rolle, style: leise),
        ],
      ),
      const SizedBox(height: Abstand.xs),
      Semantics(
        header: true,
        child: Text(titel, style: Theme.of(context).textTheme.titleLarge),
      ),
      if (uhr != null) ...[const SizedBox(height: Abstand.s), uhr],
      const SizedBox(height: Abstand.m),
    ];
  }
}

/// The final phase as long as it lasts: a dark board with the colour of the moment that began it.
class EndphaseTafel extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    return Container(
      padding: const EdgeInsets.all(Abstand.l),
      decoration: BoxDecoration(
        color: farben.tafel,
        borderRadius: rund(Rundung.flaeche),
        border: Border.all(color: farben.warnung, width: Mass.linie),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!grosseSchrift(context)) ...[
            Icon(Icons.adjust, color: farben.aufTafel, size: 32),
            const SizedBox(width: Abstand.m),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.endphaseTitel,
                  style: Schrift.abschnitt.copyWith(color: farben.aufTafel),
                ),
                const SizedBox(height: Abstand.xs),
                Text(
                  text,
                  style: Schrift.text.copyWith(color: farben.aufTafel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
