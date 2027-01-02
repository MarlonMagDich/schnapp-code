import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:schnapp/gestaltung/signal.dart';

/// Kinds of notifications as the settings show them; `SCHALTER` in the server's `mitteilungen.py`, in the same
/// order (`test_mitteilungen.py` compares them). Everything about them: docs/benachrichtigungen.md.
enum Schalter {
  frage(Signal.frage, Dringlichkeit.dringend),
  antwort(Signal.antwort, Dringlichkeit.hoch),
  fluch(Signal.fluch, Dringlichkeit.dringend),
  zeit(Signal.zeitKnapp, Dringlichkeit.dringend),
  zone(Signal.zoneVerlassen, Dringlichkeit.dringend),
  sucher(Signal.endphase, Dringlichkeit.dringend),
  fund(Signal.gefunden, Dringlichkeit.dringend),
  runde(Signal.rundenstart, Dringlichkeit.hoch),
  pause(Signal.hinweis, Dringlichkeit.hoch),
  regeln(Signal.hinweis, Dringlichkeit.normal),
  chat(Signal.hinweis, Dringlichkeit.normal),
  ortung(Signal.hinweis, Dringlichkeit.hoch),

  /// Cannot be switched off.
  notfall(Signal.notfall, Dringlichkeit.dringend);

  new(this.signal, this.stufe);

  final Signal signal;
  final Dringlichkeit stufe;

  bool get abschaltbar => this != notfall;
}

enum Dringlichkeit {
  normal(
    Importance.defaultImportance,
    Priority.defaultPriority,
    InterruptionLevel.active,
  ),
  hoch(Importance.high, Priority.high, InterruptionLevel.active),
  dringend(Importance.high, Priority.high, InterruptionLevel.timeSensitive);

  new(this.wichtig, this.vorrang, this.unterbrechung);

  final Importance wichtig;

  /// The same for Android before version 8.
  final Priority vorrang;
  final InterruptionLevel unterbrechung;
}

/// What can be done right in the notification; `AKTIONEN` on the server.
enum MitteilungsAktion { oeffnen, frage, foto, antwort, karten, fund, chat }

/// Ids on the phone, one per subject, so that a newer notification takes the place of the older one; `THEMEN` on
/// the server.
abstract final class Thema {
  static const frage = 1;
  static const antwort = 2;
  static const fluch = 3;
  static const zone = 4;
  static const sucher = 5;
  static const fund = 6;
  static const runde = 7;
  static const pause = 8;
  static const regeln = 9;
  static const chatTeam = 10;
  static const chatAlle = 11;
  static const ortung = 12;
  static const notfall = 13;
  static const zeitVersteck = 20;

  /// Stands for the reminders of all questions; each one has the number of its question as id.
  static const zeitFrage = 21;

  /// What the server sends; planned ones are not among them.
  static const Set<int> gesendet = {
    ...{frage, antwort, fluch, zone, sucher, fund, runde, pause, regeln},
    ...{chatTeam, chatAlle, ortung, notfall},
  };

  static const _fragen = 0x10000000;

  /// Opaque number of a question; `fragennummer` on the server works out the same.
  static int nummer(String spiel, int runde, String fuer, int nr) {
    final summe = sha256.convert(utf8.encode('$spiel/$runde/$fuer/$nr'));
    return _fragen + int.parse('$summe'.substring(0, 7), radix: 16);
  }

  /// Whether taking away [thema] also means the notification [id].
  static bool meint(int thema, int id) =>
      id == thema || thema == zeitFrage && id >= _fragen;

  /// The subject a visible event belongs to if it notifies somebody (`FOLGEN` on the server).
  static const Map<String, int> jeEreignis = {
    'regeln_geaendert': regeln,
    'runde_begonnen': runde,
    'abgesetzt': runde,
    'absetzen_zurueckgenommen': runde,
    'ortung_still': ortung,
    'mitte_gesetzt': runde,
    'versteckzeit_verlaengert': runde,
    'suche_begonnen': runde,
    'zone_verlassen': zone,
    'versteckzeit_steht': zone,
    'sucher_in_zone': sucher,
    'endphase_begonnen': sucher,
    'endphase_vorbei': sucher,
    'platz_verlassen': zone,
    'frage_gestellt': frage,
    'antwort_gesendet': antwort,
    'karten_gezogen': frage,
    'frage_vetiert': antwort,
    'frage_verfallen': antwort,
    'umzug_begonnen': runde,
    'fluch_verhaengt': fluch,
    'fluch_beendet': fluch,
    'fund_gemeldet': fund,
    'fund_bestritten': fund,
    'fund_verworfen': fund,
    'fund_bestaetigt': fund,
    'schluss_erreicht': fund,
    'runde_beendet': runde,
    'spiel_beendet': runde,
    'pause_begonnen': pause,
    'pause_beendet': pause,
    'nachtruhe_begonnen': pause,
    'nachtruhe_beendet': pause,
    'notfall_ausgeloest': notfall,
    'notfall_beendet': notfall,
  };
}

@immutable
class const Mitteilung({
  required final String spiel,
  required final int thema,
  required final String titel,
  required final String text,
  required final Schalter schalter,
  final MitteilungsAktion aktion = MitteilungsAktion.oeffnen,

  /// The own team hides: no sound.
  final bool leise = false,

  /// Somebody needs help: sounds whatever the settings say, also in the hiding place.
  final bool alarm = false,

  /// Number of the question it is about, see [Thema.nummer].
  final int? frage,
}) {
  /// From a push message; null: only tidies up, or comes from a newer server.
  static Mitteilung? von(Map<String, dynamic> daten) {
    final schalter = Schalter.values.asNameMap()[daten['schalter']];
    final thema = int.tryParse('${daten['nr']}');
    if (schalter == null || thema == null) return null;
    return Mitteilung(
      spiel: '${daten['spiel']}',
      thema: thema,
      titel: '${daten['titel']}',
      text: '${daten['text']}',
      schalter: schalter,
      aktion:
          MitteilungsAktion.values.asNameMap()[daten['aktion']] ??
          MitteilungsAktion.oeffnen,
      leise: daten['leise'] == '1',
      alarm: daten['alarm'] == '1',
      frage: int.tryParse('${daten['frage']}'),
    );
  }

  /// Grows with every message of the server; null: from an older one.
  static int? folge(Map<String, dynamic> daten) =>
      int.tryParse('${daten['folge']}');

  /// Subjects a push message declares out of date.
  static Set<int> ueberholt(Map<String, dynamic> daten) => {
    for (final nr in '${daten['weg'] ?? ''}'.split(',')) ?int.tryParse(nr),
  };
}

/// A channel of Android. Sound and vibration of a channel can never be changed, so every combination has its
/// own; only those the settings need now exist on the phone.
@immutable
class const Kanal(
  final Schalter schalter, {
  required final bool ton,
  required final bool vibration,
}) {
  factory von(
    Schalter schalter,
    SignalEinstellung e, {
    required bool leise,
    bool alarm = false,
  }) => Kanal(schalter, ton: alarm || e.ton && !leise, vibration: e.vibration);

  /// All the settings need: for outside, for the hiding place and for the alarm.
  static Set<Kanal> alle(SignalEinstellung e) => {
    for (final s in Schalter.values)
      for (final leise in const [false, true]) Kanal.von(s, e, leise: leise),
    Kanal.von(Schalter.notfall, e, leise: false, alarm: true),
  };

  static const vorsatz = 'spiel_';

  String get id =>
      '$vorsatz${schalter.name}_${ton ? 't' : ''}${vibration ? 'v' : ''}';

  /// Name of the sound among the resources of Android, which know no capitals (`toene.py`).
  String get klang => schalter.signal.name.replaceAllMapped(
    RegExp('[A-Z]'),
    (m) => '_${m[0]!.toLowerCase()}',
  );

  /// Android wants a break first.
  Int64List get muster => Int64List.fromList([
    0,
    for (final (ms, _) in schalter.signal.fuerSchwachenMotor) ms,
  ]);

  @override
  bool operator ==(Object other) => other is Kanal && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
