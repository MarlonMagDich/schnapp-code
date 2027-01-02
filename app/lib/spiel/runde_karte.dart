import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/effekt.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/karte_in_worten.dart';
import 'package:schnapp/spiel/runde_teile.dart';
import 'package:schnapp/spiel/spiel_karte.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// The map of a running round with the effect of an answer and the circle that closes around a new zone.
class RundenKarte extends ConsumerStatefulWidget {
  const new({
    required this.spiel,
    required this.live,
    required this.stand,
    required this.sicht,
    required this.versteckt,
    required this.orte,
    required this.hier,
    required this.selbst,
    required this.meinTeam,
    super.key,
  });

  final String spiel;
  final LiveVerbindung live;
  final LiveStand stand;
  final SpielSicht sicht;

  /// Whether the own team hides.
  final bool versteckt;
  final List<TeamOrt> orte;
  final Ort? hier;

  /// Whether this phone knows its own place: then the system shows the dot.
  final bool selbst;
  final String? meinTeam;

  @override
  ConsumerState<RundenKarte> createState() => _RundenKarteState();
}

class _RundenKarteState extends ConsumerState<RundenKarte>
    with SingleTickerProviderStateMixin {
  final _steuerung = Kartensteuerung();

  /// The circle of the zone closes around the place that has become its centre.
  late final AnimationController _schluss = AnimationController(
    vsync: this,
    duration: Dauer.lang,
    value: 1,
  );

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
  void didUpdateWidget(RundenKarte alt) {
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
  // --- effect of an answer ---

  /// The words stand in the view as soon as the answer is there; this only decorates the map.
  void _flaechenNeu(Flaechen? alt, Flaechen neu) {
    if (alt == null || alt.runde != neu.runde || widget.versteckt) return;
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

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final hier = widget.hier;
    ref.listen(flaechenProvider(widget.spiel), (alt, neu) {
      if (neu case AsyncData(:final value)) _flaechenNeu(alt?.value, value);
    });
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
      if (widget.versteckt && hier != null)
        for (final o in widget.orte)
          if (o.team.id != widget.meinTeam) entfernung(hier, o.ort),
    ]..sort();
    final figur = ref.watch(testFigurProvider);
    final marken = [
      for (final o in widget.orte)
        // This phone already has the dot of the system, in a test game the figure
        if (o.team.id != widget.meinTeam ||
            !widget.selbst && figur?.ort == null)
          KartenMarke(id: o.team.id, team: o.team.zeichen, ort: o.ort),
      if ((figur?.ort, widget.meinTeam) case (final ort?, final mein?))
        KartenMarke(id: mein, team: beteiligt(_sicht, mein).zeichen, ort: ort),
    ];
    final flaechen = widget.versteckt
        ? null
        : ref.watch(flaechenProvider(widget.spiel)).value?.fuer(_runde['nr']);
    final start = widget.versteckt
        ? null
        : ortAus((_runde['thermometer'] as Map?)?[widget.meinTeam]);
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
