import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/l10n/texte.dart';

/// One line before every game, nothing to confirm; a tap opens all notes.
class SicherZeile extends StatelessWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return InkWell(
      onTap: () => unawaited(
        zeigeBlatt<void>(
          context,
          titel: t.sicherTitel,
          inhalt: (_) => const SicherheitsHinweise(),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Mass.tippen),
        child: Row(
          children: [
            Icon(
              Icons.health_and_safety_outlined,
              size: 20,
              color: Farben.of(context).akzent,
            ),
            const SizedBox(width: Abstand.s),
            Expanded(child: Text(t.sicherKurz, style: Schrift.klein)),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }
}

/// All safety notes: the text of the disclaimer (D-12) as the server has it, then what a game outdoors adds.
class SicherheitsHinweise extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SicherheitsHinweise> createState() =>
      _SicherheitsHinweiseState();
}

class _SicherheitsHinweiseState extends ConsumerState<SicherheitsHinweise> {
  List<String>? _hinweis;

  @override
  void initState() {
    super.initState();
    unawaited(Future(_laden));
  }

  Future<void> _laden() async {
    try {
      final hinweis = await ref.read(kontoProvider.notifier).hinweisLesen();
      if (mounted) setState(() => _hinweis = hinweis.absaetze);
    } on Exception catch (fehler) {
      // The same notes in the words of the app stand there already
      debugPrint('Safety notes: ${fehler.runtimeType}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Flaeche(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Abstand.m,
        children: [
          for (final satz in [
            ...(_hinweis ?? [t.sicherEigen, t.sicherPrivat, t.sicherStand]),
            t.sicherGleise,
            t.sicherOrte,
            t.sicherVerkehr,
            t.sicherNotfall,
          ])
            Text(
              satz,
              // „Privatgrundstücken“ in one piece on very narrow phones, as on the page of the disclaimer
              textScaler: MediaQuery.sizeOf(context).width < 360
                  ? MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5)
                  : null,
            ),
        ],
      ),
    );
  }
}
