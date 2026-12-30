import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// Own games that are not over, and the two ways into a new one.
class StartSpiele extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final spiele = ref.watch(meineSpieleProvider);
    final offen = ref.watch(offenesSpielProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Knopf(t.startNeu, onPressed: () => context.go('/neu')),
        const SizedBox(height: Abstand.m),
        Knopf(
          t.startCode,
          art: KnopfArt.neben,
          onPressed: () => context.go('/code'),
        ),
        if (spiele.value case final liste? when liste.isNotEmpty) ...[
          Abschnitt(t.startMeine),
          ZeilenGruppe(
            zeilen: [
              for (final s in liste)
                Zeile(
                  s.name ?? t.neuGebietEigenes,
                  untertitel: [
                    if (s.lobby) t.startInLobby else t.startLaeuft,
                    t.spielerAnzahl(s.spieler),
                  ].join(', '),
                  onTap: () => context.go('/spiel/${s.id}'),
                ),
            ],
          ),
        ] else if (spiele.hasError) ...[
          const SizedBox(height: Abstand.l),
          Text(t.startMeineFehler, textAlign: TextAlign.center),
          // Without network the game of this phone is still there
          if (offen != null)
            Knopf(
              t.startMeine,
              art: KnopfArt.neben,
              onPressed: () => context.go('/spiel/$offen'),
            )
          else
            Knopf(
              t.gebietNochmal,
              art: KnopfArt.neben,
              onPressed: () => ref.invalidate(meineSpieleProvider),
            ),
        ],
      ],
    );
  }
}
