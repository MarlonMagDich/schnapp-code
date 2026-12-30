import 'dart:math';
import 'dart:typed_data';

import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/flaechen.dart';

/// Where the centre of the zone can still be, as directions and distances from a place.
class KarteInWorten {
  new({
    required List<Vieleck> gebiet,
    required Flaechen? flaechen,
    required this.hier,
  }) : _anteil = flaechen?.anteil ?? 0 {
    final gesamt = flaechen?.gesamt;
    if (gesamt == null) return;
    final von = hier ?? Grenzen.um([for (final v in gebiet) ...v.first]).mitte;
    final form = _Raster([
      for (final v in gebiet)
        for (final ring in v) [for (final o in ring) o.alsJson],
    ]);
    final dunkel = _Raster(_ringe(gesamt));
    // The outer edge lies around everything that is still possible: a small rest gets a fine grid
    final ecken = _ringe(flaechen?.rand).expand((r) => r).map(Ort.vonJson);
    final g = ecken.isEmpty
        ? Grenzen.um([for (final v in gebiet) ...v.first])
        : Grenzen.um(ecken);
    void moeglich(Ort ort) {
      final weit = entfernung(von, ort);
      final richtung = _richtung(von, ort);
      final (nah, fern) = _weiten[richtung] ?? (weit, weit);
      _weiten[richtung] = (min(nah, weit), max(fern, weit));
    }

    // Lines both ways, so that a narrow strip is crossed by one of them; parts between the lines come from
    // the server
    flaechen!.teile.forEach(moeglich);
    final hoehe = (g.nord - g.sued) / _schritte;
    final weite = (g.ost - g.west) / _schritte;
    for (var i = 0; i < _schritte; i++) {
      final breite = g.sued + hoehe * (i + 0.5);
      for (final laenge in _frei(
        form.zeile(breite),
        dunkel.zeile(breite),
        weite,
      )) {
        moeglich(Ort(laenge, breite));
      }
      final laenge = g.west + weite * (i + 0.5);
      for (final breite in _frei(
        form.spalte(laenge),
        dunkel.spalte(laenge),
        hoehe,
      )) {
        moeglich(Ort(laenge, breite));
      }
    }
    if (hier case final h?) {
      hierMoeglich =
          _drin(form.zeile(h.breite), h.laenge) &&
          !_drin(dunkel.zeile(h.breite), h.laenge);
    }
  }

  static const _schritte = 48;
  static const _richtungen = ['n', 'no', 'o', 'so', 's', 'sw', 'w', 'nw'];

  final Ort? hier;
  final double _anteil;
  final Map<String, (double, double)> _weiten = {};
  bool? hierMoeglich;

  /// By direction, clockwise from the north.
  List<(String, double, double)> get weiten => [
    for (final r in _richtungen)
      if (_weiten[r] case (final nah, final fern)) (r, nah, fern),
  ];

  List<String> saetze(Texte t) {
    if (_anteil == 0) return [t.worteAlles];
    return [
      t.worteAnteil(moeglichProzent(_anteil)),
      if (hierMoeglich ?? false) t.worteHierJa,
      if (hierMoeglich == false) t.worteHierNein,
      if (_weiten.isNotEmpty)
        [
          if (hier == null) t.worteVonMitte else t.worteVonDir,
          [
            for (final (richtung, nah, fern) in weiten)
              t.worteRichtung(
                richtung,
                entfernungText(t, _rund(nah)),
                entfernungText(t, _rund(fern)),
              ),
          ].join(', '),
        ].join(' '),
    ];
  }

  static double _rund(double meter) {
    final stufe = meter < 1000 ? 50 : 100;
    return max(1, (meter / stufe).round()) * stufe.toDouble();
  }

  static List<List<List<Object?>>> _ringe(GeoJson? form) => [
    for (final vieleck in form?['coordinates'] as List? ?? const [])
      for (final ring in vieleck as List) (ring as List).cast<List<Object?>>(),
  ];

  static String _richtung(Ort von, Ort nach) {
    final ziel = nach.nahe(von);
    final winkel = atan2(ziel.laenge - von.laenge, ziel.y - von.y);
    return _richtungen[(winkel / (pi / 4)).round() % 8];
  }

  /// Places at most [schritt] apart on every piece of a line that is inside and not dark.
  static Iterable<double> _frei(
    List<double> innen,
    List<double> aussen,
    double schritt,
  ) sync* {
    final grenzen = [...innen, ...aussen]..sort();
    for (var i = 1; i < grenzen.length; i++) {
      final von = grenzen[i - 1];
      final lang = grenzen[i] - von;
      // About ten metres: what is left along an edge by simplifying is no direction
      if (lang < 1e-4) continue;
      final mitte = von + lang / 2;
      if (!_drin(innen, mitte) || _drin(aussen, mitte)) continue;
      final anzahl = (lang / schritt).ceil();
      for (var j = 0; j < anzahl; j++) {
        yield von + lang * (j + 0.5) / anzahl;
      }
    }
  }

  static bool _drin(List<double> schnitte, double laenge) =>
      schnitte.where((s) => s < laenge).length.isOdd;
}

/// Rings cut line by line: thousands of corners are looked at once per line, not once per point.
class _Raster {
  new(List<List<List<Object?>>> ringe)
    : _kanten = [
        for (final ring in ringe)
          Float64List.fromList([
            for (final o in ring) ...[
              (o[0]! as num).toDouble(),
              (o[1]! as num).toDouble(),
            ],
          ]),
      ];

  /// Per ring longitude and latitude in turn.
  final List<Float64List> _kanten;

  /// Longitudes where the parallel [breite] crosses an edge.
  List<double> zeile(double breite) => _schnitte(breite, 1);

  /// Latitudes where the meridian [laenge] crosses an edge.
  List<double> spalte(double laenge) => _schnitte(laenge, 0);

  List<double> _schnitte(double wo, int achse) {
    final schnitte = <double>[];
    final quer = 1 - achse;
    for (final k in _kanten) {
      for (var i = 0, j = k.length - 2; i < k.length; j = i, i += 2) {
        final a = k[j + achse];
        final b = k[i + achse];
        if ((a > wo) == (b > wo)) continue;
        final von = k[j + quer];
        schnitte.add(von + (k[i + quer] - von) * (wo - a) / (b - a));
      }
    }
    return schnitte;
  }
}
