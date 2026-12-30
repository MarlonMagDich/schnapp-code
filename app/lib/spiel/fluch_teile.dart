import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/fragen_teile.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';
import 'package:schnapp/spiel/teams.dart';

/// A curse falls on the seekers: the card comes with its back, turns over and shakes. Dark in both modes.
Auftritt fluchAuftritt(Texte t, Karte karte, {VoidCallback? beiBeginn}) =>
    Auftritt(
      ansage: '${t.fluchMoment} ${karte.titel(t)}. ${karte.text(t)}',
      dauer: Dauer.auftrittMax,
      beiBeginn: beiBeginn,
      bau: (_, lauf) => FluchBild(lauf: lauf, karte: karte),
    );

class FluchBild extends StatelessWidget {
  const new({required this.lauf, required this.karte, super.key});

  final Animation<double> lauf;
  final Karte karte;

  Animation<double> _teil(
    double ab,
    double bis, [
    Curve kurve = Kurve.kommen,
  ]) => CurvedAnimation(
    parent: lauf,
    curve: Interval(ab, bis, curve: kurve),
  );

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final ruhig = bewegungReduziert(context);
    final fallen = _teil(0.02, 0.2);
    final schuetteln = _teil(0.36, 0.52, Kurve.gleich);
    final wort = _teil(0.34, 0.44);
    final weg = ReverseAnimation(_teil(0.92, 1, Kurve.gleich));
    return FadeTransition(
      opacity: weg,
      child: FadeTransition(
        opacity: _teil(0, 0.08, Kurve.gleich),
        child: ColoredBox(
          color: Moment.dunklerGrund(farben, farben.gefahr),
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
                      FadeTransition(
                        opacity: wort,
                        child: Text(
                          t.fluchMoment,
                          textAlign: TextAlign.center,
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.3),
                          style: Schrift.gross.copyWith(color: farben.aufTafel),
                        ),
                      ),
                      const SizedBox(height: Abstand.xl),
                      AnimatedBuilder(
                        animation: lauf,
                        builder: (_, kind) => ruhig
                            ? kind!
                            : Transform.translate(
                                offset: Offset(
                                  math.sin(schuetteln.value * math.pi * 6) *
                                      14 *
                                      (1 - schuetteln.value),
                                  -500 * (1 - fallen.value),
                                ),
                                child: kind,
                              ),
                        child: Umdrehen(
                          lauf: _teil(0.2, 0.36, Kurve.wechsel),
                          vorn: KartenTafel(karte),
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
    );
  }
}

/// The curses on the own team, small, as long as they last. [uhr] runs down to a moment of the game clock.
class FluchErinnerung extends StatelessWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.sicht,
    required this.uhr,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final SpielSicht sicht;
  final Widget Function(num bis) uhr;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final schrift = Theme.of(context).textTheme;
    final alle = fluecheAus(sicht.runde);
    // The same one again follows the first: together one line up to the later end
    final flueche = [
      for (final f in alle)
        if (f.foto ||
            !alle.any((g) => g.karte.code == f.karte.code && g.bis! > f.bis!))
          f,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in flueche)
          Padding(
            key: ValueKey(f.nr),
            padding: const EdgeInsets.only(bottom: Abstand.m),
            child: Flaeche(
              polster: const EdgeInsets.all(Abstand.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!grosseSchrift(context)) ...[
                          SymbolKachel(f.karte.icon, farbe: farben.gefahr),
                          const SizedBox(width: Abstand.m),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                f.karte.titel(t),
                                style: schrift.titleMedium,
                              ),
                              Text(f.karte.text(t)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (f.bis case final bis?) ...[
                    const SizedBox(height: Abstand.s),
                    Wrap(
                      spacing: Abstand.s,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [Text(t.fluchBis), uhr(bis)],
                    ),
                  ] else
                    FotoKnopf(
                      adresse: FotoFrage(
                        spiel: spiel,
                        fuer: f.fuer,
                        runde: (sicht.runde!['nr'] as num).toInt(),
                        nr: f.nr,
                        fluch: true,
                      ),
                      live: live,
                      gesperrt: sicht.stopps.isNotEmpty,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// What the hiders have cast, with the photos sent against it.
class VerhaengteFlueche extends StatelessWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.sicht,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final SpielSicht sicht;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final teams = teamsAus(sicht);
    String name(String id) =>
        teams.where((x) => x.id == id).firstOrNull?.name ?? '';
    final flueche = fluecheAus(sicht.runde);
    final beweise = beweiseAus(sicht.runde).reversed.take(3);
    Future<void> aufheben(Fluch f) async {
      final ja = await frageNach(
        context,
        titel: t.fluchAufhebenTitel(f.karte.titel(t)),
        text: t.fluchAufhebenText(name(f.fuer)),
        ja: t.fluchAufheben,
      );
      if (ja) await live.tun(AktionArt.fluchAufheben, daten: {'nr': f.nr});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (flueche.isNotEmpty) ...[
          Abschnitt(t.fluecheTitel),
          ZeilenGruppe(
            zeilen: [
              for (final f in flueche)
                Zeile(
                  f.karte.titel(t),
                  vorne: Icon(f.karte.icon),
                  untertitel: f.foto
                      ? t.fluchWartet(name(f.fuer))
                      : t.fluchWirkt(name(f.fuer)),
                  onTap: sicht.stopps.isNotEmpty
                      ? null
                      : () => unawaited(aufheben(f)),
                ),
            ],
          ),
        ],
        if (beweise.isNotEmpty) ...[
          Abschnitt(t.beweisTitel),
          for (final b in beweise) ...[
            Text(t.beweisVon(b.karte.titel(t), name(b.fuer))),
            const SizedBox(height: Abstand.xs),
            FotoAntwort(
              spiel: spiel,
              foto: b.foto,
              name: t.beweisVon(b.karte.titel(t), name(b.fuer)),
            ),
            const SizedBox(height: Abstand.m),
          ],
        ],
      ],
    );
  }
}
