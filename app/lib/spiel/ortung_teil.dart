import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/ortung/ortung_plan.dart';
import 'package:schnapp/spiel/teams.dart';

/// Whose phone locates the team, with the proposal to take over and the choice of another one (S-86, S-87).
class OrtungTeil extends ConsumerWidget {
  const new({
    required this.live,
    required this.sicht,
    required this.konto,
    required this.namen,
    super.key,
  });

  final LiveVerbindung live;
  final SpielSicht sicht;
  final String? konto;
  final Map<String, ({String name, String? symbol})> namen;

  Future<void> _waehlen(BuildContext context, List<Mitspieler> team) async {
    final t = Texte.of(context);
    final wer = await zeigeBlatt<String>(
      context,
      titel: t.ortungWaehlen,
      inhalt: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t.ortungWaehlenText),
          const SizedBox(height: Abstand.l),
          ZeilenGruppe(
            zeilen: [
              for (final s in team)
                Zeile(
                  _handy(t, s.id),
                  hinten: s.id == sicht.ortung?['handy']
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(context, s.id),
                ),
            ],
          ),
        ],
      ),
    );
    if (wer != null) _uebernehmen(wer);
  }

  void _uebernehmen(String wer) {
    if (wer == sicht.ortung?['handy']) return;
    unawaited(live.tun(AktionArt.ortungUebernehmen, daten: {'spieler': wer}));
  }

  String _name(Texte t, String? id) => namen[id]?.name ?? t.spielerUnbekannt;

  String _handy(Texte t, String? id) =>
      id == konto ? t.ortungHandyDeins : t.ortungHandyVon(_name(t, id));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final ortung = sicht.ortung;
    final ich = mitspielerAus(sicht).where((s) => s.id == konto).firstOrNull;
    if (ortung == null || ich?.team == null) return const SizedBox.shrink();
    final team = [
      for (final s in mitspielerAus(sicht))
        if (s.team == ich!.team) s,
    ];
    final handy = ortung['handy'] as String?;
    final akku = ortung['akku'] as int?;
    final meins = handy == konto;
    final still = ortung['still'] == true;
    final leer = akku != null && akku <= OrtungsWerte.akkuLeer;
    final fehlt = ref.watch(ortungProvider.select((o) => o.fehlt));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Abschnitt(t.ortungTeamTitel),
        if (meins && fehlt)
          Meldung(t.ortungFehlt)
        else if (!meins && still)
          Meldung(t.ortungStill(_name(t, handy)))
        else if (leer && team.length > 1)
          Meldung(meins ? t.ortungLeerDeins : t.ortungLeer(_name(t, handy))),
        if (!meins && (still || leer)) ...[
          Knopf(
            t.ortungMitMeinem,
            icon: Icons.my_location,
            onPressed: () => _uebernehmen(konto!),
          ),
          const SizedBox(height: Abstand.m),
        ],
        ZeilenGruppe(
          zeilen: [
            Zeile(
              _handy(t, handy),
              untertitel: akku == null ? null : t.ortungAkku(akku),
              vorne: const Icon(Icons.smartphone),
              onTap: team.length < 2
                  ? null
                  : () => unawaited(_waehlen(context, team)),
            ),
          ],
        ),
      ],
    );
  }
}
