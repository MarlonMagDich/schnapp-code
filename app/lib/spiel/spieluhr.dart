import 'package:schnapp/live/schnittstelle.g.dart';

/// The clocks of a game, worked out from the view. „jetzt“ is always server time.
class const Spieluhr(final Duration _stand, final DateTime? _seit) {
  factory von(SpielSicht sicht) {
    final uhr = sicht.spieluhr;
    return Spieluhr(
      sekunden(uhr['stand_s']) ?? Duration.zero,
      DateTime.tryParse(uhr['seit'] as String? ?? ''),
    );
  }

  bool get laeuft => _seit != null;

  Duration um(DateTime jetzt) {
    final seit = _seit;
    if (seit == null || jetzt.isBefore(seit)) return _stand;
    return _stand + jetzt.difference(seit);
  }

  /// When the game clock will show [spielzeit]; null while it stands.
  DateTime? wann(Duration spielzeit) => _seit?.add(spielzeit - _stand);

  static Duration? sekunden(Object? wert) =>
      wert is num ? Duration(milliseconds: (wert * 1000).round()) : null;
}

/// How long the hiders are hidden. Without the times they stood outside, which only they themselves know of;
/// everybody knows of the time an „Umzug“ took.
Duration versteckzeit(SpielSicht sicht, DateTime jetzt) {
  final runde = sicht.runde;
  final ab = Spieluhr.sekunden(runde?['suche_ab_s']);
  if (runde == null || ab == null) return Duration.zero;
  final bis =
      Spieluhr.sekunden(runde['steht_seit_s']) ?? Spieluhr.von(sicht).um(jetzt);
  final gestanden =
      Spieluhr.sekunden(runde['gestanden_s'] ?? runde['umzug_dauer_s']) ??
      Duration.zero;
  final zeit = bis - ab - gestanden;
  return zeit.isNegative ? Duration.zero : zeit;
}
