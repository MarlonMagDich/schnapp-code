import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// Whether somebody can need help in this game: from the start until its end, also between two rounds.
bool spielLaeuft(LiveStand stand) =>
    stand.netz != Netz.beendet &&
    !const {null, 'lobby', 'ende'}.contains(stand.sicht?.phase);

bool notfallLaeuft(LiveStand stand) =>
    stand.sicht?.stopps.contains('notfall') ?? false;

/// The connection of the running game of this phone, whatever page is open; null: none runs.
// The type with `autoDispose` has no public name worth writing here
// ignore: specify_nonobvious_property_types
final laufendesSpielProvider = Provider.autoDispose<LiveVerbindung?>((ref) {
  final spiel = ref.watch(offenesSpielProvider);
  final bereit = ref.watch(
    kontoProvider.select((k) => k.schritt == Schritt.bereit),
  );
  if (spiel == null || !bereit) return null;
  final live = ref.watch(liveProvider(spiel));
  final laeuft = spielLaeuft(live.stand.value);
  void neu() {
    if (spielLaeuft(live.stand.value) != laeuft) ref.invalidateSelf();
  }

  live.stand.addListener(neu);
  ref.onDispose(() => live.stand.removeListener(neu));
  return laeuft ? live : null;
});

/// A call for help leaves at once and never waits for a place; a fresh one goes along.
Future<void> notfallAusloesen(WidgetRef ref, LiveVerbindung live) {
  final ort = ref.read(ortungProvider).ort;
  final frisch =
      ort != null &&
      DateTime.now().difference(ort.zeit) < const Duration(minutes: 2);
  ref.read(signalgeberProvider).geben(Signal.notfall);
  return live.tun(
    AktionArt.notfallAusloesen,
    ort: !frisch
        ? null
        : {
            'lat': ort.ort.breite,
            'lon': ort.ort.laenge,
            'genauigkeit_m': ort.genauigkeit,
          },
  );
}

/// Held for [dauer] it triggers. A screen reader or a keyboard cannot hold: there it takes two activations.
/// Nothing asks again afterwards – whoever needs help has no hand free for it.
class NotfallKnopf extends StatefulWidget {
  const new({required this.ausloesen, required this.hinweis, super.key});

  static const dauer = Duration(seconds: 2);

  /// So long the second activation counts.
  static const frist = Duration(seconds: 8);

  final VoidCallback ausloesen;

  /// What to tell next to the button; null: nothing any more.
  final ValueChanged<String?> hinweis;

  @override
  State<NotfallKnopf> createState() => _NotfallKnopfState();
}

class _NotfallKnopfState extends State<NotfallKnopf>
    with SingleTickerProviderStateMixin {
  /// A finger that slips farther than this has let go.
  static const _spielraum = 40.0;

  late final AnimationController _halten =
      AnimationController(vsync: this, duration: NotfallKnopf.dauer)
        ..addStatusListener((stand) {
          if (stand == AnimationStatus.completed) _los();
        });
  int? _finger;
  Offset _start = Offset.zero;
  Timer? _frist;
  bool _bereit = false;
  bool _imFokus = false;

  @override
  void dispose() {
    _frist?.cancel();
    _halten.dispose();
    super.dispose();
  }

  void _los() {
    _finger = null;
    _bereit = false;
    _frist?.cancel();
    _halten.value = 0;
    widget.hinweis(null);
    widget.ausloesen();
  }

  void _sagen(String text) {
    widget.hinweis(text);
    _frist?.cancel();
    _frist = Timer(NotfallKnopf.frist, () {
      _bereit = false;
      widget.hinweis(null);
    });
  }

  void _druck(PointerDownEvent e) {
    if (_finger != null) return;
    _finger = e.pointer;
    _start = e.position;
    _sagen(Texte.of(context).notfallWeiterHalten);
    _halten.forward(from: 0);
  }

  void _loslassen(int finger) {
    if (finger != _finger) return;
    _finger = null;
    _halten.value = 0;
    _sagen(Texte.of(context).notfallHalten);
  }

  void _aktivieren() {
    if (_bereit) return _los();
    _bereit = true;
    _sagen(Texte.of(context).notfallNochmal);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    return FocusableActionDetector(
      onShowFocusHighlight: (an) => setState(() => _imFokus = an),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _aktivieren();
            return null;
          },
        ),
      },
      child: Semantics(
        container: true,
        button: true,
        label: t.notfallKnopf,
        hint: t.notfallKnopfHinweis,
        onTap: _aktivieren,
        excludeSemantics: true,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _druck,
          onPointerMove: (e) {
            if (e.pointer == _finger &&
                (e.position - _start).distance > _spielraum) {
              _loslassen(e.pointer);
            }
          },
          onPointerUp: (e) => _loslassen(e.pointer),
          onPointerCancel: (e) => _loslassen(e.pointer),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: Mass.tippen,
              minWidth: Mass.tippen,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: ClipPath(
                clipper: const ShapeBorderClipper(shape: StadiumBorder()),
                child: AnimatedBuilder(
                  animation: _halten,
                  builder: (context, kind) => CustomPaint(
                    painter: _Fuellung(
                      _halten.value,
                      farben.gefahr,
                      farben.tinte,
                    ),
                    foregroundPainter: _Rand(
                      farben.aufTeam,
                      _imFokus ? 4 : Mass.linie,
                    ),
                    child: kind,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Abstand.l,
                      vertical: Abstand.s,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sos, size: 20, color: farben.aufTeam),
                        const SizedBox(width: Abstand.s),
                        Text(
                          t.notfallKnopf,
                          style: Schrift.klein.copyWith(
                            color: farben.aufTeam,
                            fontWeight: FontWeight.w700,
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
}

/// Fills from the left while the button is held.
class _Fuellung extends CustomPainter {
  const new(this.anteil, this.grund, this.voll);

  final double anteil;
  final Color grund;
  final Color voll;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = grund)
      ..drawRect(
        Offset.zero & Size(size.width * anteil, size.height),
        Paint()..color = Color.lerp(grund, voll, 0.45)!,
      );
  }

  @override
  bool shouldRepaint(_Fuellung alt) =>
      anteil != alt.anteil || grund != alt.grund || voll != alt.voll;
}

class _Rand extends CustomPainter {
  const new(this.farbe, this.breite);

  final Color farbe;
  final double breite;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    const StadiumBorder().getOuterPath(
      (Offset.zero & size).deflate(breite / 2),
    ),
    Paint()
      ..color = farbe
      ..style = PaintingStyle.stroke
      ..strokeWidth = breite,
  );

  @override
  bool shouldRepaint(_Rand alt) => farbe != alt.farbe || breite != alt.breite;
}
