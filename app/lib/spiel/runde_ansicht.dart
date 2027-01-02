import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/fluch_teile.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/fragen_teile.dart';
import 'package:schnapp/spiel/fund.dart';
import 'package:schnapp/spiel/fund_teile.dart';
import 'package:schnapp/spiel/hand.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/ort_aktion.dart';
import 'package:schnapp/spiel/ortung_teil.dart';
import 'package:schnapp/spiel/runde_anfahrt.dart';
import 'package:schnapp/spiel/runde_fragen.dart';
import 'package:schnapp/spiel/runde_karte.dart';
import 'package:schnapp/spiel/runde_sucher.dart';
import 'package:schnapp/spiel/runde_teile.dart';
import 'package:schnapp/spiel/runde_verstecker.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/spieluhr.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/test_tipps.dart';

/// A running round: map above, what to do below. Hiders see their zone and the seekers, seekers only themselves.
class RundeAnsicht extends ConsumerStatefulWidget {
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

  /// What every phase of a game has: missing permissions, teams, rules, leaving.
  final List<Widget> mehr;

  @override
  ConsumerState<RundeAnsicht> createState() => _RundeAnsichtState();
}

class _RundeAnsichtState extends ConsumerState<RundeAnsicht> {
  bool _ortet = false;
  String? _fehler;
  String? _fertig;

  SpielSicht get _sicht => widget.sicht;
  Map<String, dynamic> get _runde => _sicht.runde!;
  Ort? get _mitte => ortAus(_runde['mitte']);

  /// Sends [was] with the place of this phone. The server decides; a refusal appears on top of the sheet.
  Future<void> _mitOrt(
    AktionArt was, {
    String? fertig,
    Future<bool> Function(Ort hier)? frage,
  }) async {
    final t = Texte.of(context);
    setState(() {
      _ortet = true;
      _fehler = _fertig = null;
    });
    final fehler = await aktionMitOrt(
      ref,
      widget.live,
      t,
      was,
      noch: () => mounted,
      frage: frage,
    );
    if (!mounted) return;
    setState(() {
      _ortet = false;
      _fehler = fehler;
      _fertig = fehler == null ? fertig : null;
    });
  }

  bool get _versteckt {
    final ich = _sicht.spieler[widget.stand.konto];
    return ich is Map && ich['team'] != null && ich['team'] == _runde['team'];
  }

  Future<void> _absetzen() => _mitOrt(
    AktionArt.hierAbsetzen,
    frage: (hier) async {
      if (!mounted) return false;
      final t = Texte.of(context);
      // The view of this moment: the seekers may have moved while the phone was looking
      final teams = teamsAus(_sicht);
      return await frageNach(
        context,
        titel: t.anfahrtFrage,
        text: _anfahrt.frageText(t, teams, _orte(teams), hier),
        ja: t.anfahrtJa,
        nein: t.anfahrtDochNicht,
      );
    },
  );

  AnfahrtTeil get _anfahrt => AnfahrtTeil(
    context,
    ref,
    spiel: widget.spiel,
    live: widget.live,
    stand: widget.stand,
    sicht: _sicht,
  );

  Future<void> _verlegen() async {
    final t = Texte.of(context);
    final ja = await frageNach(
      context,
      titel: t.zoneVerlegen,
      text: t.zoneVerlegenText,
      ja: t.zoneVerlegenJa,
    );
    if (ja && mounted) await _mitOrt(AktionArt.hierVerstecken);
  }

  Future<void> _wechseln() async {
    final t = Texte.of(context);
    final ja = await frageNach(
      context,
      titel: t.wechselnTitel,
      text: t.wechselnText,
      ja: t.wechselnJa,
    );
    if (ja && mounted) await _mitOrt(AktionArt.versteckWechseln);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final teams = teamsAus(_sicht);
    final ich = mitspielerAus(_sicht)
        .where((s) => s.id == widget.stand.konto)
        .firstOrNull;
    final versteckt = _versteckt;
    final antworten = antwortenAus(_runde);
    final offen = offeneAus(_runde);
    final sucht = const {'suchen', 'endphase'}.contains(_sicht.phase);
    final fragt = !versteckt && ich?.team != null && sucht;
    final funde = fundeAus(_runde);
    // In Versus others may still claim for a minute after the first one
    final meldet =
        !versteckt &&
        ich?.team != null &&
        (sucht || _sicht.phase == 'gefunden' && _runde['fund_bis_s'] != null) &&
        !funde.any((f) => f.team == ich?.team);
    final endphase = _sicht.phase != 'suchen';
    final eigener = ref.watch(ortungProvider.select((o) => o.ort));
    final orte = _orte(teams);
    final hier =
        eigener?.ort ??
        orte.where((o) => o.team.id == ich?.team).firstOrNull?.ort;
    final ziehungen = ziehungenAus(_runde)
        .fold(0, (summe, z) => summe + z.karten.length);
    final verstecker = VersteckerTeil(
      context,
      ref,
      spiel: widget.spiel,
      live: widget.live,
      stand: widget.stand,
      sicht: _sicht,
    );
    final sucher = SucherTeil(
      context,
      ref,
      spiel: widget.spiel,
      live: widget.live,
      stand: widget.stand,
      sicht: _sicht,
    );
    final fragen = FragenTeil(
      context,
      ref,
      spiel: widget.spiel,
      live: widget.live,
      stand: widget.stand,
      sicht: _sicht,
    );
    final faehrt = _sicht.phase == 'anfahrt';
    final wartend = wartendesAbsetzen(
      ref.watch(nachzueglerProvider(widget.spiel)).value ?? const [],
    );
    // With network it is gone at once
    final wartet =
        faehrt &&
        wartend != null &&
        (widget.stand.netz != Netz.verbunden || wartend.versuche > 0);
    final zurueckBis = versteckt && _sicht.phase == 'verstecken'
        ? DateTime.tryParse(_runde['zuruecknehmen_bis'] as String? ?? '')
        : null;
    return KartenSeitenrahmen(
      titel: widget.daten?.name ?? widget.daten?.gebiet ?? t.spielTitel,
      aktionen: [ChatKnopf(widget.spiel)],
      anteil: versteckt ? 0.6 : 0.42,
      // A new claim or quarrel has to be seen at once
      schritt: [
        _runde['nr'],
        _sicht.phase,
        for (final f in funde) '${f.team} ${f.stand.name}',
      ].join(' '),
      karte: RundenKarte(
        spiel: widget.spiel,
        live: widget.live,
        stand: widget.stand,
        sicht: _sicht,
        versteckt: versteckt,
        orte: orte,
        hier: hier,
        selbst: eigener != null,
        meinTeam: ich?.team,
      ),
      unten: [
        Meldung(_fehler ?? _fertig, fehler: _fehler != null),
        if (meldet && endphase)
          FundKnopf(
            spiel: widget.spiel,
            live: widget.live,
            sicht: _sicht,
            art: KnopfArt.haupt,
          ),
        if (fragt && !offen.containsKey(ich?.team))
          Knopf(
            t.frageStellen,
            art: endphase ? KnopfArt.neben : KnopfArt.haupt,
            icon: Icons.help_outline,
            onPressed: _sicht.stopps.isNotEmpty
                ? null
                : () => context.go('/spiel/${widget.spiel}/fragen'),
          ),
        if (meldet && !endphase)
          FundKnopf(
            spiel: widget.spiel,
            live: widget.live,
            sicht: _sicht,
            art: KnopfArt.neben,
          ),
        if (versteckt && ziehungen > 0)
          Knopf(
            t.ziehenKnopf(ziehungen),
            icon: Icons.style,
            onPressed: () => context.go('/spiel/${widget.spiel}/karten'),
          ),
        if (versteckt && wartet)
          Knopf(
            t.anfahrtDochNicht,
            art: KnopfArt.neben,
            onPressed: () => unawaited(widget.live.zurueckziehen(wartend.id)),
          )
        else if (versteckt && faehrt)
          Knopf(
            t.anfahrtAbsetzen,
            icon: Icons.place,
            laedt: _ortet || wartend != null,
            onPressed: _sicht.stopps.length > 1
                ? null
                : () => unawaited(_absetzen()),
          ),
        if (faehrt &&
            _sicht.stopps.contains('pause') &&
            widget.stand.konto == _sicht.gastgeber)
          Knopf(
            t.anfahrtWeiter,
            icon: Icons.play_arrow,
            onPressed: () => unawaited(widget.live.tun(AktionArt.fortsetzen)),
          ),
        if (versteckt && _sicht.phase == 'verstecken')
          if (_mitte == null)
            Knopf(
              t.zoneHierVerstecken,
              icon: Icons.location_on,
              laedt: _ortet,
              onPressed: () => unawaited(_mitOrt(AktionArt.hierVerstecken)),
            )
          else
            Knopf(
              t.zoneVerlegen,
              art: KnopfArt.neben,
              laedt: _ortet,
              onPressed: () => unawaited(_verlegen()),
            ),
      ],
      kinder: [
        SpielVerbindung(widget.spiel),
        TestTipp(sicht: _sicht, konto: widget.stand.konto),
        ..._stillstand(t),
        FundTeil(
          spiel: widget.spiel,
          live: widget.live,
          stand: widget.stand,
          sicht: _sicht,
          meinTeam: ich?.team,
          uhr: (bis) => sucher.bis(Spieluhr.sekunden(bis)!),
        ),
        if (zurueckBis != null)
          AbsetzenZuruecknehmen(
            key: ValueKey(zurueckBis),
            bis: zurueckBis,
            jetzt: widget.stand.jetzt,
            takt: widget.stand.takt,
            onZurueck: () =>
                unawaited(widget.live.tun(AktionArt.absetzenZuruecknehmen)),
          ),
        if (faehrt)
          ..._anfahrt.kopfzeilen(
            t,
            beteiligt(_sicht, _runde['team'] as String?).name,
            versteckt: versteckt,
            zuschauer: ich?.team == null,
            wartet: versteckt && wartet,
          )
        else if (versteckt)
          ...verstecker.kopfzeilen(t)
        else
          ...sucher.kopfzeilen(t, teams, zuschauer: ich?.team == null),
        if (!versteckt) ...[
          if (fluecheAus(_runde).isNotEmpty) const SizedBox(height: Abstand.m),
          FluchErinnerung(
            spiel: widget.spiel,
            live: widget.live,
            sicht: _sicht,
            uhr: (bis) => sucher.bis(Spieluhr.sekunden(bis)!),
          ),
          FotoAbsagen(widget.spiel),
        ],
        if (sucht)
          ...fragen.zeilen(
            t,
            versteckt: versteckt,
            teams: teams,
            meinTeam: ich?.team,
            offen: offen,
            antworten: antworten,
            hier: hier,
          ),
        if (versteckt && _runde['suche_ab_s'] != null) ...[
          Hand(live: widget.live, sicht: _sicht),
          VerhaengteFlueche(
            spiel: widget.spiel,
            live: widget.live,
            sicht: _sicht,
          ),
        ],
        if (versteckt)
          ...verstecker.sucherListe(t, teams, orte, ich?.team, hier),
        if (versteckt && const {'suchen', 'endphase'}.contains(_sicht.phase))
          ...verstecker.wechselZeile(
            t,
            onTap: _ortet ? null : () => unawaited(_wechseln()),
          ),
        OrtungTeil(
          live: widget.live,
          sicht: _sicht,
          konto: widget.stand.konto,
          namen: widget.daten?.spieler ?? const {},
        ),
        ...widget.mehr,
      ],
    );
  }

  List<TeamOrt> _orte(List<SpielTeam> teams) => [
    for (final team in teams)
      if (_sicht.orte[team.id] case final Map<String, dynamic> o)
        if (ortAus(o['ort']) case final ort?)
          (
            team: team,
            ort: ort,
            zeit: DateTime.tryParse(o['zeit'] as String? ?? ''),
          ),
  ];

  List<Widget> _stillstand(Texte t) {
    // The ride is no standstill to anybody, it has its own view
    final stopps = [
      for (final s in _sicht.stopps)
        if (s != 'anfahrt') s,
    ];
    if (stopps.isEmpty) return const [];
    return [
      Meldung(
        [
          t.stehtTitel,
          for (final grund in stopps)
            if (grund == 'unterbrochen' && _sicht.eigenerStandortFehlt)
              t.eigenerStandortFehlt
            else if (grund == 'pause' && _runde['fahrt_pause'] == true)
              t.anfahrtPause
            else
              t.stehtGrund(grund),
        ].join('\n'),
      ),
      const SizedBox(height: Abstand.s),
    ];
  }
}
