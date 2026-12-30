import 'dart:math';

import 'package:flutter/foundation.dart';

/// A place in degrees. [laenge] may run on past 180: an area across the date line stays in one piece.
@immutable
class const Ort(final double laenge, final double breite) {
  factory vonJson(List<Object?> json) =>
      Ort((json[0]! as num).toDouble(), (json[1]! as num).toDouble());

  /// From a place on the flat map: [laenge] and [y].
  factory vonKarte(double x, double y) =>
      Ort(x, (2 * atan(exp(y * pi / 180)) - pi / 2) * 180 / pi);

  List<double> get alsJson => [laenge, breite];

  /// The same place on the turn of the earth closest to [zu].
  Ort nahe(Ort zu) {
    final drehung = 360.0 * ((zu.laenge - laenge) / 360).round();
    return drehung == 0 ? this : Ort(laenge + drehung, breite);
  }

  /// Height on the map, in degrees of longitude: straight lines there are straight on the screen.
  double get y {
    final b = breite.clamp(-89.9, 89.9) * pi / 180;
    return log(tan(pi / 4 + b / 2)) * 180 / pi;
  }

  @override
  bool operator ==(Object other) =>
      other is Ort && other.laenge == laenge && other.breite == breite;

  @override
  int get hashCode => Object.hash(laenge, breite);
}

const _erdradius = 6371000.0;

double entfernung(Ort a, Ort b) {
  final ba = a.breite * pi / 180;
  final bb = b.breite * pi / 180;
  final l = (b.laenge - a.laenge) * pi / 180;
  final h = pow(sin((bb - ba) / 2), 2) + cos(ba) * cos(bb) * pow(sin(l / 2), 2);
  return 2 * _erdradius * asin(sqrt(min(1, h)));
}

/// Corners of a circle on the ground, clockwise from the north; not closed.
List<Ort> kreis(Ort mitte, double radius, {int ecken = 96}) {
  final bogen = radius / _erdradius;
  final b0 = mitte.breite * pi / 180;
  return [
    for (var i = 0; i < ecken; i++)
      () {
        final w = 2 * pi * i / ecken;
        final b = asin(
          (sin(b0) * cos(bogen) + cos(b0) * sin(bogen) * cos(w)).clamp(-1, 1),
        );
        final l = atan2(
          sin(w) * sin(bogen) * cos(b0),
          cos(bogen) - sin(b0) * sin(b),
        );
        return Ort(mitte.laenge + l * 180 / pi, b * 180 / pi);
      }(),
  ];
}

double _seite(Ort a, Ort b, Ort p) =>
    (b.laenge - a.laenge) * (p.y - a.y) - (b.y - a.y) * (p.laenge - a.laenge);

bool _zwischen(Ort a, Ort b, Ort p) =>
    p.laenge >= min(a.laenge, b.laenge) &&
    p.laenge <= max(a.laenge, b.laenge) &&
    p.y >= min(a.y, b.y) &&
    p.y <= max(a.y, b.y);

bool _treffen(Ort a, Ort b, Ort c, Ort d) {
  final s1 = _seite(a, b, c);
  final s2 = _seite(a, b, d);
  final s3 = _seite(c, d, a);
  final s4 = _seite(c, d, b);
  if (s1 * s2 < 0 && s3 * s4 < 0) return true;
  return s1 == 0 && _zwischen(a, b, c) ||
      s2 == 0 && _zwischen(a, b, d) ||
      s3 == 0 && _zwischen(c, d, a) ||
      s4 == 0 && _zwischen(c, d, b);
}

/// Whether the closed outline through [punkte] crosses or touches itself; the server refuses such areas.
bool kreuztSich(List<Ort> punkte) {
  final n = punkte.length;
  for (var i = 0; i < n; i++) {
    final a = punkte[i];
    final b = punkte[(i + 1) % n];
    if (a == b) return true;
    for (var j = i + 1; j < n; j++) {
      final c = punkte[j];
      final d = punkte[(j + 1) % n];
      if (j == i + 1 || (j + 1) % n == i) {
        // Neighbours share one corner; they may not lie on top of each other
        final (gemeinsam, x, y) = j == i + 1 ? (b, a, d) : (a, b, c);
        if (n > 2 &&
            _seite(x, gemeinsam, y) == 0 &&
            (_zwischen(gemeinsam, x, y) || _zwischen(gemeinsam, y, x))) {
          return true;
        }
        continue;
      }
      if (_treffen(a, b, c, d)) return true;
    }
  }
  return false;
}

/// One polygon: outline first, then holes.
typedef Vieleck = List<List<Ort>>;

bool enthaelt(List<Vieleck> form, Ort ort) {
  if (form.isEmpty) return false;
  final p = ort.nahe(form.first.first.first);
  return form.any((vieleck) {
    var drin = false;
    for (final ring in vieleck) {
      for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
        final a = ring[i];
        final b = ring[j];
        if ((a.y > p.y) != (b.y > p.y) &&
            p.laenge <
                (b.laenge - a.laenge) * (p.y - a.y) / (b.y - a.y) + a.laenge) {
          drin = !drin;
        }
      }
    }
    return drin;
  });
}

/// Rectangle around an area; [ost] may pass 180.
class const Grenzen(
  final double west,
  final double sued,
  final double ost,
  final double nord,
) {
  factory vonJson(List<Object?> json) {
    final w = [for (final z in json) (z! as num).toDouble()];
    return Grenzen(w[0], w[1], w[2], w[3]);
  }

  factory um(Iterable<Ort> orte) => Grenzen(
    orte.map((o) => o.laenge).reduce(min),
    orte.map((o) => o.breite).reduce(min),
    orte.map((o) => o.laenge).reduce(max),
    orte.map((o) => o.breite).reduce(max),
  );

  Ort get mitte => Ort((west + ost) / 2, (sued + nord) / 2);

  /// Map tiles of zoom level [stufe] that touch the rectangle.
  int kacheln(int stufe) {
    final n = 1 << stufe;
    int spalte(double laenge) => ((laenge + 180) / 360 * n).floor();
    int zeile(double breite) =>
        ((1 - Ort(0, breite.clamp(-85.05, 85.05)).y / 180) / 2 * n)
            .floor()
            .clamp(0, n - 1);
    final spalten = min(n, spalte(ost) - spalte(west) + 1);
    return spalten * (zeile(sued) - zeile(nord) + 1);
  }
}
