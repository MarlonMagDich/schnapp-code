import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/ortung/ortung_plan.dart';
import 'package:schnapp/spiel/runde_teile.dart';
import 'package:schnapp/spiel/spieluhr.dart';
import 'package:schnapp/spiel/teams.dart';

/// The side of the hiders: their zone, the seekers and a new hiding place.
class VersteckerTeil extends RundenTeil {
  const new(
    super.context,
    super.ref, {
    required super.spiel,
    required super.live,
    required super.stand,
    required super.sicht,
  });

  List<Widget> kopfzeilen(Texte t) {
    if (sicht.phase == 'gefunden') return kopf(t, t.rundeGefunden, null);
    if (sicht.phase == 'verstecken') {
      final verlaengert = runde['verlaengert'] == true;
      return [
        ...kopf(t, umzug ? t.umzugIhr : t.rundeIhrVersteckt, bis(versteckEnde)),
        if (umzug) ...[Text(t.umzugIhrText), const SizedBox(height: Abstand.s)],
        if (mitte != null && draussen)
          Meldung(t.zoneDraussenVorher)
        else
          Text(switch (mitte) {
            _? => t.zoneGesetzt,
            null when verlaengert => t.fahrtVerlaengert,
            null => t.zoneNochNicht,
          }),
        if (mitte == null) ...[
          const SizedBox(height: Abstand.m),
          ZeilenGruppe(
            zeilen: [
              SchalterZeile(
                t.fahrtTitel,
                untertitel: t.fahrtText(
                  (sicht.regeln['verlaengerung_min'] as num? ?? 0).toInt(),
                ),
                an: runde['im_verkehrsmittel'] == true,
                onChanged: (an) => unawaited(
                  live.tun(AktionArt.verkehrsmittel, daten: {'drin': an}),
                ),
              ),
            ],
          ),
        ],
      ];
    }
    final steht = runde['steht_seit_s'] != null;
    final seit = Spieluhr.sekunden(runde['ausserhalb_seit_s']);
    final ab = Spieluhr.sekunden(runde['suche_ab_s']) ?? Duration.zero;
    return [
      ...kopf(t, t.rundeIhrSeidVersteckt, seitUhr),
      if (steht)
        Meldung(t.zoneSteht)
      else if (draussen) ...[
        Meldung(t.zoneDraussen),
        if (seit != null) ...[
          Text(t.zoneFrist),
          const SizedBox(height: Abstand.xs),
          bis((seit > ab ? seit : ab) + const Duration(minutes: 2)),
          const SizedBox(height: Abstand.m),
        ],
      ] else if (ref.watch(ortungProvider.select((o) => o.lage)) ==
          ZonenLage.rand)
        Meldung(t.zoneRand),
      if (sicht.phase == 'endphase') ...[
        if (runde['vom_platz'] == true) Meldung(t.endphasePlatzWeg),
        EndphaseTafel(t.rundeEndphaseVerstecker),
      ] else if (!steht && !draussen)
        Text(t.zoneGesetzt),
    ];
  }

  /// The server knows it for certain, this phone a few seconds earlier.
  bool get draussen =>
      runde['ausserhalb_seit_s'] != null ||
      ref.watch(ortungProvider.select((o) => o.lage)) == ZonenLage.draussen;

  List<Widget> sucherListe(
    Texte t,
    List<SpielTeam> teams,
    List<TeamOrt> orte,
    String? meinTeam,
    Ort? hier,
  ) {
    final sucher = [
      for (final team in teams)
        if (team.id != meinTeam)
          (
            team: team,
            ort: orte.where((o) => o.team.id == team.id).firstOrNull,
          ),
    ];
    return [
      Abschnitt(t.sucherTitel),
      ZeilenGruppe(
        zeilen: [
          for (final s in sucher)
            Zeile(
              s.team.name,
              vorne: TeamMarke(s.team.zeichen),
              untertitel: s.ort == null
                  ? t.sucherUnbekannt
                  : alter(t, s.ort!.zeit),
              wert: s.ort == null || hier == null
                  ? null
                  : entfernungText(t, entfernung(hier, s.ort!.ort)),
            ),
        ],
      ),
    ];
  }

  List<Widget> wechselZeile(Texte t, {required VoidCallback? onTap}) => [
    Abschnitt(t.wechselnTitel),
    ZeilenGruppe(
      zeilen: [
        Zeile(
          t.wechselnZeile,
          vorne: const Icon(Icons.swap_horiz),
          onTap: onTap,
        ),
      ],
    ),
  ];
}
