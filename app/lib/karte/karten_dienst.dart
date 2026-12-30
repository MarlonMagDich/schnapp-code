import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/live/live_anbieter.dart';

/// Addresses of the styles and limits of a download, set by the server.
class const KartenEinstellungen({
  required final String stilHell,
  required final String stilDunkel,
  required final String nennung,
  final int kachelnMax = 3000,
  final int megabyteMax = 50,
  final int gleichzeitig = 4,
}) {
  factory vonJson(Map<String, Object?> json) {
    final stile = json['stile']! as Map<String, Object?>;
    final offline = json['offline']! as Map<String, Object?>;
    String adresse(String modus) =>
        serverAdresse.resolve(stile[modus]! as String).toString();
    return KartenEinstellungen(
      stilHell: adresse('hell'),
      stilDunkel: adresse('dunkel'),
      nennung: json['nennung']! as String,
      kachelnMax: offline['kacheln']! as int,
      megabyteMax: offline['megabyte']! as int,
      gleichzeitig: offline['gleichzeitig']! as int,
    );
  }

  String stil({required bool dunkel}) => dunkel ? stilDunkel : stilHell;
}

/// Without network the last known settings; their styles are stored on the phone, too.
final kartenEinstellungenProvider = FutureProvider<KartenEinstellungen>((
  ref,
) async {
  const name = 'karte_einstellungen';
  final merker = ref.read(merkerProvider);
  try {
    final json = await ref.read(serverProvider)('GET', '/v1/karte');
    final neu = KartenEinstellungen.vonJson(json! as Map<String, Object?>);
    merker.merken(name, jsonEncode(json));
    return neu;
  } on KeinNetz {
    final alt = merker.lesen(name);
    if (alt == null) rethrow;
    return KartenEinstellungen.vonJson(jsonDecode(alt) as Map<String, Object?>);
  }
}, retry: (_, _) => null);

/// A place found by the search; [osm] null: it has no boundary.
class const Treffer(
  final String name,
  final String lage,
  final Ort mitte,
  final String? osm,
);

class KartenDienst(final Ref _ref) {
  Future<Object?> _frage(String methode, String pfad, [Object? inhalt]) => _ref
      .read(kontoProvider.notifier)
      .frage(methode, pfad, inhalt as Map<String, Object?>?);

  /// Only after a tap on „Suchen“: the terms of the service forbid searching while typing.
  Future<List<Treffer>> suchen(String text) async {
    final antwort = await _frage(
      'GET',
      Uri(path: '/v1/orte', queryParameters: {'q': text}).toString(),
    ) as Map<String, Object?>?;
    return [
      for (final t in (antwort!['orte']! as List).cast<Map<String, Object?>>())
        Treffer(
          t['name']! as String,
          t['lage']! as String,
          Ort.vonJson(t['mitte']! as List),
          t['osm'] as String?,
        ),
    ];
  }

  Future<Spielgebiet> pruefen(Map<String, Object?> eingabe) async =>
      Spielgebiet.vonJson(
        (await _frage('POST', '/v1/gebiet', eingabe))! as Map<String, Object?>,
      );
}

final kartenDienstProvider = Provider<KartenDienst>(KartenDienst.new);
