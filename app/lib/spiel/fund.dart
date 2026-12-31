import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/spieluhr.dart';

enum FundStand { offen, streit, bestaetigt }

/// „We have found them“: the claim of a seeking team until both sides agree (S-60 to S-63).
typedef Fund = ({
  String team,
  FundStand stand,

  /// Hiding clock at the claim, from the server.
  Duration versteckt,

  /// From then on the host may decide.
  DateTime? entscheidenAb,
});

List<Fund> fundeAus(Map<String, dynamic>? runde) => [
  for (final MapEntry(:key, :value)
      in ((runde?['funde'] as Map?) ?? const {}).entries)
    if (value is Map)
      (
        team: key as String,
        stand: FundStand.values.asNameMap()[value['stand']] ?? FundStand.offen,
        versteckt: Spieluhr.sekunden(value['versteckt_s']) ?? Duration.zero,
        entscheidenAb: DateTime.tryParse(
          value['entscheiden_ab'] as String? ?? '',
        ),
      ),
];

/// Confirmed finds of the game so far as „round team“, whether the round is still running or over.
Set<String> gefundenAus(SpielSicht sicht) => {
  for (final f in fundeAus(sicht.runde))
    if (f.stand == FundStand.bestaetigt) '${sicht.runde?['nr']} ${f.team}',
  for (final r in sicht.ergebnisse.cast<Map<dynamic, dynamic>>())
    for (final team in (r['finder'] as List?) ?? const []) '${r['nr']} $team',
};
