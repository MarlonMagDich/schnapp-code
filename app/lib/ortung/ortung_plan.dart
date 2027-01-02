import 'package:flutter/foundation.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/prototyp/profil.dart';

/// All numbers of the location in one place, to be tuned after the field test (docs/messung-ortung.md, BA-20/T12).
/// The limits of the server (S-54 to S-56, S-87) stand in `spiel/teile/orte.py` and `uhren.py`.
abstract final class OrtungsWerte {
  /// How often a place is sent, by phase.
  static const verstecken = Duration(seconds: 15);
  static const sucherWarten = Duration(seconds: 60);
  static const suchen = Duration(seconds: 15);
  static const endphase = Duration(seconds: 5);

  /// Close to the edge of the zone or outside: the 2 min have to be right.
  static const amRand = Duration(seconds: 5);
  static const wechsel = Duration(seconds: 60);

  /// Everybody rides along and nobody waits for a place: as rare as the saving profile allows (D-46).
  static const anfahrt = Duration(minutes: 3);

  /// Nobody may be silent for longer (field test: at most 60 s between two fixes).
  static const hoechstens = Duration(seconds: 60);

  /// Standing still: this many times rarer, but not more than [stillHoechstens].
  static const stillFaktor = 3;
  static const stillHoechstens = Duration(seconds: 45);
  static const stillNach = Duration(minutes: 3);
  static const stillUmkreis = 30.0;

  /// Percent of the battery from which on it is saved, and from which on another phone is proposed.
  static const akkuSparen = 30;
  static const akkuLeer = 15;
  static const sparFaktor = 2;

  /// From this interval on the phone may use the saving profile.
  static const sparsamAb = Duration(seconds: 30);

  static const akkuAbfrage = Duration(minutes: 1);

  /// Warning before the edge: this part of the radius, within limits.
  static const randAnteil = 0.15;
  static const randMindestens = 25.0;
  static const randHoechstens = 100.0;

  /// Rougher places say nothing about being close to the edge.
  static const randGenauigkeit = 60.0;

  /// The server refuses rougher ones.
  static const brauchbar = 1000.0;
}

/// What the interval depends on.
@immutable
class const OrtungsLage({
  required final String phase,
  final bool versteckt = false,
  final bool amRand = false,
  final bool still = false,

  /// Percent; null: unknown or charging.
  final int? akku,
});

@immutable
class const OrtungsTakt(final Duration abstand, final OrtungsProfil profil) {
  @override
  bool operator ==(Object other) =>
      other is OrtungsTakt &&
      other.abstand == abstand &&
      other.profil == profil;

  @override
  int get hashCode => Object.hash(abstand, profil);
}

OrtungsTakt ortungsTakt(OrtungsLage l) {
  // The server asks for no silent phone during the ride
  if (l.phase == 'anfahrt') {
    return const OrtungsTakt(OrtungsWerte.anfahrt, OrtungsProfil.sparsam);
  }
  final genau = l.phase == 'endphase' || l.versteckt && l.amRand;
  var abstand = switch (l.phase) {
    _ when l.versteckt && l.amRand => OrtungsWerte.amRand,
    'verstecken' =>
      l.versteckt ? OrtungsWerte.verstecken : OrtungsWerte.sucherWarten,
    'suchen' || 'notfall' => OrtungsWerte.suchen,
    'endphase' => OrtungsWerte.endphase,
    _ => OrtungsWerte.wechsel,
  };
  if (l.still && !genau) {
    final laenger = abstand * OrtungsWerte.stillFaktor;
    if (abstand < OrtungsWerte.stillHoechstens) {
      abstand = laenger < OrtungsWerte.stillHoechstens
          ? laenger
          : OrtungsWerte.stillHoechstens;
    }
  }
  final akku = l.akku;
  if (akku != null && akku <= OrtungsWerte.akkuSparen) {
    abstand *= OrtungsWerte.sparFaktor;
  }
  if (akku != null && akku <= OrtungsWerte.akkuLeer && !genau) {
    abstand = OrtungsWerte.hoechstens;
  }
  if (abstand > OrtungsWerte.hoechstens) abstand = OrtungsWerte.hoechstens;
  return OrtungsTakt(
    abstand,
    abstand >= OrtungsWerte.sparsamAb
        ? OrtungsProfil.sparsam
        : OrtungsProfil.normal,
  );
}

/// Where the hiders are in their zone. The server decides with the same tolerance (S-54); this is the warning at once.
enum ZonenLage {
  drin,

  /// Still inside, but only a few steps from the edge.
  rand,
  draussen,

  /// Too inaccurate to say.
  unklar,
}

ZonenLage zonenLage({
  required Ort mitte,
  required double radius,
  required Ort ort,
  required double genauigkeit,
}) {
  final weg = entfernung(mitte, ort);
  if (weg - genauigkeit > radius) return ZonenLage.draussen;
  if (genauigkeit > OrtungsWerte.randGenauigkeit) return ZonenLage.unklar;
  final rand = (radius * OrtungsWerte.randAnteil).clamp(
    OrtungsWerte.randMindestens,
    OrtungsWerte.randHoechstens,
  );
  return weg > radius - rand ? ZonenLage.rand : ZonenLage.drin;
}
