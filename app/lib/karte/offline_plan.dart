import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/ort.dart';

/// What the map shows without network, from everything down to towns and main roads.
enum Genauigkeit { voll, weniger, vielWeniger }

/// How detailed the map of an area can be saved within the limits of the tile service.
class const OfflinePlan(final int stufe, final int kacheln) {
  factory fuer(Grenzen grenzen, KartenEinstellungen e) {
    // Seams: the map package may ask for a tile more at each edge
    var summe = 0;
    var stufe = -1;
    for (var s = 0; s <= hoechste; s++) {
      final mehr = grenzen.kacheln(s);
      if (summe + mehr > e.kachelnMax * 0.95) break;
      summe += mehr;
      stufe = s;
    }
    return OfflinePlan(stufe, summe);
  }

  /// The tiles hold every detail at 14; the map enlarges them from there.
  static const hoechste = 14;

  /// All buildings and paths are only in the tiles of 14, side streets from 12 or 13, larger roads from about 9.
  Genauigkeit get genauigkeit => switch (stufe) {
    >= 14 => Genauigkeit.voll,
    >= 10 => Genauigkeit.weniger,
    _ => Genauigkeit.vielWeniger,
  };

  OfflinePlan groeber(Grenzen grenzen) =>
      OfflinePlan(stufe - 1, kacheln - grenzen.kacheln(stufe));
}
