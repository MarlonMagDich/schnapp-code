import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/spiel/regel_teile.dart';
import 'package:schnapp/spiel/regeln.dart';
import 'package:schnapp/spiel/regeln_seite.dart';
import 'package:schnapp/spiel/sicherheit.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// The rules of a game, readable by everybody at any time; the host changes them in the lobby and between
/// two rounds.
class SpielRegelnSeite extends ConsumerWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final live = ref.watch(liveProvider(spiel));
    final daten = ref.watch(spielDatenProvider(spiel)).value;
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) {
        final sicht = stand.sicht;
        if (sicht == null) {
          return Scaffold(
            appBar: AppBar(title: Text(t.regelnTitel)),
            body: Zustand.laden(onWeg: () => context.pop()),
          );
        }
        final regeln = Regeln(sicht.regeln);
        final vorlagen = daten?.vorlagen;
        final herkunft = vorlagen == null ? null : regeln.herkunft(vorlagen);
        final vorher = sicht.regelnVorher;
        final darf =
            stand.konto == sicht.gastgeber &&
            const {'lobby', 'wechsel'}.contains(sicht.phase);
        return Seite(
          titel: t.regelnTitel,
          unten: [
            if (darf && vorlagen != null)
              Knopf(
                t.regelnAendern,
                onPressed: () => unawaited(
                  _aendern(
                    context,
                    ref,
                    regeln,
                    vorlagen,
                    daten!.zoneHoechstens,
                  ),
                ),
              ),
          ],
          kinder: [
            SpielVerbindung(spiel),
            Text(t.regelnWer),
            if (herkunft case (final vorlage, final eigene)) ...[
              const SizedBox(height: Abstand.s),
              Text(
                t.regelnHerkunft(
                  vorlage == Vorlage.kurz ? t.regelnKurz : t.regelnStandard,
                  eigene.length,
                ),
              ),
            ],
            if (vorher != null) ...[
              Abschnitt(t.regelnNeu),
              RegelAenderungen(vorher: Regeln(vorher), jetzt: regeln),
              Abschnitt(t.regelnAlle),
            ] else
              const SizedBox(height: Abstand.l),
            RegelListe(regeln, geaendert: herkunft?.$2 ?? const []),
            const SizedBox(height: Abstand.m),
            ZeilenGruppe(
              zeilen: [
                Zeile(
                  t.nachTitel,
                  vorne: const Icon(Icons.menu_book_outlined),
                  untertitel: t.nachZeile,
                  onTap: () => context.go('/spiel/$spiel/nachschlagen'),
                ),
              ],
            ),
            Abschnitt(t.sicherTitel, key: const ValueKey('sicher')),
            const SicherheitsHinweise(),
          ],
        );
      },
    );
  }

  Future<void> _aendern(
    BuildContext context,
    WidgetRef ref,
    Regeln regeln,
    Vorlagen vorlagen,
    int zoneHoechstens,
  ) async {
    final live = ref.read(liveProvider(spiel));
    final neu = await Navigator.of(context).push(
      MaterialPageRoute<Regeln>(
        builder: (context) => RegelnSeite(
          start: regeln,
          vorlagen: vorlagen,
          zoneHoechstens: zoneHoechstens,
          fertig: Texte.of(context).regelnSpeichern,
        ),
      ),
    );
    if (neu != null && neu != regeln) {
      await live.tun(AktionArt.regelnAendern, daten: {'regeln': neu.werte});
    }
  }
}
