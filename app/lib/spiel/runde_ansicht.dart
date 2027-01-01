import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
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
import 'package:schnapp/ortung/ortung_plan.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/effekt.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fluch_teile.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/fragen_teile.dart';
import 'package:schnapp/spiel/fund.dart';
import 'package:schnapp/spiel/fund_teile.dart';
import 'package:schnapp/spiel/hand.dart';
import 'package:schnapp/spiel/karte_in_worten.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/ort_aktion.dart';
import 'package:schnapp/spiel/ortung_teil.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/spiel_karte.dart';
import 'package:schnapp/spiel/spieluhr.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/test_tipps.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Place in the form of the server.
Ort? ortAus(Object? json) => json is Map
    ? Ort((json['lon'] as num).toDouble(), (json['lat'] as num).toDouble())
    : null;

/// Where a team was seen last.
typedef TeamOrt = ({SpielTeam team, Ort ort, DateTime? zeit});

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

class _RundeAnsichtState extends ConsumerState<RundeAnsicht>
    with SingleTickerProviderStateMixin {
  final _steuerung = Kartensteuerung();

  /// The circle of the zone closes around the place that has become its centre.
  late final AnimationController _schluss = AnimationController(
    vsync: this,
    duration: Dauer.lang,
    value: 1,
  );
  bool _ortet = false;
  String? _fehler;
  String? _fertig;

  /// The answer whose effect runs on the map, and how far it is. Without one the map shows its last state.
  AntwortEffekt? _effekt;
  Auftritt? _auftritt;
  final _lauf = ValueNotifier<double>(1);
  late final LiveVerbindung _live = widget.live;
  late String _stempel;
  late final BuehnenLeitung _buehne = ref.read(buehneProvider);

  /// The map in words, worked out again only when the areas or the own place change.
  (Flaechen, Ort?, KarteInWorten)? _worte;

  SpielSicht get _sicht => widget.sicht;
  Map<String, dynamic> get _runde => _sicht.runde!;
  Ort? get _mitte => ortAus(_runde['mitte']);
  double get _radius => (_sicht.regeln['zonenradius_m'] as num).toDouble();
  DateTime _jetzt() => widget.stand.jetzt();

  @override
  void initState() {
    super.initState();
    _buehne.addListener(_buehneNeu);
    _stempel = _neuerStempel();
    _live.stand.addListener(_standNeu);
  }

  /// Everything the ruled-out areas depend on; also asked again when the network is back.
  String _neuerStempel() {
    final stand = _live.stand.value;
    final runde = stand.sicht?.runde;
    return jsonEncode([
      stand.netz == Netz.verbunden,
      runde?['nr'],
      runde?['antworten'],
    ]);
  }

  void _standNeu() {
    final neu = _neuerStempel();
    if (neu == _stempel) return;
    _stempel = neu;
    ref.invalidate(flaechenProvider(widget.spiel));
  }

  @override
  void didUpdateWidget(RundeAnsicht alt) {
    super.didUpdateWidget(alt);
    final mitte = _mitte;
    if (mitte == null || mitte == ortAus(alt.sicht.runde?['mitte'])) return;
    _steuerung.zeige(Grenzen.um(kreis(mitte, _radius * 1.2, ecken: 8)));
    if (bewegungReduziert(context)) {
      _schluss.value = 1;
    } else {
      _schluss.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _live.stand.removeListener(_standNeu);
    _buehne.removeListener(_buehneNeu);
    _lauf.dispose();
    _schluss.dispose();
    super.dispose();
  }

  /// Sends [was] with the place of this phone. The server decides; a refusal appears on top of the sheet.
  Future<void> _mitOrt(AktionArt was, {String? fertig}) async {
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
    );
    if (!mounted) return;
    setState(() {
      _ortet = false;
      _fehler = fehler;
      _fertig = fehler == null ? fertig : null;
    });
  }

  // --- effect of an answer ---

  /// The words stand in the view as soon as the answer is there; this only decorates the map.
  void _flaechenNeu(Flaechen? alt, Flaechen neu) {
    if (alt == null || alt.runde != neu.runde || _versteckt) return;
    // Newer than the widget if the areas arrive before the next frame
    final antworten = antwortenAus(_live.stand.value.sicht?.runde);
    final frische = [
      for (final a in neu.antworten)
        if (a.flaeche != null &&
            !alt.antworten.any((b) => b.team == a.team && b.nummer == a.nummer))
          a,
    ];
    final karte = ref.read(spielKarteProvider(widget.spiel)).value;
    if (frische.isEmpty || karte == null || !mounted) return;
    final flaeche = frische.last;
    final frage = antworten.where(flaeche.von).firstOrNull;
    if (frage == null ||
        !frage.gueltig ||
        _buehne.jetzt != null ||
        bewegungReduziert(context) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final t = Texte.of(context);
    final effekt = AntwortEffekt(
      frage: frage,
      flaeche: flaeche,
      vorher: alt.gesamt,
      orte: orteDerArt(karte.netz, frage.ortsart),
      gebiet: karte.gebiet.grenzen,
      startpunkt: ortAus(_runde['startpunkt']),
    );
    final auftritt = Auftritt(
      ansage: '${frage.wort(t)}. ${frage.sinn(t)}',
      // The stage lies above all pages and may outlive this one
      bau: (_, lauf) => _Antrieb(lauf, (wert) {
        if (mounted) _lauf.value = wert;
      }),
    );
    _lauf.value = 0;
    setState(() {
      _effekt = effekt;
      _auftritt = auftritt;
    });
    _steuerung.zeige(effekt.blick);
    _buehne.zeigen(auftritt);
    // In the background the stage shows nothing
    if (_buehne.jetzt != auftritt) _buehneNeu();
  }

  /// Over, skipped or never begun: the map shows its last state.
  void _buehneNeu() {
    if (_auftritt == null || _buehne.jetzt == _auftritt) return;
    setState(() => _effekt = _auftritt = null);
    _lauf.value = 1;
  }

  bool get _versteckt {
    final ich = _sicht.spieler[widget.stand.konto];
    return ich is Map && ich['team'] != null && ich['team'] == _runde['team'];
  }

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
    ref.listen(flaechenProvider(widget.spiel), (alt, neu) {
      if (neu case AsyncData(:final value)) _flaechenNeu(alt?.value, value);
    });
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
    final sucher = [
      if (versteckt)
        for (final team in teams)
          if (team.id != ich?.team)
            (
              team: team,
              ort: orte.where((o) => o.team.id == team.id).firstOrNull,
            ),
    ];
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
      karte: _karte(t, versteckt, orte, hier, eigener != null, ich?.team),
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
          uhr: (bis) => _bis(Spieluhr.sekunden(bis)!),
        ),
        if (versteckt)
          ..._verstecker(t)
        else
          ..._sucher(t, teams, zuschauer: ich?.team == null),
        if (!versteckt) ...[
          if (fluecheAus(_runde).isNotEmpty) const SizedBox(height: Abstand.m),
          FluchErinnerung(
            spiel: widget.spiel,
            live: widget.live,
            sicht: _sicht,
            uhr: (bis) => _bis(Spieluhr.sekunden(bis)!),
          ),
          FotoAbsagen(widget.spiel),
        ],
        if (sucht) ..._fragen(t, teams, ich?.team, offen, antworten, hier),
        if (versteckt && _runde['suche_ab_s'] != null) ...[
          Hand(live: widget.live, sicht: _sicht),
          VerhaengteFlueche(
            spiel: widget.spiel,
            live: widget.live,
            sicht: _sicht,
          ),
        ],
        if (versteckt) ...[
          Abschnitt(t.sucherTitel),
          ZeilenGruppe(
            zeilen: [
              for (final s in sucher)
                Zeile(
                  s.team.name,
                  vorne: TeamMarke(s.team.zeichen),
                  untertitel: s.ort == null
                      ? t.sucherUnbekannt
                      : _alter(t, s.ort!.zeit),
                  wert: s.ort == null || hier == null
                      ? null
                      : entfernungText(t, entfernung(hier, s.ort!.ort)),
                ),
            ],
          ),
        ],
        if (versteckt &&
            const {'suchen', 'endphase'}.contains(_sicht.phase)) ...[
          Abschnitt(t.wechselnTitel),
          ZeilenGruppe(
            zeilen: [
              Zeile(
                t.wechselnZeile,
                vorne: const Icon(Icons.swap_horiz),
                onTap: _ortet ? null : () => unawaited(_wechseln()),
              ),
            ],
          ),
        ],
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

  // --- questions ---

  List<Widget> _fragen(
    Texte t,
    List<SpielTeam> teams,
    String? meinTeam,
    Map<String, Frage> offen,
    List<Frage> antworten,
    Ort? hier,
  ) {
    String name(String id) =>
        teams.where((x) => x.id == id).firstOrNull?.name ?? '';
    Widget uhr(Frage f) => _bis(Spieluhr.sekunden(f.faellig) ?? Duration.zero);
    final start = _versteckt
        ? null
        : ortAus((_runde['thermometer'] as Map?)?[meinTeam]);
    final letzte = antworten.lastOrNull;
    return [
      if (_versteckt) FotoAbsagen(widget.spiel),
      if (offen.isNotEmpty || start != null || letzte != null)
        const SizedBox(height: Abstand.m),
      // The own question first
      for (final MapEntry(key: id, value: f)
          in offen.entries.toList()..sort((a, b) => a.key == meinTeam ? -1 : 0))
        if (_versteckt)
          EingehendeFrage(
            key: ValueKey('$id ${f.nr}'),
            frage: f,
            adresse: FotoFrage(
              spiel: widget.spiel,
              fuer: id,
              runde: (_runde['nr'] as num).toInt(),
              nr: f.nr ?? 0,
            ),
            team: name(id),
            uhr: uhr(f),
            live: widget.live,
            gesperrt: _sicht.stopps.isNotEmpty,
          )
        else
          OffeneFrage(
            key: ValueKey(id),
            frage: f,
            uhr: uhr(f),
            team: id == meinTeam ? null : name(id),
          ),
      if (start != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Abstand.m),
          child: ZeilenGruppe(
            zeilen: [
              Zeile(
                t.thermoLaeuft,
                vorne: FragenArt.thermometer.kachel(context),
                untertitel: hier == null
                    ? null
                    : t.thermoWeg(entfernungText(t, entfernung(start, hier))),
              ),
            ],
          ),
        ),
      if (letzte != null) ...[
        Semantics(
          liveRegion: !_versteckt,
          child: FragenKarte(
            frage: letzte,
            oben: letzte.satz(t),
            titel: letzte.wort(t),
            kinder: [
              if (letzte.sinn(t) case final sinn when sinn.isNotEmpty)
                Text(sinn),
              if (letzte.fotoKennung != null)
                FotoAntwort(
                  spiel: widget.spiel,
                  foto: letzte.fotoKennung!,
                  name: t.fotoVon(letzte.motivName(t)),
                ),
            ],
          ),
        ),
        ZeilenGruppe(
          zeilen: [
            Zeile(
              t.alleFragen(antworten.length),
              vorne: const Icon(Icons.format_list_bulleted),
              onTap: () => context.go('/spiel/${widget.spiel}/antworten'),
            ),
          ],
        ),
      ],
    ];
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

  String _alter(Texte t, DateTime? zeit) {
    final her = zeit == null ? Duration.zero : _jetzt().difference(zeit);
    return her < const Duration(minutes: 1)
        ? t.sucherJetzt
        : t.sucherVor(dauerInWorten(t, her));
  }

  // --- map ---

  Widget _karte(
    Texte t,
    bool versteckt,
    List<TeamOrt> orte,
    Ort? hier,
    bool selbst,
    String? meinTeam,
  ) {
    final karte = ref.watch(spielKarteProvider(widget.spiel));
    final geladen = karte.value;
    if (geladen == null) {
      void nochmal() => ref.invalidate(spielKarteProvider(widget.spiel));
      return karte.hasError
          ? Zustand.offline(text: t.kartenOffline, onWeg: nochmal)
          : Zustand.laden(onWeg: nochmal);
    }
    final gebiet = geladen.gebiet;
    final mitte = _mitte;
    final abstaende = [
      if (versteckt && hier != null)
        for (final o in orte)
          if (o.team.id != meinTeam) entfernung(hier, o.ort),
    ]..sort();
    final figur = ref.watch(testFigurProvider);
    final marken = [
      for (final o in orte)
        // This phone already has the dot of the system, in a test game the figure
        if (o.team.id != meinTeam || !selbst && figur?.ort == null)
          KartenMarke(id: o.team.id, team: o.team.zeichen, ort: o.ort),
      if (figur?.ort case final ort? when meinTeam != null)
        KartenMarke(
          id: meinTeam,
          team: beteiligt(_sicht, meinTeam).zeichen,
          ort: ort,
        ),
    ];
    final flaechen = versteckt
        ? null
        : ref.watch(flaechenProvider(widget.spiel)).value?.fuer(_runde['nr']);
    final start = versteckt
        ? null
        : ortAus((_runde['thermometer'] as Map?)?[meinTeam]);
    final weg = [
      if (start != null && hier != null) KartenForm([start, hier.nahe(start)]),
      if (figur case TestStand(:final ort?, :final ziel?))
        KartenForm([ort, ziel]),
    ];
    final stellen = [
      if (start != null) KartenStelle(start, ''),
      if (figur?.ziel case final ziel?) KartenStelle(ziel, ''),
    ];
    // Given away by „Umzug“; both sides see it
    final alte = [
      for (final o in _runde['alte_zonen'] as List? ?? const []) ?ortAus(o),
    ];
    final alteZonen = [
      for (final o in alte) KartenForm(kreis(o, _radius), flaeche: true),
    ];
    final alteNamen = [for (final o in alte) KartenStelle(o, t.alteZone)];
    final worte = _inWorten(gebiet.form, flaechen, hier);
    return AnimatedBuilder(
      animation: Listenable.merge([_schluss, _lauf]),
      builder: (context, _) => KartenAnsicht(
        steuerung: _steuerung,
        figur: figur?.ort,
        onTippen: figur == null
            ? null
            : ref.read(testspielProvider.notifier).geheZu,
        start: mitte == null
            ? gebiet.grenzen
            : Grenzen.um(kreis(mitte, _radius * 1.2, ecken: 8)),
        ganz: gebiet.grenzen,
        mitNetz: true,
        netz: geladen.netz,
        hinweis: abstaende.isNotEmpty
            ? t.sucherAbstand(entfernungText(t, abstaende.first))
            : flaechen?.gesamt == null
            ? null
            : t.worteNochMoeglich(moeglichProzent(flaechen!.anteil)),
        beschreibung: worte?.saetze(t).join(' '),
        inhalt: KartenInhalt(
          gebiet: gebiet.form,
          zone: mitte,
          zonenRadius:
              _radius * (4 - 3 * Kurve.kommen.transform(_schluss.value)),
          zonenName: _schluss.isAnimating ? '' : t.zoneName,
          marken: marken,
          dunkel: switch (_effekt) {
            final e? => Verdunkelung(
              vorher: e.vorher,
              neu: flaechen?.gesamt,
              blende: e.blende(_lauf.value),
            ),
            null => Verdunkelung(
              vorher: flaechen?.gesamt,
              grenze: flaechen?.rand,
            ),
          },
          skizze: [...alteZonen, ...weg, ...?_effekt?.formen(_lauf.value)],
          stellen: _effekt?.stellen(_lauf.value) ?? [...alteNamen, ...stellen],
        ),
      ),
    );
  }

  KarteInWorten? _inWorten(
    List<Vieleck> gebiet,
    Flaechen? flaechen,
    Ort? hier,
  ) {
    if (flaechen == null) return null;
    final alt = _worte;
    if (alt != null &&
        identical(alt.$1, flaechen) &&
        (alt.$2 == hier ||
            alt.$2 != null && hier != null && entfernung(alt.$2!, hier) < 50)) {
      return alt.$3;
    }
    final neu = KarteInWorten(gebiet: gebiet, flaechen: flaechen, hier: hier);
    _worte = (flaechen, hier, neu);
    return neu;
  }

  // --- words ---

  List<Widget> _stillstand(Texte t) {
    final stopps = _sicht.stopps;
    if (stopps.isEmpty) return const [];
    return [
      Meldung(
        [
          t.stehtTitel,
          for (final grund in stopps)
            if (grund == 'unterbrochen' && _sicht.eigenerStandortFehlt)
              t.eigenerStandortFehlt
            else
              t.stehtGrund(grund),
        ].join('\n'),
      ),
      const SizedBox(height: Abstand.s),
    ];
  }

  /// Runs down to a moment of the game clock; stands still with it.
  Widget _bis(Duration spielzeit) {
    final uhr = Spieluhr.von(_sicht);
    final ende = uhr.wann(spielzeit);
    return Align(
      alignment: Alignment.centerLeft,
      child: ende == null
          ? Zeittafel(spielzeit - uhr.um(_jetzt()), hoehe: 48)
          : Countdown(
              ende: ende,
              jetzt: _jetzt,
              takt: widget.stand.takt,
              hoehe: 48,
            ),
    );
  }

  Widget get _seit => Align(
    alignment: Alignment.centerLeft,
    child: Stoppuhr(
      stand: () => versteckzeit(_sicht, _jetzt()),
      laeuft: Spieluhr.von(_sicht).laeuft && _runde['steht_seit_s'] == null,
      takt: widget.stand.takt,
      hoehe: 48,
    ),
  );

  bool get _umzug => _runde['umzug'] == true;

  Duration get _versteckEnde =>
      Spieluhr.sekunden(_runde['versteck_ende_s']) ?? Duration.zero;

  List<Widget> _kopf(Texte t, String titel, Widget? uhr, [String? rolle]) {
    final runden =
        (_sicht.regeln['durchgaenge'] as num? ?? 1).toInt() *
        _sicht.reihenfolge.length;
    // A repeated round counts for nobody (S-89)
    final wiederholt = _sicht.ergebnisse
        .where((r) => (r as Map)['ende'] == 'wiederholt')
        .length;
    final nr = (_runde['nr'] as num).toInt() - wiederholt;
    final leise = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Farben.of(context).gedaempft);
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: Abstand.l,
        children: [
          Text(t.rundeVon(nr, runden < nr ? nr : runden), style: leise),
          if (rolle != null) Text(rolle, style: leise),
        ],
      ),
      const SizedBox(height: Abstand.xs),
      Semantics(
        header: true,
        child: Text(titel, style: Theme.of(context).textTheme.titleLarge),
      ),
      if (uhr != null) ...[const SizedBox(height: Abstand.s), uhr],
      const SizedBox(height: Abstand.m),
    ];
  }

  List<Widget> _sucher(
    Texte t,
    List<SpielTeam> teams, {
    required bool zuschauer,
  }) {
    final name =
        teams.where((x) => x.id == _runde['team']).firstOrNull?.name ?? '';
    final rolle = zuschauer ? null : t.rundeIhrSucht;
    return switch (_sicht.phase) {
      'verstecken' => [
        ..._kopf(
          t,
          _umzug ? t.umzugSie(name) : t.rundeVerstecktSich(name),
          _bis(_versteckEnde),
          rolle,
        ),
        if (_runde['verlaengert'] == true) Text(t.rundeVerlaengert),
        Text(
          zuschauer
              ? t.rundeZuschauer
              : _umzug
              ? t.umzugSieText
              : t.rundeSucherWarten,
        ),
      ],
      'gefunden' => _kopf(t, t.rundeGefunden, null, rolle),
      final phase => [
        ..._kopf(t, t.rundeVerstecktSeit(name), _seit, rolle),
        if (phase == 'endphase' && !zuschauer)
          EndphaseTafel(t.rundeEndphaseSucher)
        else
          Text(zuschauer ? t.rundeZuschauer : t.rundeSucherSuchen),
      ],
    };
  }

  List<Widget> _verstecker(Texte t) {
    final mitte = _mitte;
    if (_sicht.phase == 'gefunden') return _kopf(t, t.rundeGefunden, null);
    if (_sicht.phase == 'verstecken') {
      final verlaengert = _runde['verlaengert'] == true;
      return [
        ..._kopf(
          t,
          _umzug ? t.umzugIhr : t.rundeIhrVersteckt,
          _bis(_versteckEnde),
        ),
        if (_umzug) ...[
          Text(t.umzugIhrText),
          const SizedBox(height: Abstand.s),
        ],
        if (mitte != null && _draussen)
          Meldung(t.zoneDraussenVorher)
        else
          Text(switch (mitte) {
            _? => t.zoneGesetzt,
            null when verlaengert => t.fahrtVerlaengert,
            null => t.zoneNochNicht,
          }),
        if (mitte == null) ...[
          const SizedBox(height: Abstand.m),
          ZeilenGruppe(
            zeilen: [
              SchalterZeile(
                t.fahrtTitel,
                untertitel: t.fahrtText(
                  (_sicht.regeln['verlaengerung_min'] as num? ?? 0).toInt(),
                ),
                an: _runde['im_verkehrsmittel'] == true,
                onChanged: (an) => unawaited(
                  widget.live.tun(
                    AktionArt.verkehrsmittel,
                    daten: {'drin': an},
                  ),
                ),
              ),
            ],
          ),
        ],
      ];
    }
    final steht = _runde['steht_seit_s'] != null;
    final seit = Spieluhr.sekunden(_runde['ausserhalb_seit_s']);
    final ab = Spieluhr.sekunden(_runde['suche_ab_s']) ?? Duration.zero;
    return [
      ..._kopf(t, t.rundeIhrSeidVersteckt, _seit),
      if (steht)
        Meldung(t.zoneSteht)
      else if (_draussen) ...[
        Meldung(t.zoneDraussen),
        if (seit != null) ...[
          Text(t.zoneFrist),
          const SizedBox(height: Abstand.xs),
          _bis((seit > ab ? seit : ab) + const Duration(minutes: 2)),
          const SizedBox(height: Abstand.m),
        ],
      ] else if (ref.watch(ortungProvider.select((o) => o.lage)) ==
          ZonenLage.rand)
        Meldung(t.zoneRand),
      if (_sicht.phase == 'endphase') ...[
        if (_runde['vom_platz'] == true) Meldung(t.endphasePlatzWeg),
        EndphaseTafel(t.rundeEndphaseVerstecker),
      ] else if (!steht && !_draussen)
        Text(t.zoneGesetzt),
    ];
  }

  /// The server knows it for certain, this phone a few seconds earlier.
  bool get _draussen =>
      _runde['ausserhalb_seit_s'] != null ||
      ref.watch(ortungProvider.select((o) => o.lage)) == ZonenLage.draussen;
}

/// The final phase as long as it lasts: a dark board with the colour of the moment that began it.
class EndphaseTafel extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    return Container(
      padding: const EdgeInsets.all(Abstand.l),
      decoration: BoxDecoration(
        color: farben.tafel,
        borderRadius: rund(Rundung.flaeche),
        border: Border.all(color: farben.warnung, width: Mass.linie),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!grosseSchrift(context)) ...[
            Icon(Icons.adjust, color: farben.aufTafel, size: 32),
            const SizedBox(width: Abstand.m),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.endphaseTitel,
                  style: Schrift.abschnitt.copyWith(color: farben.aufTafel),
                ),
                const SizedBox(height: Abstand.xs),
                Text(
                  text,
                  style: Schrift.text.copyWith(color: farben.aufTafel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Lies on the stage without a picture of its own and hands its time to the map below.
class _Antrieb extends StatefulWidget {
  const new(this.lauf, this.ziel);

  final Animation<double> lauf;
  final ValueChanged<double> ziel;

  @override
  State<_Antrieb> createState() => _AntriebState();
}

class _AntriebState extends State<_Antrieb> {
  void _weiter() => widget.ziel(widget.lauf.value);

  @override
  void initState() {
    super.initState();
    widget.lauf.addListener(_weiter);
  }

  @override
  void dispose() {
    widget.lauf.removeListener(_weiter);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
