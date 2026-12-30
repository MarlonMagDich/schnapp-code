import 'package:schnapp/karte/ort.dart';

/// How long a game fits an area; the server decides (`passt`).
enum Passt {
  stunden1bis2('stunden_1_2'),
  stunden2bis4('stunden_2_4'),
  stunden4bis8('stunden_4_8'),
  einTag('ein_tag'),
  mehrereTage('mehrere_tage');

  new(this.code);
  final String code;
}

/// A game area as the server has checked it.
class const Spielgebiet({
  required final String? name,
  required final List<Vieleck> form,
  required final Grenzen grenzen,
  required final double flaeche,
  required final Passt passt,
  required final bool teileWeggelassen,
  required final int zoneStandard,
  required final int zoneHoechstens,

  /// Size of the rules that suits the area, and the sets of rules for every size (`spiel/regeln.dart`).
  final String groesse = 'klein',
  final Map<String, Object?> vorlagen = const {},
}) {
  factory vonJson(Map<String, Object?> json) {
    final zone = json['zone']! as Map<String, Object?>;
    return Spielgebiet(
      name: json['name'] as String?,
      form: [
        for (final vieleck in (json['form']! as Map)['coordinates'] as List)
          [
            for (final ring in vieleck as List)
              [
                // GeoJSON repeats the first corner at the end
                for (final p in (ring as List).take(ring.length - 1))
                  Ort.vonJson(p as List),
              ],
          ],
      ],
      grenzen: Grenzen.vonJson(json['grenzen']! as List),
      flaeche: (json['flaeche_m2']! as num).toDouble(),
      passt: Passt.values.firstWhere(
        (p) => p.code == json['passt'],
        orElse: () => Passt.mehrereTage,
      ),
      teileWeggelassen: json['teile_weggelassen'] == true,
      zoneStandard: (zone['standard']! as num).toInt(),
      zoneHoechstens: (zone['hoechstens']! as num).toInt(),
      groesse: json['groesse']! as String,
      vorlagen: json['regeln'] as Map<String, Object?>? ?? const {},
    );
  }

  /// A point surely inside, for the example circle.
  Ort get innen {
    if (enthaelt(form, grenzen.mitte)) return grenzen.mitte;
    // Middle of the widest stretch on a line through the largest part
    final ring = form
        .map((v) => v.first)
        .reduce((a, b) => _hoehe(a) >= _hoehe(b) ? a : b);
    final g = Grenzen.um(ring);
    Ort? beste;
    var breite = 0.0;
    for (var i = 1; i < 16; i++) {
      final b = g.sued + (g.nord - g.sued) * i / 16;
      double? von;
      for (var j = 0; j <= 64; j++) {
        final l = g.west + (g.ost - g.west) * j / 64;
        if (enthaelt(form, Ort(l, b))) {
          von ??= l;
          if (l - von >= breite) {
            (breite, beste) = (l - von, Ort((l + von) / 2, b));
          }
        } else {
          von = null;
        }
      }
    }
    return beste ?? ring.first;
  }

  static double _hoehe(List<Ort> ring) {
    final g = Grenzen.um(ring);
    return (g.nord - g.sued) * (g.ost - g.west);
  }
}

/// Stops, lines and points of interest of a game, once the server has them.
class const Kartendaten({
  required final List<Halt> halte,
  required final List<Linie> linien,

  /// What the questions are about: museums, parks and so on.
  required final List<Spielort> orte,
  required final String umfangHalte,
  required final String umfangLinien,
}) {
  factory vonJson(Map<String, Object?> json) {
    final umfang = json['umfang']! as Map;
    return Kartendaten(
      halte: [
        for (final h in (json['halte']! as List).cast<Map<String, Object?>>())
          Halt(
            h['name'] as String?,
            Ort.vonJson(h['ort']! as List),
            (h['arten']! as List).cast(),
          ),
      ],
      linien: [
        for (final l in (json['linien']! as List).cast<Map<String, Object?>>())
          Linie(l['name'] as String?, l['art']! as String, [
            for (final stueck in l['verlauf']! as List)
              [for (final p in stueck as List) Ort.vonJson(p as List)],
          ]),
      ],
      orte: [
        for (final o
            in (json['orte'] as List? ?? const []).cast<Map<String, Object?>>())
          Spielort(
            o['art']! as String,
            o['name'] as String? ?? '',
            Ort.vonJson(o['ort']! as List),
          ),
      ],
      umfangHalte: umfang['halte'] as String,
      umfangLinien: umfang['linien'] as String,
    );
  }
}

class const Spielort(final String art, final String name, final Ort ort);

class const Halt(final String? name, final Ort ort, final List<String> arten);

class const Linie(
  final String? name,
  final String art,
  final List<List<Ort>> verlauf,
);
