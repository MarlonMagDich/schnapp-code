import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// People this person has blocked, also from games that are long over.
class BlockiertSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<BlockiertSeite> createState() => _BlockiertSeiteState();
}

class _BlockiertSeiteState extends ConsumerState<BlockiertSeite> with Vorgang {
  List<({String id, String name})>? _leute;

  SpielDienst get _dienst => ref.read(spielDienstProvider);

  @override
  void initState() {
    super.initState();
    unawaited(Future(_laden));
  }

  Future<void> _laden() => tun('laden', () async {
    final leute = await _dienst.blockierte();
    if (mounted) setState(() => _leute = leute);
  });

  Future<void> _aufheben(String id) async {
    final offen = ref.read(offenesSpielProvider);
    if (await tun(id, () => _dienst.blockieren(id, spiel: offen, an: false))) {
      await _laden();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final leute = _leute;
    if (leute == null || leute.isEmpty) {
      void zurueck() => Navigator.pop(context);
      return Scaffold(
        appBar: AppBar(title: Text(t.blockierteTitel)),
        body: SafeArea(
          child: leute != null
              ? Zustand.leer(
                  titel: t.blockierteLeer,
                  text: t.blockierteLeerText,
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
      titel: t.blockierteTitel,
      kinder: [
        Text(t.blockierteText),
        const SizedBox(height: Abstand.l),
        ZeilenGruppe(
          zeilen: [
            for (final p in leute)
              Zeile(
                p.name,
                untertitel: t.blockierungAufheben,
                onTap: laeuft == null ? () => unawaited(_aufheben(p.id)) : null,
              ),
          ],
        ),
        Meldung(fehler),
      ],
    );
  }
}
