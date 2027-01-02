import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/fragen_teile.dart';
import 'package:schnapp/spiel/siegerehrung.dart';
import 'package:schnapp/statistik/statistik.dart';

/// Best times, wins and the games played.
class StatistikSeite extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final daten = ref.watch(statistikProvider);
    final s = daten.value;
    if (s == null) {
      return _Warten(
        titel: t.statTitel,
        fehler: daten.error,
        nochmal: () => ref.invalidate(statistikProvider),
      );
    }
    if (s.letzte.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(t.statTitel)),
        body: SafeArea(
          child: Zustand.leer(
            titel: t.statLeer,
            text: t.statLeerText,
            weg: t.startNeu,
            onWeg: () => context.go('/neu'),
          ),
        ),
      );
    }
    final heute = DateTime.now();
    final kacheln = [
      (s.spiele, t.statSpiele(s.spiele)),
      (s.gewonnen, t.statGewonnen),
      (s.gefunden, t.statGefunden),
    ];
    return Seite(
      titel: t.statTitel,
      kinder: [
        if (s.laengste case final beste?) ...[
          _Rekord(beste, heute),
          const SizedBox(height: Abstand.m),
        ],
        if (grosseSchrift(context))
          ZeilenGruppe(
            zeilen: [for (final (n, name) in kacheln) Zeile(name, wert: '$n')],
          )
        else
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Abstand.s,
              children: [
                for (final (n, name) in kacheln)
                  Expanded(
                    child: MergeSemantics(
                      child: Flaeche(
                        polster: const EdgeInsets.all(Abstand.m),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('$n', style: Schrift.titel),
                            Text(name, style: Schrift.klein),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: Abstand.s),
        Text(t.statGefundenText, style: Schrift.klein),
        if (s.beste.isNotEmpty) ...[
          Abschnitt(t.statLaengste),
          for (final b in s.beste) _Balken(b, s.beste.first.zeit),
        ],
        Abschnitt(t.statLetzte),
        ZeilenGruppe(
          zeilen: [
            for (final g in s.letzte)
              Zeile(
                g.name(t),
                untertitel: t.statZeile(g.tag(heute, kurz: true), g.teams),
                wert: switch (g.platz) {
                  final p? => t.wertungPlatz(p),
                  null => t.statOhneSieger,
                },
                onTap: () => unawaited(context.push('/statistik/${g.id}')),
              ),
          ],
        ),
      ],
    );
  }
}

/// The own longest time, large.
class _Rekord extends StatelessWidget {
  const new(this.beste, this.heute);

  final Gespielt beste;
  final DateTime heute;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    Text zeile(String text, TextStyle stil) =>
        Text(text, style: stil.copyWith(color: farben.aufAkzent));
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(Abstand.l),
        decoration: BoxDecoration(
          color: farben.akzent,
          borderRadius: rund(Rundung.flaeche),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            zeile(t.statRekord, Schrift.klein),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: zeile(kurzeZeit(t, beste.versteckt), Schrift.gross),
            ),
            zeile('${beste.name(t)}, ${beste.tag(heute)}', Schrift.klein),
          ],
        ),
      ),
    );
  }
}

/// Name, bar in the colour of the team and time; the words say everything the bar shows.
class _Balken extends StatelessWidget {
  const new(this.beste, this.laengste);

  final Bestzeit beste;
  final Duration laengste;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final gross = grosseSchrift(context);
    final name = Text(
      beste.ich ? t.statIch(beste.name) : beste.name,
      maxLines: gross ? null : 1,
      overflow: gross ? null : TextOverflow.ellipsis,
      style: Schrift.klein.copyWith(
        fontWeight: beste.ich ? FontWeight.w700 : null,
      ),
    );
    final zeit = Text(
      kurzeZeit(t, beste.zeit),
      style: Schrift.klein.copyWith(fontFeatures: gleichBreit),
    );
    final balken = LayoutBuilder(
      builder: (context, platz) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          height: 18,
          width:
              (platz.maxWidth *
                      beste.zeit.inSeconds /
                      laengste.inSeconds.clamp(1, double.infinity))
                  .clamp(4, platz.maxWidth),
          decoration: BoxDecoration(
            color: Farben.of(context).teams[beste.team.index],
            borderRadius: rund(Rundung.ziffer),
          ),
        ),
      ),
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Abstand.xs),
        child: gross
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [name, zeit, balken],
              )
            : Row(
                spacing: Abstand.s,
                children: [
                  SizedBox(width: 96, child: name),
                  Expanded(child: balken),
                  SizedBox(
                    width: 76,
                    child: Align(alignment: Alignment.centerRight, child: zeit),
                  ),
                ],
              ),
      ),
    );
  }
}

/// A game that is over: result, rounds, questions and cards.
class RueckblickSeite extends ConsumerWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final daten = ref.watch(rueckblickProvider(spiel));
    final r = daten.value;
    if (r == null) {
      return _Warten(
        titel: t.statSpiel,
        fehler: daten.error,
        nochmal: () => ref.invalidate(rueckblickProvider(spiel)),
      );
    }
    return SiegerehrungSeite(
      sicht: r.sicht,
      meinTeam: r.team,
      test: r.test,
      titel: r.spiel.name(t),
      untertitel: r.spiel.tag(DateTime.now()),
      runde: (nr) {
        final fragen = r.fragen(nr);
        return [
          Abschnitt(t.regelnFragen),
          if (fragen.isEmpty) Text(t.statKeineFragen),
          for (final f in fragen)
            FragenKarte(
              frage: f,
              oben: f.satz(t),
              titel: f.wort(t),
              kinder: [
                if (f.sinn(t) case final sinn when sinn.isNotEmpty) Text(sinn),
              ],
            ),
        ];
      },
    );
  }
}

class _Warten extends StatelessWidget {
  const new({required this.titel, required this.fehler, required this.nochmal});

  final String titel;
  final Object? fehler;
  final VoidCallback nochmal;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(titel)),
    body: SafeArea(
      child: switch (fehler) {
        null => Zustand.laden(onWeg: () => context.go('/')),
        KeinNetz() => Zustand.offline(onWeg: nochmal),
        ServerFehler(:final meldung) => Zustand.fehler(
          text: meldung,
          onWeg: nochmal,
        ),
        _ => Zustand.fehler(onWeg: nochmal),
      },
    ),
  );
}
