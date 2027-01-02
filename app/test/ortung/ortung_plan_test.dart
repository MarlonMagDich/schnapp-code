import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/ortung/ortung_plan.dart';
import 'package:schnapp/prototyp/profil.dart';

int abstand(
  String phase, {
  bool versteckt = false,
  bool amRand = false,
  bool still = false,
  int? akku,
}) => ortungsTakt(
  OrtungsLage(
    phase: phase,
    versteckt: versteckt,
    amRand: amRand,
    still: still,
    akku: akku,
  ),
).abstand.inSeconds;

void main() {
  test('interval by phase, movement and battery', () {
    // Riding along: rare for everybody, whatever the battery says (D-46)
    expect(abstand('anfahrt', versteckt: true), 180);
    expect(abstand('anfahrt', still: true, akku: 10), 180);
    expect(abstand('verstecken', versteckt: true), 15);
    expect(abstand('verstecken'), 60);
    expect(abstand('suchen'), 15);
    expect(abstand('suchen', still: true), 45);
    expect(abstand('suchen', akku: 30), 30);
    expect(abstand('suchen', akku: 31), 15);
    expect(abstand('suchen', akku: 15), 60);
    expect(abstand('endphase', still: true), 5);
    expect(abstand('endphase', akku: 10), 10);
    expect(abstand('wechsel'), 60);
    // Close to the edge accuracy wins, except over a battery that is running out
    expect(abstand('suchen', versteckt: true, amRand: true, still: true), 5);
    expect(abstand('suchen', versteckt: true, amRand: true, akku: 5), 10);
  });

  test('never silent for longer than the field test allows', () {
    for (final phase in ['verstecken', 'suchen', 'endphase', 'wechsel', 'x']) {
      for (final an in [true, false]) {
        for (final akku in [null, 1, 20, 100]) {
          final s = abstand(phase, versteckt: an, still: !an, akku: akku);
          expect(s, inInclusiveRange(5, 60));
        }
      }
    }
  });

  test('the saving profile only for rare places', () {
    OrtungsProfil profil(String phase) =>
        ortungsTakt(OrtungsLage(phase: phase)).profil;
    expect(profil('suchen'), OrtungsProfil.normal);
    expect(profil('verstecken'), OrtungsProfil.sparsam);
    expect(profil('anfahrt'), OrtungsProfil.sparsam);
  });

  test('zone: inside, at the edge, outside, too inaccurate', () {
    const mitte = Ort(9.17, 47.66);
    ZonenLage bei(double meter, double genau) => zonenLage(
      mitte: mitte,
      radius: 400,
      ort: Ort(9.17, 47.66 + meter / 111194.9),
      genauigkeit: genau,
    );
    expect(bei(0, 10), ZonenLage.drin);
    expect(bei(339, 10), ZonenLage.drin);
    expect(bei(341, 10), ZonenLage.rand);
    expect(bei(409, 10), ZonenLage.rand, reason: 'within the accuracy');
    expect(bei(411, 10), ZonenLage.draussen);
    expect(bei(450, 61), ZonenLage.unklar);
    expect(bei(500, 61), ZonenLage.draussen);
  });
}
