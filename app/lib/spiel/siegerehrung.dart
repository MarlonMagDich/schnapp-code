import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/ergebnis_teile.dart';

/// Who has won, for the stage and the page; null: nobody (ended early or without a round that counts).
String? siegerSatz(Texte t, SpielSicht sicht, String? meinTeam) =>
    switch (sicht.sieger) {
      [] => null,
      [final einer] when einer == meinTeam => t.ehrungIhr,
      [final einer] => t.ehrungSieger(beteiligt(sicht, einer).name),
      _ => t.ehrungMehrere,
    };

/// The end of a game: winners, standing and all rounds. What the ceremony on the stage showed stands here again,
/// and every round opens with its full report: the last one goes straight to this page.
class SiegerehrungSeite extends StatelessWidget {
  const new({
    required this.sicht,
    required this.meinTeam,
    this.test = false,
    this.titel,
    this.untertitel,
    this.runde,
    super.key,
  });

  final SpielSicht sicht;
  final String? meinTeam;

  /// A game against simulated players.
  final bool test;

  /// Looked at again later: title in the bar, when it was, and what else there is to a round.
  final String? titel;
  final String? untertitel;
  final List<Widget> Function(int nr)? runde;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final satz = siegerSatz(t, sicht, meinTeam);
    final sieger = [for (final id in sicht.sieger) beteiligt(sicht, id)];
    final runden = ergebnisseAus(sicht);
    return Seite(
      titel: titel,
      unten: [
        if (titel == null) Knopf(t.zumStart, onPressed: () => context.go('/')),
      ],
      kinder: [
        const SizedBox(height: Abstand.xl),
        if (sieger.isEmpty)
          const Center(child: Auge(art: AugenArt.schlafen))
        else
          Wrap(
            alignment: WrapAlignment.center,
            spacing: Abstand.m,
            runSpacing: Abstand.m,
            children: [
              for (final s in sieger) TeamMarke(s.zeichen, groesse: 88),
            ],
          ),
        const SizedBox(height: Abstand.l),
        if (test) ...[
          Center(child: Plakette(t.testTitel, icon: Icons.smart_toy_outlined)),
          const SizedBox(height: Abstand.s),
        ],
        Ueberschrift(satz ?? t.spielVorbei, mittig: true),
        const SizedBox(height: Abstand.s),
        Text(
          sieger.length > 1
              ? t.ehrungMehrereText(
                  aufzaehlung(t, [for (final s in sieger) s.name]),
                )
              : satz != null
              ? untertitel ?? t.spielVorbeiText
              : sicht.endeGrund == 'notfall'
              ? t.spielVorbeiNotfall
              : t.ehrungOhneText,
          textAlign: TextAlign.center,
        ),
        if (test) ...[
          const SizedBox(height: Abstand.s),
          Text(t.testZaehltNicht, textAlign: TextAlign.center),
        ],
        Abschnitt(satz == null ? t.ehrungStandOhne : t.ehrungStand),
        Rangliste(sicht: sicht, meinTeam: meinTeam),
        if (mitPunkten(sicht)) ...[
          const SizedBox(height: Abstand.s),
          Text(t.endstandText),
        ],
        Abschnitt(t.ehrungRunden),
        ZeilenGruppe(
          zeilen: [
            for (final r in runden)
              Zeile(
                beteiligt(sicht, r.team).name,
                vorne: TeamMarke(beteiligt(sicht, r.team).zeichen),
                untertitel: r.finder.isEmpty
                    ? null
                    : t.ergebnisGefunden(
                        aufzaehlung(t, [
                          for (final f in r.finder) beteiligt(sicht, f).name,
                        ]),
                      ),
                wert: r.gesamt == null
                    ? t.ehrungZaehltNicht
                    : zeitGenau(t, r.gesamt!),
                // With large text the row leaves its arrow out, but here nothing else says that it opens
                hinten: grosseSchrift(context)
                    ? const Icon(Icons.chevron_right)
                    : null,
                onTap: () => unawaited(
                  zeigeBlatt<void>(
                    context,
                    titel: t.ehrungRunde(r.nr),
                    inhalt: (_) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        RundenBericht(sicht: sicht, runde: r),
                        ...?runde?.call(r.nr),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
