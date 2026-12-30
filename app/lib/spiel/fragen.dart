import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/l10n/texte.dart';

/// Kinds of questions this app has pictures and words for; the server decides which exist.
enum FragenArt {
  radar(Icons.radar, 0),
  thermometer(Icons.thermostat, 1),
  vergleich(Icons.link, 2),
  entfernung(Icons.straighten, 3),
  tentakel(Icons.hub_outlined, 1),
  foto(Icons.photo_camera_outlined, 4),
  reichweite(Icons.directions_transit, 0),

  /// From a newer server.
  unbekannt(Icons.help_outline, 1);

  new(this.icon, this._farbe);

  factory von(Object? code) => values.asNameMap()[code] ?? FragenArt.unbekannt;

  final IconData icon;
  final int _farbe;

  Widget kachel(BuildContext context) =>
      SymbolKachel(icon, farbe: Farben.of(context).teams[_farbe]);
}

/// A question that was asked, open or answered, as the live view shows it.
class const Frage(final Map<String, dynamic> _json) {
  FragenArt get art => FragenArt.von(_json['art']);
  Map<String, dynamic> get parameter =>
      (_json['parameter'] as Map?)?.cast() ?? const {};

  /// Name of the place a „Vergleich“ is about.
  String get ziel => (_json['ziel'] as Map?)?['name'] as String? ?? '';
  int? get zielNr => (_json['ziel'] as Map?)?['nr'] as int?;
  bool get foto => _json['foto'] == true;

  /// Only the hiders know it.
  int? get nr => _json['nr'] as int?;
  num? get faellig => _json['faellig_s'] as num?;
  Object? get antwort => _json['antwort'];

  // Only answered ones
  String get team => _json['team'] as String? ?? '';
  int get nummer => (_json['nummer'] as num?)?.toInt() ?? 0;
  bool get gueltig => _json['gueltig'] != false;

  /// The hiders played „Veto“ instead of answering.
  bool get veto => _json['veto'] == true;

  String? get fotoKennung => switch (antwort) {
    {'foto': final String foto} => foto,
    _ => null,
  };

  String? get ortsart => parameter['ortsart'] as String?;

  double _meter(String name) => (parameter[name] as num?)?.toDouble() ?? 0;
  double get radius => _meter('radius_m');
  double get strecke => _meter('strecke_m');
  double get reichweite => _meter('reichweite_m');

  /// The question as the hiders are asked.
  String satz(Texte t) {
    final orte = t.frageOrtsartName(ortsart ?? '');
    return switch (art) {
      FragenArt.radar => t.frageSatzRadar(entfernungText(t, radius)),
      FragenArt.thermometer => t.frageSatzThermometer(
        entfernungText(t, strecke),
      ),
      FragenArt.vergleich => t.frageSatzVergleich(orte, ziel),
      FragenArt.entfernung => t.frageSatzEntfernung(orte),
      FragenArt.tentakel => t.frageSatzTentakel(
        orte,
        entfernungText(t, reichweite),
      ),
      FragenArt.foto => t.frageSatzFoto(motivName(t)),
      FragenArt.reichweite => t.frageSatzReichweite,
      FragenArt.unbekannt => t.frageArt(''),
    };
  }

  String motivName(Texte t) =>
      t.frageMotivName(parameter['motiv'] as String? ?? '');

  /// The answer in a word or two.
  String wort(Texte t) => switch (antwort) {
    {'ort': final String ort} => ort,
    {'foto': _} => t.antwortWort('foto'),
    final String a => t.antwortWort(a),
    null => t.antwortWort(veto ? 'veto' : 'keins'),
    _ => t.antwortWort(''),
  };

  /// What the answer means, true for both sides.
  String sinn(Texte t) {
    if (!gueltig) return t.sinnUngueltig;
    if (veto) return t.sinnVeto;
    return switch ((art, antwort)) {
      (FragenArt.radar, 'ja') => t.sinnRadarJa(entfernungText(t, radius)),
      (FragenArt.radar, 'nein') => t.sinnRadarNein(entfernungText(t, radius)),
      (FragenArt.thermometer, 'waermer') => t.sinnWaermer,
      (FragenArt.thermometer, 'kaelter') => t.sinnKaelter,
      (FragenArt.vergleich, 'ja') => t.sinnVergleichJa(ziel),
      (FragenArt.vergleich, 'nein') => t.sinnVergleichNein(ziel),
      (FragenArt.entfernung, 'naeher') => t.sinnNaeher,
      (FragenArt.entfernung, 'weiter') => t.sinnWeiter,
      (FragenArt.tentakel, 'ausserhalb') => t.sinnRadarNein(
        entfernungText(t, reichweite),
      ),
      (FragenArt.tentakel, Map()) => t.sinnTentakel,
      (FragenArt.foto, null) => t.sinnKeinFoto,
      (FragenArt.reichweite, _) => t.sinnReichweite,
      _ => '',
    };
  }
}

List<Frage> antwortenAus(Map<String, dynamic>? runde) => [
  for (final a in runde?['antworten'] as List? ?? const [])
    Frage((a as Map).cast()),
];

Map<String, Frage> offeneAus(Map<String, dynamic>? runde) => {
  for (final MapEntry(:key, :value)
      in (runde?['fragen'] as Map? ?? const {}).entries)
    key as String: Frage((value as Map).cast()),
};

// --- what can be asked ---

/// One choice of parameters, with its cards and why it is not possible.
class const Variante({
  required final Map<String, Object?> parameter,
  required final int faktor,
  required final int ziehen,
  required final int behalten,
  required final String? grund,
  required final String? meldung,
}) {
  bool get moeglich => grund == null;
}

class const Katalogfrage({
  required final FragenArt art,
  required final String code,
  required final List<Variante> varianten,

  /// Reasons only the place of the team decides, by code.
  required final Map<String, String> vorbehalt,
}) {
  /// The same reason for every choice; null: something is possible, or the reasons differ.
  String? get grund {
    final alle = {for (final v in varianten) v.meldung};
    return alle.length == 1 ? alle.first : null;
  }

  /// Without a running thermometer there is nothing to ask yet, but something to do.
  bool get startFehlt =>
      varianten.isNotEmpty &&
      varianten.every((v) => v.grund == 'thermometer_start');
}

final FutureProviderFamily<List<Katalogfrage>, String> katalogProvider =
    FutureProvider.autoDispose.family<List<Katalogfrage>, String>((
      ref,
      spiel,
    ) async {
      final json =
          (await ref
                  .read(kontoProvider.notifier)
                  .frage('GET', '/v1/spiele/$spiel/fragen'))!
              as Map<String, Object?>;
      return [
        for (final f in (json['fragen']! as List).cast<Map<String, Object?>>())
          if (FragenArt.von(f['art']) != FragenArt.unbekannt)
            Katalogfrage(
              art: FragenArt.von(f['art']),
              code: f['art']! as String,
              varianten: [
                for (final v
                    in (f['varianten']! as List).cast<Map<String, Object?>>())
                  Variante(
                    parameter: (v['parameter']! as Map).cast(),
                    faktor: v['faktor']! as int,
                    ziehen: v['ziehen']! as int,
                    behalten: v['behalten']! as int,
                    grund: v['grund'] as String?,
                    meldung: v['meldung'] as String?,
                  ),
              ],
              vorbehalt: {
                for (final g
                    in (f['vorbehalt']! as List).cast<Map<String, Object?>>())
                  g['grund']! as String: g['meldung']! as String,
              },
            ),
      ];
    }, retry: nochmalOhneNetz);

/// A short dead zone needs no tap.
Duration? nochmalOhneNetz(int versuche, Object fehler) =>
    fehler is KeinNetz && versuche < 5 ? const Duration(seconds: 5) : null;

/// Places of one kind; the same name within 300 m counts once (S-109).
List<Spielort> orteDerArt(Kartendaten? daten, String? art) {
  final liste = <Spielort>[];
  for (final o in daten?.orte ?? const <Spielort>[]) {
    if (o.art == art &&
        !liste.any(
          (a) => a.name == o.name && entfernung(a.ort, o.ort) <= 300,
        )) {
      liste.add(o);
    }
  }
  return liste;
}

/// The nearest one and how far away it is.
(Spielort, double)? naechster(List<Spielort> orte, Ort? hier) {
  if (hier == null) return null;
  (Spielort, double)? beste;
  for (final o in orte) {
    final weit = entfernung(hier, o.ort);
    if (beste == null || weit < beste.$2) beste = (o, weit);
  }
  return beste;
}
