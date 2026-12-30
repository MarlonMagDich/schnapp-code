import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';

/// The disclaimer (D-12). To be confirmed once per version and not skippable; with [nurLesen] opened again
/// from the settings.
class HinweisSeite extends ConsumerStatefulWidget {
  const new({this.nurLesen = false, super.key});

  final bool nurLesen;

  @override
  ConsumerState<HinweisSeite> createState() => _HinweisSeiteState();
}

class _HinweisSeiteState extends ConsumerState<HinweisSeite> with Vorgang {
  Hinweis? _hinweis;
  Timer? _takt;

  KontoLeitung get _konto => ref.read(kontoProvider.notifier);

  @override
  void initState() {
    super.initState();
    unawaited(Future(_laden));
    // If the game starts meanwhile, this page must not stand in front of it and its emergency button
    if (!widget.nurLesen) {
      _takt = Timer.periodic(
        const Duration(seconds: 10),
        (_) => unawaited(_konto.hinweisPruefen()),
      );
    }
  }

  @override
  void dispose() {
    _takt?.cancel();
    super.dispose();
  }

  Future<void> _laden() => tun('laden', () async {
    final hinweis = await _konto.hinweisLesen();
    if (mounted) setState(() => _hinweis = hinweis);
  });

  Future<void> _bestaetigen(int version) async {
    final gut = await tun(
      'bestaetigen',
      () => _konto.hinweisBestaetigen(version),
    );
    // The text may have changed meanwhile: show the present one
    if (!gut && mounted) {
      final meldung = fehler;
      await _laden();
      if (mounted) setState(() => fehler = meldung);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final hinweis = _hinweis;
    if (hinweis == null) {
      final weg = widget.nurLesen
          ? () => Navigator.pop(context)
          : _konto.abmelden;
      return Scaffold(
        appBar: widget.nurLesen ? AppBar() : null,
        body: SafeArea(
          child: laeuft == null && fehler != null
              ? Zustand.offline(onWeg: _laden)
              : Zustand.laden(onWeg: weg),
        ),
      );
    }
    return Seite(
      titel: widget.nurLesen ? '' : null,
      kinder: [
        Ueberschrift(hinweis.titel),
        const SizedBox(height: Abstand.xl),
        for (final (i, absatz) in hinweis.absaetze.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Abstand.m),
            child: Flaeche(
              child: Text(
                absatz,
                // „Privatgrundstücken“ in one piece on very narrow phones
                textScaler: MediaQuery.sizeOf(context).width < 360
                    ? MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.5)
                    : null,
                style: i == 0 ? null : Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
        Meldung(fehler),
      ],
      unten: [
        if (!widget.nurLesen)
          Knopf(
            hinweis.knopf,
            laedt: laeuft == 'bestaetigen',
            onPressed: () => _bestaetigen(hinweis.version),
          )
        else
          Knopf(
            t.zurueck,
            art: KnopfArt.neben,
            onPressed: () => Navigator.pop(context),
          ),
      ],
    );
  }
}
