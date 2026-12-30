import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';

/// One big moment. It only decorates: what it says must also stand in the view below.
@immutable
class Auftritt {
  const new({
    required this.ansage,
    required this.bau,
    this.dauer = Dauer.auftritt,
    this.standbild = 0.5,
    this.beiBeginn,
  });

  /// German sentence for the screen reader.
  final String ansage;

  /// Draws the effect; the animation runs once from 0 to 1.
  final Widget Function(BuildContext context, Animation<double> lauf) bau;
  final Duration dauer;

  /// Value of the animation that is shown as a still picture with reduced motion.
  final double standbild;

  /// Vibration and sound belong here, so they start together with the picture.
  final VoidCallback? beiBeginn;
}

final buehneProvider = Provider<BuehnenLeitung>((ref) {
  final leitung = BuehnenLeitung();
  ref.onDispose(leitung.dispose);
  return leitung;
});

/// Queue of the stage. Older waiting effects give way when more than [maxWartend] pile up.
class BuehnenLeitung extends ChangeNotifier {
  static const maxWartend = 3;

  final Queue<Auftritt> _wartend = Queue();
  Auftritt? _jetzt;
  bool _sichtbar = true;

  Auftritt? get jetzt => _jetzt;
  int get wartend => _wartend.length;

  /// In the background nothing is collected: old effects must not play on return.
  void zeigen(Auftritt auftritt) {
    if (!_sichtbar) return;
    if (_jetzt == null) {
      _jetzt = auftritt;
      notifyListeners();
      return;
    }
    _wartend.add(auftritt);
    if (_wartend.length > maxWartend) _wartend.removeFirst();
  }

  void _naechster() {
    _jetzt = _wartend.isEmpty ? null : _wartend.removeFirst();
    notifyListeners();
  }

  /// Ends the running effect and drops the waiting ones: one touch always leads back.
  void leeren() {
    _wartend.clear();
    if (_jetzt == null) return;
    _jetzt = null;
    notifyListeners();
  }

  bool get sichtbar => _sichtbar;
  set sichtbar(bool wert) {
    _sichtbar = wert;
    if (!wert) leeren();
  }
}

/// Lies above all pages. Without an effect it adds nothing to the picture. The page stays
/// operable: a touch works there as usual and ends the effect, so its result is visible.
/// „Überspringen“ only ends the effect.
class Buehne extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<Buehne> createState() => _BuehneState();
}

class _BuehneState extends ConsumerState<Buehne>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _lauf = AnimationController(vsync: this)
    ..addStatusListener((stand) {
      if (stand == AnimationStatus.completed) _leitung._naechster();
    });
  late final BuehnenLeitung _leitung = ref.read(buehneProvider);
  Auftritt? _jetzt;

  final FocusNode _eigen = FocusNode(debugLabel: 'Bühne');
  final FocusNode _knopf = FocusNode(debugLabel: 'Überspringen');

  /// Where the keyboard was on the page before it went to „Überspringen“.
  FocusNode? _vorher;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _leitung.addListener(_wechseln);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _leitung.removeListener(_wechseln);
    _lauf.dispose();
    _knopf.dispose();
    _eigen.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` is also the control centre or a system dialog on top: the app stays visible
    switch (state) {
      case AppLifecycleState.resumed:
      case AppLifecycleState.inactive:
        _leitung.sichtbar = true;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _leitung.sichtbar = false;
    }
  }

  /// Joins the page and what lies outside it („Überspringen“, the location bar) to one Tab ring.
  /// Flutter alone would circle within the page. Inside the page its own order applies, and an
  /// effect never takes the focus by itself, so it does not interrupt typing.
  KeyEventResult _taste(FocusNode _, KeyEvent ereignis) {
    final tasten = HardwareKeyboard.instance;
    final jetzt = FocusManager.instance.primaryFocus;
    if (jetzt == null ||
        ereignis is KeyUpEvent ||
        ereignis.logicalKey != LogicalKeyboardKey.tab ||
        tasten.isControlPressed ||
        tasten.isAltPressed ||
        tasten.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final vor = !tasten.isShiftPressed;
    final ordnung = ReadingOrderTraversalPolicy();
    final oben = _eigen.enclosingScope;
    final direkt = _eigen.traversalDescendants
        .where((k) => k.enclosingScope == oben)
        .toList();
    // The navigator has a scope around those of its routes; its focused one is the top route
    // (page or dialog). Scopes further inside belong to that route and are no boundary.
    final navigator = direkt.whereType<FocusScopeNode>().lastOrNull;
    final innen = navigator?.focusedChild;
    final seite = innen is FocusScopeNode ? innen : navigator;
    final kontext = seite?.context;
    // A dialog or sheet locks out everything behind it; only „Überspringen“ lies above it
    final gesperrt = kontext != null && ModalRoute.of(kontext) is PopupRoute;
    final aussen = ordnung
        .sortDescendants(
          direkt.where(
            (k) => k is! FocusScopeNode && (!gesperrt || k == _knopf),
          ),
          jetzt,
        )
        .toList();
    FocusNode? rand({required bool ende}) {
      var bereich = seite;
      while (bereich != null) {
        final knoten = ende
            ? ordnung.findLastFocus(bereich, ignoreCurrentFocus: true)
            : ordnung.findFirstFocus(bereich, ignoreCurrentFocus: true);
        if (knoten == bereich) return null;
        if (knoten is! FocusScopeNode) return knoten;
        bereich = knoten;
      }
      return null;
    }

    final FocusNode? ziel;
    final stelle = aussen.indexOf(jetzt);
    final naechste = stelle + (vor ? 1 : -1);
    if (stelle >= 0 && naechste >= 0 && naechste < aussen.length) {
      ziel = aussen[naechste];
    } else if (seite != null &&
        (jetzt == seite || jetzt.ancestors.contains(seite))) {
      final ende = rand(ende: vor);
      if (ende != null && ende != jetzt) return _inDerSeite(jetzt, seite, vor);
      ziel = (vor ? aussen.firstOrNull : aussen.lastOrNull) ?? rand(ende: !vor);
    } else {
      ziel = rand(ende: !vor) ?? (vor ? aussen.firstOrNull : aussen.lastOrNull);
    }
    if (ziel == null) return KeyEventResult.ignored;
    if (ziel == _knopf && jetzt != _knopf) _vorher = jetzt;
    // Like Flutter when leaving a scope inside the page: it must not remember its last control,
    // or the way back in would start there and pass over others
    if (jetzt.enclosingScope != seite && jetzt.enclosingScope != oben) {
      jetzt.unfocus();
    }
    ordnung.requestFocusCallback(
      ziel,
      alignmentPolicy: vor
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
    return KeyEventResult.handled;
  }

  /// Next control of the page by Flutter's own order. A plain [FocusScope] would circle within
  /// itself, so for this one step the scopes between [jetzt] and [seite] lead on to their parent.
  /// Scopes of another route (a navigator inside the page) keep their own rule.
  KeyEventResult _inDerSeite(FocusNode jetzt, FocusScopeNode seite, bool vor) {
    ModalRoute<Object?>? weg(FocusNode k) =>
        k.context == null ? null : ModalRoute.of(k.context!);
    final route = weg(seite);
    final kreise = [
      for (final k in jetzt.ancestors.takeWhile((k) => k != seite))
        if (k is FocusScopeNode &&
            k.traversalEdgeBehavior == TraversalEdgeBehavior.closedLoop &&
            weg(k) == route)
          k,
    ];
    if (kreise.isEmpty) return KeyEventResult.ignored;
    for (final k in kreise) {
      k.traversalEdgeBehavior = TraversalEdgeBehavior.parentScope;
    }
    try {
      final bewegt = vor ? jetzt.nextFocus() : jetzt.previousFocus();
      return bewegt ? KeyEventResult.handled : KeyEventResult.ignored;
    } finally {
      for (final k in kreise) {
        k.traversalEdgeBehavior = TraversalEdgeBehavior.closedLoop;
      }
    }
  }

  void _zurueck() {
    final vorher = _vorher;
    _vorher = null;
    if (vorher?.context != null) {
      vorher!.requestFocus();
    } else {
      _knopf.unfocus();
    }
  }

  void _wechseln() {
    final neu = _leitung.jetzt;
    if (neu == null && _knopf.hasFocus) _zurueck();
    setState(() => _jetzt = neu);
    _lauf.stop();
    if (neu == null) return;
    neu.beiBeginn?.call();
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        neu.ansage,
        TextDirection.ltr,
      ),
    );
    final dauer = neu.dauer > Dauer.auftrittMax ? Dauer.auftrittMax : neu.dauer;
    _lauf.duration = dauer;
    _lauf.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final auftritt = _jetzt;
    final stapel = Stack(
      fit: StackFit.expand,
      textDirection: TextDirection.ltr,
      children: [
        Listener(
          // Blank space counts as a touch too
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _leitung.leeren(),
          child: widget.child,
        ),
        if (auftritt != null) ...[
          // The screen reader keeps working with the page below
          ExcludeSemantics(
            child: IgnorePointer(
              key: ObjectKey(auftritt),
              child: RepaintBoundary(
                child: Material(
                  type: MaterialType.transparency,
                  child: bewegungReduziert(context)
                      ? FadeTransition(
                          opacity: CurveTween(curve: const Interval(0, 0.1))
                              .animate(_lauf),
                          child: auftritt.bau(
                            context,
                            AlwaysStoppedAnimation(auftritt.standbild),
                          ),
                        )
                      : auftritt.bau(context, _lauf),
                ),
              ),
            ),
          ),
          _Ueberspringen(fokus: _knopf, onTap: _leitung.leeren),
        ],
      ],
    );
    return Focus(
      focusNode: _eigen,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _taste,
      child: stapel,
    );
  }
}

/// At the top in the middle, where pages have their title and no controls.
class _Ueberspringen extends StatefulWidget {
  const new({required this.fokus, required this.onTap});

  final FocusNode fokus;
  final VoidCallback onTap;

  @override
  State<_Ueberspringen> createState() => _UeberspringenState();
}

class _UeberspringenState extends State<_Ueberspringen> {
  bool _imFokus = false;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return SafeArea(
      minimum: const EdgeInsets.all(Abstand.s),
      child: Align(
        alignment: Alignment.topCenter,
        child: Semantics(
          button: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              focusNode: widget.fokus,
              onFocusChange: (an) => setState(() => _imFokus = an),
              onTap: widget.onTap,
              customBorder: const StadiumBorder(),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(
                      color: farben.tafel,
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: farben.aufTafel,
                          width: _imFokus ? 4 : 1,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Abstand.l,
                        vertical: Abstand.s,
                      ),
                      child: Text(
                        Texte.of(context).ueberspringen,
                        style: Schrift.zeile.copyWith(
                          color: farben.aufTafel,
                          decoration: TextDecoration.none,
                        ),
                      ),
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

/// Basic effect for most moments: a circle in [farbe] opens from [von], eye and words
/// swing in, then the circle runs out over the edge. One solid layer, no blur.
/// In dark mode the ground stays dark: a bright screen gives away a hider at night.
class Moment extends StatelessWidget {
  const new({
    required this.lauf,
    required this.farbe,
    required this.titel,
    this.text,
    this.team,
    this.auge = AugenArt.erschrocken,
    this.von = Alignment.center,
    super.key,
  });

  final Animation<double> lauf;
  final Color farbe;
  final String titel;
  final String? text;

  /// The team the moment is about: shows its symbol, the colour alone is not enough.
  final Team? team;
  final AugenArt auge;
  final Alignment von;

  static Color dunklerGrund(Farben farben, Color farbe) =>
      Color.lerp(farben.tafel, farbe, 0.18)!;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final dunkel = Theme.of(context).brightness == Brightness.dark;
    final (grund, titelFarbe, textFarbe) = dunkel
        ? (dunklerGrund(farben, farbe), farbe, farben.aufTafel)
        : (farbe, farben.aufTeam, farben.aufTeam);
    final kommen = CurvedAnimation(
      parent: lauf,
      curve: const Interval(0.08, 0.26, curve: Kurve.schwung),
    );
    final da = CurvedAnimation(parent: lauf, curve: const Interval(0.08, 0.16));
    final weg = ReverseAnimation(
      CurvedAnimation(parent: lauf, curve: const Interval(0.84, 0.94)),
    );
    return CustomPaint(
      painter: _KreisMaler(lauf: lauf, farbe: grund, von: von),
      child: FadeTransition(
        opacity: weg,
        child: FadeTransition(
          opacity: da,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.6, end: 1).animate(kommen),
            child: SafeArea(
              minimum: const EdgeInsets.all(Abstand.xl),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Auge(art: auge, groesse: 148),
                        const SizedBox(height: Abstand.xl),
                        if (team != null) ...[
                          TeamMarke(team!, groesse: 56),
                          const SizedBox(height: Abstand.s),
                        ],
                        Text(
                          titel,
                          // Already large; more would break words in the middle
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.3),
                          textAlign: TextAlign.center,
                          style: Schrift.gross.copyWith(color: titelFarbe),
                        ),
                        if (text != null) ...[
                          const SizedBox(height: Abstand.s),
                          Text(
                            text!,
                            textAlign: TextAlign.center,
                            style: Schrift.zeile.copyWith(color: textFarbe),
                          ),
                        ],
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

class _KreisMaler extends CustomPainter {
  const new({required this.lauf, required this.farbe, required this.von})
    : super(repaint: lauf);

  final Animation<double> lauf;
  final Color farbe;
  final Alignment von;

  @override
  void paint(Canvas canvas, Size size) {
    final mitte = von.alongSize(size);
    final weit = [
      Offset.zero,
      size.topRight(Offset.zero),
      size.bottomLeft(Offset.zero),
      size.bottomRight(Offset.zero),
    ].map((ecke) => (ecke - mitte).distance).reduce((a, b) => a > b ? a : b);
    final t = lauf.value;
    final auf = Kurve.kommen.transform((t / 0.2).clamp(0, 1));
    final zu = Kurve.gehen.transform(((t - 0.84) / 0.16).clamp(0, 1));
    // The hole that lets the page through again grows from the same point
    final pinsel = Paint()..color = farbe;
    if (zu == 0) {
      canvas.drawCircle(mitte, weit * auf, pinsel);
    } else {
      canvas.drawCircle(
        mitte,
        weit * (1 + zu) / 2,
        pinsel
          ..style = PaintingStyle.stroke
          ..strokeWidth = weit * (1 - zu),
      );
    }
  }

  @override
  bool shouldRepaint(_KreisMaler alt) =>
      farbe != alt.farbe || von != alt.von || lauf != alt.lauf;
}
