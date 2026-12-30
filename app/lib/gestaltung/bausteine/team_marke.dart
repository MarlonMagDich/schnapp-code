import 'dart:math';

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';

/// Colour and symbol always belong together; the order is that of [Farben.teams].
enum Team {
  rot,
  blau,
  gruen,
  gelb,
  lila;

  Color farbe(BuildContext context) => Farben.of(context).teams[index];

  /// „Rot, Kreis“
  String name(Texte t) => switch (this) {
    rot => t.teamRot,
    blau => t.teamBlau,
    gruen => t.teamGruen,
    gelb => t.teamGelb,
    lila => t.teamLila,
  };

  Path symbol(Offset mitte, double r) {
    Path ecken(int anzahl, {double drehung = 0, double innen = 1}) {
      final punkte = innen == 1 ? anzahl : anzahl * 2;
      return Path()..addPolygon([
        for (var i = 0; i < punkte; i++)
          mitte +
              Offset.fromDirection(
                -pi / 2 + drehung + 2 * pi * i / punkte,
                r * (i.isOdd ? innen : 1),
              ),
      ], true);
    }

    return switch (this) {
      rot => Path()..addOval(Rect.fromCircle(center: mitte, radius: r * 0.8)),
      blau => ecken(4, drehung: pi / 4),
      gruen => ecken(3).shift(Offset(0, r * 0.15)),
      gelb => ecken(5, innen: 0.45),
      lila =>
        Path()
          ..fillType = PathFillType.nonZero
          ..addRect(
            Rect.fromCenter(center: mitte, width: r * 1.8, height: r * 0.62),
          )
          ..addRect(
            Rect.fromCenter(center: mitte, width: r * 0.62, height: r * 1.8),
          ),
    };
  }
}

/// Round mark: the team's symbol, or a player's initial with the symbol at the edge.
class TeamMarke extends StatelessWidget {
  const new(this.team, {this.spieler, this.groesse = 32, super.key});

  final Team team;
  final String? spieler;
  final double groesse;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final teamName = team.name(Texte.of(context));
    final name = spieler?.trim() ?? '';
    return Semantics(
      label: name.isEmpty ? teamName : '$name, $teamName',
      excludeSemantics: true,
      child: CustomPaint(
        size: Size.square(groesse),
        painter: _MarkenMaler(
          team: team,
          farbe: team.farbe(context),
          auf: farben.aufTeam,
          rand: farben.flaeche,
          buchstabe: name.isEmpty ? null : name.characters.first.toUpperCase(),
        ),
      ),
    );
  }
}

class _MarkenMaler extends CustomPainter {
  const new({
    required this.team,
    required this.farbe,
    required this.auf,
    required this.rand,
    required this.buchstabe,
  });

  final Team team;
  final Color farbe;
  final Color auf;
  final Color rand;
  final String? buchstabe;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final mitte = Offset(r, r);
    canvas
      ..drawCircle(mitte, r, Paint()..color = rand)
      ..drawCircle(mitte, r * 0.9, Paint()..color = farbe);
    if (buchstabe == null) {
      canvas.drawPath(team.symbol(mitte, r * 0.52), Paint()..color = auf);
      return;
    }
    final text = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: buchstabe,
        style: Schrift.zeile.copyWith(
          fontSize: r * 0.84,
          height: 1,
          fontWeight: FontWeight.w800,
          color: auf,
        ),
      ),
    )..layout();
    text
      ..paint(
        canvas,
        mitte - Offset(text.width / 2 + r * 0.24, text.height / 2 + r * 0.2),
      )
      ..dispose();
    final ecke = Offset(r * 1.56, r * 1.56);
    canvas
      ..drawCircle(ecke, r * 0.54, Paint()..color = rand)
      ..drawPath(team.symbol(ecke, r * 0.45), Paint()..color = farbe);
  }

  @override
  bool shouldRepaint(_MarkenMaler alt) =>
      team != alt.team ||
      farbe != alt.farbe ||
      auf != alt.auf ||
      rand != alt.rand ||
      buchstabe != alt.buchstabe;
}

/// Mark plus written name, for lists and headings.
class TeamName extends StatelessWidget {
  const new(this.team, this.name, {this.groesse = 32, super.key});

  final Team team;
  final String name;
  final double groesse;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      TeamMarke(team, groesse: groesse),
      const SizedBox(width: 8),
      Flexible(child: Text(name, style: Schrift.zeile)),
    ],
  );
}

/// The same mark on a canvas, for the map.
void maleMarke(
  Canvas leinwand,
  Size groesse, {
  required Team team,
  required Farben farben,
  String buchstabe = '',
}) => _MarkenMaler(
  team: team,
  farbe: farben.teams[team.index],
  auf: farben.aufTeam,
  rand: farben.flaeche,
  buchstabe: buchstabe.isEmpty ? null : buchstabe,
).paint(leinwand, groesse);
