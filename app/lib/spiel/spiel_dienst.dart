import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/regeln.dart';
import 'package:schnapp/spiel/testspiel.dart';

enum Spielmodus {
  klassisch,
  versus;

  static Spielmodus von(Object? name) => name == 'versus' ? versus : klassisch;
}

/// One of the own games that are not over.
class const MeinSpiel({
  required final String id,
  required final String? name,
  required final Spielmodus modus,
  required final bool lobby,
  required final int spieler,
  final bool test = false,
});

/// What somebody is invited to.
class const Einblick({
  required final String spiel,
  required final String? name,
  required final String? gebiet,
  required final Spielmodus modus,
  required final String gastgeber,
  required final int spieler,
  required final bool laeuft,
  required final bool dabei,
});

class const Einladung(
  final String code,
  final String link,
  final DateTime bis,
) {
  static Einladung? von(Object? json) => switch (json) {
    {
      'code': final String code,
      'link': final String link,
      'gueltig_bis': final String bis,
    } =>
      Einladung(code, link, DateTime.parse(bis).toLocal()),
    _ => null,
  };

  /// In two halves, easier to read out.
  String get lesbar => '${code.substring(0, 4)}-${code.substring(4)}';
}

/// What the live view leaves out: names, the invitation, the sets of rules.
class const SpielDaten({
  required final String? name,
  required final String? gebiet,
  required final int mindestTeams,
  required final int zoneHoechstens,
  required final Vorlagen? vorlagen,
  required final Map<String, ({String name, String? symbol})> spieler,
  required final Einladung? einladung,

  /// Players this person has blocked.
  final Set<String> blockiert = const {},
}) {
  factory von(Map<String, Object?> json) {
    final gebiet = json['gebiet'] as Map?;
    final vorlagen = json['vorlagen'] as Map?;
    return SpielDaten(
      name: json['name'] as String?,
      gebiet: gebiet?['name'] as String?,
      mindestTeams: json['mindest_teams']! as int,
      zoneHoechstens: (gebiet?['zone'] as Map?)?['hoechstens'] as int? ?? 5000,
      vorlagen: vorlagen == null ? null : Vorlagen(vorlagen.cast()),
      spieler: {
        for (final MapEntry(:key, :value) in (json['spieler']! as Map).entries)
          key as String: (
            name: (value as Map)['name'] as String? ?? '',
            symbol: value['symbol'] as String?,
          ),
      },
      einladung: Einladung.von(json['einladung']),
      blockiert: {
        for (final MapEntry(:key, :value) in (json['spieler']! as Map).entries)
          if ((value as Map)['blockiert'] == true) key as String,
      },
    );
  }
}

class SpielDienst(final Ref _ref) {
  Future<Map<String, Object?>> _frage(
    String methode,
    String pfad, [
    Map<String, Object?>? inhalt,
  ]) async =>
      (await _ref.read(kontoProvider.notifier).frage(methode, pfad, inhalt))!
          as Map<String, Object?>;

  Future<List<MeinSpiel>> meine() async => [
    for (final s
        in ((await _frage('GET', '/v1/spiele'))['spiele']! as List)
            .cast<Map<String, Object?>>())
      MeinSpiel(
        id: s['spiel']! as String,
        name: s['name'] as String? ?? s['gebiet'] as String?,
        modus: Spielmodus.von(s['modus']),
        lobby: s['stand'] == 'lobby',
        spieler: s['spieler']! as int,
        test: s['test'] == true,
      ),
  ];

  Future<String> anlegen({
    required Spielmodus modus,
    required Map<String, Object?> gebiet,
    required Regeln regeln,
  }) async {
    final antwort = await _frage('POST', '/v1/spiele', {
      'modus': modus.name,
      'gebiet': gebiet,
      'regeln': regeln.werte,
    });
    _ref.invalidate(meineSpieleProvider);
    return antwort['spiel']! as String;
  }

  /// Against simulated players; without [ort] at the example place.
  Future<String> testspiel({
    required bool sucht,
    Map<String, Object?>? ort,
  }) async {
    final a = await _frage('POST', '/v1/testspiel', {
      'rolle': sucht ? 'sucher' : 'verstecker',
      'ort': ?ort,
    });
    final spiel = a['spiel']! as String;
    _ref.read(testspielProvider.notifier).merken(spiel, a['takt']! as int);
    _ref.invalidate(meineSpieleProvider);
    return spiel;
  }

  Future<Einblick> einladungAnsehen(String code) async {
    final a = await _frage('POST', '/v1/einladung', {'code': code});
    return Einblick(
      spiel: a['spiel']! as String,
      name: a['name'] as String?,
      gebiet: a['gebiet'] as String?,
      modus: Spielmodus.von(a['modus']),
      gastgeber: a['gastgeber']! as String,
      spieler: a['spieler']! as int,
      laeuft: a['laeuft']! as bool,
      dabei: a['dabei']! as bool,
    );
  }

  Future<String> einladungAnnehmen(String code) async {
    final a = await _frage('POST', '/v1/einladung/annehmen', {'code': code});
    _ref.invalidate(meineSpieleProvider);
    return a['spiel']! as String;
  }

  Future<void> neuEinladen(String spiel) async {
    await _frage('POST', '/v1/spiele/$spiel/einladung');
    _ref.invalidate(spielDatenProvider(spiel));
  }

  Future<void> melden(
    String spiel, {
    required String art,
    required String id,
    required String grund,
    required String text,
  }) => _ref.read(kontoProvider.notifier).frage(
    'POST',
    '/v1/spiele/$spiel/meldungen',
    {'art': art, 'id': id, 'grund': grund, if (text.isNotEmpty) 'text': text},
  );

  /// [spiel]: the game whose names are on the screen; they tell who is blocked.
  Future<void> blockieren(String id, {required bool an, String? spiel}) async {
    await _ref
        .read(kontoProvider.notifier)
        .frage(an ? 'PUT' : 'DELETE', '/v1/konto/blockiert/$id');
    if (spiel != null) _ref.invalidate(spielDatenProvider(spiel));
  }

  Future<List<({String id, String name})>> blockierte() async => [
    for (final p
        in ((await _frage('GET', '/v1/konto/blockiert'))['blockiert']! as List)
            .cast<Map<String, Object?>>())
      (id: p['id']! as String, name: p['name']! as String),
  ];

  Future<Map<String, Object?>> daten(String spiel) =>
      _frage('GET', '/v1/spiele/$spiel');
}

final spielDienstProvider = Provider<SpielDienst>(SpielDienst.new);

// The type with `autoDispose` has no public name worth writing here
// ignore: specify_nonobvious_property_types
final meineSpieleProvider = FutureProvider.autoDispose<List<MeinSpiel>>(
  // Read, not watched: the service itself renews this list
  (ref) => ref.read(spielDienstProvider).meine(),
  retry: (_, _) => null,
);

/// Names and invitation of a game. Without network the last known ones of the open game.
final FutureProviderFamily<SpielDaten, String> spielDatenProvider =
    FutureProvider.autoDispose.family<SpielDaten, String>((ref, spiel) async {
      final merker = ref.read(merkerProvider);
      try {
        final json = await ref.read(spielDienstProvider).daten(spiel);
        if (ref.read(offenesSpielProvider) == spiel) {
          merker.merken(OffenesSpiel.daten, jsonEncode([spiel, json]));
        }
        return SpielDaten.von(json);
      } on KeinNetz {
        final alt = merker.lesen(OffenesSpiel.daten);
        if (alt == null) rethrow;
        final [id, json] = jsonDecode(alt) as List;
        if (id != spiel) rethrow;
        return SpielDaten.von((json as Map).cast());
      }
    }, retry: (_, _) => null);

/// The game this phone takes part in: the one opened last, until it is over or left. Its connection stays
/// open on every page of the app (`begleiter.dart`), also after a restart.
class OffenesSpiel extends Notifier<String?> {
  static const _name = 'offenes_spiel';
  static const daten = 'offenes_spiel_daten';

  @override
  String? build() {
    // Another person on this phone does not get the game of the one before
    ref.listen(kontoProvider.select((k) => k.konto?.id), (alt, neu) {
      if (alt != null && neu != alt) schliessen();
    });
    return ref.read(merkerProvider).lesen(_name);
  }

  void oeffnen(String spiel) {
    if (state == spiel) return;
    ref.read(merkerProvider)
      ..merken(_name, spiel)
      ..merken(daten, null);
    state = spiel;
    ref.invalidate(spielDatenProvider(spiel));
  }

  void schliessen([String? nur]) {
    if (state == null || nur != null && nur != state) return;
    ref.read(merkerProvider)
      ..merken(_name, null)
      ..merken(daten, null);
    state = null;
    ref.read(kontoProvider.notifier).imSpiel(an: false);
    ref.invalidate(meineSpieleProvider);
    unawaited(ref.read(fotoAusgangProvider.notifier).leeren());
  }
}

final offenesSpielProvider = NotifierProvider<OffenesSpiel, String?>(
  OffenesSpiel.new,
);

/// An invitation opened before the person was ready to play: signed out, disclaimer or profile missing.
/// Kept on the phone, because signing up may leave the app.
class const GemerkteEinladung(final Merker _merker) {
  static const _name = 'einladung';

  /// Code in the path of an invitation link.
  static String? ausPfad(String pfad) => switch (Uri.parse(pfad).pathSegments) {
    ['e', final code] when code.isNotEmpty => code,
    _ => null,
  };

  String? get code => _merker.lesen(_name);
  void merken(String code) => _merker.merken(_name, code);
  void vergessen() {
    if (code != null) _merker.merken(_name, null);
  }
}
