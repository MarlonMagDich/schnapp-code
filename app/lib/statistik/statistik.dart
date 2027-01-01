import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:intl/intl.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/fragen.dart';

/// A game that is over, as it is named in lists.
class const Gespielt(final Map<String, Object?> _json) {
  String get id => _json['spiel']! as String;
  DateTime get am => DateTime.parse(_json['am']! as String).toLocal();
  int get teams => _json['teams'] as int? ?? 0;

  /// Null: the game ended early, nobody has won.
  int? get platz => _json['platz'] as int?;
  Duration get versteckt =>
      Duration(seconds: _json['versteckt_s'] as int? ?? 0);

  String name(Texte t) =>
      _json['name'] as String? ??
      _json['gebiet'] as String? ??
      t.neuGebietEigenes;

  /// „14. November“; the year only if it is not this one.
  String tag(DateTime heute, {bool kurz = false}) => DateFormat(
    'd. ${kurz ? 'MMM' : 'MMMM'}${am.year == heute.year ? '' : ' y'}',
    'de',
  ).format(am);
}

/// The longest round of somebody the person has played with.
typedef Bestzeit = ({String name, bool ich, Team team, Duration zeit});

/// Worked out by the server from the history each time; test games are not in it.
class const Statistik(final Map<String, Object?> _json) {
  int get spiele => _json['spiele']! as int;
  int get gewonnen => _json['gewonnen']! as int;
  int get gefunden => _json['gefunden']! as int;
  Gespielt? get laengste => switch (_json['laengste']) {
    final Map<Object?, Object?> m => Gespielt(m.cast()),
    _ => null,
  };
  List<Bestzeit> get beste => [
    for (final b in (_json['beste']! as List).cast<Map<String, Object?>>())
      (
        name: b['name']! as String,
        ich: b['ich'] == true,
        team: Team.values.asNameMap()[b['farbe']] ?? Team.rot,
        zeit: Duration(seconds: b['versteckt_s']! as int),
      ),
  ];
  List<Gespielt> get letzte => [
    for (final g in (_json['letzte']! as List).cast<Map<String, Object?>>())
      Gespielt(g),
  ];
}

/// „3:12 Std.“, below an hour „12 Min.“, below a minute „40 Sek.“
String kurzeZeit(Texte t, Duration zeit) => zeit.inHours > 0
    ? t.statStunden(
        '${zeit.inHours}:${(zeit.inMinutes % 60).toString().padLeft(2, '0')}',
      )
    : zeit.inMinutes > 0
    ? t.genauMinuten(zeit.inMinutes)
    : t.genauSekunden(zeit.inSeconds);

// The type with `autoDispose` has no public name worth writing here
// ignore: specify_nonobvious_property_types
final statistikProvider = FutureProvider.autoDispose<Statistik>(
  (ref) async => Statistik(
    (await ref.read(kontoProvider.notifier).frage('GET', '/v1/statistik'))!
        as Map<String, Object?>,
  ),
  retry: (_, _) => null,
);

/// A whole game looked at afterwards: the last view and the questions of every round. Holds no places.
class const Rueckblick(final Map<String, Object?> _json) {
  Gespielt get spiel => Gespielt(_json);
  SpielSicht get sicht =>
      SpielSicht((_json['sicht']! as Map).cast<String, dynamic>());
  String? get team => _json['team'] as String?;
  bool get test => _json['test'] == true;
  List<Frage> fragen(int runde) => [
    for (final a in (_json['fragen']! as Map)['$runde'] as List? ?? const [])
      Frage((a as Map).cast()),
  ];
}

final FutureProviderFamily<Rueckblick, String> rueckblickProvider =
    FutureProvider.autoDispose.family<Rueckblick, String>(
      (ref, spiel) async => Rueckblick(
        (await ref
                .read(kontoProvider.notifier)
                .frage('GET', '/v1/spiele/$spiel/rueckblick'))!
            as Map<String, Object?>,
      ),
      retry: (_, _) => null,
    );
