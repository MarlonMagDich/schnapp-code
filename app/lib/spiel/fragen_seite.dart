import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/ort_aktion.dart';
import 'package:schnapp/spiel/runde_teile.dart' show ortAus;
import 'package:schnapp/spiel/spiel_karte.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// What can be asked: kinds with cost and reason, and above them on the map what the chosen one is about.
class FragenSeite extends ConsumerStatefulWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  ConsumerState<FragenSeite> createState() => _FragenSeiteState();
}

class _FragenSeiteState extends ConsumerState<FragenSeite> {
  final _steuerung = Kartensteuerung();
  late final ProviderSubscription<LiveVerbindung> _abo;
  late final LiveVerbindung _live;
  String? _stempel;

  FragenArt _art = FragenArt.radar;

  /// The choice per kind and parameter; without one the first possible choice counts.
  final Map<String, Object?> _wahl = {};
  bool _sendet = false;
  String? _fehler;

  /// Counts the attempts to read the timetables; a cancelled one must not ask any more.
  int _versuch = 0;
  bool _liest = false;

  @override
  void initState() {
    super.initState();
    _abo = ref.listenManual(liveProvider(widget.spiel), (_, _) {});
    _live = _abo.read();
    _stempel = _neuerStempel();
    _live.stand.addListener(_neu);
  }

  @override
  void dispose() {
    _live.stand.removeListener(_neu);
    _abo.close();
    super.dispose();
  }

  /// Everything the cost and the reasons depend on.
  String _neuerStempel() {
    final stand = _live.stand.value;
    final s = stand.sicht;
    final r = s?.runde;
    return jsonEncode([
      stand.netz == Netz.verbunden,
      s?.phase,
      s?.stopps,
      r?['nr'],
      (r?['fragen'] as Map?)?.keys.toList(),
      r?['antworten'],
      r?['thermometer'],
    ]);
  }

  void _neu() {
    final neu = _neuerStempel();
    if (neu == _stempel) return;
    _stempel = neu;
    if (_live.stand.value.sicht?.phase == 'ende') {
      // Nothing left to ask: on to the award ceremony, not while the connection still tells its listeners
      scheduleMicrotask(() {
        if (mounted) GoRouter.maybeOf(context)?.go('/spiel/${widget.spiel}');
      });
      return;
    }
    ref.invalidate(katalogProvider(widget.spiel));
  }

  Future<void> _tun(AktionArt was, [Map<String, Object?>? daten]) async {
    final weg = GoRouter.maybeOf(context);
    setState(() {
      _sendet = true;
      _fehler = null;
    });
    final fehler = await aktionMitOrt(
      ref,
      _live,
      Texte.of(context),
      was,
      daten: daten ?? const {},
      noch: () => mounted,
    );
    if (!mounted) return;
    setState(() {
      _sendet = false;
      _fehler = fehler;
    });
    // Back to the map: there the question runs, and there the answer arrives
    if (fehler == null) weg?.go('/spiel/${widget.spiel}');
  }

  /// The server reads the timetables first, that takes a while. Only then the question is asked.
  Future<void> _reichweite() async {
    final t = Texte.of(context);
    final weg = GoRouter.maybeOf(context);
    final versuch = ++_versuch;
    setState(() {
      _liest = true;
      _fehler = null;
    });
    String? fehler;
    try {
      await ref
          .read(kontoProvider.notifier)
          .frage('POST', '/v1/spiele/${widget.spiel}/reichweite');
      if (!mounted || versuch != _versuch) return;
      await _live.tun(
        AktionArt.frageStellen,
        daten: {'art': 'reichweite', 'parameter': const <String, Object?>{}},
      );
    } on ServerFehler catch (e) {
      fehler = e.meldung;
    } on KeinNetz {
      fehler = t.fahrplanOhneNetz;
    }
    if (!mounted || versuch != _versuch) return;
    setState(() {
      _liest = false;
      _fehler = fehler;
    });
    if (fehler == null) {
      weg?.go('/spiel/${widget.spiel}');
    } else {
      // The reason may hold for the whole round
      ref.invalidate(katalogProvider(widget.spiel));
    }
  }

  void _abbrechen() => setState(() {
    _versuch++;
    _liest = false;
  });

  Future<void> _neuStarten() async {
    final t = Texte.of(context);
    final ja = await frageNach(
      context,
      titel: t.thermoNeu,
      text: t.thermoNeuText,
      ja: t.thermoStarten,
    );
    if (ja && mounted) await _tun(AktionArt.thermometerBeginnen);
  }

  // --- choice ---

  static const _namen = [
    'ortsart',
    'motiv',
    'radius_m',
    'strecke_m',
    'reichweite_m',
  ];

  /// The chosen variant, or the first possible one that agrees with the choices made so far.
  Variante? _variante(Katalogfrage f) {
    int treffer(Variante v) => v.parameter.entries
        .where((p) => _wahl['${f.code}.${p.key}'] == p.value)
        .length;
    Variante? beste;
    for (final v in f.varianten) {
      if (beste == null ||
          treffer(v) > treffer(beste) ||
          treffer(v) == treffer(beste) && v.moeglich && !beste.moeglich) {
        beste = v;
      }
    }
    return beste;
  }

  void _waehlen(Katalogfrage f, Variante basis, String name, Object? wert) =>
      setState(() {
        for (final p in basis.parameter.entries) {
          _wahl['${f.code}.${p.key}'] = p.value;
        }
        _wahl['${f.code}.$name'] = wert;
        _fehler = null;
      });

  String _wertName(Texte t, String name, Object? wert) => switch (name) {
    'ortsart' => t.frageOrtsartName('$wert'),
    'motiv' => t.frageMotivKurz('$wert'),
    _ => wert is num ? entfernungText(t, wert.toDouble()) : '$wert',
  };

  String _gruppe(Texte t, String name) => switch (name) {
    'ortsart' => t.frageOrtsart,
    'motiv' => t.frageMotiv,
    'strecke_m' => t.frageStrecke,
    'reichweite_m' => t.frageReichweite,
    _ => t.frageUmkreis,
  };

  // --- page ---

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final katalog = ref.watch(katalogProvider(widget.spiel));
    return ValueListenableBuilder(
      valueListenable: _live.stand,
      builder: (context, stand, _) {
        final sicht = stand.sicht;
        final runde = sicht?.runde;
        final fragen = katalog.value;
        if (sicht == null || runde == null || fragen == null) {
          void nochmal() => ref.invalidate(katalogProvider(widget.spiel));
          return Scaffold(
            appBar: AppBar(title: Text(t.fragenTitel)),
            body: katalog.hasError && !katalog.isLoading
                ? Zustand.offline(onWeg: nochmal)
                : Zustand.laden(onWeg: nochmal),
          );
        }
        if (_liest) {
          return Scaffold(
            appBar: AppBar(title: Text(t.frageArt('reichweite'))),
            body: SafeArea(
              child: Zustand.laden(
                titel: t.fahrplanLaden,
                text: t.fahrplanLadenText,
                onWeg: _abbrechen,
              ),
            ),
          );
        }
        final team = mitspielerAus(sicht)
            .where((s) => s.id == stand.konto)
            .firstOrNull
            ?.team;
        final hier =
            ref.watch(ortungProvider.select((o) => o.ort))?.ort ??
            ortAus((sicht.orte[team] as Map?)?['ort']);
        final start = ortAus((runde['thermometer'] as Map?)?[team]);
        final frage = fragen.where((f) => f.art == _art).firstOrNull;
        final variante = frage == null ? null : _variante(frage);
        // The same for every kind: said once, above all of them
        final gruende = {for (final f in fragen) f.grund};
        final allgemein = gruende.length == 1 ? gruende.first : null;
        final verstecker =
            teamsAus(sicht)
                .where((x) => x.id == runde['team'])
                .firstOrNull
                ?.name ??
            '';
        return KartenSeitenrahmen(
          titel: t.fragenTitel,
          aktionen: [ChatKnopf(widget.spiel)],
          anteil: 0.64,
          karte: _karte(t, variante, hier, start),
          unten: [
            Meldung(_fehler),
            if (frage != null && variante != null && allgemein == null)
              ..._knoepfe(t, frage, variante, start),
          ],
          kinder: [
            SpielVerbindung(widget.spiel),
            Ueberschrift(t.frageTitel),
            const SizedBox(height: Abstand.xs),
            if (allgemein != null)
              Meldung(allgemein)
            else
              Text(t.frageKartenHinweis(verstecker)),
            const SizedBox(height: Abstand.m),
            for (final f in fragen) ...[
              if (f.art == _art && allgemein == null)
                _offen(t, f, variante!, verstecker, sicht, hier, start)
              else
                _Kopf(
                  f,
                  grund: allgemein == null && !f.startFehlt ? f.grund : null,
                  onTap: allgemein != null
                      ? null
                      : () => setState(() {
                          _art = f.art;
                          _fehler = null;
                        }),
                ),
              const SizedBox(height: Abstand.s),
            ],
          ],
        );
      },
    );
  }

  List<Widget> _knoepfe(Texte t, Katalogfrage f, Variante v, Ort? start) {
    if (f.art == FragenArt.thermometer && (f.startFehlt || start == null)) {
      return [
        Knopf(
          t.thermoStarten,
          icon: Icons.thermostat,
          laedt: _sendet,
          onPressed: () => unawaited(_tun(AktionArt.thermometerBeginnen)),
        ),
      ];
    }
    final was = [
      t.frageArt(f.code),
      for (final name in _namen)
        if (v.parameter[name] case final wert?) _wertName(t, name, wert),
    ].join(' ');
    return [
      Knopf(
        t.frageFragen(was),
        laedt: _sendet,
        onPressed: !v.moeglich
            ? null
            : () => unawaited(
                f.art == FragenArt.reichweite
                    ? _reichweite()
                    : _tun(AktionArt.frageStellen, {
                        'art': f.code,
                        'parameter': v.parameter,
                      }),
              ),
      ),
      if (f.art == FragenArt.thermometer)
        Knopf(
          t.thermoNeu,
          art: KnopfArt.neben,
          onPressed: _sendet ? null : () => unawaited(_neuStarten()),
        ),
    ];
  }

  /// The chosen kind with its parameters, its cost and what it depends on.
  Widget _offen(
    Texte t,
    Katalogfrage f,
    Variante v,
    String verstecker,
    SpielSicht sicht,
    Ort? hier,
    Ort? start,
  ) {
    final leise = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: Farben.of(context).gedaempft);
    final minuten =
        (sicht.regeln[f.art == FragenArt.foto
                        ? 'foto_antwort_min'
                        : 'antwortzeit_min']
                    as num? ??
                0)
            .toInt();
    final startFehlt =
        f.startFehlt || f.art == FragenArt.thermometer && start == null;
    final teile = <Widget>[
      if (startFehlt)
        Text(t.thermoErklaerung)
      else
        for (final name in _namen)
          if (v.parameter.containsKey(name)) ..._chips(t, f, v, name),
      for (final satz in _vorschau(t, f, v, hier, start)) Text(satz),
      if (v.meldung != null && !startFehlt)
        Text(v.meldung!, style: const TextStyle(fontWeight: FontWeight.w700)),
      Text(
        [
          t.frageKarten(v.ziehen, verstecker, v.behalten),
          if (v.faktor > 1) t.frageMehrfach(v.faktor),
          if (f.art == FragenArt.reichweite)
            t.frageSofort
          else if (f.art == FragenArt.foto)
            '${t.frageMinutenFoto(minuten)}.'
          else
            '${t.frageMinuten(minuten)}.',
        ].join(' '),
        style: leise,
      ),
      if (f.art == FragenArt.reichweite) Text(t.fahrplanQuelle, style: leise),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: rund(Rundung.flaeche),
        border: Border.all(color: Farben.of(context).akzent, width: Mass.linie),
      ),
      child: Padding(
        padding: const EdgeInsets.all(Abstand.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Abstand.s,
          children: [
            Semantics(
              selected: true,
              child: _Kopf(f, grund: null, onTap: null, rahmen: false),
            ),
            ...teile,
          ],
        ),
      ),
    );
  }

  /// Choices of one parameter. Those never possible stand below in words, together with the reason.
  List<Widget> _chips(Texte t, Katalogfrage f, Variante v, String name) {
    final werte = {for (final x in f.varianten) x.parameter[name]};
    final gruende = <String, List<String>>{};
    final chips = <Widget>[];
    for (final wert in werte) {
      final mit = f.varianten.where((x) => x.parameter[name] == wert);
      if (mit.any((x) => x.moeglich)) {
        chips.add(
          WahlChip(
            _wertName(t, name, wert),
            gewaehlt: v.parameter[name] == wert,
            onChanged: (_) => _waehlen(f, v, name, wert),
          ),
        );
      } else {
        (gruende[mit.first.meldung ?? ''] ??= []).add(_wertName(t, name, wert));
      }
    }
    return [
      if (chips.isNotEmpty) ...[
        Text(_gruppe(t, name), style: Theme.of(context).textTheme.titleSmall),
        Wrap(spacing: Abstand.s, children: chips),
        for (final MapEntry(key: grund, value: namen) in gruende.entries)
          Text(
            t.frageNichtGrund(namen.join(', '), grund),
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Farben.of(context).gedaempft),
          ),
      ],
    ];
  }

  /// What the map above shows, and what still depends on the place of the team.
  List<String> _vorschau(
    Texte t,
    Katalogfrage f,
    Variante v,
    Ort? hier,
    Ort? start,
  ) {
    if (f.art == FragenArt.foto) {
      return [t.frageVorFoto(t.frageMotivName('${v.parameter['motiv']}'))];
    }
    if (f.art == FragenArt.reichweite) return [t.frageVorReichweite];
    if (hier == null) return [t.frageOhneStandort];
    final orte = orteDerArt(_netz, v.parameter['ortsart'] as String?);
    double meter(String name) => (v.parameter[name] as num? ?? 0).toDouble();
    switch (f.art) {
      case FragenArt.radar:
        return [t.frageVorRadar];
      case FragenArt.thermometer when start != null:
        final weg = entfernung(start, hier);
        final strecke = meter('strecke_m');
        final soll = entfernungText(t, strecke);
        return [
          t.thermoWeg(entfernungText(t, weg)),
          if (weg < strecke)
            t.thermoFehlt(soll, entfernungText(t, strecke - weg))
          else
            t.thermoReicht(soll),
        ];
      case FragenArt.vergleich || FragenArt.entfernung:
        return [
          if (naechster(orte, hier) case (final o, final weit))
            t.frageVorVergleich(o.name, entfernungText(t, weit)),
        ];
      case FragenArt.tentakel when orte.isNotEmpty:
        final weite = meter('reichweite_m');
        return [
          t.frageVorTentakel(
            orte.where((o) => entfernung(hier, o.ort) <= weite).length,
          ),
        ];
      case _:
        return const [];
    }
  }

  // --- map ---

  Kartendaten? get _netz =>
      ref.read(spielKarteProvider(widget.spiel)).value?.netz;

  Widget _karte(Texte t, Variante? v, Ort? hier, Ort? start) {
    final karte = ref.watch(spielKarteProvider(widget.spiel));
    final geladen = karte.value;
    if (geladen == null) {
      void nochmal() => ref.invalidate(spielKarteProvider(widget.spiel));
      return karte.hasError
          ? Zustand.offline(text: t.kartenOffline, onWeg: nochmal)
          : Zustand.laden(onWeg: nochmal);
    }
    final flaechen = ref
        .watch(flaechenProvider(widget.spiel))
        .value
        ?.fuer(_live.stand.value.sicht?.runde?['nr']);
    final (formen, stellen) = v == null
        ? (const <KartenForm>[], const <KartenStelle>[])
        : vorbereitung(_art, v.parameter, geladen.netz, hier, start);
    return KartenAnsicht(
      steuerung: _steuerung,
      figur: ref.watch(testFigurProvider)?.ort,
      start: geladen.gebiet.grenzen,
      ganz: geladen.gebiet.grenzen,
      beschreibung: [
        if (v != null)
          for (final f
              in ref.watch(katalogProvider(widget.spiel)).value ??
                  const <Katalogfrage>[])
            if (f.art == _art) ..._vorschau(t, f, v, hier, start),
      ].join(' '),
      inhalt: KartenInhalt(
        gebiet: geladen.gebiet.form,
        dunkel: Verdunkelung(vorher: flaechen?.gesamt),
        skizze: formen,
        stellen: [
          ...stellen,
          if (hier != null) KartenStelle(hier, '', hervor: true),
        ],
      ),
    );
  }
}

/// What a question is about, before it is asked.
(List<KartenForm>, List<KartenStelle>) vorbereitung(
  FragenArt art,
  Map<String, Object?> parameter,
  Kartendaten? netz,
  Ort? hier,
  Ort? start,
) {
  if (hier == null) return (const [], const []);
  double meter(String name) => (parameter[name] as num? ?? 0).toDouble();
  final orte = orteDerArt(netz, parameter['ortsart'] as String?);
  final nah = naechster(orte, hier);
  switch (art) {
    case FragenArt.radar:
      return (
        [KartenForm(kreis(hier, meter('radius_m')), flaeche: true)],
        const [],
      );
    case FragenArt.thermometer when start != null:
      return (
        [
          KartenForm([start, hier.nahe(start)]),
        ],
        [KartenStelle(start, '')],
      );
    case FragenArt.vergleich || FragenArt.entfernung:
      return (
        [
          if (nah case (final o, final weit)) ...[
            KartenForm([hier, o.ort.nahe(hier)]),
            if (art == FragenArt.entfernung)
              KartenForm(kreis(hier, weit), flaeche: true, kraft: 0.7),
          ],
        ],
        [
          for (final o in orte)
            KartenStelle(o.ort, o.name, hervor: o == nah?.$1),
        ],
      );
    case FragenArt.tentakel:
      final weite = meter('reichweite_m');
      final drin = [
        for (final o in orte)
          if (entfernung(hier, o.ort) <= weite) o,
      ];
      return (
        [
          KartenForm(kreis(hier, weite), flaeche: true, kraft: 0.7),
          for (final o in drin) KartenForm([hier, o.ort.nahe(hier)]),
        ],
        [
          for (final o in orte)
            KartenStelle(o.ort, o.name, hervor: drin.contains(o)),
        ],
      );
    case _:
      return (const [], const []);
  }
}

/// Symbol, name and what the kind is about, or why it is not possible.
class _Kopf extends StatelessWidget {
  const new(
    this.frage, {
    required this.grund,
    required this.onTap,
    this.rahmen = true,
  });

  final Katalogfrage frage;
  final String? grund;
  final VoidCallback? onTap;
  final bool rahmen;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final schrift = Theme.of(context).textTheme;
    final farben = Farben.of(context);
    final inhalt = Row(
      children: [
        if (!grosseSchrift(context)) ...[
          frage.art.kachel(context),
          const SizedBox(width: Abstand.m),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.frageArt(frage.code), style: schrift.titleMedium),
              Text(
                grund ?? t.frageArtHilfe(frage.code),
                style: schrift.bodyMedium?.copyWith(color: farben.gedaempft),
              ),
            ],
          ),
        ),
        if (grund != null) ...[
          const SizedBox(width: Abstand.s),
          Icon(
            Icons.block,
            color: farben.gedaempft,
            semanticLabel: t.frageGeradeNicht,
          ),
        ],
      ],
    );
    return rahmen
        ? Flaeche(
            onTap: onTap,
            polster: const EdgeInsets.all(Abstand.m),
            child: inhalt,
          )
        : inhalt;
  }
}
