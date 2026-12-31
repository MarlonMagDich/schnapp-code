import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/karten.dart';

/// Everything about a finished round, open to all: how long, why, with which cards and questions (S-157).
class RundenBericht extends StatelessWidget {
  const new({required this.sicht, required this.runde, super.key});

  final SpielSicht sicht;
  final RundenErgebnis runde;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final team = beteiligt(sicht, runde.team);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            TeamMarke(team.zeichen, groesse: 44),
            const SizedBox(width: Abstand.m),
            Expanded(child: Ueberschrift(t.ergebnisVersteckt(team.name))),
          ],
        ),
        const SizedBox(height: Abstand.m),
        Align(
          alignment: Alignment.centerLeft,
          child: Zeittafel(runde.versteckt, hoehe: 56, vergangen: true),
        ),
        const SizedBox(height: Abstand.m),
        Text(_ausgang(t)),
        // Also of a round that does not count: `_ausgang` says so (S-155, S-157)
        ..._einzeln(context, t),
      ],
    );
  }

  String _ausgang(Texte t) => switch (runde.ende) {
    'gefunden' => t.ergebnisGefunden(
      aufzaehlung(t, [for (final f in runde.finder) beteiligt(sicht, f).name]),
    ),
    'wiederholt' => t.wechselWiederholt,
    'spielende' when runde.zaehlt => t.ergebnisZeitUm,
    'spielende' => t.ergebnisOhneSuche,
    _ => t.ergebnisAbgebrochen,
  };

  List<Widget> _einzeln(BuildContext context, Texte t) => [
    const SizedBox(height: Abstand.l),
    ZeilenGruppe(
      zeilen: [
        Zeile(t.ergebnisZeit, wert: zeitGenau(t, runde.versteckt)),
        if (runde.zeitbonus > 0) ...[
          Zeile(t.ergebnisBonus, wert: '+ ${t.genauMinuten(runde.zeitbonus)}'),
          if (runde.gesamt case final gesamt?)
            Zeile(t.ergebnisGesamt, wert: zeitGenau(t, gesamt)),
        ],
        if (runde.gestanden > Duration.zero)
          Zeile(
            t.ergebnisGestanden,
            untertitel: t.ergebnisGestandenText,
            wert: zeitGenau(t, runde.gestanden),
          ),
      ],
    ),
    Abschnitt(t.ergebnisSucher),
    ZeilenGruppe(
      zeilen: [
        for (final s in runde.sucher)
          Zeile(
            beteiligt(sicht, s).name,
            vorne: TeamMarke(beteiligt(sicht, s).zeichen),
            untertitel: t.ergebnisFragen(runde.fragen(s)),
            wert: switch (runde.suchpunkte(s)) {
              final p? => t.punkte(p),
              null => null,
            },
          ),
      ],
    ),
    Abschnitt(t.ergebnisKarten),
    ZeilenGruppe(
      zeilen: [
        Zeile(t.ergebnisGespielt, untertitel: _karten(t, runde.gespielt)),
        Zeile(t.ergebnisHand, untertitel: _karten(t, runde.hand)),
      ],
    ),
  ];

  /// „Veto, 2 × +5 Minuten“
  String _karten(Texte t, List<Karte> karten) {
    final zahl = <String, int>{};
    for (final k in karten) {
      zahl.update(k.titel(t), (n) => n + 1, ifAbsent: () => 1);
    }
    if (zahl.isEmpty) return t.ergebnisKeine;
    return [
      for (final MapEntry(:key, :value) in zahl.entries)
        if (value > 1) '$value × $key' else key,
    ].join(', ');
  }
}

/// Teams in the order of the server, with place and what counts.
class Rangliste extends StatelessWidget {
  const new({required this.sicht, required this.meinTeam, super.key});

  final SpielSicht sicht;
  final String? meinTeam;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final punkte = mitPunkten(sicht);
    // After the game nothing is open any more
    final vorbei = sicht.phase == 'ende';
    String halb(int? wert) =>
        wert == null ? (vorbei ? t.wertungKeine : t.wertungOffen) : '$wert';
    return ZeilenGruppe(
      zeilen: [
        for (final p in wertungAus(sicht))
          Zeile(
            p.team.id == meinTeam ? t.wertungIhr(p.team.name) : p.team.name,
            vorne: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 26,
                  child: Text(
                    p.platz == null ? '–' : '${p.platz}.',
                    semanticsLabel: p.platz == null
                        ? t.wertungOhnePlatz
                        : t.wertungPlatz(p.platz!),
                    textScaler: MediaQuery.textScalerOf(context)
                        .clamp(maxScaleFactor: 1.3),
                    style: Schrift.zeile,
                  ),
                ),
                const SizedBox(width: Abstand.xs),
                TeamMarke(p.team.zeichen),
              ],
            ),
            untertitel: punkte
                ? t.wertungTeile(halb(p.verstecken), halb(p.suchen))
                : p.zeit == null
                ? (vorbei ? t.wertungNieVersteckt : t.wertungNichtVersteckt)
                : null,
            wert: wertText(t, p, punkte: punkte),
          ),
      ],
    );
  }
}
