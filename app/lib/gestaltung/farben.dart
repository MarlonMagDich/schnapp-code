import 'package:flutter/material.dart';

/// The colours of docs/entwuerfe/farben.json; a test compares both.
@immutable
class Farben extends ThemeExtension<Farben> {
  const new({
    required this.grund,
    required this.flaeche,
    required this.flaeche2,
    required this.tinte,
    required this.gedaempft,
    required this.rand,
    required this.akzent,
    required this.aufAkzent,
    required this.tafel,
    required this.teams,
    required this.aufTeam,
    required this.schatten,
  });

  static const hell = Farben(
    grund: Color(0xffffffff),
    flaeche: Color(0xffffffff),
    flaeche2: Color(0xffeef1f5),
    tinte: Color(0xff12203a),
    gedaempft: Color(0xff4d5a70),
    rand: Color(0xffcfd6e0),
    akzent: Color(0xff0b4fc4),
    aufAkzent: Color(0xffffffff),
    tafel: Color(0xff12203a),
    teams: [
      Color(0xffd3202f),
      Color(0xff0b4fc4),
      Color(0xff0d7a55),
      Color(0xff8a5a00),
      Color(0xff7a3aa8),
    ],
    aufTeam: Color(0xffffffff),
    schatten: Color(0x4d12203a),
  );

  static const dunkel = Farben(
    grund: Color(0xff101827),
    flaeche: Color(0xff18233a),
    flaeche2: Color(0xff24324d),
    tinte: Color(0xfff3f6fb),
    gedaempft: Color(0xffb3bfd3),
    rand: Color(0xff3a4a69),
    akzent: Color(0xff7db1ff),
    aufAkzent: Color(0xff0b1424),
    tafel: Color(0xff060b15),
    teams: [
      Color(0xffff8a8a),
      Color(0xff7db1ff),
      Color(0xff5fd0a5),
      Color(0xfff2c14e),
      Color(0xffc9a2f2),
    ],
    aufTeam: Color(0xff0b1424),
    schatten: Color(0x7304070d),
  );

  static Farben of(BuildContext context) =>
      Theme.of(context).extension<Farben>()!;

  final Color grund;
  final Color flaeche;
  final Color flaeche2;
  final Color tinte;
  final Color gedaempft;

  /// Only for lines that carry no information; controls use [gedaempft].
  final Color rand;
  final Color akzent;
  final Color aufAkzent;

  /// Dark in both modes, text on it is always [aufTafel].
  final Color tafel;
  final List<Color> teams;
  final Color aufTeam;
  final Color schatten;

  Color get aufTafel => const Color(0xffffffff);

  /// Errors and dangerous actions; the same red as team 1, so never without words.
  Color get gefahr => teams.first;
  Color get gut => teams[2];
  Color get warnung => teams[3];

  @override
  Farben copyWith() => this;

  @override
  Farben lerp(Farben? other, double t) {
    if (other == null) return this;
    Color m(Color a, Color b) => Color.lerp(a, b, t)!;
    return Farben(
      grund: m(grund, other.grund),
      flaeche: m(flaeche, other.flaeche),
      flaeche2: m(flaeche2, other.flaeche2),
      tinte: m(tinte, other.tinte),
      gedaempft: m(gedaempft, other.gedaempft),
      rand: m(rand, other.rand),
      akzent: m(akzent, other.akzent),
      aufAkzent: m(aufAkzent, other.aufAkzent),
      tafel: m(tafel, other.tafel),
      teams: [for (final (i, farbe) in teams.indexed) m(farbe, other.teams[i])],
      aufTeam: m(aufTeam, other.aufTeam),
      schatten: m(schatten, other.schatten),
    );
  }
}
