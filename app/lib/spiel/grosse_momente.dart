import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/ergebnis.dart';

/// The seekers are in the zone: rings close around the eye like heartbeats. Dark in both modes (a hider at night).
Auftritt endphaseAuftritt(
  Texte t, {
  required bool versteckt,
  VoidCallback? beiBeginn,
}) {
  final titel = versteckt ? t.endphaseMomentVerstecker : t.endphaseMomentSucher;
  final text = versteckt
      ? t.endphaseMomentVersteckerText
      : t.endphaseMomentSucherText;
  return Auftritt(
    ansage: '${t.endphaseTitel}. $titel $text',
    beiBeginn: beiBeginn,
    bau: (_, lauf) => EndphaseBild(lauf: lauf, titel: titel, text: text),
  );
}

Animation<double> _teil(
  Animation<double> lauf,
  double ab,
  double bis, [
  Curve kurve = Kurve.kommen,
]) => CurvedAnimation(
  parent: lauf,
  curve: Interval(ab, bis, curve: kurve),
);

/// Fades in at the beginning and out at the end.
class _Rahmen extends StatelessWidget {
  const new({required this.lauf, required this.child});

  final Animation<double> lauf;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: ReverseAnimation(_teil(lauf, 0.92, 1, Kurve.gleich)),
    child: FadeTransition(
      opacity: _teil(lauf, 0, 0.06, Kurve.gleich),
      child: child,
    ),
  );
}

/// Title and sentence of a moment; never larger than the screen.
class _Worte extends StatelessWidget {
  const new(this.titel, this.text, {required this.farbe, this.groesse = 44});

  final String titel;
  final String? text;
  final Color farbe;
  final double groesse;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        titel,
        textAlign: TextAlign.center,
        textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
        style: Schrift.gross.copyWith(color: farbe, fontSize: groesse),
      ),
      if (text != null) ...[
        const SizedBox(height: Abstand.s),
        Text(
          text!,
          textAlign: TextAlign.center,
          style: Schrift.zeile.copyWith(color: farbe),
        ),
      ],
    ],
  );
}

class EndphaseBild extends StatelessWidget {
  const new({
    required this.lauf,
    required this.titel,
    required this.text,
    super.key,
  });

  final Animation<double> lauf;
  final String titel;
  final String text;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return _Rahmen(
      lauf: lauf,
      child: ColoredBox(
        color: Moment.dunklerGrund(farben, farben.warnung),
        child: SafeArea(
          minimum: const EdgeInsets.all(Abstand.xl),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: 330,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CustomPaint(
                      painter: _Ringe(lauf: lauf, farbe: farben.warnung),
                      child: const SizedBox.square(
                        dimension: 300,
                        child: Center(
                          child: Auge(art: AugenArt.erschrocken, groesse: 120),
                        ),
                      ),
                    ),
                    const SizedBox(height: Abstand.l),
                    FadeTransition(
                      opacity: _teil(lauf, 0.1, 0.2),
                      child: _Worte(titel, text, farbe: farben.aufTafel),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Three rings run inwards, one per heartbeat of `Signal.endphase`, and stay close around the eye.
class _Ringe extends CustomPainter {
  const new({required this.lauf, required this.farbe}) : super(repaint: lauf);

  final Animation<double> lauf;
  final Color farbe;

  @override
  void paint(Canvas canvas, Size size) {
    final mitte = size.center(Offset.zero);
    final weit = size.shortestSide / 2;
    for (var i = 0; i < 3; i++) {
      final t = ((lauf.value - i * 0.13) / 0.3).clamp(0.0, 1.0);
      if (t == 0) continue;
      final nah = weit * (0.98 - i * 0.12);
      final r = nah + weit * 1.2 * (1 - Kurve.kommen.transform(t));
      canvas.drawCircle(
        mitte,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5 + 3.0 * i
          ..color = farbe.withValues(alpha: t),
      );
    }
  }

  @override
  bool shouldRepaint(_Ringe alt) => farbe != alt.farbe || lauf != alt.lauf;
}

/// The biggest moment: two lids slam shut over the whole screen, the word jumps out, pieces fly.
Auftritt schnappAuftritt(
  Texte t, {
  required String text,
  required Team finder,
  VoidCallback? beiBeginn,
}) => Auftritt(
  ansage: '${t.schnapp} $text',
  dauer: Dauer.auftrittMax,
  beiBeginn: beiBeginn,
  bau: (_, lauf) => SchnappBild(lauf: lauf, text: text, finder: finder),
);

class SchnappBild extends StatelessWidget {
  const new({
    required this.lauf,
    required this.text,
    required this.finder,
    super.key,
  });

  final Animation<double> lauf;
  final String text;

  /// Colour and symbol of the team that has found them.
  final Team finder;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final farbe = finder.farbe(context);
    final dunkel = Theme.of(context).brightness == Brightness.dark;
    final (grund, schrift, stuecke) = dunkel
        ? (Moment.dunklerGrund(farben, farbe), farben.aufTafel, farbe)
        : (farbe, farben.aufTeam, farben.aufTeam);
    final ruhig = bewegungReduziert(context);
    return CustomPaint(
      painter: _Lider(lauf: lauf, farbe: grund, stuecke: stuecke),
      child: FadeTransition(
        opacity: ReverseAnimation(_teil(lauf, 0.82, 0.88, Kurve.gleich)),
        child: FadeTransition(
          opacity: _teil(lauf, 0.12, 0.15, Kurve.gleich),
          child: SafeArea(
            minimum: const EdgeInsets.all(Abstand.l),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: 340,
                  child: AnimatedBuilder(
                    animation: lauf,
                    // The impact shakes everything for a moment
                    builder: (_, kind) => ruhig
                        ? kind!
                        : Transform.translate(
                            offset: Offset(0, _stoss(lauf.value) * 16),
                            child: kind,
                          ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TeamMarke(finder, groesse: 72),
                        const SizedBox(height: Abstand.l),
                        ScaleTransition(
                          scale: Tween<double>(
                            begin: 1.9,
                            end: 1,
                          ).animate(_teil(lauf, 0.12, 0.26, Kurve.schwung)),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              Texte.of(context).schnapp,
                              textScaler: TextScaler.noScaling,
                              style: Schrift.gross.copyWith(
                                fontSize: 80,
                                color: schrift,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: Abstand.m),
                        FadeTransition(
                          opacity: _teil(lauf, 0.3, 0.4),
                          child: Text(
                            text,
                            textAlign: TextAlign.center,
                            style: Schrift.abschnitt.copyWith(color: schrift),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static double _stoss(double t) {
    final s = (t - 0.12) / 0.16;
    return s <= 0 || s >= 1 ? 0 : math.sin(s * math.pi * 5) * (1 - s);
  }
}

/// The lids of the eye in the logo, as large as the screen, and the pieces that fly when they meet.
class _Lider extends CustomPainter {
  const new({required this.lauf, required this.farbe, required this.stuecke})
    : super(repaint: lauf);

  static const _anzahl = 22;

  final Animation<double> lauf;
  final Color farbe;
  final Color stuecke;

  @override
  void paint(Canvas canvas, Size size) {
    final t = lauf.value;
    final zu = Kurve.gehen.transform((t / 0.12).clamp(0, 1));
    final auf = Kurve.gehen.transform(((t - 0.86) / 0.14).clamp(0, 1));
    final stand = zu * (1 - auf);
    final mitte = size.height / 2;
    final pinsel = Paint()..color = farbe;
    if (stand >= 1) {
      canvas.drawRect(Offset.zero & size, pinsel);
    } else if (stand > 0) {
      final kante = mitte * stand;
      // Rounder the wider open
      final bauch = size.height * 0.22 * (1 - stand);
      canvas
        ..drawPath(
          Path()
            ..lineTo(size.width, 0)
            ..lineTo(size.width, kante + bauch)
            ..quadraticBezierTo(size.width / 2, kante - bauch, 0, kante + bauch)
            ..close(),
          pinsel,
        )
        ..drawPath(
          Path()
            ..moveTo(0, size.height)
            ..lineTo(size.width, size.height)
            ..lineTo(size.width, size.height - kante - bauch)
            ..quadraticBezierTo(
              size.width / 2,
              size.height - kante + bauch,
              0,
              size.height - kante - bauch,
            )
            ..close(),
          pinsel,
        );
    }
    final flug = ((t - 0.12) / 0.5).clamp(0.0, 1.0);
    if (flug == 0 || flug == 1) return;
    final weit = size.longestSide * 0.62 * Kurve.kommen.transform(flug);
    final teil = Paint()..color = stuecke.withValues(alpha: 1 - flug);
    for (var i = 0; i < _anzahl; i++) {
      final winkel = 2 * math.pi * i / _anzahl + (i.isEven ? 0.12 : 0);
      final ort =
          size.center(Offset.zero) +
          Offset.fromDirection(winkel, weit * (0.65 + 0.35 * (i % 3) / 2));
      canvas.drawCircle(ort, 4 + 3.0 * (i % 3), teil);
    }
  }

  @override
  bool shouldRepaint(_Lider alt) =>
      farbe != alt.farbe || stuecke != alt.stuecke || lauf != alt.lauf;
}

/// The award ceremony: the steps rise from the third to the first, points or times count up.
Auftritt ehrungAuftritt(
  Texte t, {
  required String titel,
  required List<Platz> plaetze,
  required bool punkte,
  VoidCallback? beiBeginn,
}) => Auftritt(
  ansage: titel,
  dauer: Dauer.auftrittMax,
  standbild: 0.85,
  beiBeginn: beiBeginn,
  bau: (_, lauf) => EhrungBild(
    lauf: lauf,
    titel: titel,
    plaetze: aufsTreppchen(plaetze),
    punkte: punkte,
  ),
);

/// The first three places, but never without one of several winners.
List<Platz> aufsTreppchen(List<Platz> plaetze) {
  final mit = [
    for (final p in plaetze)
      if (p.platz != null) p,
  ];
  final sieger = mit.where((p) => p.platz == 1).length;
  return mit.take(math.max(3, sieger)).toList();
}

class EhrungBild extends StatelessWidget {
  const new({
    required this.lauf,
    required this.titel,
    required this.plaetze,
    required this.punkte,
    super.key,
  });

  static const _hoehe = 210.0;

  final Animation<double> lauf;
  final String titel;
  final List<Platz> plaetze;
  final bool punkte;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    // Second, first, third, as on every podium
    final reihe = plaetze.length == 3 && plaetze[1].platz != 1
        ? [plaetze[1], plaetze[0], plaetze[2]]
        : plaetze;
    return _Rahmen(
      lauf: lauf,
      child: ColoredBox(
        color: Moment.dunklerGrund(farben, farben.warnung),
        child: CustomPaint(
          painter: _Konfetti(lauf: lauf, farben: farben.teams),
          child: SafeArea(
            minimum: const EdgeInsets.all(Abstand.l),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: 350,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FadeTransition(
                        opacity: _teil(lauf, 0.5, 0.58),
                        child: _Worte(
                          titel,
                          null,
                          farbe: farben.aufTafel,
                          groesse: 36,
                        ),
                      ),
                      const SizedBox(height: Abstand.xl),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final p in reihe)
                            Expanded(child: _stufe(context, farben, p)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stufe(BuildContext context, Farben farben, Platz p) {
    final t = Texte.of(context);
    final platz = p.platz!.clamp(1, 3);
    final steigen = _teil(lauf, 0.06 + (3 - platz) * 0.1, 0.5);
    final hoehe = _hoehe * (1 - (platz - 1) * 0.27);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Abstand.xs),
      child: AnimatedBuilder(
        animation: steigen,
        builder: (context, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TeamMarke(p.team.zeichen, groesse: platz == 1 ? 60 : 46),
            const SizedBox(height: Abstand.s),
            Text(
              p.team.name,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
              style: Schrift.zeile.copyWith(color: farben.aufTafel),
            ),
            const SizedBox(height: Abstand.xs),
            Container(
              height: 56 + (hoehe - 56) * steigen.value,
              width: double.infinity,
              padding: const EdgeInsets.only(top: Abstand.s),
              decoration: BoxDecoration(
                color: p.team.zeichen.farbe(context),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(Rundung.knopf),
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Abstand.xs),
                  child: Text(
                    '${p.platz}.\n${_stand(t, p, steigen.value)}',
                    textAlign: TextAlign.center,
                    textScaler: TextScaler.noScaling,
                    style: Schrift.zeile.copyWith(
                      color: farben.aufTeam,
                      fontFeatures: gleichBreit,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Ends exactly at the number of the server.
  String _stand(Texte t, Platz p, double teil) => punkte
      ? t.punkte(teil >= 1 ? p.gesamt ?? 0 : ((p.gesamt ?? 0) * teil).round())
      : zeitGenau(t, (p.zeit ?? Duration.zero) * teil).replaceAll('. ', '.\n');
}

class _Konfetti extends CustomPainter {
  const new({required this.lauf, required this.farben}) : super(repaint: lauf);

  static const _anzahl = 36;

  final Animation<double> lauf;
  final List<Color> farben;

  @override
  void paint(Canvas canvas, Size size) {
    final t = ((lauf.value - 0.5) / 0.5).clamp(0.0, 1.0);
    if (t == 0) return;
    for (var i = 0; i < _anzahl; i++) {
      // Spread without chance, so that every run and every picture is the same
      final x = (i * 0.618034) % 1;
      final tempo = 0.7 + 0.6 * ((i * 0.381966) % 1);
      final y = -0.1 - 0.5 * ((i * 0.27) % 1) + 1.7 * t * tempo;
      canvas
        ..save()
        ..translate(size.width * x + 12 * math.sin(t * 9 + i), size.height * y)
        ..rotate(t * 7 + i)
        ..drawRect(
          const Rect.fromLTWH(-5, -3, 10, 6),
          Paint()..color = farben[i % farben.length],
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_Konfetti alt) => lauf != alt.lauf || farben != alt.farben;
}
