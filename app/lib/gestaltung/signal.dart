import 'package:flutter/foundation.dart';

/// One push of the motor or a break (`kraft` 0). `kraft` goes from 0 to 255.
typedef Puls = (int ms, int kraft);

/// Everything the phone says by vibration and sound. The sound file is `toene/<name>.wav`
/// (code/scripts/toene.py). The higher `rang` wins when two arrive at the same time.
///
/// The rhythm alone must tell the patterns apart, because simple motors know no strength
/// (`signal_test.dart`). For BA-16 the same patterns go into the notifications.
enum Signal {
  tippen(0, [(20, 90)]),
  karte(1, [(40, 160)]),
  hinweis(1, [(110, 160)]),
  countdown(1, [(60, 200)]),
  fehler(1, [(90, 200), (70, 0), (90, 200)]),

  /// Three knocks, rising.
  frage(2, [(80, 130), (100, 0), (80, 190), (100, 0), (130, 255)]),

  /// Long, short: the reverse of asking.
  antwort(2, [(260, 255), (110, 0), (80, 150)]),

  /// Swells, breaks off, hits.
  fluch(2, [(140, 80), (140, 150), (240, 255), (180, 0), (450, 255)]),

  /// Six quick ticks.
  zeitKnapp(2, [
    (60, 220),
    (90, 0),
    (60, 220),
    (90, 0),
    (60, 220),
    (90, 0),
    (60, 220),
    (90, 0),
    (60, 220),
    (90, 0),
    (60, 220),
  ]),

  /// One long push.
  rundenstart(2, [(700, 255)]),

  /// Four equal strong pushes.
  zoneVerlassen(3, [
    (260, 255),
    (130, 0),
    (260, 255),
    (130, 0),
    (260, 255),
    (130, 0),
    (260, 255),
  ]),

  /// Three heartbeats.
  endphase(3, [
    (100, 255),
    (100, 0),
    (80, 170),
    (380, 0),
    (100, 255),
    (100, 0),
    (80, 170),
    (380, 0),
    (100, 255),
    (100, 0),
    (80, 170),
  ]),

  /// Snap, snap, caught.
  gefunden(3, [(60, 220), (90, 0), (60, 220), (150, 0), (550, 255)]),
  sieg(3, [
    (90, 180),
    (100, 0),
    (90, 210),
    (100, 0),
    (90, 240),
    (100, 0),
    (500, 255),
  ]),

  /// Very long pushes, repeated.
  notfall(4, [
    (650, 255),
    (180, 0),
    (650, 255),
    (180, 0),
    (650, 255),
    (180, 0),
    (650, 255),
  ]);

  new(this.rang, this.muster);

  final int rang;
  final List<Puls> muster;

  String get datei => '$name.wav';

  Duration get laenge =>
      Duration(milliseconds: muster.fold(0, (summe, p) => summe + p.$1));

  /// For motors without strength control: neighbours melt into one push, short pushes get
  /// long enough to start the motor, breaks long enough to stop it.
  List<Puls> get fuerSchwachenMotor {
    final ergebnis = <Puls>[];
    for (final (ms, kraft) in muster) {
      final an = kraft > 0;
      if (an && ergebnis.isNotEmpty && ergebnis.last.$2 > 0) {
        ergebnis.last = (ergebnis.last.$1 + ms, 255);
      } else {
        ergebnis.add(an ? (ms < 70 ? 70 : ms, 255) : (ms < 100 ? 100 : ms, 0));
      }
    }
    return ergebnis;
  }
}

/// What the settings page (BA-07) and the role change.
@immutable
class SignalEinstellung {
  const new({
    this.ton = true,
    this.lautstaerke = 0.7,
    this.vibration = true,
    this.versteckt = false,
    this.tonImVersteck = false,
  });

  final bool ton;
  final double lautstaerke;
  final bool vibration;

  /// The own team hides right now; set by the game.
  final bool versteckt;

  /// Has to be switched on deliberately, else the phone gives the hiding place away.
  final bool tonImVersteck;

  /// 0 = silent.
  double get lautstaerkeJetzt =>
      ton && (!versteckt || tonImVersteck) ? lautstaerke.clamp(0, 1) : 0;

  /// A call for help sounds whatever is set here (D-50).
  double lautstaerkeFuer(Signal signal) => switch (signal) {
    Signal.notfall =>
      lautstaerke > 0
          ? lautstaerke.clamp(0, 1)
          : const SignalEinstellung().lautstaerke,
    _ => lautstaerkeJetzt,
  };

  SignalEinstellung copyWith({
    bool? ton,
    double? lautstaerke,
    bool? vibration,
    bool? versteckt,
    bool? tonImVersteck,
  }) => SignalEinstellung(
    ton: ton ?? this.ton,
    lautstaerke: lautstaerke ?? this.lautstaerke,
    vibration: vibration ?? this.vibration,
    versteckt: versteckt ?? this.versteckt,
    tonImVersteck: tonImVersteck ?? this.tonImVersteck,
  );
}
