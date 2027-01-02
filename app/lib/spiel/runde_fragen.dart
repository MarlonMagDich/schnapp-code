import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/fragen_teile.dart';
import 'package:schnapp/spiel/runde_teile.dart';
import 'package:schnapp/spiel/spieluhr.dart';
import 'package:schnapp/spiel/teams.dart';

/// Open and answered questions, for both sides.
class FragenTeil extends RundenTeil {
  const new(
    super.context,
    super.ref, {
    required super.spiel,
    required super.live,
    required super.stand,
    required super.sicht,
  });

  List<Widget> zeilen(
    Texte t, {
    required bool versteckt,
    required List<SpielTeam> teams,
    required String? meinTeam,
    required Map<String, Frage> offen,
    required List<Frage> antworten,
    required Ort? hier,
  }) {
    String name(String id) =>
        teams.where((x) => x.id == id).firstOrNull?.name ?? '';
    Widget uhr(Frage f) => bis(Spieluhr.sekunden(f.faellig) ?? Duration.zero);
    final start = versteckt
        ? null
        : ortAus((runde['thermometer'] as Map?)?[meinTeam]);
    final letzte = antworten.lastOrNull;
    return [
      if (versteckt) FotoAbsagen(spiel),
      if (offen.isNotEmpty || start != null || letzte != null)
        const SizedBox(height: Abstand.m),
      // The own question first
      for (final MapEntry(key: id, value: f)
          in offen.entries.toList()..sort((a, b) => a.key == meinTeam ? -1 : 0))
        if (versteckt)
          EingehendeFrage(
            key: ValueKey('$id ${f.nr}'),
            frage: f,
            adresse: FotoFrage(
              spiel: spiel,
              fuer: id,
              runde: (runde['nr'] as num).toInt(),
              nr: f.nr ?? 0,
            ),
            team: name(id),
            uhr: uhr(f),
            live: live,
            gesperrt: sicht.stopps.isNotEmpty,
          )
        else
          OffeneFrage(
            key: ValueKey(id),
            frage: f,
            uhr: uhr(f),
            team: id == meinTeam ? null : name(id),
          ),
      if (start != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Abstand.m),
          child: ZeilenGruppe(
            zeilen: [
              Zeile(
                t.thermoLaeuft,
                vorne: FragenArt.thermometer.kachel(context),
                untertitel: hier == null
                    ? null
                    : t.thermoWeg(entfernungText(t, entfernung(start, hier))),
              ),
            ],
          ),
        ),
      if (letzte != null) ...[
        Semantics(
          liveRegion: !versteckt,
          child: FragenKarte(
            frage: letzte,
            oben: letzte.satz(t),
            titel: letzte.wort(t),
            kinder: [
              if (letzte.sinn(t) case final sinn when sinn.isNotEmpty)
                Text(sinn),
              if (letzte.fotoKennung != null)
                FotoAntwort(
                  spiel: spiel,
                  foto: letzte.fotoKennung!,
                  name: t.fotoVon(letzte.motivName(t)),
                ),
            ],
          ),
        ),
        ZeilenGruppe(
          zeilen: [
            Zeile(
              t.alleFragen(antworten.length),
              vorne: const Icon(Icons.format_list_bulleted),
              onTap: () => context.go('/spiel/$spiel/antworten'),
            ),
          ],
        ),
      ],
    ];
  }
}
