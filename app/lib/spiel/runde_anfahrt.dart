import 'dart:async';

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/spiel/runde_teile.dart';
import 'package:schnapp/spiel/teams.dart';

/// Farther away than this, or silent for this long, a seeking team is named before the drop (S-170).
const fernAb = 300.0;
const fernAlter = Duration(minutes: 10);

/// A drop that has not left this phone yet.
Wartend? wartendesAbsetzen(List<Wartend> nachzuegler) => nachzuegler
    .where((a) => a.was == AktionArt.hierAbsetzen.code && a.abgelehnt == null)
    .firstOrNull;

/// The shared ride before the hiding time, for both sides (S-166).
class AnfahrtTeil extends RundenTeil {
  const new(
    super.context,
    super.ref, {
    required super.spiel,
    required super.live,
    required super.stand,
    required super.sicht,
  });

  /// [wartet]: the drop was tapped without network; only this phone knows of it.
  List<Widget> kopfzeilen(
    Texte t,
    String team, {
    required bool versteckt,
    required bool zuschauer,
    required bool wartet,
  }) => [
    ...kopf(t, wartet ? t.anfahrtWartet : t.anfahrtTitel, null),
    Text(
      wartet
          ? t.anfahrtWartetText
          : versteckt
          ? t.anfahrtIhr
          : zuschauer
          ? t.rundeZuschauer
          : t.anfahrtSie(team),
    ),
    const SizedBox(height: Abstand.m),
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.health_and_safety_outlined,
          size: 20,
          color: Farben.of(context).akzent,
        ),
        const SizedBox(width: Abstand.s),
        Expanded(child: Text(t.anfahrtSicher)),
      ],
    ),
  ];

  /// What the hiders read before they confirm: which teams are not with them. It never forbids the drop.
  String frageText(
    Texte t,
    List<SpielTeam> teams,
    List<TeamOrt> orte,
    Ort hier,
  ) {
    final fern = [
      for (final team in teams)
        if (team.id != runde['team'])
          ?_fern(
            t,
            team,
            orte.where((o) => o.team.id == team.id).firstOrNull,
            hier,
          ),
    ];
    return [
      t.anfahrtFrageText,
      if (fern.isNotEmpty) [t.anfahrtFern, ...fern].join('\n'),
    ].join('\n\n');
  }

  String? _fern(Texte t, SpielTeam team, TeamOrt? ort, Ort hier) {
    final zeit = ort?.zeit;
    if (ort == null || zeit == null || jetzt().difference(zeit) > fernAlter) {
      return t.anfahrtFernUnbekannt(team.name);
    }
    final weg = entfernung(hier, ort.ort);
    return weg <= fernAb
        ? null
        : t.anfahrtFernTeam(team.name, entfernungText(t, weg), alter(t, zeit));
  }
}

/// „Doch noch nicht“ with the time that is left for it; gone as soon as that is over (S-168).
class AbsetzenZuruecknehmen extends StatefulWidget {
  const new({
    required this.bis,
    required this.jetzt,
    required this.takt,
    required this.onZurueck,
    super.key,
  });

  final DateTime bis;
  final DateTime Function() jetzt;
  final int takt;
  final VoidCallback onZurueck;

  @override
  State<AbsetzenZuruecknehmen> createState() => _AbsetzenZuruecknehmenState();
}

class _AbsetzenZuruecknehmenState extends State<AbsetzenZuruecknehmen> {
  Timer? _ende;
  bool _getippt = false;

  Duration get _rest => widget.bis.difference(widget.jetzt());

  @override
  void initState() {
    super.initState();
    _stellen();
  }

  @override
  void didUpdateWidget(AbsetzenZuruecknehmen alt) {
    super.didUpdateWidget(alt);
    _stellen();
  }

  /// The clock of a game may run faster (test game).
  void _stellen() {
    _ende?.cancel();
    final rest = _rest;
    if (rest > Duration.zero) {
      _ende = Timer(rest ~/ widget.takt, () => setState(() {}));
    }
  }

  @override
  void dispose() {
    _ende?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_rest <= Duration.zero) return const SizedBox.shrink();
    final t = Texte.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Abstand.m),
      child: Flaeche(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.anfahrtZurueck),
            const SizedBox(height: Abstand.s),
            Align(
              alignment: Alignment.centerLeft,
              child: Countdown(
                ende: widget.bis,
                jetzt: widget.jetzt,
                takt: widget.takt,
                knappAb: Duration.zero,
              ),
            ),
            const SizedBox(height: Abstand.s),
            Knopf(
              t.anfahrtDochNicht,
              art: KnopfArt.neben,
              laedt: _getippt,
              onPressed: () {
                setState(() => _getippt = true);
                widget.onZurueck();
              },
            ),
          ],
        ),
      ),
    );
  }
}
