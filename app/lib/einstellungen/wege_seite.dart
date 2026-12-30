import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';

/// Own places on the server, per game.
class WegeSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<WegeSeite> createState() => _WegeSeiteState();
}

class _WegeSeiteState extends ConsumerState<WegeSeite> with Vorgang {
  List<SpielWege>? _wege;
  Set<String> _wahl = {};
  bool _geloescht = false;

  KontoLeitung get _konto => ref.read(kontoProvider.notifier);

  @override
  void initState() {
    super.initState();
    unawaited(Future(_laden));
  }

  Future<void> _laden() => tun('laden', () async {
    final wege = await _konto.wege();
    if (!mounted) return;
    setState(() {
      _wege = wege;
      _wahl = {
        for (final w in wege)
          if (w.loeschbar) w.spiel,
      };
    });
  });

  Future<void> _loeschen() async {
    final t = Texte.of(context);
    if (!await frageNach(
      context,
      titel: t.wegeFrageTitel,
      text: t.wegeFrageText,
      ja: t.wegeJa,
      gefahr: true,
    )) {
      return;
    }
    final gut = await tun('weg', () => _konto.wegeLoeschen(_wahl.toList()));
    if (!gut || !mounted) return;
    setState(() => _geloescht = true);
    await _laden();
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final wege = _wege;
    if (wege == null || (wege.isEmpty && !_geloescht)) {
      void zurueck() => Navigator.pop(context);
      return Scaffold(
        appBar: AppBar(title: Text(t.wegeKopf)),
        body: SafeArea(
          child: wege != null
              ? Zustand.leer(
                  titel: t.wegeLeerTitel,
                  text: t.wegeLeerText,
                  weg: t.zurueck,
                  onWeg: zurueck,
                )
              : laeuft == null && fehler != null
              ? Zustand.offline(text: fehler, onWeg: _laden)
              : Zustand.laden(onWeg: zurueck),
        ),
      );
    }
    return Seite(
      titel: t.wegeKopf,
      kinder: [
        if (_geloescht) Meldung(t.wegeFertig, fehler: false),
        if (wege.isNotEmpty) ...[
          Text(t.wegeText),
          const SizedBox(height: Abstand.l),
          ZeilenGruppe(
            zeilen: [
              for (final w in wege)
                CheckboxListTile(
                  title: Text(w.name ?? t.wegeOhneName),
                  subtitle: Text(
                    w.loeschbar ? t.wegeZeile(w.beginn, w.orte) : t.wegeLaeuft,
                  ),
                  value: _wahl.contains(w.spiel),
                  onChanged: w.loeschbar
                      ? (an) => setState(
                          () =>
                              an! ? _wahl.add(w.spiel) : _wahl.remove(w.spiel),
                        )
                      : null,
                ),
            ],
          ),
        ],
        Meldung(fehler),
      ],
      unten: [
        if (wege.isEmpty)
          Knopf(
            t.zurueck,
            art: KnopfArt.neben,
            onPressed: () => Navigator.pop(context),
          )
        else
          Knopf(
            t.wegeKnopf(_wahl.length),
            art: KnopfArt.gefahr,
            laedt: laeuft == 'weg',
            onPressed: _wahl.isEmpty ? null : _loeschen,
          ),
      ],
    );
  }
}
