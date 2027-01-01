import 'dart:async';

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';

/// Time as a board of dark digit tiles. [knapp] adds an hourglass and a red edge.
class Zeittafel extends StatelessWidget {
  const new(
    this.rest, {
    this.hoehe = 36,
    this.knapp = false,
    this.vergangen = false,
    super.key,
  });

  final Duration rest;
  final double hoehe;
  final bool knapp;

  /// Time that has passed, for the screen reader; else it runs down.
  final bool vergangen;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final zeit = rest.isNegative ? Duration.zero : rest;
    String zwei(int n) => n.toString().padLeft(2, '0');
    final text = [
      if (zeit.inHours > 0) '${zeit.inHours}',
      zwei(zeit.inMinutes % 60),
      zwei(zeit.inSeconds % 60),
    ].join(':');
    return Semantics(
      label: vergangen
          ? dauerInWorten(Texte.of(context), zeit)
          : zeitInWorten(Texte.of(context), zeit),
      excludeSemantics: true,
      // The board has a fixed size of its own; larger text enlarges it as a whole
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (knapp)
              Padding(
                padding: const EdgeInsets.only(right: Abstand.xs),
                child: Icon(
                  Icons.hourglass_bottom,
                  color: farben.gefahr,
                  size: hoehe * 0.7,
                ),
              ),
            for (final (i, z) in text.characters.indexed)
              if (z == ':')
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: hoehe * 0.05),
                  child: Text(
                    ':',
                    textScaler: TextScaler.noScaling,
                    style: Schrift.zeile.copyWith(
                      fontSize: hoehe * 0.7,
                      color: farben.tinte,
                    ),
                  ),
                )
              else
                _Ziffer(
                  z,
                  key: ValueKey(text.length - i),
                  hoehe: hoehe * _faktor(context),
                  knapp: knapp,
                ),
          ],
        ),
      ),
    );
  }

  double _faktor(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(16) / 16).clamp(1, 1.6);
}

class _Ziffer extends StatelessWidget {
  const new(this.ziffer, {required this.hoehe, required this.knapp, super.key});

  final String ziffer;
  final double hoehe;
  final bool knapp;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return Container(
      width: hoehe * 0.64,
      height: hoehe,
      margin: EdgeInsets.symmetric(horizontal: hoehe * 0.03),
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: rund(Rundung.ziffer),
        border: Border.all(
          color: knapp ? farben.gefahr : farben.rand,
          width: knapp ? Mass.linie : 1,
        ),
      ),
      decoration: BoxDecoration(
        color: farben.tafel,
        borderRadius: rund(Rundung.ziffer),
      ),
      child: AnimatedSwitcher(
        duration: bewegungReduziert(context) ? Duration.zero : Dauer.schnell,
        transitionBuilder: (kind, lauf) => SlideTransition(
          position: Tween(
            begin: const Offset(0, -1),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: lauf, curve: Kurve.kommen)),
          child: kind,
        ),
        child: Center(
          key: ValueKey(ziffer),
          child: Text(
            ziffer,
            textScaler: TextScaler.noScaling,
            style: Schrift.zeile.copyWith(
              fontSize: hoehe * 0.68,
              height: 1,
              fontWeight: FontWeight.w700,
              color: farben.aufTafel,
              fontFeatures: gleichBreit,
            ),
          ),
        ),
      ),
    );
  }
}

/// „noch 1 Stunde 5 Minuten“; seconds only in the last minute.
String zeitInWorten(Texte t, Duration zeit) {
  if (zeit.inMinutes < 1) return t.zeitNochSekunden(zeit.inSeconds);
  final (stunden, minuten) = (zeit.inHours, zeit.inMinutes % 60);
  if (stunden == 0) return t.zeitNochMinuten(minuten);
  return minuten == 0
      ? t.zeitNochStunden(stunden)
      : t.zeitNochStundenMinuten(
          t.zeitNochStunden(stunden),
          t.zeitMinuten(minuten),
        );
}

/// „1 Stunde 5 Minuten“, below a minute in seconds.
String dauerInWorten(Texte t, Duration zeit) {
  if (zeit.inMinutes < 1) return t.zeitSekunden(zeit.inSeconds);
  final (stunden, minuten) = (zeit.inHours, zeit.inMinutes % 60);
  return [
    if (stunden > 0) t.zeitStunden(stunden),
    if (minuten > 0) t.zeitMinuten(minuten),
  ].join(' ');
}

/// Whole steps of a clock: also when something else builds the board again in between.
Duration _voll(Duration zeit, int takt) =>
    Duration(seconds: zeit.isNegative ? 0 : zeit.inSeconds ~/ takt * takt);

/// Board that counts up. [stand] is asked every second while it [laeuft]. With a faster clock ([takt]) it
/// still changes once a real second, in larger steps.
class Stoppuhr extends StatefulWidget {
  const new({
    required this.stand,
    required this.laeuft,
    this.takt = 1,
    this.hoehe = 36,
    super.key,
  });

  final Duration Function() stand;
  final bool laeuft;
  final int takt;
  final double hoehe;

  @override
  State<Stoppuhr> createState() => _StoppuhrState();
}

class _StoppuhrState extends State<Stoppuhr> {
  Timer? _takt;

  @override
  void initState() {
    super.initState();
    _stellen();
  }

  @override
  void didUpdateWidget(Stoppuhr alt) {
    super.didUpdateWidget(alt);
    _stellen();
  }

  void _stellen() {
    _takt?.cancel();
    if (!widget.laeuft) return;
    final schritt = Duration.microsecondsPerSecond * widget.takt;
    final bis = schritt - widget.stand().inMicroseconds % schritt;
    _takt = Timer(Duration(microseconds: bis ~/ widget.takt + 1000), () {
      setState(() {});
      _stellen();
    });
  }

  @override
  void dispose() {
    _takt?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Zeittafel(
    _voll(widget.stand(), widget.takt),
    hoehe: widget.hoehe,
    vergangen: true,
  );
}

/// Board that runs down to [ende]. [jetzt] is the server's clock, not the phone's.
class Countdown extends StatefulWidget {
  const new({
    required this.ende,
    required this.jetzt,
    this.takt = 1,
    this.hoehe = 36,
    this.knappAb = const Duration(minutes: 1),
    super.key,
  });

  final DateTime ende;
  final DateTime Function() jetzt;
  final int takt;
  final double hoehe;
  final Duration knappAb;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _takt;

  Duration get _rest => widget.ende.difference(widget.jetzt());

  @override
  void initState() {
    super.initState();
    _stellen();
  }

  @override
  void didUpdateWidget(Countdown alt) {
    super.didUpdateWidget(alt);
    _stellen();
  }

  /// Wakes up right after the next full second, so no second is shown twice or skipped.
  void _stellen() {
    _takt?.cancel();
    final rest = _rest;
    if (rest <= Duration.zero) return;
    final bisWechsel =
        rest.inMicroseconds % (Duration.microsecondsPerSecond * widget.takt);
    _takt = Timer(Duration(microseconds: bisWechsel ~/ widget.takt + 1000), () {
      setState(() {});
      _stellen();
    });
  }

  @override
  void dispose() {
    _takt?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rest = _rest;
    return Zeittafel(
      _voll(rest, widget.takt),
      hoehe: widget.hoehe,
      knapp: rest < widget.knappAb && rest > Duration.zero,
    );
  }
}
