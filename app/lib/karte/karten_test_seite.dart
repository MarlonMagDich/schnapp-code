import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/bildzeit.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/offline_karte.dart';
import 'package:schnapp/karte/offline_zeile.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/mess_effekte.dart';

/// Test builds only: the map with everything on it and the frame times of this phone, in rounds of 30 seconds
/// that start with a tap, each followed by the effects of answers with 30 of them on the map (BA-12/T10).
/// Without [gebiet] a circle in the middle of a large city, the hardest case for a phone.
class KartenTestSeite extends ConsumerStatefulWidget {
  const new({this.gebiet, this.bildnummer = _bildnummer, super.key});

  final Spielgebiet? gebiet;

  /// Number of the frame being built; replaced in tests, where the engine draws none.
  final int Function() bildnummer;

  static int _bildnummer() =>
      WidgetsBinding.instance.platformDispatcher.frameData.frameNumber;

  @override
  ConsumerState<KartenTestSeite> createState() => _KartenTestSeiteState();
}

class _KartenTestSeiteState extends ConsumerState<KartenTestSeite>
    with SingleTickerProviderStateMixin {
  final _steuerung = Kartensteuerung();

  /// Two for each tap: the map alone, then with the answers.
  final _runden = Messrunden();

  /// For each tap how long the map took for every change while the answers were on it.
  final List<List<Duration>> _aenderungen = [];

  /// Runs in full even with reduced motion: here it is what gets measured.
  late final _antworten = AnimationController(
    vsync: this,
    duration: MessEffekte.laenge,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _effekte = MessEffekte(_gebiet.grenzen);
  bool _mitAntworten = false;
  Timer? _uhr;

  /// From the tap until the last times of the round have arrived.
  bool _misst = false;

  late final Spielgebiet _gebiet = widget.gebiet ?? _beispiel();
  late final Kartendaten _netz = _beispielNetz(_gebiet);
  late final List<KartenMarke> _marken = [
    for (final (i, team) in Team.values.indexed)
      KartenMarke(
        id: '$i',
        team: team,
        spieler: i.isEven ? null : 'Mia',
        ort: _anteil(0.3 + 0.1 * i, 0.4 + 0.05 * i),
      ),
  ];

  static Spielgebiet _beispiel() {
    final ring = kreis(const Ort(13.4, 52.52), 4000, ecken: 720);
    return Spielgebiet(
      name: null,
      form: [
        [ring],
      ],
      grenzen: Grenzen.um(ring),
      flaeche: pi * 4000 * 4000,
      passt: Passt.stunden4bis8,
      teileWeggelassen: false,
      zoneStandard: 400,
      zoneHoechstens: 2800,
    );
  }

  Ort _anteil(double x, double y) {
    final g = _gebiet.grenzen;
    return Ort(g.west + (g.ost - g.west) * x, g.sued + (g.nord - g.sued) * y);
  }

  /// Made-up lines, only to see and measure the layer; real ones come with a game.
  Kartendaten _beispielNetz(Spielgebiet g) => Kartendaten(
    umfangHalte: 'alle',
    umfangLinien: 'alle',
    orte: const [],
    linien: [
      for (final (i, art) in ['bus', 'tram', 'ubahn', 'bahn'].indexed)
        Linie('${i + 1}', art, [
          [for (var x = 0; x <= 20; x++) _anteil(x / 20, 0.2 * (i + 1))],
        ]),
    ],
    halte: [
      for (var i = 0; i < 4; i++)
        for (var x = 1; x < 20; x++)
          Halt('Halt $x', _anteil(x / 20, 0.2 * (i + 1)), [
            if (i == 3) 'bahn' else 'bus',
          ]),
    ],
  );

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_sammeln);
    // Worked out now, not in the first measured frame
    _effekte
      ..effekte
      ..rand;
  }

  @override
  void dispose() {
    _uhr?.cancel();
    _antworten.dispose();
    SchedulerBinding.instance.removeTimingsCallback(_sammeln);
    super.dispose();
  }

  void _sammeln(List<FrameTiming> zeiten) {
    final vorher = _anzahl;
    _runden.sammeln(zeiten);
    // Only for a time that comes later still; during a round nothing on the page changes
    if (!_misst && _anzahl != vorher) setState(() {});
  }

  int get _anzahl => _runden.ergebnisse.fold(0, (n, r) => n + r.anzahl);

  void _starten() {
    // A second tap can come before the button is redrawn as disabled
    if (_misst) return;
    setState(() => _misst = true);
    _imBild(() {
      _runden.beginnen(widget.bildnummer());
      _uhr = Timer(Messrunden.laenge, _antwortenZeigen);
    });
  }

  void _antwortenZeigen() => _imBild(() {
    final bild = widget.bildnummer();
    _runden
      ..beenden(bild)
      ..beginnen(bild);
    _aenderungen.add([]);
    setState(() => _mitAntworten = true);
    _steuerung.zeige(_gebiet.grenzen);
    unawaited(_antworten.forward(from: 0).then((_) => _beenden()));
  });

  void _beenden() => _imBild(() {
    _runden.beenden(widget.bildnummer());
    _uhr = Timer(
      Dauer.messNachlauf,
      () => setState(() => _misst = _mitAntworten = false),
    );
  });

  static String _ms(double wert) =>
      wert.toStringAsFixed(1).replaceAll('.', ',');

  /// The lines of one tap.
  List<String> _zeilen(Texte t, int runde) {
    final teile = _runden.ergebnisse.skip(2 * runde).take(2);
    final aenderungen = Bildzeiten(_aenderungen[runde]);
    return [
      for (final (i, z) in teile.indexed)
        t.karteBilder(
          runde + 1,
          i == 0 ? 'karte' : 'antworten',
          z.anzahl,
          _ms(z.p90),
          _ms(z.p99),
          z.fluessig
              ? 'fluessig'
              : z.genug
              ? 'langsam'
              : 'wenig',
        ),
      t.karteAenderungen(
        runde + 1,
        aenderungen.anzahl,
        _ms(aenderungen.p90),
        _ms(aenderungen.p99),
      ),
    ];
  }

  /// At the end of the next frame, whose number then separates the frames.
  void _imBild(VoidCallback tun) {
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) tun();
      })
      ..scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return KartenSeitenrahmen(
      titel: t.karteTitel,
      karte: ListenableBuilder(
        listenable: _antworten,
        builder: (context, _) => KartenAnsicht(
          steuerung: _steuerung,
          start: _gebiet.grenzen,
          ganz: _gebiet.grenzen,
          inhalt: _mitAntworten
              ? _effekte.bei(
                  _antworten.value,
                  gebiet: _gebiet.form,
                  marken: _marken,
                )
              : KartenInhalt(gebiet: _gebiet.form, marken: _marken),
          mitNetz: true,
          netz: _netz,
          gespeicherterStil: ref.watch(offlineProvider('test')).value?.stil,
          onAngenommen: _mitAntworten ? _aenderungen.last.add : null,
        ),
      ),
      kinder: [
        Text(_misst ? t.karteRundeHinweis : t.karteHinweis),
        const SizedBox(height: 8),
        if (!_misst)
          for (var i = 0; i < _aenderungen.length; i++)
            for (final zeile in _zeilen(t, i))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(zeile),
              ),
        OfflineZeile(name: 'test', grenzen: _gebiet.grenzen),
      ],
      unten: [
        // No spinner: its frames would count as well
        Knopf(
          _misst ? t.karteRundeLaeuft : t.karteRundeStarten,
          onPressed: _misst ? null : _starten,
        ),
      ],
    );
  }
}
