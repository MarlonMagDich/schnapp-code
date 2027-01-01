import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/karten.dart';

/// Small upright card for the hand: symbol, name, kind. What it does stands on the [KartenTafel] a tap opens, so
/// the letters here keep their size.
class KartenBild extends StatelessWidget {
  const new(this.karte, {super.key});

  static const double breite = 112;
  static const double hoehe = 158;

  final Karte karte;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    return Container(
      width: breite,
      height: hoehe,
      padding: const EdgeInsets.all(Abstand.m),
      decoration: BoxDecoration(
        color: karte.sorte.farbe(farben),
        borderRadius: rund(Rundung.flaeche),
        // Cards of one colour lie on top of each other
        border: Border.all(color: farben.flaeche, width: Mass.linie),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(karte.icon, size: 30, color: farben.aufTeam),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              karte.titel(t),
              textScaler: TextScaler.noScaling,
              style: Schrift.zeile.copyWith(color: farben.aufTeam),
            ),
          ),
          Text(
            t.kartenSorte(karte.sorte.name),
            textScaler: TextScaler.noScaling,
            style: Schrift.winzig.copyWith(color: farben.aufTeam),
          ),
        ],
      ),
    );
  }
}

/// The whole card over the full width, with everything it says.
class KartenTafel extends StatelessWidget {
  const new(this.karte, {this.gewaehlt, super.key});

  final Karte karte;

  /// Shows a tick or an empty ring; null: nothing to choose.
  final bool? gewaehlt;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final gross = grosseSchrift(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 116),
      padding: const EdgeInsets.all(Abstand.l),
      decoration: BoxDecoration(
        color: karte.sorte.farbe(farben),
        borderRadius: rund(Rundung.flaeche),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!gross) ...[
            Icon(karte.icon, size: 34, color: farben.aufTeam),
            const SizedBox(width: Abstand.m),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.kartenSorteLang(karte.sorte.name),
                  style: Schrift.winzig.copyWith(color: farben.aufTeam),
                ),
                Text(
                  karte.titel(t),
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.4),
                  style: Schrift.abschnitt.copyWith(color: farben.aufTeam),
                ),
                const SizedBox(height: Abstand.xs),
                Text(
                  karte.text(t),
                  // „Sehenswürdigkeit“ in one piece on very narrow phones
                  textScaler: MediaQuery.sizeOf(context).width < 360
                      ? MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.5)
                      : null,
                  style: Schrift.text.copyWith(color: farben.aufTeam),
                ),
              ],
            ),
          ),
          if (gewaehlt case final an?) ...[
            const SizedBox(width: Abstand.s),
            Icon(
              an ? Icons.check_circle : Icons.circle_outlined,
              size: 28,
              color: farben.aufTeam,
            ),
          ],
        ],
      ),
    );
  }
}

/// The back of every card: the eye on the dark board.
class KartenRuecken extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: farben.tafel,
        borderRadius: rund(Rundung.flaeche),
        border: Border.all(color: farben.gedaempft, width: Mass.linie),
      ),
      // Only one eye may move at a time, so this one is a picture
      child: const Center(
        child: TickerMode(enabled: false, child: Auge(groesse: 56)),
      ),
    );
  }
}

/// Turns from the back to the front while [lauf] goes from 0 to 1. With reduced motion it fades.
class Umdrehen extends StatelessWidget {
  const new({required this.lauf, required this.vorn, super.key});

  final Animation<double> lauf;
  final Widget vorn;

  @override
  Widget build(BuildContext context) {
    final ruhig = bewegungReduziert(context);
    return AnimatedBuilder(
      animation: lauf,
      child: vorn,
      builder: (context, vorn) {
        final t = lauf.value;
        final offen = t >= 0.5;
        // The front decides the size from the beginning, so nothing jumps
        final seiten = Stack(
          children: [
            Opacity(opacity: offen ? 1 : 0, child: vorn),
            if (!offen) const Positioned.fill(child: KartenRuecken()),
          ],
        );
        if (ruhig || t == 0 || t == 1) return seiten;
        final winkel = (offen ? t - 1 : t) * math.pi;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0012)
            ..rotateX(winkel),
          child: seiten,
        );
      },
    );
  }
}
