import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/prototyp/berechtigung.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/prototyp/messung.dart';
import 'package:schnapp/prototyp/profil.dart';

class PrototypSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<PrototypSeite> createState() => _PrototypSeiteState();
}

class _PrototypSeiteState extends ConsumerState<PrototypSeite> {
  late final AppLifecycleListener _leben;

  @override
  void initState() {
    super.initState();
    _leben = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(erlaubnisProvider.notifier).neuLesen()),
    );
  }

  @override
  void dispose() {
    _leben.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final erlaubnis = ref.watch(erlaubnisProvider).value;
    final messung = ref.watch(messungProvider);
    return Scaffold(
      appBar: AppBar(title: Text(Texte.of(context).ortungTitel)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (messung != null)
              _Werte(messung)
            else if (erlaubnis == null)
              const Center(child: CircularProgressIndicator())
            else if (erlaubnis.genuegt)
              _Start(erlaubnis)
            else
              _Erklaerung(erlaubnis),
            const SizedBox(height: 32),
            const _Messungen(),
          ],
        ),
      ),
    );
  }
}

class _Erklaerung extends ConsumerWidget {
  const new(this.erlaubnis);

  final Erlaubnis erlaubnis;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final steuerung = ref.read(erlaubnisProvider.notifier);
    final (titel, absaetze, knopf, tippen) = switch (erlaubnis) {
      Erlaubnis.abgelehnt => (
        t.erlaubnisNeinTitel,
        [t.erlaubnisNeinText, t.erlaubnisWarumWahl],
        t.erlaubnisNochmal,
        steuerung.fragen,
      ),
      Erlaubnis.gesperrt => (
        t.erlaubnisNeinTitel,
        [t.erlaubnisGesperrtText],
        t.einstellungenOeffnen,
        steuerung.einstellungen,
      ),
      Erlaubnis.ungenau => (
        t.erlaubnisUngenauTitel,
        [t.erlaubnisUngenauText],
        t.erlaubnisGenau,
        steuerung.genauFragen,
      ),
      Erlaubnis.dienstAus => (
        t.dienstAusTitel,
        [t.dienstAusText],
        t.einstellungenOeffnen,
        steuerung.einstellungen,
      ),
      Erlaubnis.offen || Erlaubnis.nurBeimVerwenden || Erlaubnis.immer => (
        t.erlaubnisWarumTitel,
        [t.erlaubnisWarumText, t.erlaubnisWarumWahl],
        t.weiter,
        steuerung.fragen,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(titel, style: Theme.of(context).textTheme.headlineSmall),
        for (final absatz in absaetze) ...[
          const SizedBox(height: 12),
          Text(absatz),
        ],
        const SizedBox(height: 24),
        FilledButton(onPressed: tippen, child: Text(knopf)),
      ],
    );
  }
}

class _Start extends ConsumerStatefulWidget {
  const new(this.erlaubnis);

  final Erlaubnis erlaubnis;

  @override
  ConsumerState<_Start> createState() => _StartState();
}

class _StartState extends ConsumerState<_Start> {
  OrtungsProfil _profil = OrtungsProfil.normal;

  Future<void> _starten() async {
    final t = Texte.of(context);
    final melder = ScaffoldMessenger.of(context);
    final steuerung = ref.read(messungProvider.notifier);
    try {
      // No location without a sign outside the app: on Android that is the notification
      final geraet = ref.read(geraetProvider);
      if (!await geraet.benachrichtigungErlauben()) {
        melder.showSnackBar(
          SnackBar(
            content: Text(t.ohneMitteilung),
            action: SnackBarAction(
              label: t.einstellungenOeffnen,
              onPressed: () => unawaited(geraet.appEinstellungen()),
            ),
          ),
        );
        return;
      }
      await steuerung.starten(
        _profil,
        titel: t.mitteilungTitel,
        text: t.mitteilungText,
      );
    } on Exception {
      melder.showSnackBar(SnackBar(content: Text(t.startFehler)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final leise = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<OrtungsProfil>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: OrtungsProfil.normal,
              label: Text(t.profilNormal),
            ),
            ButtonSegment(
              value: OrtungsProfil.sparsam,
              label: Text(t.profilSparsam),
            ),
          ],
          selected: {_profil},
          onSelectionChanged: (wahl) => setState(() => _profil = wahl.first),
        ),
        const SizedBox(height: 12),
        Text(
          _profil == OrtungsProfil.normal
              ? t.profilNormalText
              : t.profilSparsamText,
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: _starten, child: Text(t.messungStarten)),
        const SizedBox(height: 12),
        Text(t.messungHinweis, style: leise),
        if (widget.erlaubnis == Erlaubnis.nurBeimVerwenden) ...[
          const SizedBox(height: 12),
          Text(t.nurBeimVerwenden, style: leise),
        ],
      ],
    );
  }
}

class _Werte extends StatelessWidget {
  const new(this.messung);

  final Messung messung;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final genauigkeit = messung.genauigkeit;
    final zahlen = Theme.of(context).textTheme.titleMedium;
    Widget zeile(String name, String wert) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(name)),
          Flexible(
            child: Text(wert, style: zahlen, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          messung.profil == OrtungsProfil.normal
              ? t.profilNormal
              : t.profilSparsam,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        zeile(t.wertBeginn, t.wertUhr(messung.beginn.toLocal())),
        zeile(t.wertPunkte, '${messung.punkte}'),
        zeile(
          t.wertGenauigkeit,
          genauigkeit == null
              ? t.wertKeiner
              : t.wertGenauigkeitMeter(genauigkeit.round()),
        ),
        zeile(
          t.wertAbstand,
          t.wertAbstandSekunden(messung.laengsterAbstand.inSeconds),
        ),
        if (messung.fehler) ...[
          const SizedBox(height: 8),
          Text(
            t.messungFehler,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 12),
        Text(t.messungHinweis),
      ],
    );
  }
}

class _Messungen extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    // While recording the file is not complete
    if (ref.watch(messungProvider) != null) return const SizedBox();
    final dateien = ref.watch(messungenProvider).value ?? const <File>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.messungenTitel, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(dateien.isEmpty ? t.messungenLeer : t.messungInhalt),
        for (final datei in dateien)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_name(t, datei)),
            trailing: Builder(
              builder: (knopf) => IconButton(
                tooltip: t.messungTeilen,
                icon: Icon(Icons.adaptive.share),
                onPressed: () {
                  final kasten = knopf.findRenderObject()! as RenderBox;
                  unawaited(
                    ref
                        .read(geraetProvider)
                        .teilen(
                          datei,
                          kasten.localToGlobal(Offset.zero) & kasten.size,
                        ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  /// `ortung_2026-12-29T15-04-05_normal.jsonl`
  String _name(Texte t, File datei) {
    final [_, stempel, rest] = datei.uri.pathSegments.last.split('_');
    final [tag, uhr] = stempel.split('T');
    return t.messungName(
      DateTime.parse('${tag}T${uhr.replaceAll('-', ':')}'),
      rest.startsWith('normal') ? t.profilNormal : t.profilSparsam,
    );
  }
}
