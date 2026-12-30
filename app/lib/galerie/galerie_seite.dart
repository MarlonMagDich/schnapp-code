import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/darstellung.dart';
import 'package:schnapp/galerie/galerie_teile.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bildzeit.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';

/// Every part, effect, pattern and sound in one place. Test builds only, so its texts
/// stand here and not in the translation file.
class GalerieSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<GalerieSeite> createState() => _GalerieSeiteState();
}

class _GalerieSeiteState extends ConsumerState<GalerieSeite> {
  bool _gross = false;
  bool _misst = false;
  final Map<String, Bildzeiten> _messung = {};

  void _auftreten(Probe probe) {
    ref
        .read(buehneProvider)
        .zeigen(
          probe.auftritt(
            () => ref.read(signalgeberProvider).geben(probe.signal),
          ),
        );
  }

  /// Plays every big moment three times and reads the real frame times.
  Future<void> _messen() async {
    setState(() {
      _misst = true;
      _messung.clear();
    });
    final buehne = ref.read(buehneProvider);
    for (final probe in proben) {
      final zeiten = await messeBilder(() async {
        for (var i = 0; i < 3 && mounted; i++) {
          final auftritt = probe.auftritt(() {});
          buehne.zeigen(auftritt);
          await Future<void>.delayed(auftritt.dauer);
        }
      });
      if (!mounted) return;
      debugPrint('Bildzeit ${probe.name}: $zeiten');
      setState(() => _messung[probe.name] = zeiten);
    }
    setState(() => _misst = false);
  }

  @override
  Widget build(BuildContext context) {
    final darstellung = ref.watch(darstellungProvider);
    final signal = ref.watch(signalEinstellungProvider);
    final wahl = ref.read(darstellungProvider.notifier);
    final signalWahl = ref.read(signalEinstellungProvider.notifier);
    return MediaQuery(
      data: _gross
          ? MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2))
          : MediaQuery.of(context),
      child: Scaffold(
        appBar: AppBar(title: const Text('Galerie')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
            Abstand.seite,
            0,
            Abstand.seite,
            Abstand.xxl,
          ),
          children: [
            Umschalter(
              werte: const {
                ThemeMode.system: 'System',
                ThemeMode.light: 'Hell',
                ThemeMode.dark: 'Dunkel',
              },
              wert: darstellung.modus,
              onChanged: (modus) => wahl.setzen(
                ref.read(darstellungProvider).copyWith(modus: modus),
              ),
            ),
            const SizedBox(height: Abstand.s),
            ZeilenGruppe(
              zeilen: [
                SchalterZeile(
                  'Große Schrift',
                  an: _gross,
                  onChanged: (an) => setState(() => _gross = an),
                ),
                SchalterZeile(
                  'Weniger Bewegung',
                  an: darstellung.wenigerBewegung,
                  onChanged: (an) => wahl.setzen(
                    ref.read(darstellungProvider).copyWith(wenigerBewegung: an),
                  ),
                ),
              ],
            ),
            const Abschnitt('Große Momente'),
            for (final probe in proben)
              Padding(
                padding: const EdgeInsets.only(bottom: Abstand.s),
                child: Knopf(
                  probe.name,
                  art: KnopfArt.neben,
                  onPressed: _misst ? null : () => _auftreten(probe),
                ),
              ),
            Knopf(
              'Bildzeiten messen',
              icon: Icons.speed,
              laedt: _misst,
              onPressed: _messen,
            ),
            if (_messung.isNotEmpty) ...[
              const SizedBox(height: Abstand.s),
              ZeilenGruppe(
                zeilen: [
                  for (final MapEntry(key: name, value: z) in _messung.entries)
                    Zeile(
                      name,
                      untertitel:
                          '${z.anzahl} Bilder, 90 % unter ${z.p90.toStringAsFixed(1)} ms, '
                          '99 % unter ${z.p99.toStringAsFixed(1)} ms',
                      vorne: Icon(
                        z.fluessig ? Icons.check_circle : Icons.warning_amber,
                      ),
                      wert: z.fluessig
                          ? 'flüssig'
                          : z.genug
                          ? 'zu langsam'
                          : 'zu wenig Bilder',
                    ),
                ],
              ),
            ],
            const Abschnitt('Vibration und Ton'),
            ZeilenGruppe(
              zeilen: [
                SchalterZeile(
                  'Ton',
                  an: signal.ton,
                  onChanged: (an) =>
                      signalWahl.setzen(signal.copyWith(ton: an)),
                ),
                SchalterZeile(
                  'Vibration',
                  an: signal.vibration,
                  onChanged: (an) =>
                      signalWahl.setzen(signal.copyWith(vibration: an)),
                ),
                SchalterZeile(
                  'Mein Team versteckt sich',
                  untertitel: 'Dann bleibt das Handy still.',
                  an: signal.versteckt,
                  onChanged: (an) =>
                      signalWahl.setzen(signal.copyWith(versteckt: an)),
                ),
              ],
            ),
            const SizedBox(height: Abstand.l),
            Regler(
              name: 'Lautstärke',
              wert: signal.lautstaerke,
              text: (w) => '${(w * 100).round()} %',
              onChanged: (w) =>
                  signalWahl.setzen(signal.copyWith(lautstaerke: w)),
            ),
            ZeilenGruppe(
              zeilen: [
                for (final s in Signal.values)
                  Zeile(
                    signalName(s),
                    vorne: const Icon(Icons.vibration),
                    onTap: () => ref.read(signalgeberProvider).geben(s),
                  ),
              ],
            ),
            const GalerieTeile(),
            const GalerieAugen(),
            const GalerieKarten(),
            const GalerieZustaende(),
            const GalerieVerbindung(),
          ],
        ),
      ),
    );
  }
}
