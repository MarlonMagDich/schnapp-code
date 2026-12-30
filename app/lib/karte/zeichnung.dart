import 'package:schnapp/karte/ort.dart';

/// An outline drawn by hand, with every earlier state for „Rückgängig“. Never holds crossing lines.
class const Zeichnung({
  final List<Ort> punkte = const [],
  final int? gewaehlt,
  final List<List<Ort>> _frueher = const [],
}) {
  /// The server accepts 200; far more than anybody taps.
  static const hoechstens = 100;

  bool get fertig => punkte.length >= 3;
  bool get kannZurueck => _frueher.isNotEmpty;

  Zeichnung _neu(List<Ort> neu, {int? gewaehlt}) => Zeichnung(
    punkte: List.unmodifiable(neu),
    gewaehlt: gewaehlt,
    frueher: [..._frueher, punkte],
  );

  /// A new corner after the last one. If the outline would cross itself then, it goes where it lengthens the
  /// outline least. Null: there is no such place.
  Zeichnung? setzen(Ort ort) {
    if (punkte.length >= hoechstens) return null;
    final p = punkte.isEmpty ? ort : ort.nahe(punkte.first);
    if (punkte.contains(p)) return null;
    final hinten = [...punkte, p];
    if (hinten.length < 3 || !kreuztSich(hinten)) {
      return _neu(hinten, gewaehlt: punkte.length);
    }
    int? stelle;
    var umweg = double.infinity;
    for (var i = 1; i < punkte.length; i++) {
      final a = punkte[i - 1];
      final b = punkte[i];
      final mehr = entfernung(a, p) + entfernung(p, b) - entfernung(a, b);
      if (mehr < umweg && !kreuztSich([...punkte]..insert(i, p))) {
        (stelle, umweg) = (i, mehr);
      }
    }
    if (stelle == null) return null;
    return _neu([...punkte]..insert(stelle, p), gewaehlt: stelle);
  }

  /// Null: lines would cross there.
  Zeichnung? verschieben(int nummer, Ort ort) {
    final p = ort.nahe(punkte[nummer]);
    if (p == punkte[nummer]) return waehlen(nummer);
    final neu = [...punkte]..[nummer] = p;
    if (neu.length >= 3 && kreuztSich(neu)) return null;
    return _neu(neu, gewaehlt: nummer);
  }

  Zeichnung waehlen(int? nummer) =>
      Zeichnung(punkte: punkte, gewaehlt: nummer, frueher: _frueher);

  /// Null: the lines left over would cross.
  Zeichnung? loeschen() {
    if (gewaehlt == null) return this;
    final neu = [...punkte]..removeAt(gewaehlt!);
    if (neu.length >= 3 && kreuztSich(neu)) return null;
    return _neu(neu);
  }

  Zeichnung zurueck() => _frueher.isEmpty
      ? this
      : Zeichnung(
          punkte: _frueher.last,
          frueher: _frueher.sublist(0, _frueher.length - 1),
        );
}
