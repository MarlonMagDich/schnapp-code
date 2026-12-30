import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/ort.dart';

/// Mark of a team or a player at a place.
class const KartenMarke({
  required final String id,
  required final Team team,
  required final Ort ort,

  /// Name of a player; null: the whole team.
  final String? spieler,
}) {
  String get buchstabe {
    final name = spieler?.trim() ?? '';
    return name.isEmpty ? '' : name.characters.first.toUpperCase();
  }

  String get bild => 'marke-${team.index}-$buchstabe';
}

/// Line or area drawn for a question. [kraft] from 0 to 1: how strongly it shows.
class const KartenForm(
  final List<Ort> punkte, {
  final bool flaeche = false,
  final double kraft = 1,
});

/// Place a question is about; [hervor]: the one that matters.
class const KartenStelle(
  final Ort ort,
  final String name, {
  final bool hervor = false,
});

/// Where the centre of the zone cannot be. All shapes are GeoJSON as the server sends it.
class const Verdunkelung({
  final Map<String, Object?>? vorher,

  /// Replaces [vorher] step by step while [blende] goes from 0 to 1.
  final Map<String, Object?>? neu,
  final double blende = 0,

  /// As far as the hiders themselves can be.
  final Map<String, Object?>? grenze,
});

/// What lies on the map; the map package never appears here.
class const KartenInhalt({
  /// Everything outside is darkened. Empty: nothing is.
  final List<Vieleck> gebiet = const [],

  /// Lines being drawn, closed from the third corner on; the corners can be dragged.
  final List<Ort> zeichnung = const [],
  final int? gewaehlt,

  /// The drawing blocks an area instead of being one.
  final bool sperrt = false,
  final List<List<Ort>> gesperrt = const [],

  /// Circle with a centre that can be dragged.
  final Ort? kreisMitte,
  final double kreisRadius = 0,

  /// Zone of the hiders: a circle that stays where it is, with its name on the edge.
  final Ort? zone,
  final double zonenRadius = 0,
  final String zonenName = '',
  final List<KartenMarke> marken = const [],
  final Verdunkelung dunkel = const Verdunkelung(),
  final List<KartenForm> skizze = const [],
  final List<KartenStelle> stellen = const [],
  final Kartendaten? netz,
}) {
  static const kreisId = 'mitte';

  KartenInhalt mitNetz(Kartendaten? netz) => KartenInhalt(
    gebiet: gebiet,
    zeichnung: zeichnung,
    gewaehlt: gewaehlt,
    sperrt: sperrt,
    gesperrt: gesperrt,
    kreisMitte: kreisMitte,
    kreisRadius: kreisRadius,
    zone: zone,
    zonenRadius: zonenRadius,
    zonenName: zonenName,
    marken: marken,
    dunkel: dunkel,
    skizze: skizze,
    stellen: stellen,
    netz: netz,
  );

  /// The GeoJSON of every source; [alt] with the same input keeps its entry, so only changes are sent.
  Map<String, KartenQuelle> quellen([Map<String, KartenQuelle>? alt]) {
    KartenQuelle quelle(
      String name,
      Object eingabe,
      List<Map<String, Object?>> Function() rechnen,
    ) {
      final vorher = alt?[name];
      return vorher != null && vorher.eingabe == eingabe
          ? vorher
          : KartenQuelle(eingabe, {
              'type': 'FeatureCollection',
              'features': rechnen(),
            });
    }

    return {
      'aussen': quelle('aussen', gebiet, () => _aussen(gebiet)),
      'rand': quelle(
        'rand',
        gebiet,
        () => [
          for (final vieleck in gebiet)
            for (final ring in vieleck) _linie(ring, zu: true),
        ],
      ),
      // In this order, or the map would flicker when the new area becomes the old one
      'dunkel': quelle(
        'dunkel',
        dunkel.vorher ?? 0,
        () => [?_fertig(dunkel.vorher)],
      ),
      'dunkel-neu': quelle(
        'dunkel-neu',
        dunkel.neu ?? 0,
        () => [?_fertig(dunkel.neu)],
      ),
      'grenze': quelle(
        'grenze',
        dunkel.grenze ?? 0,
        () => [?_fertig(dunkel.grenze)],
      ),
      'skizze': quelle(
        'skizze',
        skizze,
        () => [
          for (final f in skizze)
            if (f.punkte.length > 1)
              if (f.flaeche)
                _vieleck(f.punkte, {'kraft': f.kraft})
              else
                _linie(f.punkte, mehr: {'kraft': f.kraft}),
        ],
      ),
      'stellen': quelle(
        'stellen',
        stellen,
        () => [
          for (final s in stellen)
            _teil('Point', s.ort.alsJson, {'name': s.name, 'hervor': s.hervor}),
        ],
      ),
      'gesperrt': quelle(
        'gesperrt',
        gesperrt,
        () => [for (final ring in gesperrt) _vieleck(ring)],
      ),
      'netz-linien': quelle(
        'netz-linien',
        netz ?? 0,
        () => [
          for (final l in netz?.linien ?? const <Linie>[])
            _teil(
              'MultiLineString',
              [
                for (final stueck in l.verlauf)
                  [for (final o in stueck) o.alsJson],
              ],
              {'art': l.art, 'name': l.name ?? ''},
            ),
        ],
      ),
      'netz-halte': quelle(
        'netz-halte',
        netz ?? 0,
        () => [
          for (final h in netz?.halte ?? const <Halt>[])
            _teil('Point', h.ort.alsJson, {
              'name': h.name ?? '',
              'bahn': h.arten.any((a) => a == 'bahn' || a == 'ubahn'),
            }),
        ],
      ),
      'kreis': quelle(
        'kreis',
        (kreisMitte, kreisRadius, zone, zonenRadius),
        () => [
          if (kreisMitte case final m?) _vieleck(kreis(m, kreisRadius)),
          if (zone case final m?) _vieleck(kreis(m, zonenRadius)),
        ],
      ),
      'zone-name': quelle(
        'zone-name',
        (zone, zonenRadius, zonenName),
        () => [
          if (zone case final m? when zonenName.isNotEmpty)
            _teil('Point', kreis(m, zonenRadius, ecken: 4).first.alsJson, {
              'name': zonenName,
            }),
        ],
      ),
      'zeichnung': quelle(
        'zeichnung',
        (zeichnung, sperrt),
        () => [
          if (zeichnung.length >= 3) _vieleck(zeichnung, {'sperrt': sperrt}),
          if (zeichnung.length == 2)
            _linie(zeichnung, mehr: {'sperrt': sperrt}),
        ],
      ),
      'punkte': quelle(
        'punkte',
        (zeichnung, gewaehlt, kreisMitte),
        () => [
          for (final (i, o) in zeichnung.indexed)
            _teil('Point', o.alsJson, {
              'draggable': true,
              'gewaehlt': i == gewaehlt,
            }, '$i'),
          if (kreisMitte case final m?)
            _teil('Point', m.alsJson, {
              'draggable': true,
              'gewaehlt': false,
            }, kreisId),
        ],
      ),
      'marken': quelle(
        'marken',
        marken,
        () => [
          for (final m in marken)
            _teil('Point', m.ort.alsJson, {'bild': m.bild}, m.id),
        ],
      ),
    };
  }
}

class const KartenQuelle(
  final Object eingabe,
  final Map<String, Object?> geojson,
);

Map<String, Object?> _teil(
  String art,
  Object ecken,
  Map<String, Object?> mehr, [
  String? id,
]) => {
  'type': 'Feature',
  'id': ?id,
  'properties': mehr,
  'geometry': {'type': art, 'coordinates': ecken},
};

Map<String, Object?>? _fertig(Map<String, Object?>? form) => form == null
    ? null
    : {
        'type': 'Feature',
        'properties': const <String, Object?>{},
        'geometry': form,
      };

List<List<double>> _ring(List<Ort> ring) => [
  for (final o in ring) o.alsJson,
  ring.first.alsJson,
];

Map<String, Object?> _vieleck(
  List<Ort> ring, [
  Map<String, Object?> mehr = const {},
]) => _teil('Polygon', [_ring(ring)], mehr);

Map<String, Object?> _linie(
  List<Ort> ring, {
  bool zu = false,
  Map<String, Object?> mehr = const {},
}) => _teil(
  'LineString',
  zu ? _ring(ring) : [for (final o in ring) o.alsJson],
  mehr,
);

/// Once around the earth with the area as a hole; holes of the area are dark again.
List<Map<String, Object?>> _aussen(List<Vieleck> gebiet) {
  if (gebiet.isEmpty) return const [];
  final mitte = Grenzen.um([for (final v in gebiet) ...v.first]).mitte.laenge;
  final (w, o) = (mitte - 180, mitte + 180);
  return [
    _teil('Polygon', [
      [
        [w, -85.0],
        [o, -85.0],
        [o, 85.0],
        [w, 85.0],
        [w, -85.0],
      ],
      for (final v in gebiet) _ring(v.first),
    ], const {}),
    for (final v in gebiet)
      for (final loch in v.skip(1)) _vieleck(loch),
  ];
}
