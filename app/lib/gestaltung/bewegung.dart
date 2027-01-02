import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/auge.dart' show AugenArt;
import 'package:schnapp/gestaltung/schrift.dart';

/// The only place with durations, curves and springs. Views never write their own.
abstract final class Dauer {
  /// Answer to a touch.
  static const druck = Duration(milliseconds: 90);

  /// Small things change: colour, tick, chip.
  static const schnell = Duration(milliseconds: 160);

  /// Parts and pages come and go.
  static const normal = Duration(milliseconds: 260);

  /// Large areas, sheets.
  static const ruhig = Duration(milliseconds: 420);

  /// Counting up, drawing a circle on the map.
  static const lang = Duration(milliseconds: 1100);

  /// Longest effect on the stage.
  static const auftritt = Duration(milliseconds: 2400);

  /// After this a loading view offers a way out.
  static const geduld = Duration(seconds: 6);

  /// Pause in dragging or typing after which the server is asked.
  static const eingabe = Duration(milliseconds: 500);

  /// A download without a sign of life for this long has failed.
  static const funkstille = Duration(seconds: 60);

  /// Frame times arrive in bundles (bildzeit.dart).
  static const messNachlauf = Duration(milliseconds: 1100);

  /// No motion: how often somebody waiting for the lock of the notifications looks again (`Tuer`).
  static const tuerTakt = Duration(milliseconds: 20);

  /// Upper limit for a single effect, whatever a view asks for.
  static const auftrittMax = Duration(milliseconds: 3000);
}

/// Rhythm of the eye: one cycle and the rest until the next one.
abstract final class AugenZeit {
  static Duration zyklus(AugenArt art) => Duration(
    milliseconds: switch (art) {
      AugenArt.schauen => 3200,
      AugenArt.blinzeln => 520,
      AugenArt.suchen => 1500,
      AugenArt.schlafen => 2600,
      AugenArt.erschrocken => 1100,
    },
  );

  static Duration pause(AugenArt art) =>
      Duration(milliseconds: art == AugenArt.schlafen ? 900 : 2400);
}

abstract final class Kurve {
  static const Curve kommen = Curves.easeOutCubic;
  static const Curve gehen = Curves.easeInCubic;
  static const Curve wechsel = Curves.easeInOutCubic;

  /// Even pace, for fading and for shaking that has its own shape.
  static const Curve gleich = Curves.linear;

  /// Slightly over the target and back; only for things that may be playful.
  static const Curve schwung = Cubic(0.3, 1.45, 0.5, 1);
}

abstract final class Feder {
  /// Follows the finger and settles without swinging.
  static final straff = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 520,
  );

  /// Cards and marks: swings visibly once.
  static final locker = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 260,
    ratio: 0.62,
  );
}

/// Carries „Bewegung reduzieren“: Android via [MediaQueryData.disableAnimations], iOS via a
/// flag that MediaQuery does not pass on, plus the app's own setting [weniger].
class Bewegungsrahmen extends StatefulWidget {
  const new({required this.child, this.weniger = false, super.key});

  final Widget child;
  final bool weniger;

  @override
  State<Bewegungsrahmen> createState() => _BewegungsrahmenState();
}

class _BewegungsrahmenState extends State<Bewegungsrahmen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAccessibilityFeatures() => setState(() {});

  @override
  Widget build(BuildContext context) => _Bewegung(
    reduziert:
        widget.weniger ||
        MediaQuery.disableAnimationsOf(context) ||
        View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion,
    child: widget.child,
  );
}

class _Bewegung extends InheritedWidget {
  const new({required this.reduziert, required super.child});

  final bool reduziert;

  @override
  bool updateShouldNotify(_Bewegung alt) => reduziert != alt.reduziert;
}

/// Reduced: nothing travels, grows or swings; a short cross-fade stays.
bool bewegungReduziert(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_Bewegung>()?.reduziert ??
    MediaQuery.disableAnimationsOf(context);

/// Page change: iOS keeps its own one with the swipe back, Android fades and lifts.
class SeitenWechsel extends PageTransitionsBuilder {
  const new();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final reduziert = bewegungReduziert(context);
    if (Theme.of(context).platform == TargetPlatform.iOS && !reduziert) {
      return const CupertinoPageTransitionsBuilder().buildTransitions(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return Einblendung(animation: animation, child: child);
  }
}

/// Fades in and rises a little; with reduced motion it only fades.
class Einblendung extends StatelessWidget {
  const new({
    required this.animation,
    required this.child,
    this.weg = 0.04,
    super.key,
  });

  final Animation<double> animation;
  final Widget child;

  /// Distance as part of the own height.
  final double weg;

  @override
  Widget build(BuildContext context) {
    final lauf = CurveTween(curve: Kurve.kommen).animate(animation);
    final blende = FadeTransition(opacity: lauf, child: child);
    if (bewegungReduziert(context)) return blende;
    return SlideTransition(
      position: Tween(begin: Offset(0, weg), end: Offset.zero).animate(lauf),
      child: blende,
    );
  }
}

/// Exchanges its content softly; the child needs a new key for a new content.
class Wechsel extends StatelessWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: Dauer.normal,
    switchInCurve: Kurve.kommen,
    switchOutCurve: Kurve.gehen,
    transitionBuilder: (kind, lauf) => bewegungReduziert(context)
        ? FadeTransition(opacity: lauf, child: kind)
        : FadeTransition(
            opacity: lauf,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.94, end: 1).animate(lauf),
              child: kind,
            ),
          ),
    child: child,
  );
}

/// Counts from the last value to [wert]; read out is always the final value.
class Hochzaehlen extends StatelessWidget {
  const new({required this.wert, required this.text, this.style, super.key});

  final int wert;
  final String Function(int wert) text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: wert.toDouble()),
    duration: bewegungReduziert(context) ? Duration.zero : Dauer.lang,
    curve: Kurve.kommen,
    builder: (_, stand, _) => Text(
      text(stand.round()),
      semanticsLabel: text(wert),
      style: (style ?? Schrift.titel).copyWith(fontFeatures: gleichBreit),
    ),
  );
}
