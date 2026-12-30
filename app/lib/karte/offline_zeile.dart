import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/offline_karte.dart';
import 'package:schnapp/karte/offline_plan.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';

/// Saving the map of an area on the phone; says honestly when a large area gets less detail.
class OfflineZeile extends ConsumerWidget {
  const new({required this.name, required this.grenzen, super.key});

  /// Name of the saved map, for example the id of the game.
  final String name;
  final Grenzen grenzen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final einstellungen = ref.watch(kartenEinstellungenProvider).value;
    final stand = ref.watch(offlineProvider(name)).value;
    if (stand == null) return const SizedBox();
    final leitung = ref.read(offlineProvider(name).notifier);
    final plan =
        stand.plan ??
        (einstellungen == null
            ? null
            : OfflinePlan.fuer(grenzen, einstellungen));
    final anteil = stand.anteil;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Abschnitt(t.offlineTitel),
        if (!stand.da) Text(t.offlineErklaerung),
        if (plan != null && plan.genauigkeit != Genauigkeit.voll)
          Padding(
            padding: const EdgeInsets.only(top: Abstand.s),
            child: Text(
              plan.genauigkeit == Genauigkeit.weniger
                  ? t.offlineWeniger
                  : t.offlineVielWeniger,
            ),
          ),
        const SizedBox(height: Abstand.m),
        if (anteil != null) ...[
          LinearProgressIndicator(value: anteil, minHeight: 8),
          const SizedBox(height: Abstand.s),
          Text(t.offlineLaedt((anteil * 100).floor())),
        ] else if (stand.da) ...[
          Meldung(t.offlineDa, fehler: false),
          Knopf(
            t.offlineLoeschen,
            art: KnopfArt.neben,
            onPressed: () => unawaited(leitung.loeschen()),
          ),
        ] else ...[
          Meldung(stand.fehlgeschlagen ? t.offlineFehler : null),
          Knopf(
            t.offlineLaden,
            icon: Icons.download_outlined,
            art: KnopfArt.neben,
            onPressed: einstellungen == null
                ? null
                : () => unawaited(
                    leitung.laden(
                      grenzen,
                      einstellungen,
                      dunkel: Theme.of(context).brightness == Brightness.dark,
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}
