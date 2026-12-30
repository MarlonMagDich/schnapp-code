import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/spiel/fragen.dart';

typedef GeoJson = Map<String, Object?>;

/// What one answer rules out.
class const AntwortFlaeche({
  required final String team,
  required final int nummer,
  required final GeoJson? flaeche,
  required final double anteil,

  /// Where it was asked and where the thermometer began; null for other seeking teams.
  required final Ort? ort,
  required final Ort? start,
}) {
  bool von(Frage f) => f.team == team && f.nummer == nummer;
}

/// Where the centre of the zone cannot be, by the answers this phone may see.
class const Flaechen({
  required final int? runde,
  required final GeoJson? gesamt,
  required final double anteil,

  /// Everything within one zone radius of a possible centre.
  required final GeoJson? rand,
  required final List<AntwortFlaeche> antworten,

  /// A place in each separate part that is still possible, however small.
  final List<Ort> teile = const [],
}) {
  factory vonJson(Map<String, Object?> json) => Flaechen(
    runde: json['runde'] as int?,
    gesamt: json['gesamt'] as GeoJson?,
    anteil: _zahl(json['anteil']),
    rand: json['rand'] as GeoJson?,
    teile: [
      for (final o in json['teile'] as List? ?? const [])
        Ort.vonJson(o as List),
    ],
    antworten: [
      for (final a in (json['antworten']! as List).cast<Map<String, Object?>>())
        AntwortFlaeche(
          team: a['team']! as String,
          nummer: a['nummer']! as int,
          flaeche: a['flaeche'] as GeoJson?,
          anteil: _zahl(a['anteil']),
          ort: _ort(a['ort']),
          start: _ort(a['start']),
        ),
    ],
  );

  static double _zahl(Object? wert) => wert is num ? wert.toDouble() : 0;
  static Ort? _ort(Object? wert) => wert is List ? Ort.vonJson(wert) : null;

  /// Areas of an earlier round say nothing about this one.
  Flaechen? fuer(Object? nr) => runde == nr ? this : null;

  AntwortFlaeche? zu(Frage f) => antworten.where((a) => a.von(f)).firstOrNull;
}

/// Without network the areas last seen, so that they stay after a restart in a dead zone.
final FutureProviderFamily<Flaechen, String> flaechenProvider = FutureProvider
    .autoDispose
    .family<Flaechen, String>((ref, spiel) async {
      const name = 'spiel_flaechen';
      const hoechstens = 300000;
      final merker = ref.read(merkerProvider);
      try {
        final json =
            (await ref
                    .read(kontoProvider.notifier)
                    .frage('GET', '/v1/spiele/$spiel/ausgeschlossen'))!
                as Map<String, Object?>;
        final text = jsonEncode([spiel, json]);
        merker.merken(name, text.length > hoechstens ? null : text);
        return Flaechen.vonJson(json);
      } on KeinNetz {
        final alt = merker.lesen(name);
        if (alt == null) rethrow;
        final [id, json] = jsonDecode(alt) as List;
        if (id != spiel) rethrow;
        final spaeter = Timer(const Duration(seconds: 30), ref.invalidateSelf);
        ref.onDispose(spaeter.cancel);
        return Flaechen.vonJson((json as Map).cast());
      }
    }, retry: nochmalOhneNetz);

/// Share still possible in whole percent; never 0 or 100 unless that is true.
String moeglichProzent(double ausgeschlossen) => _prozent(1 - ausgeschlossen);

String ausgeschlossenProzent(double anteil) => _prozent(anteil);

String _prozent(double anteil) {
  final p = anteil * 100;
  if (p > 0 && p < 1) return '<1';
  if (p > 99 && p < 100) return '>99';
  return '${p.round()}';
}
