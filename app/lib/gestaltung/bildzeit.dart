import 'package:flutter/scheduler.dart';
import 'package:schnapp/gestaltung/bewegung.dart';

/// Result of a measurement. Building and drawing run in parallel, so the slower of the two
/// decides whether a frame is late.
class Bildzeiten {
  new(Iterable<Duration> zeiten)
    : _ms = [for (final z in zeiten) z.inMicroseconds / 1000]..sort();

  /// The limit from docs/gestaltung.md, valid for a simple Android phone at 60 Hz in a
  /// release or profile build.
  static const grenze90 = 12.0;
  static const grenze99 = 16.7;

  /// Fewer frames say nothing.
  static const mindestens = 60;

  final List<double> _ms;

  int get anzahl => _ms.length;
  double get p50 => prozent(50);
  double get p90 => prozent(90);
  double get p99 => prozent(99);

  /// Nearest rank: at least [teil] percent of the frames took this long or less.
  double prozent(int teil) =>
      _ms.isEmpty ? 0 : _ms[(_ms.length * teil / 100).ceil() - 1];

  bool get genug => anzahl >= mindestens;
  bool get fluessig => genug && p90 <= grenze90 && p99 <= grenze99;

  @override
  String toString() =>
      'n=$anzahl p50=${p50.toStringAsFixed(1)} p90=${p90.toStringAsFixed(1)} '
      'p99=${p99.toStringAsFixed(1)} ms';
}

/// The slower of building and drawing one frame.
Duration bildzeit(FrameTiming z) =>
    z.buildDuration > z.rasterDuration ? z.buildDuration : z.rasterDuration;

/// Rounds of a measurement by hand, each with all its frames and no others. The number of a frame decides where
/// it belongs, not when its time arrives: the engine hands times over in bundles, up to a second late.
class Messrunden {
  static const laenge = Duration(seconds: 30);

  final List<_Runde> _runden = [];

  bool get laeuft => _runden.isNotEmpty && _runden.last.ende == null;

  /// Counts from the frame after [bild].
  void beginnen(int bild) {
    assert(!laeuft, 'one round at a time');
    _runden.add(_Runde(bild));
  }

  /// Counts up to the frame before [bild].
  void beenden(int bild) {
    assert(laeuft, 'no round to end');
    _runden.last.ende = bild;
  }

  void sammeln(List<FrameTiming> zeiten) {
    for (final z in zeiten) {
      for (final r in _runden) {
        if (r.gehoert(z.frameNumber)) r.zeiten.add(bildzeit(z));
      }
    }
  }

  /// The finished rounds; late times still change them.
  List<Bildzeiten> get ergebnisse => [
    for (final r in _runden)
      if (r.ende != null) Bildzeiten(r.zeiten),
  ];
}

class _Runde {
  new(this.beginn);

  final int beginn;
  int? ende;
  final List<Duration> zeiten = [];

  bool gehoert(int bild) => bild > beginn && bild < (ende ?? bild + 1);
}

/// Collects the real frame times of the phone while [waehrend] runs.
Future<Bildzeiten> messeBilder(Future<void> Function() waehrend) async {
  final zeiten = <Duration>[];
  void sammeln(List<FrameTiming> neue) => zeiten.addAll(neue.map(bildzeit));
  // The engine hands frames over in bundles, up to a second late
  const nachlauf = Dauer.messNachlauf;
  await Future<void>.delayed(nachlauf);
  SchedulerBinding.instance.addTimingsCallback(sammeln);
  try {
    await waehrend();
    await Future<void>.delayed(nachlauf);
  } finally {
    SchedulerBinding.instance.removeTimingsCallback(sammeln);
  }
  return Bildzeiten(zeiten);
}
