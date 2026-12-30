import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// Code and link to pass on; the host can replace them.
class EinladungTeil extends ConsumerStatefulWidget {
  const new({
    required this.spiel,
    required this.daten,
    required this.host,
    super.key,
  });

  final String spiel;
  final SpielDaten daten;
  final bool host;

  @override
  ConsumerState<EinladungTeil> createState() => _EinladungTeilState();
}

class _EinladungTeilState extends ConsumerState<EinladungTeil> with Vorgang {
  Future<void> _teilen(BuildContext knopf, String link) {
    final t = Texte.of(context);
    final flaeche = knopf.findRenderObject()! as RenderBox;
    return ref
        .read(geraetProvider)
        .textTeilen(
          t.einladungText(link),
          flaeche.localToGlobal(Offset.zero) & flaeche.size,
        );
  }

  Future<void> _kopieren(String code) async {
    final t = Texte.of(context);
    final bote = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: code));
    bote.showSnackBar(SnackBar(content: Text(t.einladungKopiert)));
  }

  Future<void> _erneuern({required bool fragen}) async {
    final t = Texte.of(context);
    if (fragen &&
        !await frageNach(
          context,
          titel: t.einladungErneuern,
          text: t.einladungErneuernText,
          ja: t.einladungErneuernJa,
        )) {
      return;
    }
    await tun(
      'erneuern',
      () => ref.read(spielDienstProvider).neuEinladen(widget.spiel),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final einladung = widget.daten.einladung;
    final gueltig = einladung != null && einladung.bis.isAfter(DateTime.now());
    if (!gueltig && !widget.host) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Abschnitt(t.einladungTitel),
        if (!gueltig) ...[
          Text(t.einladungAbgelaufen),
          const SizedBox(height: Abstand.m),
          Knopf(
            t.einladungNeu,
            art: KnopfArt.neben,
            laedt: laeuft != null,
            onPressed: () => unawaited(_erneuern(fragen: false)),
          ),
        ] else ...[
          Semantics(
            label: t.einladungCodeVorlesen(einladung.code.split('').join(' ')),
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(einladung.lesbar, style: Schrift.gross),
            ),
          ),
          Text(
            t.einladungBis(
              DateFormat('EEEE, d. MMMM', 'de').format(einladung.bis),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: Abstand.m),
          Builder(
            builder: (knopf) => Knopf(
              t.einladungTeilen,
              icon: Icons.share,
              art: KnopfArt.neben,
              onPressed: () => unawaited(_teilen(knopf, einladung.link)),
            ),
          ),
          const SizedBox(height: Abstand.m),
          ZeilenGruppe(
            zeilen: [
              Zeile(
                t.einladungKopieren,
                vorne: const Icon(Icons.copy),
                onTap: () => unawaited(_kopieren(einladung.code)),
              ),
              if (widget.host)
                Zeile(
                  t.einladungErneuern,
                  vorne: const Icon(Icons.refresh),
                  onTap: () => unawaited(_erneuern(fragen: true)),
                ),
            ],
          ),
        ],
        Meldung(fehler),
      ],
    );
  }
}
