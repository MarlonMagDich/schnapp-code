import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/fund.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// What to do next, for somebody who plays for the first time.
String? testTipp(Texte t, SpielSicht sicht, String? konto) {
  final runde = sicht.runde;
  final team = mitspielerAus(sicht)
      .where((s) => s.id == konto)
      .firstOrNull
      ?.team;
  if (team == null || sicht.stopps.isNotEmpty) return null;
  if (sicht.phase == 'wechsel') return t.testTippWechsel;
  if (runde == null) return null;
  final sucher = [
    for (final x in teamsAus(sicht))
      if (x.id != runde['team']) x,
  ];
  final verstecker = beteiligt(sicht, runde['team'] as String?).name;
  if (team == runde['team']) {
    final offen = offeneAus(runde).values;
    return switch (sicht.phase) {
      'verstecken' when runde['mitte'] == null => t.testTippVerstecken,
      'verstecken' => t.testTippZone,
      _ when fundeAus(runde).isNotEmpty => t.testTippBestaetigen,
      _ when offen.any((f) => f.art == FragenArt.foto) => t.testTippFoto,
      _ when ziehungenAus(runde).isNotEmpty => t.testTippKarten,
      'endphase' => t.testTippGefunden,
      _ => t.testTippWarten(sucher.firstOrNull?.name ?? ''),
    };
  }
  final meine = antwortenAus(runde).where((f) => f.team == team);
  return switch (sicht.phase) {
    'verstecken' => t.testTippSuche(verstecker),
    'endphase' => t.testTippEndphase,
    _ when offeneAus(runde).containsKey(team) => t.testTippAntwort,
    _ when meine.isEmpty => t.testTippFrage,
    _ => t.testTippDunkel,
  };
}

/// The tip of the moment, with the way to switch all of them off.
class TestTipp extends ConsumerWidget {
  const new({required this.sicht, required this.konto, super.key});

  final SpielSicht sicht;
  final String? konto;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(imTestspielProvider) || !ref.watch(testTippsProvider)) {
      return const SizedBox.shrink();
    }
    final t = Texte.of(context);
    final tipp = testTipp(t, sicht, konto);
    if (tipp == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: Abstand.m),
      child: Flaeche(
        polster: const EdgeInsets.only(left: Abstand.m),
        child: Row(
          spacing: Abstand.s,
          children: [
            Icon(Icons.lightbulb_outline, color: Farben.of(context).akzent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Abstand.m),
                child: Semantics(liveRegion: true, child: Text(tipp)),
              ),
            ),
            IconButton(
              tooltip: t.testTippsAus,
              icon: const Icon(Icons.close),
              onPressed: () =>
                  ref.read(testTippsProvider.notifier).setzen(an: false),
            ),
          ],
        ),
      ),
    );
  }
}
