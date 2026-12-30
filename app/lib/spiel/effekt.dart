import 'dart:math';

import 'package:flutter/animation.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fragen.dart';

/// The visuals of an answer on the map: first what was asked becomes visible, then the area it rules out
/// gets dark. Pure pictures of a moment `t` from 0 to 1; the last one is the map as it stays.
class AntwortEffekt {
  new({
    required this.frage,
    required this.flaeche,
    required this.vorher,
    required this._orte,
    required this._gebiet,
    this._startpunkt,
  });

  /// More rings than this only confuse.
  static const _hoechstens = 12;

  final Frage frage;
  final AntwortFlaeche flaeche;

  /// All areas before this answer.
  final GeoJson? vorher;
  final List<Spielort> _orte;
  final Grenzen _gebiet;

  /// Of the round: „Reichweite“ is the same wherever it is asked.
  final Ort? _startpunkt;

  static double _teil(double t, double von, double bis, [Curve? kurve]) =>
      (kurve ?? Kurve.kommen).transform(((t - von) / (bis - von)).clamp(0, 1));

  /// How far the darkness has come.
  double blende(double t) => _teil(t, 0.6, 0.92, Kurve.wechsel);

  /// The sketch leaves together with the arrival of the darkness.
  double _kraft(double t) => 1 - _teil(t, 0.8, 1);

  late final List<Spielort> _nah = () {
    final ort = flaeche.ort;
    if (ort == null) return const <Spielort>[];
    return ([..._orte]..sort(
          (a, b) => entfernung(ort, a.ort).compareTo(entfernung(ort, b.ort)),
        ))
        .take(_hoechstens)
        .toList();
  }();

  /// Where the camera should look.
  Grenzen get blick {
    final ort = flaeche.ort;
    if (ort == null || frage.art != FragenArt.radar) return _gebiet;
    final um = Grenzen.um(kreis(ort, frage.radius, ecken: 8));
    return um.ost - um.west < _gebiet.ost - _gebiet.west ? um : _gebiet;
  }

  /// The places the sketch is about. The same list until the end, so the map gets it only once.
  List<KartenStelle> stellen(double t) => t < 0.95 ? _stellen : const [];

  late final List<KartenStelle> _stellen = [
    if (flaeche.start case final start? when frage.art == FragenArt.thermometer)
      KartenStelle(start, ''),
    if (frage.ortsart != null)
      for (final o in _nah)
        KartenStelle(
          o.ort,
          o.name,
          hervor: o.ort == _ziel || o.name == _antwortOrt,
        ),
    if (_mittelpunkt case final ort?) KartenStelle(ort, '', hervor: true),
  ];

  String? get _antwortOrt => switch (frage.antwort) {
    {'ort': final String name} => name,
    _ => null,
  };

  List<KartenForm> formen(double t) {
    final ort = _mittelpunkt;
    final kraft = _kraft(t);
    if (ort == null || kraft == 0) return const [];
    return switch (frage.art) {
      FragenArt.radar => _radar(ort, t, kraft),
      FragenArt.thermometer => _thermometer(ort, t, kraft),
      FragenArt.vergleich => _vergleich(ort, t, kraft),
      FragenArt.entfernung => _entfernung(ort, t, kraft),
      FragenArt.tentakel => _tentakel(ort, t, kraft),
      FragenArt.reichweite => _reichweite(ort, t, kraft),
      _ => const [],
    };
  }

  /// Three waves one after the other run out to the edge of the circle.
  List<KartenForm> _radar(Ort ort, double t, double kraft) => [
    for (var i = 0; i < 3; i++)
      if (_teil(t, i * 0.1, 0.4 + i * 0.1) case final w when w > 0)
        KartenForm(
          kreis(ort, max(1, frage.radius * w), ecken: 72),
          flaeche: true,
          kraft: kraft * (i == 0 ? 1 : (1 - w) * 0.8),
        ),
  ];

  Ort? get _mittelpunkt =>
      frage.art == FragenArt.reichweite ? _startpunkt : flaeche.ort;

  /// Rings leave the start point one after the other, as far as the game area goes.
  List<KartenForm> _reichweite(Ort start, double t, double kraft) {
    final weit = max(
      entfernung(
            Ort(_gebiet.west, _gebiet.sued),
            Ort(_gebiet.ost, _gebiet.nord),
          ) /
          2,
      1,
    );
    return [
      for (var i = 0; i < 4; i++)
        if (_teil(t, i * 0.1, 0.45 + i * 0.1) case final w when w > 0)
          KartenForm(
            kreis(start, max(1, weit * w), ecken: 72),
            kraft: kraft * (1 - w * 0.5),
          ),
    ];
  }

  /// The way draws itself, then the line that divides the map.
  List<KartenForm> _thermometer(Ort ort, double t, double kraft) {
    final start = flaeche.start?.nahe(ort);
    if (start == null) return const [];
    final weg = _teil(t, 0, 0.3);
    final quer = _teil(t, 0.3, 0.6);
    final (dx, dy) = (ort.laenge - start.laenge, ort.y - start.y);
    final lang = sqrt(dx * dx + dy * dy);
    final weit = max(_gebiet.ost - _gebiet.west, lang) * 1.5 * quer;
    final (mx, my) = ((ort.laenge + start.laenge) / 2, (ort.y + start.y) / 2);
    return [
      KartenForm([start, _auf(start, ort, weg)], kraft: kraft),
      if (quer > 0 && lang > 0)
        KartenForm([
          Ort.vonKarte(mx - dy / lang * weit, my + dx / lang * weit),
          Ort.vonKarte(mx + dy / lang * weit, my - dx / lang * weit),
        ], kraft: kraft),
    ];
  }

  /// A line to the place that was named, which then answers with a ring.
  List<KartenForm> _vergleich(Ort ort, double t, double kraft) {
    final ziel = _ziel;
    if (ziel == null) return const [];
    final ring = _teil(t, 0.3, 0.6);
    return [
      KartenForm([ort, _auf(ort, ziel, _teil(t, 0, 0.3))], kraft: kraft),
      if (ring > 0)
        KartenForm(
          kreis(ziel, max(1, entfernung(ort, ziel) * 0.4 * ring), ecken: 48),
          flaeche: true,
          kraft: kraft,
        ),
    ];
  }

  /// The own distance as a ring, then the same ring around every place of the kind.
  List<KartenForm> _entfernung(Ort ort, double t, double kraft) {
    if (_nah.isEmpty) return const [];
    final weit = entfernung(ort, _nah.first.ort);
    final eigen = _teil(t, 0, 0.3);
    final andere = _teil(t, 0.3, 0.6);
    return [
      KartenForm([ort, _auf(ort, _nah.first.ort, eigen)], kraft: kraft),
      if (andere > 0)
        for (final o in _nah)
          KartenForm(
            kreis(o.ort, max(1, weit * andere), ecken: 48),
            flaeche: true,
            kraft: kraft,
          ),
    ];
  }

  /// Arms grow to every place within reach; only the one of the answer stays.
  List<KartenForm> _tentakel(Ort ort, double t, double kraft) {
    final arme = _teil(t, 0, 0.35);
    final wahl = _teil(t, 0.35, 0.6);
    final antwort = _antwortOrt;
    return [
      KartenForm(
        kreis(ort, max(1, frage.reichweite * arme), ecken: 72),
        kraft: kraft * 0.5,
      ),
      for (final o in _nah)
        if (entfernung(ort, o.ort) <= frage.reichweite)
          KartenForm([
            ort,
            _auf(ort, o.ort, o.name == antwort ? arme : arme * (1 - wahl)),
          ], kraft: kraft),
    ];
  }

  /// Several places may share a name; the question means the nearest one.
  Ort? get _ziel => naechster([
    for (final o in _orte)
      if (o.name == frage.ziel) o,
  ], flaeche.ort)?.$1.ort;

  static Ort _auf(Ort a, Ort b, double teil) {
    final ziel = b.nahe(a);
    return Ort.vonKarte(
      a.laenge + (ziel.laenge - a.laenge) * teil,
      a.y + (ziel.y - a.y) * teil,
    );
  }
}
