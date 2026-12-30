import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/live/schnittstelle.g.dart';

/// Names of a colour and the symbol that belongs to it on the server.
extension TeamCode on Team {
  String get farbCode => EnumName(this).name;

  String get symbolCode => switch (this) {
    Team.rot => 'kreis',
    Team.blau => 'quadrat',
    Team.gruen => 'dreieck',
    Team.gelb => 'stern',
    Team.lila => 'kreuz',
  };
}

class const Mitspieler(
  final String id, {
  required final bool bereit,
  required final List<String> fehlt,
  final String? team,
});

class const SpielTeam(
  final String id,
  final String name,
  final Team zeichen,
  final List<Mitspieler> spieler,
);

/// The view names only those who still take part.
List<Mitspieler> mitspielerAus(SpielSicht sicht) => [
  for (final MapEntry(:key, :value) in sicht.spieler.entries)
    if (value is Map)
      Mitspieler(
        key,
        team: value['team'] as String?,
        bereit: value['bereit'] == true,
        fehlt: ((value['fehlt'] as List?) ?? const []).cast(),
      ),
];

/// Teams somebody is in; one that everybody has left is of no interest.
List<SpielTeam> teamsAus(SpielSicht sicht) {
  final alle = mitspielerAus(sicht);
  return [
    for (final MapEntry(:key, :value) in sicht.teams.entries)
      if ((value as Map)['aktiv'] == true && alle.any((s) => s.team == key))
        SpielTeam(
          key,
          value['name'] as String,
          Team.values.asNameMap()[value['farbe']] ?? Team.rot,
          [
            for (final s in alle)
              if (s.team == key) s,
          ],
        ),
  ];
}
