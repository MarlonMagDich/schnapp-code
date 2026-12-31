import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/karten.dart';

/// Results as the server sends them. Nothing is worked out here: points, places and winners come finished.

typedef Beteiligt = ({String id, String name, Team zeichen});

/// Any team of the game, also one that everybody has left.
Beteiligt beteiligt(SpielSicht sicht, String? id) {
  final team = sicht.teams[id] as Map?;
  return (
    id: id ?? '',
    name: team?['name'] as String? ?? '',
    zeichen: Team.values.asNameMap()[team?['farbe']] ?? Team.rot,
  );
}

/// „Füchse“, „Füchse und Dachse“, „Füchse, Dachse und Igel“
String aufzaehlung(Texte t, List<String> namen) => namen.length < 2
    ? namen.join()
    : t.undLetzter(namen.sublist(0, namen.length - 1).join(', '), namen.last);

class const RundenErgebnis(final Map<String, dynamic> _json) {
  int get nr => _ganz('nr') ?? 0;
  String? get team => _json['team'] as String?;
  String? get ende => _json['ende'] as String?;
  Duration get versteckt => _dauer('versteckt_s') ?? Duration.zero;
  Duration get gestanden => _dauer('gestanden_s') ?? Duration.zero;
  int get zeitbonus => _ganz('zeitbonus_min') ?? 0;

  /// With the time bonus; null: the round does not count.
  Duration? get gesamt => _dauer('zeit_s');
  bool get zaehlt => _json['zeit_s'] != null;
  List<String> get finder => ((_json['finder'] as List?) ?? const []).cast();
  List<String> get sucher => ((_json['sucher'] as List?) ?? const []).cast();
  List<Karte> get hand => _karten('hand');
  List<Karte> get gespielt => _karten('gespielt');
  int fragen(String team) =>
      ((_json['fragen'] as Map?)?[team] as num?)?.toInt() ?? 0;

  /// Null in Klassisch.
  int? suchpunkte(String team) =>
      ((_json['suchpunkte'] as Map?)?[team] as num?)?.toInt();

  int? _ganz(String feld) => (_json[feld] as num?)?.toInt();

  Duration? _dauer(String feld) => switch (_json[feld]) {
    final num s => Duration(seconds: s.toInt()),
    _ => null,
  };

  List<Karte> _karten(String feld) => [
    for (final k in (_json[feld] as List?) ?? const []) Karte(k as String),
  ];
}

List<RundenErgebnis> ergebnisseAus(SpielSicht sicht) => [
  for (final r in sicht.ergebnisse)
    RundenErgebnis((r as Map).cast<String, dynamic>()),
];

/// One team in the standing; null: nothing reached yet.
typedef Platz = ({
  Beteiligt team,
  int? platz,
  Duration? zeit,
  int? verstecken,
  int? suchen,
  num? gesamt,
});

List<Platz> wertungAus(SpielSicht sicht) => [
  for (final w in sicht.wertung.cast<Map<dynamic, dynamic>>())
    (
      team: beteiligt(sicht, w['team'] as String?),
      platz: (w['platz'] as num?)?.toInt(),
      zeit: switch (w['zeit_s']) {
        final num s => Duration(seconds: s.toInt()),
        _ => null,
      },
      verstecken: (w['verstecken'] as num?)?.toInt(),
      suchen: (w['suchen'] as num?)?.toInt(),
      gesamt: w['gesamt'] as num?,
    ),
];

/// Versus is the only mode with points; its standing names them even before the first round.
bool mitPunkten(SpielSicht sicht) => sicht.modus == 'versus';

/// To the second: whoever compares two times has to see which one is longer.
String zeitGenau(Texte t, Duration zeit) {
  final (h, m, s) = (zeit.inHours, zeit.inMinutes % 60, zeit.inSeconds % 60);
  return [
    if (h > 0) t.genauStunden(h),
    if (h > 0 || m > 0) t.genauMinuten(m),
    t.genauSekunden(s),
  ].join(' ');
}

/// What counts in this mode: „83,5 Punkte“ or „1 Std. 2 Min. 5 Sek.“; null: nothing yet.
String? wertText(Texte t, Platz p, {required bool punkte}) => punkte
    ? switch (p.gesamt) {
        final g? => t.punkte(g),
        null => null,
      }
    : switch (p.zeit) {
        final z? => zeitGenau(t, z),
        null => null,
      };
