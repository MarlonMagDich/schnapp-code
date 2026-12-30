import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';
import 'package:schnapp/spiel/teams.dart';

/// Order of the hand on this phone, over pages; the server knows none. New cards come at the end.
class HandOrdnung extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  List<Karte> ordnen(List<Karte> hand) {
    final namen = {for (final k in hand) k.name: k};
    return [for (final n in state) ?namen.remove(n), ...namen.values];
  }

  void setzen(List<Karte> hand) => state = [for (final k in hand) k.name];

  void schieben(List<Karte> hand, String name, int nach) {
    final neu = [for (final k in hand) k.name];
    if (!neu.remove(name)) return;
    neu.insert(nach.clamp(0, neu.length), name);
    state = neu;
  }
}

final handOrdnungProvider = NotifierProvider<HandOrdnung, List<String>>(
  HandOrdnung.new,
);

/// The cards of the hiders: a fan, with large text a list. A tap opens a card; there it is played, discarded and
/// moved with buttons. Holding a card moves it with the finger.
class Hand extends ConsumerWidget {
  const new({required this.live, required this.sicht, super.key});

  final LiveVerbindung live;
  final SpielSicht sicht;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    ref.watch(handOrdnungProvider);
    final ordnung = ref.read(handOrdnungProvider.notifier);
    final karten = ordnung.ordnen(handAus(sicht.runde));
    final limit = handlimitAus(sicht.runde);
    final bonus = karten.fold(0, (summe, k) => summe + k.bonus);
    final leise = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Farben.of(context).gedaempft);
    void oeffnen(Karte k) => unawaited(zeigeKarte(context, live, k));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Abschnitt(t.kartenTitel),
        Text(
          [
            t.kartenVon(karten.length, limit),
            if (bonus > 0) t.kartenBonus(bonus),
          ].join(' · '),
          style: leise,
        ),
        const SizedBox(height: Abstand.s),
        if (karten.isEmpty)
          Text(t.kartenLeer)
        else if (grosseSchrift(context))
          ZeilenGruppe(
            zeilen: [
              for (final k in karten)
                Zeile(
                  k.titel(t),
                  untertitel: t.kartenSorte(k.sorte.name),
                  onTap: () => oeffnen(k),
                ),
            ],
          )
        else ...[
          Faecher(
            karten: karten,
            onTap: oeffnen,
            onSchieben: (name, nach) => ordnung.schieben(karten, name, nach),
            onHeben: () => ref.read(signalgeberProvider).geben(Signal.karte),
          ),
          Text(t.kartenBewegen, style: leise),
        ],
      ],
    );
  }
}

/// Cards side by side, slightly turned, overlapping when they are many.
class Faecher extends StatefulWidget {
  const new({
    required this.karten,
    required this.onTap,
    required this.onSchieben,
    required this.onHeben,
    super.key,
  });

  final List<Karte> karten;
  final ValueChanged<Karte> onTap;
  final void Function(String name, int nach) onSchieben;
  final VoidCallback onHeben;

  @override
  State<Faecher> createState() => _FaecherState();
}

class _FaecherState extends State<Faecher> {
  static const double _rand = 16;

  /// So much of every card stays visible: enough for the symbol and a finger.
  static const double _mindestens = 62;

  final _rolle = ScrollController();
  String? _gehoben;
  double _finger = 0;

  @override
  void dispose() {
    _rolle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(Faecher alt) {
    super.didUpdateWidget(alt);
    // Played on another phone of the team while the finger still holds it
    if (!widget.karten.any((k) => k.name == _gehoben)) _gehoben = null;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, platz) {
      final n = widget.karten.length;
      final frei = platz.maxWidth - 2 * _rand - KartenBild.breite;
      final schritt = n < 2
          ? 0.0
          : (frei / (n - 1)).clamp(_mindestens, KartenBild.breite + Abstand.s);
      final breite = 2 * _rand + KartenBild.breite + schritt * (n - 1);
      return SingleChildScrollView(
        controller: _rolle,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: math.max(breite, platz.maxWidth),
          height: KartenBild.hoehe + 3 * _rand,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final (i, k) in widget.karten.indexed)
                if (k.name != _gehoben) _karte(context, i, k, schritt),
              // The one in the hand lies on top of all
              for (final (i, k) in widget.karten.indexed)
                if (k.name == _gehoben) _karte(context, i, k, schritt),
            ],
          ),
        ),
      );
    },
  );

  Widget _karte(BuildContext context, int i, Karte k, double schritt) {
    final t = Texte.of(context);
    final n = widget.karten.length;
    final mitte = (n - 1) / 2;
    final weg = n < 2 ? 0.0 : (i - mitte) / mitte;
    final gehoben = k.name == _gehoben;
    final ruhig = bewegungReduziert(context);
    void legen() => setState(() => _gehoben = null);
    return AnimatedPositioned(
      key: ValueKey(k.name),
      duration: gehoben || ruhig ? Duration.zero : Dauer.normal,
      curve: Kurve.schwung,
      left: gehoben ? _finger - KartenBild.breite / 2 : _rand + schritt * i,
      // The outer ones hang a little lower, like on a real hand
      top: gehoben ? 0 : _rand + 8 * weg * weg,
      child: Semantics(
        button: true,
        label:
            '${k.titel(t)}. ${t.kartenSorte(k.sorte.name)}. '
            '${t.karteStelle(i + 1, n)}',
        onTap: () => widget.onTap(k),
        excludeSemantics: true,
        child: GestureDetector(
          onTap: () => widget.onTap(k),
          onLongPressStart: (d) {
            widget.onHeben();
            setState(() {
              _gehoben = k.name;
              _finger = _stelle(d.globalPosition);
            });
          },
          onLongPressMoveUpdate: (d) {
            if (_gehoben != k.name) return;
            setState(() => _finger = _stelle(d.globalPosition));
            if (schritt == 0) return;
            final nach = ((_finger - _rand - KartenBild.breite / 2) / schritt)
                .round();
            if (nach.clamp(0, n - 1) != i) {
              widget.onSchieben(k.name, nach.clamp(0, n - 1));
            }
          },
          onLongPressEnd: (_) => legen(),
          onLongPressCancel: () {
            if (gehoben) legen();
          },
          child: FocusableActionDetector(
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onTap(k);
                  return null;
                },
              ),
            },
            child: AnimatedRotation(
              turns: gehoben || n < 3 ? 0 : weg * 0.012,
              duration: ruhig ? Duration.zero : Dauer.normal,
              child: AnimatedScale(
                scale: gehoben ? 1.08 : 1,
                duration: ruhig ? Duration.zero : Dauer.schnell,
                child: KartenBild(k),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Finger in the fan, also when the row is scrolled.
  double _stelle(Offset global) {
    final feld = context.findRenderObject()! as RenderBox;
    return feld.globalToLocal(global).dx + _rolle.offset;
  }
}

/// One card large, with everything that can be done with it. Closes when the card is gone.
Future<void> zeigeKarte(BuildContext context, LiveVerbindung live, Karte k) =>
    zeigeBlatt<void>(
      context,
      titel: k.titel(Texte.of(context)),
      inhalt: (_) => _Einzelkarte(live: live, karte: k),
    );

class _Einzelkarte extends ConsumerStatefulWidget {
  const new({required this.live, required this.karte});

  final LiveVerbindung live;
  final Karte karte;

  @override
  ConsumerState<_Einzelkarte> createState() => _EinzelkarteState();
}

class _EinzelkarteState extends ConsumerState<_Einzelkarte> {
  /// Chosen teams or cards.
  final Set<String> _wahl = {};
  bool _gesendet = false;

  Karte get _k => widget.karte;
  LiveVerbindung get _live => widget.live;

  @override
  void initState() {
    super.initState();
    _live.stand.addListener(_neu);
  }

  @override
  void dispose() {
    _live.stand.removeListener(_neu);
    super.dispose();
  }

  void _neu() {
    if (!mounted) return;
    final hand = handAus(_live.stand.value.sicht?.runde);
    if (hand.any((k) => k.name == _k.name)) {
      setState(() {});
    } else if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.pop(context);
    }
  }

  /// What the card needs before it can be played.
  List<_Ziel> _ziele(Texte t, SpielSicht sicht) {
    final teams = teamsAus(sicht);
    String name(String id) =>
        teams.where((x) => x.id == id).firstOrNull?.name ?? '';
    final runde = sicht.runde;
    switch (_k.art?.braucht) {
      case 'frage':
        return [
          for (final (team, f) in frageZiele(runde))
            (id: team, titel: f.satz(t), unter: name(team), nr: f.nr),
        ];
      case 'karte' || 'karten':
        final ordnung = ref.read(handOrdnungProvider.notifier);
        return [
          for (final k in ordnung.ordnen(handAus(runde)))
            if (k.name != _k.name)
              (
                id: k.name,
                titel: k.titel(t),
                unter: t.kartenSorte(k.sorte.name),
                nr: null,
              ),
        ];
    }
    if (_k.sorte == KartenSorte.fluch && sicht.modus == 'versus') {
      return [
        for (final team in teams)
          if (team.id != runde?['team'])
            (id: team.id, titel: team.name, unter: null, nr: null),
      ];
    }
    return const [];
  }

  Future<void> _tun(AktionArt was, Map<String, Object?> daten) async {
    setState(() => _gesendet = true);
    ref.read(signalgeberProvider).geben(Signal.karte);
    await _live.tun(was, daten: {'karte': _k.name, ...daten});
    // The page shows what the server says to it; without network the card stays on the hand until then
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
  }

  Future<void> _ausspielen(List<_Ziel> ziele) async {
    final t = Texte.of(context);
    if (_k.code == 'umzug') {
      final ja = await frageNach(
        context,
        titel: t.umzugTitel,
        text: t.umzugFrage,
        ja: t.umzugJa,
        gefahr: true,
      );
      if (!ja || !mounted) return;
    }
    final karten = const {'karte', 'karten'}.contains(_k.art?.braucht);
    final ziel = ziele.where((z) => _wahl.contains(z.id)).firstOrNull;
    await _tun(AktionArt.karteSpielen, {
      if (karten) 'karten': _wahl.toList(),
      if (!karten) 'fuer': ?ziel?.id,
      if (!karten) 'nr': ?ziel?.nr,
    });
  }

  Future<void> _ablegen() async {
    final t = Texte.of(context);
    final ja = await frageNach(
      context,
      titel: t.karteAblegenTitel(_k.titel(t)),
      text: t.karteAblegenText,
      ja: t.karteAblegen,
      gefahr: true,
    );
    if (ja && mounted) await _tun(AktionArt.karteAbwerfen, const {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final sicht = _live.stand.value.sicht;
    if (sicht == null) return KartenTafel(_k);
    final ordnung = ref.read(handOrdnungProvider.notifier);
    ref.watch(handOrdnungProvider);
    final hand = ordnung.ordnen(handAus(sicht.runde));
    final stelle = hand.indexWhere((k) => k.name == _k.name);
    final ziele = _ziele(t, sicht);
    final braucht = _k.art?.braucht;
    final fluch = _k.sorte == KartenSorte.fluch;
    final waehlt = braucht != null || fluch && sicht.modus == 'versus';
    final hoechstens = braucht == 'karten' ? tauschHoechstens : 1;
    _wahl.retainAll({for (final z in ziele) z.id});
    // A single question or team needs no choice; a card is given away only on purpose
    if (_wahl.isEmpty &&
        ziele.length == 1 &&
        !(braucht ?? '').startsWith('k')) {
      _wahl.add(ziele.single.id);
    }
    final gesperrt = kartenGesperrt(t, sicht);
    final spielbar = _k.sorte == KartenSorte.power || fluch;
    void schieben(int um) => ordnung.schieben(hand, _k.name, stelle + um);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KartenTafel(_k),
        const SizedBox(height: Abstand.m),
        if (_k.sorte == KartenSorte.zeit) Text(t.karteBleibt),
        if (fluch && !waehlt) Text(t.karteAlle),
        if (spielbar && waehlt) ...[
          Text(
            ziele.isEmpty
                ? (braucht == 'frage' ? t.karteOhneFrage : t.karteOhneAndere)
                : switch (braucht) {
                    'frage' => t.karteFrageWahl,
                    'karten' => t.karteMehrereWahl(hoechstens),
                    'karte' => t.karteEineWahl,
                    _ => t.karteTeamWahl,
                  },
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final z in ziele) ...[
            const SizedBox(height: Abstand.s),
            Flaeche(
              gewaehlt: _wahl.contains(z.id),
              onTap: () => setState(() {
                if (_wahl.remove(z.id)) return;
                if (_wahl.length >= hoechstens) _wahl.remove(_wahl.first);
                _wahl.add(z.id);
              }),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(z.titel, style: Theme.of(context).textTheme.titleSmall),
                  if (z.unter case final unter?) Text(unter),
                ],
              ),
            ),
          ],
        ],
        if (gesperrt != null) Meldung(gesperrt),
        const SizedBox(height: Abstand.l),
        if (spielbar) ...[
          Knopf(
            t.karteAusspielen,
            laedt: _gesendet,
            onPressed: gesperrt != null || waehlt && _wahl.isEmpty
                ? null
                : () => unawaited(_ausspielen(ziele)),
          ),
          const SizedBox(height: Abstand.s),
        ],
        Knopf(
          t.karteAblegen,
          art: KnopfArt.neben,
          onPressed: gesperrt != null || _gesendet
              ? null
              : () => unawaited(_ablegen()),
        ),
        if (hand.length > 1) ...[
          const SizedBox(height: Abstand.s),
          Center(child: Text(t.karteStelle(stelle + 1, hand.length))),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: stelle > 0 ? () => schieben(-1) : null,
                icon: const Icon(Icons.arrow_back),
                label: Text(t.karteLinks),
              ),
              TextButton.icon(
                onPressed: stelle < hand.length - 1 ? () => schieben(1) : null,
                icon: const Icon(Icons.arrow_forward),
                iconAlignment: IconAlignment.end,
                label: Text(t.karteRechts),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Something a card can be about.
typedef _Ziel = ({String id, String titel, String? unter, int? nr});
