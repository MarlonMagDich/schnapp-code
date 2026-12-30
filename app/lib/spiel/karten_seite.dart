import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/spiel/hand.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';

/// The cards the hiders have drawn: they turn over one after the other, then the team chooses. One draw after
/// the other until none is left.
class KartenSeite extends ConsumerWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final live = ref.watch(liveProvider(spiel));
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) {
        final sicht = stand.sicht;
        final ziehung = ziehungenAus(sicht?.runde).firstOrNull;
        if (sicht == null) {
          return Scaffold(
            appBar: AppBar(title: Text(t.ziehenTitel)),
            body: Zustand.laden(onWeg: () => context.pop()),
          );
        }
        if (ziehung == null) {
          return Seite(
            titel: t.ziehenTitel,
            unten: [Knopf(t.ziehenZurueck, onPressed: () => context.pop())],
            kinder: [Text(t.ziehenFertig)],
          );
        }
        return _Wahl(
          key: ValueKey('${sicht.runde?['nr']} ${ziehung.nr}'),
          spiel: spiel,
          live: live,
          sicht: sicht,
          ziehung: ziehung,
        );
      },
    );
  }
}

class _Wahl extends ConsumerStatefulWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.sicht,
    required this.ziehung,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final SpielSicht sicht;
  final Ziehung ziehung;

  @override
  ConsumerState<_Wahl> createState() => _WahlState();
}

class _WahlState extends ConsumerState<_Wahl>
    with SingleTickerProviderStateMixin {
  late final int _zahl = widget.ziehung.karten.length;

  /// All cards on one clock, each starts half a turn after the one before.
  late final AnimationController _lauf = AnimationController(
    vsync: this,
    duration: Dauer.ruhig * ((_zahl + 1) / 2),
  )..addListener(_hoeren);
  int _offen = 0;
  final List<String> _behalten = [];
  final List<String> _ablegen = [];
  bool _gesendet = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lauf.isDismissed) _lauf.forward();
  }

  @override
  void dispose() {
    _lauf.dispose();
    super.dispose();
  }

  Animation<double> _dreh(int i) => CurvedAnimation(
    parent: _lauf,
    curve: Interval(
      i / (_zahl + 1),
      (i + 2) / (_zahl + 1),
      curve: Kurve.wechsel,
    ),
  );

  /// One tick for each card that shows its front.
  void _hoeren() {
    final offen = [
      for (var i = 0; i < _zahl; i++)
        if (_lauf.value >= (i + 1) / (_zahl + 1)) i,
    ].length;
    if (offen > _offen) ref.read(signalgeberProvider).geben(Signal.karte);
    _offen = offen;
  }

  /// Taps on more than allowed replace the first choice.
  void _tippen(List<String> liste, String name, int hoechstens) {
    if (_lauf.isAnimating) _lauf.value = 1;
    setState(() {
      if (liste.remove(name)) return;
      if (liste.length >= hoechstens) liste.removeAt(0);
      liste.add(name);
    });
  }

  Future<void> _senden() async {
    setState(() => _gesendet = true);
    await widget.live.tun(
      AktionArt.kartenWaehlen,
      daten: {
        'nr': widget.ziehung.nr,
        'karten': _behalten,
        if (_ablegen.isNotEmpty) 'abwerfen': _ablegen,
      },
    );
    // Without network the choice waits on the phone; a refusal stands on top of the page
    if (mounted && widget.live.stand.value.netz != Netz.verbunden) {
      context.pop();
    }
  }

  @override
  void didUpdateWidget(_Wahl alt) {
    super.didUpdateWidget(alt);
    final hand = {for (final k in handAus(widget.sicht.runde)) k.name};
    _ablegen.removeWhere((n) => !hand.contains(n));
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final ziehung = widget.ziehung;
    ref.watch(handOrdnungProvider);
    final hand = ref
        .read(handOrdnungProvider.notifier)
        .ordnen(handAus(widget.sicht.runde));
    final zuViel =
        hand.length + _behalten.length - handlimitAus(widget.sicht.runde);
    if (zuViel < _ablegen.length) {
      _ablegen.length = zuViel < 0 ? 0 : zuViel;
    }
    final gesperrt = kartenGesperrt(t, widget.sicht);
    Widget karte(Karte k, List<String> liste, int hoechstens, [int? i]) {
      final an = liste.contains(k.name);
      final vorn = KartenTafel(k, gewaehlt: an);
      return Padding(
        padding: const EdgeInsets.only(bottom: Abstand.m),
        child: Semantics(
          button: true,
          selected: an,
          child: GestureDetector(
            onTap: _gesendet ? null : () => _tippen(liste, k.name, hoechstens),
            child: i == null ? vorn : Umdrehen(lauf: _dreh(i), vorn: vorn),
          ),
        ),
      );
    }

    return Seite(
      titel: t.ziehenTitel,
      unten: [
        if (gesperrt != null) Meldung(gesperrt),
        Knopf(
          t.ziehenBehalten(_behalten.length),
          laedt: _gesendet,
          onPressed: gesperrt != null || _ablegen.length < zuViel
              ? null
              : () => unawaited(_senden()),
        ),
      ],
      kinder: [
        SpielVerbindung(widget.spiel),
        Text(
          t.ziehenWahl(ziehung.behalten),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: Abstand.m),
        for (final (i, k) in ziehung.karten.indexed)
          karte(k, _behalten, ziehung.behalten, i),
        if (zuViel > 0) ...[
          Abschnitt(t.kartenTitel),
          Meldung(t.ziehenVoll(zuViel)),
          for (final k in hand) karte(k, _ablegen, zuViel),
        ],
      ],
    );
  }
}
