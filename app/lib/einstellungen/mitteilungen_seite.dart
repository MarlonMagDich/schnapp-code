import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';
import 'package:schnapp/spiel/bereitschaft.dart';

/// Whether reminders come to the second; asked again whenever the app comes back from the settings.
final FutureProvider<bool> genaueZeitProvider =
    FutureProvider.autoDispose<bool>((ref) {
      final leben = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(leben.dispose);
      return ref.watch(mitteilungsAusgabeProvider).genau();
    });

/// A switch for every kind of notification, except the emergency.
class MitteilungenSeite extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final aus = ref.watch(ausgeschalteteMitteilungenProvider);
    final erlaubt = ref.watch(mitteilungsErlaubnisProvider).value;
    final genau = ref.watch(genaueZeitProvider).value;
    return Seite(
      titel: t.mitteilungenTitel,
      kinder: [
        Text(t.mitteilungenText),
        if (erlaubt == false) ...[
          Meldung(t.mitteilungenAus),
          Knopf(
            t.fehltWas('mitteilungen'),
            onPressed: () => unawaited(
              ref.read(mitteilungsErlaubnisProvider.notifier).fragen(),
            ),
          ),
        ] else if (genau == false && !aus.contains(Schalter.zeit)) ...[
          Meldung(t.mitteilungenSpaet, fehler: false),
          Knopf(
            t.mitteilungenGenau,
            art: KnopfArt.neben,
            onPressed: () =>
                unawaited(ref.read(mitteilungsAusgabeProvider).genauErlauben()),
          ),
        ],
        const SizedBox(height: Abstand.m),
        ZeilenGruppe(
          zeilen: [
            for (final s in Schalter.values)
              SchalterZeile(
                t.mitteilungArt(s.name),
                untertitel: switch (t.mitteilungArtText(s.name)) {
                  '' => null,
                  final text => text,
                },
                an: !aus.contains(s),
                onChanged: s.abschaltbar
                    ? (an) => ref
                          .read(ausgeschalteteMitteilungenProvider.notifier)
                          .setzen(s, an: an)
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}
