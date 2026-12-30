import 'dart:async';

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/konto/profil_symbole.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/melden.dart';
import 'package:schnapp/spiel/teams.dart';

/// Teams with their players, and everything that can be done with them.
class TeamListe extends StatelessWidget {
  const new({
    required this.live,
    required this.teams,
    required this.ohneTeam,
    required this.ich,
    required this.gastgeber,
    required this.namen,
    required this.lobby,
    required this.wechseln,
    required this.gruenden,
    super.key,
  });

  final LiveVerbindung live;
  final List<SpielTeam> teams;
  final List<Mitspieler> ohneTeam;
  final Mitspieler? ich;
  final String gastgeber;
  final Map<String, ({String name, String? symbol})> namen;
  final bool lobby;
  final bool wechseln;
  final bool gruenden;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Abstand.m,
      children: [
        for (final team in teams)
          Flaeche(
            gewaehlt: team.id == ich?.team,
            polster: const EdgeInsets.symmetric(vertical: Abstand.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Abstand.l),
                  child: TeamName(team.zeichen, team.name),
                ),
                for (final s in team.spieler) _zeile(context, s),
                if (wechseln && team.id != ich?.team)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Abstand.l,
                      Abstand.s,
                      Abstand.l,
                      0,
                    ),
                    child: Knopf(
                      t.teamBeitreten(team.name),
                      art: KnopfArt.neben,
                      onPressed: () => unawaited(
                        live.tun(AktionArt.beitreten, daten: {'team': team.id}),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (ohneTeam.isNotEmpty) ...[
          Text(t.teamOhne, style: Schrift.zeile),
          ZeilenGruppe(zeilen: [for (final s in ohneTeam) _zeile(context, s)]),
        ],
        if (gruenden && _frei.isNotEmpty)
          Knopf(
            t.teamNeu,
            icon: Icons.add,
            art: KnopfArt.neben,
            onPressed: () => unawaited(_gruenden(context)),
          ),
      ],
    );
  }

  /// Colours nobody has; the own one is free again if the own team ends by leaving it.
  List<Team> get _frei => [
    for (final farbe in Team.values)
      if (!teams.any(
        (team) =>
            team.zeichen == farbe && team.spieler.any((s) => s.id != ich?.id),
      ))
        farbe,
  ];

  String _name(Texte t, Mitspieler s) =>
      namen[s.id]?.name ?? t.spielerUnbekannt;

  Widget _zeile(BuildContext context, Mitspieler s) {
    final t = Texte.of(context);
    final (icon, _) = profilSymbole[namen[s.id]?.symbol] ?? (Icons.person, '');
    final selbst = s.id == ich?.id;
    final host = s.id == gastgeber;
    return Zeile(
      _name(t, s),
      vorne: Icon(icon),
      untertitel: [
        if (selbst) t.spielerDu,
        if (host) t.spielerHost,
        if (lobby) ...[
          if (s.bereit) t.spielerBereit else t.spielerNichtBereit,
          for (final was in s.fehlt) t.fehltKurz(was),
        ],
      ].join(' · '),
      hinten: lobby && s.fehlt.isNotEmpty
          ? const Icon(Icons.warning_amber)
          : null,
      onTap: selbst ? null : () => unawaited(_verwalten(context, s)),
    );
  }

  /// Reporting and blocking; the host can do more.
  Future<void> _verwalten(BuildContext context, Mitspieler s) async {
    final t = Texte.of(context);
    final name = _name(t, s);
    final was = await zeigeBlatt<AktionArt>(
      context,
      titel: name,
      inhalt: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Abstand.s,
        children: [
          if (ich?.id == gastgeber) ...[
            Knopf(
              t.gastgeberWeitergeben,
              art: KnopfArt.neben,
              onPressed: () =>
                  Navigator.pop(context, AktionArt.gastgeberWeitergeben),
            ),
            Knopf(
              t.spielerEntfernen,
              art: KnopfArt.gefahr,
              onPressed: () =>
                  Navigator.pop(context, AktionArt.spielerEntfernen),
            ),
          ],
          PersonKnoepfe((spiel: live.spiel, id: s.id, name: name)),
        ],
      ),
    );
    if (was == null || !context.mounted) return;
    final weg = was == AktionArt.spielerEntfernen;
    final ja = await frageNach(
      context,
      titel: weg ? t.spielerEntfernen : t.gastgeberWeitergeben,
      text: weg
          ? t.spielerEntfernenText(name)
          : t.gastgeberWeitergebenText(name),
      ja: weg ? t.spielerEntfernenJa : t.gastgeberWeitergebenJa,
      gefahr: weg,
    );
    if (ja) await live.tun(was, daten: {'spieler': s.id});
  }

  Future<void> _gruenden(BuildContext context) async {
    final frei = _frei;
    final wahl = await zeigeBlatt<(String, Team)>(
      context,
      titel: Texte.of(context).teamNeu,
      inhalt: (_) => _NeuesTeam(
        frei: frei,
        vergeben: {
          for (final team in teams)
            if (team.spieler.any((s) => s.id != ich?.id))
              team.name.toLowerCase(),
        },
      ),
    );
    if (wahl == null) return;
    final (name, farbe) = wahl;
    await live.tun(
      AktionArt.teamAnlegen,
      daten: {
        'name': name,
        'farbe': farbe.farbCode,
        'symbol': farbe.symbolCode,
      },
    );
  }
}

class _NeuesTeam extends StatefulWidget {
  const new({required this.frei, required this.vergeben});

  final List<Team> frei;

  /// Names of the other teams in small letters.
  final Set<String> vergeben;

  @override
  State<_NeuesTeam> createState() => _NeuesTeamState();
}

class _NeuesTeamState extends State<_NeuesTeam> {
  final _name = TextEditingController();
  late Team _farbe = widget.frei.first;
  String? _fehler;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _fertig() {
    final t = Texte.of(context);
    final name = _name.text.trim();
    final fehler = name.isEmpty
        ? t.teamNameFehlt
        : widget.vergeben.contains(name.toLowerCase())
        ? t.teamNameVergeben
        : null;
    if (fehler != null) return setState(() => _fehler = fehler);
    Navigator.pop(context, (name, _farbe));
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Eingabe(
          name: t.teamNameFeld,
          steuerung: _name,
          fehler: _fehler,
          maxZeichen: 20,
          onFertig: _fertig,
        ),
        const SizedBox(height: Abstand.m),
        Text(t.teamFarbe, style: Schrift.zeile),
        const SizedBox(height: Abstand.s),
        Wrap(
          spacing: Abstand.s,
          runSpacing: Abstand.s,
          children: [
            for (final farbe in widget.frei)
              WahlChip(
                farbe.name(t),
                gewaehlt: farbe == _farbe,
                onChanged: (_) => setState(() => _farbe = farbe),
              ),
          ],
        ),
        const SizedBox(height: Abstand.m),
        Center(child: TeamMarke(_farbe, groesse: 56)),
        const SizedBox(height: Abstand.l),
        Knopf(t.teamAnlegen, onPressed: _fertig),
      ],
    );
  }
}
