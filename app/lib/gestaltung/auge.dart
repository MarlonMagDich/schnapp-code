import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';

/// Moods of the figure from the logo.
enum AugenArt { schauen, blinzeln, suchen, schlafen, erschrocken }

/// Everything that moves, in units of the logo (100 × 100).
@immutable
class AugenPose {
  const new({
    this.blick = const Offset(6.5, -6.5),
    this.lid = 0,
    this.pupille = 8,
    this.drehung = 0,
    this.auge = 18,
    this.punkt = 7.5,
  });

  /// The logo itself.
  static const ruhe = AugenPose();

  final Offset blick;

  /// 0 open, 1 closed.
  final double lid;
  final double pupille;

  /// Turn of the ring in radians.
  final double drehung;
  final double auge;
  final double punkt;

  /// Mood [art] at [t] of its cycle; every cycle starts and ends in the same pose.
  // ignore: prefer_constructors_over_static_methods, a pose computed from a mood
  static AugenPose bei(AugenArt art, double t) {
    // 0 → 1 → 0 within a..b
    double welle(double a, double b) =>
        t <= a || t >= b ? 0 : sin(pi * (t - a) / (b - a));
    // 0 → 1 (stays) → 0
    double halten(double a, double b, double rampe) => min(
      Kurve.wechsel.transform(((t - a) / rampe).clamp(0, 1)),
      1 - Kurve.wechsel.transform(((t - b) / rampe).clamp(0, 1)),
    );
    switch (art) {
      case AugenArt.schauen:
        return AugenPose(
          blick:
              ruhe.blick +
              const Offset(-13, 2) * halten(0.1, 0.45, 0.12) +
              const Offset(-4, 12) * halten(0.62, 0.8, 0.1),
          lid: max(welle(0.02, 0.1), welle(0.56, 0.64)),
        );
      case AugenArt.blinzeln:
        return AugenPose(lid: max(welle(0, 0.4), welle(0.5, 0.9)));
      case AugenArt.suchen:
        final winkel = -pi / 4 + 2 * pi * t;
        return AugenPose(
          blick: Offset(cos(winkel), sin(winkel)) * 9.2,
          drehung: 2 * pi * t,
        );
      case AugenArt.schlafen:
        return AugenPose(
          blick: const Offset(0, 5),
          lid: 1,
          auge: 18 + 1.2 * sin(pi * t),
          punkt: 7.5 - 2 * sin(pi * t),
        );
      case AugenArt.erschrocken:
        // Stays a little wide-eyed, so an error view still looks like one
        final schreck = 0.5 + 0.5 * halten(0, 0.75, 0.12);
        final zittern = sin(pi * t) * sin(t * 60);
        return AugenPose(
          blick: Offset.lerp(ruhe.blick, Offset(zittern, 0), schreck)!,
          pupille: 8 - 3.6 * schreck,
          auge: 18 + 4 * schreck,
          punkt: 7.5 + 2.5 * schreck,
        );
    }
  }

  /// Still picture that shows the mood without motion.
  static AugenPose standbild(AugenArt art) => switch (art) {
    AugenArt.schauen || AugenArt.blinzeln => ruhe,
    AugenArt.suchen => bei(art, 0.4),
    AugenArt.schlafen => bei(art, 0),
    AugenArt.erschrocken => bei(art, 0.4),
  };

  // ignore: prefer_constructors_over_static_methods, between two poses
  static AugenPose mischen(AugenPose a, AugenPose b, double t) {
    double m(double x, double y) => x + (y - x) * t;
    return AugenPose(
      blick: Offset.lerp(a.blick, b.blick, t)!,
      lid: m(a.lid, b.lid),
      pupille: m(a.pupille, b.pupille),
      drehung: m(a.drehung, b.drehung),
      auge: m(a.auge, b.auge),
      punkt: m(a.punkt, b.punkt),
    );
  }
}

/// The eye. Between two cycles nothing runs, and after [_ruheNach] cycles it rests: no
/// drawing costs battery while a page just stays open. Only searching never pauses.
class Auge extends StatefulWidget {
  const new({this.art = AugenArt.schauen, this.groesse = 96, super.key});

  final AugenArt art;
  final double groesse;

  @override
  State<Auge> createState() => _AugeState();
}

const _ruheNach = 12;

class _AugeState extends State<Auge> with TickerProviderStateMixin {
  late final AnimationController _lauf = AnimationController(vsync: this)
    ..addStatusListener(_zyklusEnde);
  late final AnimationController _uebergang = AnimationController(
    vsync: this,
    duration: Dauer.normal,
    value: 1,
  );
  AugenPose _von = AugenPose.ruhe;
  Timer? _pause;
  int _zyklen = 0;
  bool? _reduziert;

  AugenPose get _pose => AugenPose.mischen(
    _von,
    _reduziert ?? false
        ? AugenPose.standbild(widget.art)
        : AugenPose.bei(widget.art, _lauf.value % 1),
    Kurve.wechsel.transform(_uebergang.value),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduziert = bewegungReduziert(context);
    // Also called for a new theme: that must not start the cycle again
    if (reduziert == _reduziert) return;
    _reduziert = reduziert;
    _starten();
  }

  @override
  void didUpdateWidget(Auge alt) {
    super.didUpdateWidget(alt);
    if (alt.art == widget.art) return;
    // The pose on screen right now, still computed with the old mood
    final neu = _reduziert!
        ? AugenPose.standbild(alt.art)
        : AugenPose.bei(alt.art, _lauf.value % 1);
    _von = AugenPose.mischen(
      _von,
      neu,
      Kurve.wechsel.transform(_uebergang.value),
    );
    _uebergang.value = _reduziert! ? 1 : 0;
    if (!_reduziert!) _uebergang.forward();
    _starten();
  }

  void _starten() {
    _pause?.cancel();
    _zyklen = 0;
    _lauf
      ..stop()
      ..duration = AugenZeit.zyklus(widget.art)
      ..value = 0;
    if (_reduziert!) return;
    unawaited(widget.art == AugenArt.suchen ? _lauf.repeat() : _lauf.forward());
  }

  void _zyklusEnde(AnimationStatus stand) {
    if (stand != AnimationStatus.completed || ++_zyklen >= _ruheNach) return;
    _pause = Timer(AugenZeit.pause(widget.art), () {
      _lauf.forward(from: 0);
    });
  }

  @override
  void dispose() {
    _pause?.cancel();
    _lauf.dispose();
    _uebergang.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.groesse),
        painter: AugenMaler(
          pose: () => _pose,
          farben: Farben.of(context),
          repaint: Listenable.merge([_lauf, _uebergang]),
        ),
      ),
    ),
  );
}

class AugenMaler extends CustomPainter {
  const new({required this.pose, required this.farben, super.repaint});

  final AugenPose Function() pose;
  final Farben farben;

  @override
  void paint(Canvas canvas, Size size) {
    final p = pose();
    const mitte = Offset(50, 50);
    const weiss = Color(0xffffffff);
    final hell = farben == Farben.hell;
    final tinte = hell ? farben.tinte : farben.aufAkzent;
    canvas
      ..save()
      ..scale(size.width / 100)
      ..drawCircle(mitte, 50, Paint()..color = farben.akzent)
      ..translate(50, 50)
      ..rotate(p.drehung)
      ..translate(-50, -50)
      // Ring and dot of the logo: 152 of 207 units drawn, starting at 4°
      ..drawArc(
        Rect.fromCircle(center: mitte, radius: 33),
        4 * pi / 180,
        152 / 33,
        false,
        Paint()
          ..color = farben.aufAkzent
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 9,
      )
      ..drawCircle(
        const Offset(75, 25),
        p.punkt,
        Paint()..color = Color(hell ? 0xffff5a5f : 0xffd3202f),
      )
      ..translate(50, 50)
      ..rotate(-p.drehung)
      ..translate(-50, -50);
    if (p.lid > 0.92) {
      // Closed: a lash line instead of a flat sliver
      canvas.drawArc(
        Rect.fromCircle(center: const Offset(50, 44), radius: p.auge),
        pi * 0.15,
        pi * 0.7,
        false,
        Paint()
          ..color = weiss
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 5,
      );
    } else {
      final augapfel = Rect.fromCenter(
        center: mitte,
        width: p.auge * 2,
        height: p.auge * 2 * (1 - p.lid),
      );
      final pupille = mitte + p.blick;
      canvas
        ..clipPath(Path()..addOval(augapfel))
        ..drawColor(weiss, BlendMode.srcOver)
        ..drawCircle(pupille, p.pupille, Paint()..color = tinte)
        ..drawCircle(
          pupille + const Offset(2.5, -2.5) * (p.pupille / 8),
          2.6 * p.pupille / 8,
          Paint()..color = weiss,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(AugenMaler alt) => farben != alt.farben;
}
