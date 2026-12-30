import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';

/// Moves the camera of one map; calls before the map is ready are made up for.
class Kartensteuerung {
  _Kamera? _kamera;
  _Fahrt? _wartend;

  void _fahren(_Fahrt fahrt) {
    if (_kamera == null) {
      _wartend = fahrt;
    } else {
      unawaited(_kamera!(fahrt));
    }
  }

  void zeige(Grenzen grenzen) => _fahren(_Fahrt(grenzen: grenzen));
  void gehe(Ort ort, {double? stufe}) =>
      _fahren(_Fahrt(ort: ort, stufe: stufe));

  /// One step closer or, with -1, further away.
  void naeher(double stufen) => _fahren(_Fahrt(naeher: stufen));

  /// Follows the own location until the map is moved by hand.
  void zuMir() => _fahren(const _Fahrt(zuMir: true));

  /// For a replacement of the map in tests.
  @visibleForTesting
  void anschliessen(void Function(Grenzen? grenzen, Ort? ort) fahren) {
    _kamera = (f) async => fahren(f.grenzen, f.ort);
    final w = _wartend;
    _wartend = null;
    if (w != null) fahren(w.grenzen, w.ort);
  }
}

typedef _Kamera = Future<void> Function(_Fahrt fahrt);

class const _Fahrt({
  final Grenzen? grenzen,
  final Ort? ort,
  final double? stufe,
  final double naeher = 0,
  final bool zuMir = false,
});

/// What the bare map gets; [stil] is the address of a style.
class const KartenAuftrag({
  required final String stil,
  required final KartenInhalt inhalt,
  required final Kartensteuerung steuerung,
  required final Grenzen start,
  required final bool ich,
  required final bool ruhig,
  final ValueChanged<Ort>? onTippen,

  /// Id of a corner (its number) or [KartenInhalt.kreisId].
  final ValueChanged<String>? onPunkt,
  final void Function(String id, Ort ort, {required bool ende})? onZiehen,

  /// Only to measure: how long the map package took to accept a change, not when it was drawn.
  final ValueChanged<Duration>? onAngenommen,
});

/// The bare map. This file and `offline_karte.dart` are the only ones that know the map package (D-13).
final kartenFlaecheProvider = Provider<Widget Function(KartenAuftrag)>(
  (_) =>
      (auftrag) => _Flaeche(auftrag, key: ValueKey(auftrag.stil)),
);

class _Flaeche extends StatefulWidget {
  const new(this.auftrag, {super.key});

  final KartenAuftrag auftrag;

  @override
  State<_Flaeche> createState() => _FlaecheState();
}

class _FlaecheState extends State<_Flaeche> {
  MapLibreMapController? _karte;
  Map<String, KartenQuelle>? _gezeigt;
  final Set<String> _bilder = {};
  double? _blende;
  bool _stilBereit = false;
  bool _laeuft = false;
  bool _nochmal = false;

  KartenAuftrag get _a => widget.auftrag;

  @override
  void didUpdateWidget(_Flaeche alt) {
    super.didUpdateWidget(alt);
    if (alt.auftrag.inhalt != _a.inhalt) unawaited(_abgleichen());
    if (alt.auftrag.steuerung != _a.steuerung) {
      alt.auftrag.steuerung._kamera = null;
      if (_karte != null) _anschliessen();
    }
  }

  @override
  void dispose() {
    if (_a.steuerung._kamera == _fahren) _a.steuerung._kamera = null;
    super.dispose();
  }

  void _anschliessen() {
    _a.steuerung._kamera = _fahren;
    final wartend = _a.steuerung._wartend;
    _a.steuerung._wartend = null;
    if (wartend != null) unawaited(_fahren(wartend));
  }

  void _erstellt(MapLibreMapController karte) {
    _karte = karte;
    karte.onFeatureTapped.add((_, _, id, _, _) => _a.onPunkt?.call(id));
    karte.onFeatureDrag.add((_, _, ort, _, id, _, art) {
      if (art == DragEventType.start) return;
      _a.onZiehen?.call(
        id,
        Ort(ort.longitude, ort.latitude),
        ende: art == DragEventType.end,
      );
    });
    _anschliessen();
  }

  Future<void> _fahren(_Fahrt f) async {
    final karte = _karte;
    if (karte == null) return;
    if (f.zuMir) {
      await karte.updateMyLocationTrackingMode(MyLocationTrackingMode.tracking);
      return;
    }
    final ziel = switch (f) {
      _Fahrt(:final grenzen?) => CameraUpdate.newLatLngBounds(
        _rechteck(grenzen),
        left: 28,
        right: 28,
        top: 28,
        bottom: 28,
      ),
      _Fahrt(:final ort?, :final stufe?) => CameraUpdate.newLatLngZoom(
        _punkt(ort),
        stufe,
      ),
      _Fahrt(:final ort?) => CameraUpdate.newLatLng(_punkt(ort)),
      _ => CameraUpdate.zoomBy(f.naeher),
    };
    await (_a.ruhig ? karte.moveCamera(ziel) : karte.animateCamera(ziel));
  }

  /// The style is there, also after a change between light and dark: everything has to be added again.
  Future<void> _stilDa() async {
    _stilBereit = true;
    _gezeigt = null;
    _bilder.clear();
    await _abgleichen();
  }

  /// One update at a time; while a corner is dragged only the latest state is sent.
  Future<void> _abgleichen() async {
    if (_laeuft) {
      _nochmal = true;
      return;
    }
    _laeuft = true;
    try {
      do {
        _nochmal = false;
        final karte = _karte;
        if (karte == null || !_stilBereit || !mounted) return;
        final farben = Farben.of(context);
        final dichte = MediaQuery.devicePixelRatioOf(context);
        final alt = _gezeigt;
        final uhr = Stopwatch()..start();
        final neu = _a.inhalt.quellen(alt);
        for (final m in _a.inhalt.marken) {
          if (_bilder.add(m.bild)) {
            await karte.addImage(
              m.bild,
              await _markenBild(m, farben, dichte),
              false,
              dichte,
            );
          }
        }
        for (final MapEntry(key: name, value: quelle) in neu.entries) {
          // Between the old and the new area: only so nothing gets darker for a moment
          if (alt != null && name == 'dunkel-neu') {
            await _blenden(karte, farben);
          }
          if (alt == null) {
            await karte.addGeoJsonSource(name, quelle.geojson);
          } else if (!identical(alt[name], quelle)) {
            await karte.setGeoJsonSource(name, quelle.geojson);
          }
        }
        if (alt == null) await _ebenen(karte, farben);
        _gezeigt = neu;
        _a.onAngenommen?.call(uhr.elapsed);
      } while (_nochmal);
    } on PlatformException catch (fehler) {
      // The style changed or the map closed meanwhile; the next style brings everything back
      debugPrint('Karte: ${fehler.code}');
    } finally {
      _laeuft = false;
    }
  }

  static bool _dunkel(Farben f) => f.flaeche.computeLuminance() < 0.5;

  /// The two layers together are equally dark everywhere, however far the change has come.
  static (FillLayerProperties, FillLayerProperties) _dunkelheit(
    Farben f,
    double blende,
  ) {
    final voll = _dunkel(f) ? 0.6 : 0.5;
    final neu = voll * blende;
    FillLayerProperties flaeche(double deckung) => FillLayerProperties(
      fillColor: _dunkel(f) ? '#000000' : '#0b1424',
      fillOpacity: deckung,
    );
    return (flaeche(1 - (1 - voll) / (1 - neu)), flaeche(neu));
  }

  Future<void> _blenden(MapLibreMapController karte, Farben f) async {
    final blende = _a.inhalt.dunkel.blende;
    if (blende == _blende) return;
    _blende = blende;
    final (vorher, neu) = _dunkelheit(f, blende);
    await Future.wait([
      karte.setLayerProperties('dunkel-flaeche', vorher),
      karte.setLayerProperties('dunkel-neu-flaeche', neu),
    ]);
  }

  Future<void> _ebenen(MapLibreMapController karte, Farben f) async {
    final akzent = _hex(f.akzent);
    final gefahr = _hex(f.gefahr);
    final hof = _hex(f.flaeche);
    final sperrfarbe = [
      'case',
      ['get', 'sperrt'],
      gefahr,
      akzent,
    ];

    Future<void> flaeche(String id, Object farbe, double deckung) =>
        karte.addFillLayer(
          id,
          '$id-flaeche',
          FillLayerProperties(fillColor: farbe, fillOpacity: deckung),
          enableInteraction: false,
        );
    Future<void> linie(
      String id,
      Object farbe,
      Object breite, {
      List<double>? strich,
    }) => karte.addLineLayer(
      id,
      '$id-linie',
      LineLayerProperties(
        lineColor: farbe,
        lineWidth: breite,
        lineDasharray: strich,
        lineJoin: 'round',
        lineCap: strich == null ? 'round' : 'butt',
      ),
      enableInteraction: false,
    );

    // On the dark map only much darker is seen as darker
    final dunkel = _dunkel(f);
    await flaeche(
      'aussen',
      dunkel ? '#000000' : '#0b1424',
      dunkel ? 0.65 : 0.55,
    );
    _blende = _a.inhalt.dunkel.blende;
    final (vorher, neu) = _dunkelheit(f, _blende!);
    for (final (id, eigenschaften) in [
      ('dunkel', vorher),
      ('dunkel-neu', neu),
    ]) {
      await karte.addFillLayer(
        id,
        '$id-flaeche',
        eigenschaften,
        enableInteraction: false,
      );
    }
    await linie(
      'netz-linien',
      [
        'match',
        ['get', 'art'],
        'bus',
        _hex(f.teams[4]),
        'tram',
        gefahr,
        'ubahn',
        akzent,
        'faehre',
        _hex(f.teams[2]),
        _hex(f.tinte),
      ],
      [
        'match',
        ['get', 'art'],
        'bus',
        2,
        3.5,
      ],
    );
    await karte.addSymbolLayer(
      'netz-linien',
      'netz-linien-name',
      SymbolLayerProperties(
        textField: ['get', 'name'],
        textFont: ['Noto Sans Bold'],
        textSize: 12,
        symbolPlacement: 'line',
        symbolSpacing: 220,
        textColor: _hex(f.tinte),
        textHaloColor: hof,
        textHaloWidth: 2,
      ),
      minzoom: 12,
      enableInteraction: false,
    );
    await karte.addCircleLayer(
      'netz-halte',
      'netz-halte-punkt',
      CircleLayerProperties(
        circleRadius: [
          'case',
          ['get', 'bahn'],
          6,
          4,
        ],
        circleColor: hof,
        circleStrokeColor: _hex(f.tinte),
        circleStrokeWidth: [
          'case',
          ['get', 'bahn'],
          3,
          2,
        ],
      ),
      minzoom: 11,
      enableInteraction: false,
    );
    await karte.addSymbolLayer(
      'netz-halte',
      'netz-halte-name',
      SymbolLayerProperties(
        textField: const ['get', 'name'],
        textFont: const ['Noto Sans Bold'],
        textSize: 12,
        textAnchor: 'top',
        textOffset: [0, 0.8],
        textColor: _hex(f.tinte),
        textHaloColor: hof,
        textHaloWidth: 2,
      ),
      minzoom: 14,
      enableInteraction: false,
    );
    await linie('rand', akzent, 3);
    await linie('grenze', _hex(f.tinte), 2.5, strich: [2, 2]);
    // Areas and lines of a question; the filter keeps lines from being filled
    await karte.addFillLayer(
      'skizze',
      'skizze-flaeche',
      FillLayerProperties(
        fillColor: akzent,
        fillOpacity: const [
          '*',
          0.18,
          ['get', 'kraft'],
        ],
      ),
      filter: const [
        '==',
        ['geometry-type'],
        'Polygon',
      ],
      enableInteraction: false,
    );
    await karte.addLineLayer(
      'skizze',
      'skizze-linie',
      LineLayerProperties(
        lineColor: akzent,
        lineWidth: 3.5,
        lineOpacity: const ['get', 'kraft'],
        lineJoin: 'round',
        lineCap: 'round',
      ),
      enableInteraction: false,
    );
    await karte.addCircleLayer(
      'stellen',
      'stellen-punkt',
      CircleLayerProperties(
        circleRadius: const [
          'case',
          ['get', 'hervor'],
          10,
          6,
        ],
        circleColor: [
          'case',
          const ['get', 'hervor'],
          akzent,
          hof,
        ],
        circleStrokeColor: [
          'case',
          const ['get', 'hervor'],
          hof,
          akzent,
        ],
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    await karte.addSymbolLayer(
      'stellen',
      'stellen-name',
      SymbolLayerProperties(
        textField: const ['get', 'name'],
        textFont: const ['Noto Sans Bold'],
        textSize: 13,
        textAnchor: 'top',
        textOffset: const [0, 0.9],
        textColor: _hex(f.tinte),
        textHaloColor: hof,
        textHaloWidth: 2,
      ),
      enableInteraction: false,
    );
    await flaeche('gesperrt', gefahr, 0.25);
    await linie('gesperrt', gefahr, 2.5, strich: [2, 1.5]);
    await flaeche('kreis', akzent, 0.2);
    await linie('kreis', akzent, 3);
    await karte.addSymbolLayer(
      'zone-name',
      'zone-name',
      SymbolLayerProperties(
        textField: const ['get', 'name'],
        textFont: const ['Noto Sans Bold'],
        textSize: 15,
        textAnchor: 'top',
        textOffset: const [0, 0.6],
        textAllowOverlap: true,
        textColor: _hex(f.tinte),
        textHaloColor: hof,
        textHaloWidth: 2,
      ),
      enableInteraction: false,
    );
    await flaeche('zeichnung', sperrfarbe, 0.18);
    await linie('zeichnung', sperrfarbe, 3);
    await karte.addCircleLayer(
      'punkte',
      'punkte',
      CircleLayerProperties(
        circleRadius: [
          'case',
          ['get', 'gewaehlt'],
          12,
          9,
        ],
        circleColor: [
          'case',
          ['get', 'gewaehlt'],
          akzent,
          hof,
        ],
        circleStrokeColor: [
          'case',
          ['get', 'gewaehlt'],
          hof,
          akzent,
        ],
        circleStrokeWidth: 4,
      ),
    );
    await karte.addSymbolLayer(
      'marken',
      'marken',
      const SymbolLayerProperties(
        iconImage: ['get', 'bild'],
        iconAllowOverlap: true,
        iconIgnorePlacement: true,
      ),
      enableInteraction: false,
    );
  }

  @override
  Widget build(BuildContext context) => MapLibreMap(
    styleString: _a.stil,
    initialCameraPosition: CameraPosition(
      target: _punkt(_a.start.mitte),
      zoom: _stufe(_a.start),
    ),
    // A map in a page that scrolls keeps every touch
    gestureRecognizers: const {
      Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
    },
    // North stays up: nobody gets lost with one hand on the phone
    rotateGesturesEnabled: false,
    tiltGesturesEnabled: false,
    compassEnabled: false,
    // `KartenAnsicht` shows the names itself, always and in words
    attributionEnabled: false,
    myLocationEnabled: _a.ich,
    onMapCreated: _erstellt,
    onStyleLoadedCallback: _stilDa,
    onMapClick: (_, ort) => _a.onTippen?.call(Ort(ort.longitude, ort.latitude)),
  );

  /// Zoom level at which [g] roughly fits a phone of 360 points.
  static double _stufe(Grenzen g) {
    final grad = max(g.ost - g.west, Ort(0, g.nord).y - Ort(0, g.sued).y);
    return (log(360 / max(grad, 0.001) * 0.7) / ln2).clamp(0, 17);
  }
}

LatLng _punkt(Ort o) => LatLng(o.breite, o.laenge);

LatLngBounds _rechteck(Grenzen g) => LatLngBounds(
  southwest: LatLng(g.sued, g.west),
  northeast: LatLng(g.nord, g.ost),
);

String _hex(Color farbe) =>
    '#${(farbe.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

Future<Uint8List> _markenBild(
  KartenMarke marke,
  Farben farben,
  double dichte,
) async {
  const groesse = 36.0;
  final aufnahme = ui.PictureRecorder();
  final leinwand = Canvas(aufnahme)..scale(dichte);
  maleMarke(
    leinwand,
    const Size.square(groesse),
    team: marke.team,
    farben: farben,
    buchstabe: marke.buchstabe,
  );
  final bild = await aufnahme.endRecording().toImage(
    (groesse * dichte).ceil(),
    (groesse * dichte).ceil(),
  );
  final daten = await bild.toByteData(format: ui.ImageByteFormat.png);
  bild.dispose();
  return daten!.buffer.asUint8List();
}
