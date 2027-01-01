import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/runde_ansicht.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/spiel_karte.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Somebody on the map: a player, or a team of which only the place from before the call is known.
typedef _Stelle = ({
  String id,
  String name,
  Team? zeichen,
  bool spieler,
  Ort ort,
  DateTime? zeit,
});

/// While somebody needs help (S-85, S-88, S-89): who called, everybody on the map, 112, and how to go on.
class NotfallAnsicht extends ConsumerStatefulWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.stand,
    required this.sicht,
    required this.daten,
    required this.mehr,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final LiveStand stand;
  final SpielSicht sicht;
  final SpielDaten? daten;
  final List<Widget> mehr;

  @override
  ConsumerState<NotfallAnsicht> createState() => _NotfallAnsichtState();
}

class _NotfallAnsichtState extends ConsumerState<NotfallAnsicht> {
  final _steuerung = Kartensteuerung();

  SpielSicht get _sicht => widget.sicht;
  Map<String, dynamic> get _notfall => _sicht.notfall ?? const {};
  Map<String, dynamic> get _wahl =>
      (_notfall['wahl'] as Map?)?.cast() ?? const {};

  String _name(Texte t, String id) => id == widget.stand.konto
      ? t.spielerDu
      : widget.daten?.spieler[id]?.name ?? t.spielerUnbekannt;

  String _alter(Texte t, DateTime? zeit) {
    if (zeit == null) return t.sucherUnbekannt;
    final her = widget.stand.jetzt().difference(zeit);
    return her < const Duration(minutes: 1)
        ? t.sucherJetzt
        : t.sucherVor(dauerInWorten(t, her));
  }

  /// Callers first. The place of a team is left out where one of its players already shows it.
  List<_Stelle> _stellen(Texte t, List<SpielTeam> teams) {
    final rufe = (_notfall['rufe'] as Map?) ?? const {};
    final orte = (_notfall['orte'] as Map?) ?? const {};
    final zeichen = {
      for (final team in teams)
        for (final s in team.spieler) s.id: team.zeichen,
    };
    DateTime? zeit(Object? wert) => DateTime.tryParse(wert as String? ?? '');
    final spieler = <_Stelle>[
      for (final MapEntry(:key, :value) in orte.entries)
        if (ortAus((value as Map)['ort']) case final ort?)
          (
            id: key as String,
            name: _name(t, key),
            zeichen: zeichen[key],
            spieler: true,
            ort: ort,
            zeit: zeit(value['zeit']),
          ),
    ];
    return [
      for (final s in spieler)
        if (rufe.containsKey(s.id)) s,
      for (final s in spieler)
        if (!rufe.containsKey(s.id)) s,
      for (final team in teams)
        if (_sicht.orte[team.id] case {'ort': final ort, 'zeit': final um})
          if (ortAus(ort) case final hier?)
            if (!spieler.any(
              (s) =>
                  team.spieler.any((x) => x.id == s.id) &&
                  entfernung(s.ort, hier) < 30,
            ))
              (
                id: team.id,
                name: team.name,
                zeichen: team.zeichen,
                spieler: false,
                ort: hier,
                zeit: zeit(um),
              ),
    ];
  }

  Widget _karte(Texte t, List<_Stelle> stellen, {required bool selbst}) {
    final karte = ref.watch(spielKarteProvider(widget.spiel));
    final gebiet = karte.value?.gebiet;
    if (gebiet == null) {
      void nochmal() => ref.invalidate(spielKarteProvider(widget.spiel));
      return karte.hasError
          ? Zustand.offline(text: t.kartenOffline, onWeg: nochmal)
          : Zustand.laden(onWeg: nochmal);
    }
    final alle = stellen.isEmpty
        ? gebiet.grenzen
        : Grenzen.um([for (final s in stellen) ...kreis(s.ort, 150, ecken: 8)]);
    return KartenAnsicht(
      steuerung: _steuerung,
      figur: ref.watch(testFigurProvider)?.ort,
      start: alle,
      ganz: alle,
      inhalt: KartenInhalt(
        gebiet: gebiet.form,
        marken: [
          for (final s in stellen)
            // This phone already has the dot of the system
            if (s.zeichen case final zeichen?
                when !selbst ||
                    ref.watch(imTestspielProvider) ||
                    s.id != widget.stand.konto)
              KartenMarke(
                id: s.id,
                team: zeichen,
                ort: s.ort,
                spieler: s.spieler ? s.name : null,
              ),
        ],
        stellen: [
          // Somebody without a team has no mark
          for (final s in stellen)
            if (s.zeichen == null) KartenStelle(s.ort, s.name, hervor: true),
        ],
      ),
    );
  }

  Widget _wie(Texte t, String wie, String text, String? meinTeam) => Zeile(
    t.notfallWie(wie),
    untertitel: _wahl[meinTeam] == wie ? '${t.notfallGewaehlt}\n$text' : text,
    // With large text the long words need the whole width
    hinten: grosseSchrift(context)
        ? const SizedBox.shrink()
        : Icon(
            _wahl[meinTeam] == wie
                ? Icons.radio_button_checked
                : Icons.radio_button_off,
          ),
    onTap: () => unawaited(
      widget.live.tun(AktionArt.notfallZustimmen, daten: {'wie': wie}),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final teams = teamsAus(_sicht);
    final meinTeam = eigenesTeam(widget.stand);
    final eigener = ref.watch(ortungProvider.select((o) => o.ort));
    final fehlt = ref.watch(ortungProvider.select((o) => o.fehlt));
    final stellen = _stellen(t, teams);
    final hier =
        eigener?.ort ??
        stellen.where((s) => s.id == widget.stand.konto).firstOrNull?.ort;
    final rufe = ((_notfall['rufe'] as Map?) ?? const {})
        .cast<String, String>();
    final versteckt = teams
        .where((x) => x.id == _sicht.runde?['team'])
        .firstOrNull
        ?.name;
    return KartenSeitenrahmen(
      titel: t.notfallTitel,
      aktionen: [ChatKnopf(widget.spiel)],
      anteil: 0.6,
      karte: _karte(t, stellen, selbst: eigener != null),
      kinder: [
        SpielVerbindung(widget.spiel),
        Semantics(
          header: true,
          child: Text(
            [
              for (final MapEntry(key: id, value: zeit) in rufe.entries)
                if (id == widget.stand.konto)
                  t.notfallVonDir(_alter(t, DateTime.tryParse(zeit)))
                else
                  t.notfallVon(
                    _name(t, id),
                    _alter(t, DateTime.tryParse(zeit)),
                  ),
            ].join('\n'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: Abstand.m),
        Meldung(t.notfall112),
        Text(fehlt ? t.notfallOhneStandort : t.notfallSteht),
        Abschnitt(t.notfallWoTitel),
        if (stellen.isEmpty)
          Text(t.sucherUnbekannt)
        else
          ZeilenGruppe(
            zeilen: [
              for (final s in stellen)
                Zeile(
                  s.name,
                  vorne: s.zeichen == null
                      ? const Icon(Icons.person_pin_circle)
                      : TeamMarke(
                          s.zeichen!,
                          spieler: s.spieler ? s.name : null,
                        ),
                  untertitel: [
                    if (rufe.containsKey(s.id)) t.notfallBraucht,
                    _alter(t, s.zeit),
                  ].join(' · '),
                  wert: hier == null || s.id == widget.stand.konto
                      ? null
                      : entfernungText(t, entfernung(hier, s.ort)),
                  onTap: () =>
                      _steuerung.zeige(Grenzen.um(kreis(s.ort, 150, ecken: 8))),
                ),
            ],
          ),
        Abschnitt(t.notfallWeiterTitel),
        Text(meinTeam == null ? t.notfallOhneTeam : t.notfallWeiterText),
        const SizedBox(height: Abstand.m),
        if (meinTeam != null) ...[
          ZeilenGruppe(
            zeilen: [
              _wie(t, 'weiter', t.notfallWeiterFolge, meinTeam),
              if (_sicht.runde != null)
                _wie(
                  t,
                  'wiederholen',
                  t.notfallWiederholenFolge(versteckt ?? ''),
                  meinTeam,
                ),
              _wie(t, 'beenden', t.beendenText, meinTeam),
            ],
          ),
          const SizedBox(height: Abstand.m),
        ],
        ZeilenGruppe(
          zeilen: [
            for (final team in teams)
              Zeile(
                team.name,
                vorne: TeamMarke(team.zeichen),
                untertitel: switch (_wahl[team.id]) {
                  final String wie => t.notfallWie(wie),
                  _ => t.notfallOffen,
                },
              ),
          ],
        ),
        ...widget.mehr,
      ],
    );
  }
}
