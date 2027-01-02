import 'package:flutter/material.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/runde_teile.dart';
import 'package:schnapp/spiel/teams.dart';

/// The side of the seekers, also for somebody without a team.
class SucherTeil extends RundenTeil {
  const new(
    super.context,
    super.ref, {
    required super.spiel,
    required super.live,
    required super.stand,
    required super.sicht,
  });

  List<Widget> kopfzeilen(
    Texte t,
    List<SpielTeam> teams, {
    required bool zuschauer,
  }) {
    final name =
        teams.where((x) => x.id == runde['team']).firstOrNull?.name ?? '';
    final rolle = zuschauer ? null : t.rundeIhrSucht;
    return switch (sicht.phase) {
      'verstecken' => [
        ...kopf(
          t,
          umzug ? t.umzugSie(name) : t.rundeVerstecktSich(name),
          bis(versteckEnde),
          rolle,
        ),
        if (runde['verlaengert'] == true) Text(t.rundeVerlaengert),
        Text(
          zuschauer
              ? t.rundeZuschauer
              : umzug
              ? t.umzugSieText
              : t.rundeSucherWarten,
        ),
      ],
      'gefunden' => kopf(t, t.rundeGefunden, null, rolle),
      final phase => [
        ...kopf(t, t.rundeVerstecktSeit(name), seitUhr, rolle),
        if (phase == 'endphase' && !zuschauer)
          EndphaseTafel(t.rundeEndphaseSucher)
        else
          Text(zuschauer ? t.rundeZuschauer : t.rundeSucherSuchen),
      ],
    };
  }
}
