import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/fragen.dart';

enum KartenSorte {
  zeit(Icons.schedule),
  power(Icons.shield_outlined),
  fluch(Icons.bolt),

  /// From a newer server.
  unbekannt(Icons.help_outline);

  new(this.icon);

  factory von(String? code) =>
      values.asNameMap()[code] ?? KartenSorte.unbekannt;

  final IconData icon;

  Color farbe(Farben farben) => switch (this) {
    zeit => farben.gut,
    power => farben.teams[1],
    fluch => farben.gefahr,
    unbekannt => farben.gedaempft,
  };
}

/// A single card, called `<art>-<number>` by the server, or the kind alone. Words and numbers of the deck are in
/// `kartenArten`, written from the server code.
class const Karte(final String name) {
  String get code => name.contains('-') ? name.split('-').first : name;
  KartenArt? get art => kartenArten[code];
  KartenSorte get sorte => KartenSorte.von(art?.sorte);
  int get bonus => art?.bonusMin ?? 0;

  String titel(Texte t) => art?.titel ?? t.kartenUnbekannt;
  String text(Texte t) => art?.text ?? t.kartenUnbekanntText;

  IconData get icon => switch (code) {
    'veto' => Icons.block,
    'wuerfel' => Icons.casino_outlined,
    'tausch' => Icons.swap_horiz,
    'tasche' => Icons.work_outline,
    'doppelt' => Icons.content_copy,
    'umzug' => Icons.moving,
    'treppenfluch' => Icons.stairs_outlined,
    'touristenfluch' => Icons.photo_camera_outlined,
    'schweigefluch' => Icons.speaker_notes_off_outlined,
    'wurzelfluch' => Icons.no_transfer,
    'fluesterfluch' => Icons.volume_down,
    'gaensefluch' => Icons.directions_walk,
    'reimfluch' => Icons.lyrics_outlined,
    'kompassfluch' => Icons.map_outlined,
    'baumfluch' => Icons.park_outlined,
    'statuenfluch' => Icons.accessibility_new,
    'farbenfluch' => Icons.palette_outlined,
    'zahlenfluch' => Icons.pin_outlined,
    _ => sorte.icon,
  };
}

/// Cards that were drawn and wait for the choice.
typedef Ziehung = ({int nr, List<Karte> karten, int behalten});

/// A curse on the team `fuer`. `bis`: game clock in seconds, null until the photo is there.
typedef Fluch = ({int nr, Karte karte, String fuer, num? bis, bool foto});

typedef Beweis = ({int nr, Karte karte, String fuer, String foto});

List<Karte> handAus(Map<String, dynamic>? runde) => [
  for (final k in runde?['hand'] as List? ?? const []) Karte(k as String),
];

/// What the hand would count now. The server leaves out cards that are switched off (S-145).
int zeitbonusAus(Map<String, dynamic>? runde) =>
    (runde?['zeitbonus_min'] as num?)?.toInt() ??
    handAus(runde).fold(0, (summe, k) => summe + k.bonus);

int handlimitAus(Map<String, dynamic>? runde) =>
    (runde?['handlimit'] as num?)?.toInt() ?? 0;

List<Ziehung> ziehungenAus(Map<String, dynamic>? runde) => [
  for (final z
      in (runde?['ziehungen'] as List? ?? const [])
          .cast<Map<String, dynamic>>())
    (
      nr: (z['nr'] as num).toInt(),
      karten: [for (final k in z['karten'] as List) Karte(k as String)],
      behalten: (z['behalten'] as num).toInt(),
    ),
];

List<Fluch> fluecheAus(Map<String, dynamic>? runde) => [
  for (final f
      in (runde?['flueche'] as List? ?? const []).cast<Map<String, dynamic>>())
    (
      nr: (f['nr'] as num).toInt(),
      karte: Karte(f['art'] as String),
      fuer: f['fuer'] as String,
      bis: f['bis_s'] as num?,
      foto: f['bis_s'] == null,
    ),
];

List<Beweis> beweiseAus(Map<String, dynamic>? runde) => [
  for (final b
      in (runde?['beweise'] as List? ?? const []).cast<Map<String, dynamic>>())
    (
      nr: (b['nr'] as num).toInt(),
      karte: Karte(b['art'] as String),
      fuer: b['fuer'] as String,
      foto: b['foto'] as String,
    ),
];

/// Why the hiders cannot play or choose now; null: they can (S-45, S-133).
String? kartenGesperrt(Texte t, SpielSicht sicht) {
  final funde = (sicht.runde?['funde'] as Map? ?? const {}).values;
  if (funde.any((f) => (f as Map)['stand'] != 'bestaetigt')) {
    return t.karteFund;
  }
  return sicht.stopps.isEmpty ? null : t.karteSteht;
}

/// The questions a card can be about, with the team that asked.
List<(String, Frage)> frageZiele(Map<String, dynamic>? runde) => [
  for (final MapEntry(:key, :value) in offeneAus(runde).entries) (key, value),
];
