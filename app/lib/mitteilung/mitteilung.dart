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
  static const zone = 4;
  static const chatTeam = 10;
  static const chatAlle = 11;
  static const zeitVersteck = 20;
  static const zeitFrage = 21;

  static const Set<int> geplant = {zeitVersteck, zeitFrage};
  static const Set<int> alle = {
    ...{1, 2, 3, zone, 5, 6, 7, 8, 9, chatTeam, chatAlle, 12, 13},
    ...geplant,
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
    );
  }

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
  }) => Kanal(
    schalter,
    ton: e.ton && (!leise || e.tonImVersteck || schalter == Schalter.notfall),
    vibration: e.vibration,
  );

  /// All the settings need: for outside and for the hiding place.
  static Set<Kanal> alle(SignalEinstellung e) => {
    for (final s in Schalter.values)
      for (final leise in const [false, true]) Kanal.von(s, e, leise: leise),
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
