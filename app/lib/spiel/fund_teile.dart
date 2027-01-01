import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/fund.dart';

/// Whether [was] still waits on this phone: in a dead zone nothing may be tapped twice.
bool wartetNoch(WidgetRef ref, String spiel, Set<AktionArt> was) =>
    (ref.watch(nachzueglerProvider(spiel)).value ?? const []).any(
      (a) => a.abgelehnt == null && was.any((w) => w.code == a.was),
    );

/// „Gefunden!“ for a seeking team without a claim of its own. The moment of the tap counts, not of the network.
class FundKnopf extends ConsumerWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.sicht,
    required this.art,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final SpielSicht sicht;
  final KnopfArt art;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    if (wartetNoch(ref, spiel, {AktionArt.fundMelden})) {
      return const SizedBox.shrink();
    }
    return Knopf(
      t.fundKnopf,
      art: art,
      icon: Icons.visibility,
      onPressed: sicht.stopps.isNotEmpty
          ? null
          : () async {
              final ja = await frageNach(
                context,
                titel: t.fundFrage,
                text: t.fundFrageText(
                  beteiligt(sicht, sicht.runde?['team'] as String?).name,
                ),
                ja: t.fundFrageJa,
              );
              if (ja) await live.tun(AktionArt.fundMelden);
            },
    );
  }
}

/// Every claim of the round with what this phone can do about it: confirm, object, withdraw, and for the host
/// decide after the waiting time (S-60 to S-63).
class FundTeil extends ConsumerStatefulWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.stand,
    required this.sicht,
    required this.meinTeam,
    required this.uhr,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final LiveStand stand;
  final SpielSicht sicht;
  final String? meinTeam;

  /// Runs down to a moment of the game clock.
  final Widget Function(num bis) uhr;

  @override
  ConsumerState<FundTeil> createState() => _FundTeilState();
}

class _FundTeilState extends ConsumerState<FundTeil> {
  Timer? _frist;

  DateTime _jetzt() => widget.stand.jetzt();

  @override
  void initState() {
    super.initState();
    _stellen();
  }

  @override
  void didUpdateWidget(FundTeil alt) {
    super.didUpdateWidget(alt);
    _stellen();
  }

  @override
  void dispose() {
    _frist?.cancel();
    super.dispose();
  }

  /// The buttons of the host appear by themselves.
  void _stellen() {
    _frist?.cancel();
    final naechste = [
      for (final f in fundeAus(widget.sicht.runde))
        if (f.stand != FundStand.bestaetigt)
          if (f.entscheidenAb?.difference(_jetzt()) case final rest?)
            if (rest > Duration.zero) rest,
    ]..sort();
    if (naechste.isEmpty) return;
    final rest = naechste.first ~/ widget.stand.takt;
    _frist = Timer(rest + const Duration(seconds: 1), () {
      setState(() {});
      _stellen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final runde = widget.sicht.runde;
    final funde = fundeAus(runde);
    final versteckt = beteiligt(widget.sicht, runde?['team'] as String?);
    final ich = widget.meinTeam;
    final eigener = funde.where((f) => f.team == ich).firstOrNull;
    final fenster = runde?['fund_bis_s'] as num?;
    final offen = fenster != null && widget.sicht.stopps.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (eigener == null &&
            wartetNoch(ref, widget.spiel, {AktionArt.fundMelden}))
          _Karte(
            icon: Icons.schedule,
            titel: t.fundWartet,
            kinder: [Text(t.fundWartetText)],
          ),
        // The own one first
        for (final f in [
          ?eigener,
          for (final f in funde)
            if (f.team != ich) f,
        ])
          _fund(t, f, versteckt),
        if (offen && ich != null && (ich == versteckt.id || eigener == null))
          Padding(
            padding: const EdgeInsets.only(bottom: Abstand.m),
            child: Wrap(
              spacing: Abstand.s,
              runSpacing: Abstand.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  ich == versteckt.id ? t.fundFensterVerstecker : t.fundFenster,
                ),
                widget.uhr(fenster),
              ],
            ),
          ),
      ],
    );
  }

  Widget _fund(Texte t, Fund f, Beteiligt versteckt) {
    final sucher = beteiligt(widget.sicht, f.team);
    final ich = widget.meinTeam;
    final streit = f.stand == FundStand.streit;
    final sicher = f.stand == FundStand.bestaetigt;
    final wartet = wartetNoch(ref, widget.spiel, {
      AktionArt.fundBestaetigen,
      AktionArt.fundBestreiten,
      AktionArt.fundZurueckziehen,
      AktionArt.fundEntscheiden,
    });
    final (titel, text) = switch (null) {
      _ when f.team == ich && sicher => (t.fundBestaetigt, null),
      _ when sicher => (t.fundAnderesBestaetigt(sucher.name), null),
      _ when ich == versteckt.id && streit => (
        t.streitTitel,
        t.streitVerstecker(sucher.name),
      ),
      _ when ich == versteckt.id => (
        t.fundAnEuch(sucher.name),
        t.fundAnEuchText,
      ),
      _ when f.team == ich && streit => (
        t.streitTitel,
        t.streitSucher(versteckt.name),
      ),
      _ when f.team == ich => (
        t.fundGemeldet,
        t.fundGemeldetText(versteckt.name),
      ),
      _ => (
        t.fundAnderes(sucher.name),
        streit
            ? t.streitAndere(versteckt.name, sucher.name)
            : t.fundAnderesText(versteckt.name),
      ),
    };
    return _Karte(
      key: ValueKey(f.team),
      marke: sucher.zeichen,
      titel: titel,
      wichtig: !sicher && (ich == versteckt.id || streit),
      kinder: [
        if (text != null) Text(text),
        if (!sicher && (ich == versteckt.id || f.team == ich)) ...[
          const SizedBox(height: Abstand.m),
          Text(ich == versteckt.id ? t.fundZeitVerstecker : t.fundZeit),
          const SizedBox(height: Abstand.xs),
          Align(
            alignment: Alignment.centerLeft,
            child: Zeittafel(f.versteckt, vergangen: true),
          ),
        ],
        if (!sicher && wartet) ...[
          const SizedBox(height: Abstand.m),
          Text(t.fundAntwortWartet),
        ] else if (!sicher) ...[
          if (ich == versteckt.id) ...[
            const SizedBox(height: Abstand.m),
            Knopf(
              streit ? t.streitDoch : t.fundJa,
              icon: Icons.check,
              onPressed: () => unawaited(
                widget.live.tun(
                  AktionArt.fundBestaetigen,
                  daten: {'von': f.team},
                ),
              ),
            ),
            if (!streit) ...[
              const SizedBox(height: Abstand.s),
              Knopf(
                t.fundNein,
                art: KnopfArt.neben,
                onPressed: () => unawaited(_bestreiten(t, f, sucher)),
              ),
            ],
          ],
          if (f.team == ich) ...[
            const SizedBox(height: Abstand.m),
            Knopf(
              t.fundZurueck,
              art: KnopfArt.neben,
              onPressed: () =>
                  unawaited(widget.live.tun(AktionArt.fundZurueckziehen)),
            ),
          ],
          ..._gastgeber(t, f, sucher),
        ],
      ],
    );
  }

  Future<void> _bestreiten(Texte t, Fund f, Beteiligt sucher) async {
    final ja = await frageNach(
      context,
      titel: t.fundNeinFrage,
      text: t.fundNeinText(sucher.name),
      ja: t.fundNein,
    );
    if (ja) {
      await widget.live.tun(AktionArt.fundBestreiten, daten: {'von': f.team});
    }
  }

  List<Widget> _gastgeber(Texte t, Fund f, Beteiligt sucher) {
    final ab = f.entscheidenAb;
    if (ab == null) return const [];
    final host = widget.stand.konto == widget.sicht.gastgeber;
    final leise = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Farben.of(context).gedaempft);
    if (_jetzt().isBefore(ab)) {
      // Before there is a quarrel only the host needs to know
      if (!host && f.stand != FundStand.streit) return const [];
      return [
        const SizedBox(height: Abstand.m),
        Text(host ? t.entscheidenBald : t.entscheidenBaldAndere, style: leise),
        const SizedBox(height: Abstand.xs),
        Align(
          alignment: Alignment.centerLeft,
          child: Countdown(
            ende: ab,
            jetzt: _jetzt,
            takt: widget.stand.takt,
            hoehe: 28,
          ),
        ),
      ];
    }
    if (!host) {
      return [
        const SizedBox(height: Abstand.m),
        Text(t.entscheidenAndere, style: leise),
      ];
    }
    Future<void> entscheiden({required bool gefunden}) async {
      final ja = await frageNach(
        context,
        titel: t.entscheidenText(sucher.name),
        text: gefunden
            ? t.entscheidenJaText(sucher.name)
            : t.entscheidenNeinText(sucher.name),
        ja: gefunden ? t.entscheidenJa : t.entscheidenNein,
      );
      if (!ja) return;
      await widget.live.tun(
        AktionArt.fundEntscheiden,
        daten: {'von': f.team, 'gefunden': gefunden},
      );
    }

    return [
      const SizedBox(height: Abstand.l),
      Text(t.entscheidenTitel, style: Theme.of(context).textTheme.titleMedium),
      Text(t.entscheidenText(sucher.name)),
      const SizedBox(height: Abstand.s),
      Knopf(
        t.entscheidenJa,
        art: KnopfArt.neben,
        onPressed: () => unawaited(entscheiden(gefunden: true)),
      ),
      const SizedBox(height: Abstand.s),
      Knopf(
        t.entscheidenNein,
        art: KnopfArt.neben,
        onPressed: () => unawaited(entscheiden(gefunden: false)),
      ),
    ];
  }
}

class _Karte extends StatelessWidget {
  const new({
    required this.titel,
    required this.kinder,
    this.marke,
    this.icon,
    this.wichtig = false,
    super.key,
  });

  final String titel;
  final List<Widget> kinder;
  final Team? marke;
  final IconData? icon;

  /// This phone, or this quarrel, needs an answer now.
  final bool wichtig;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Abstand.m),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: rund(Rundung.flaeche),
          border: wichtig
              ? Border.all(color: farben.akzent, width: Mass.linie)
              : null,
        ),
        child: Flaeche(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    if (marke case final team?)
                      TeamMarke(team)
                    else
                      Icon(icon, color: farben.tinte),
                    const SizedBox(width: Abstand.m),
                    Expanded(
                      child: Text(
                        titel,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
              ),
              if (kinder.isNotEmpty) const SizedBox(height: Abstand.s),
              ...kinder,
            ],
          ),
        ),
      ),
    );
  }
}
