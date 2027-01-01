import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/prototyp/protokoll.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// The last test game of this phone and where the person stands in it: a figure on the map, never the phone.
@immutable
class const TestStand({
  required final String spiel,
  required final int takt,
  final Ort? ort,
  final Ort? ziel,
});

/// Walks through a test game. Remembered on the phone, so that the real location never starts for one, not
/// even without network.
class Testspiel extends Notifier<TestStand?> {
  static const _name = 'testspiel';

  /// As fast as the simulated players, by the clock of the game.
  static const tempo = 1.4;
  static const schritt = Duration(seconds: 1);
  static const genauigkeit = 5.0;

  Timer? _gehen;
  LiveStand _stand = const LiveStand();

  @override
  TestStand? build() {
    ref.onDispose(() => _gehen?.cancel());
    return switch (ref.read(merkerProvider).lesen(_name)?.split(' ')) {
      [final spiel, final takt] => TestStand(
        spiel: spiel,
        takt: int.parse(takt),
      ),
      _ => null,
    };
  }

  void merken(String spiel, int takt) {
    if (state?.spiel == spiel) return;
    _gehen?.cancel();
    ref.read(merkerProvider).merken(_name, '$spiel $takt');
    state = TestStand(spiel: spiel, takt: takt);
  }

  /// With every change of the open game: is it a test, and where does the figure begin?
  void folgen(String spiel, LiveStand stand) {
    if (stand.takt > 1) merken(spiel, stand.takt);
    final alt = state;
    if (alt == null || alt.spiel != spiel) return;
    _stand = stand;
    if (alt.ort != null) return;
    final sicht = stand.sicht;
    final ich = sicht?.spieler[stand.konto];
    final zuletzt = sicht?.orte[ich is Map ? ich['team'] : null];
    final wo = zuletzt is Map ? zuletzt['ort'] : sicht?.runde?['startpunkt'];
    final ort = switch (wo) {
      {'lat': final num lat, 'lon': final num lon} => Ort(
        lon.toDouble(),
        lat.toDouble(),
      ),
      _ => null,
    };
    if (ort != null) state = _mit(alt, ort, null);
  }

  void geheZu(Ort ziel) {
    final alt = state;
    final ort = alt?.ort;
    if (alt == null || ort == null) return;
    state = _mit(alt, ort, ziel.nahe(ort));
    _gehen?.cancel();
    _gehen = Timer.periodic(schritt, (_) => _weiter());
  }

  void _weiter() {
    final alt = state;
    final (ort, ziel) = (alt?.ort, alt?.ziel);
    if (alt == null || ort == null || ziel == null) return _gehen?.cancel();
    final weg = entfernung(ort, ziel);
    final teil = min(1, tempo * alt.takt * schritt.inSeconds / max(weg, 0.01));
    if (teil == 1) _gehen?.cancel();
    state = _mit(
      alt,
      Ort(
        ort.laenge + (ziel.laenge - ort.laenge) * teil,
        ort.breite + (ziel.breite - ort.breite) * teil,
      ),
      teil == 1 ? null : ziel,
    );
  }

  static TestStand _mit(TestStand alt, Ort ort, Ort? ziel) =>
      TestStand(spiel: alt.spiel, takt: alt.takt, ort: ort, ziel: ziel);

  /// Place of the figure as the system would report it, with the clock of the game.
  Position? get position {
    final ort = state?.ort;
    if (ort == null) return null;
    return Position(
      longitude: ort.laenge,
      latitude: ort.breite,
      timestamp: _stand.jetzt(),
      accuracy: genauigkeit,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
      isMocked: true,
    );
  }
}

final testspielProvider = NotifierProvider<Testspiel, TestStand?>(
  Testspiel.new,
);

/// Whether the open game is a test game.
final imTestspielProvider = Provider<bool>((ref) {
  final offen = ref.watch(offenesSpielProvider);
  return offen != null &&
      offen == ref.watch(testspielProvider.select((t) => t?.spiel));
});

/// Where the figure stands and goes; null outside a test game.
final testFigurProvider = Provider<TestStand?>(
  (ref) => ref.watch(imTestspielProvider) ? ref.watch(testspielProvider) : null,
);

/// The phone for everything that needs a place in a game: in a test game the figure takes its part.
final ortungsGeraetProvider = Provider<Geraet>(
  (ref) => ref.watch(imTestspielProvider)
      ? TestGeraet(ref.read(testspielProvider.notifier))
      : ref.watch(geraetProvider),
);

class TestGeraet(final Testspiel _figur) extends Geraet {
  @override
  Future<Position> standort() async =>
      _figur.position ?? (throw StateError('no place yet'));

  @override
  Stream<Position> ortung(LocationSettings einstellungen) async* {
    yield* Stream.value(_figur.position).where((p) => p != null).cast();
    yield* Stream.periodic(
      Testspiel.schritt,
      (_) => _figur.position,
    ).where((p) => p != null).cast();
  }

  /// The battery of the phone plays no part: nothing is located.
  @override
  Future<AkkuStand?> akku() async => null;
}

/// Short guidance while playing. Goes off by itself after the first test game played to its end.
class TestTipps extends Notifier<bool> {
  static const _name = 'test_tipps_aus';

  @override
  bool build() => ref.read(merkerProvider).lesen(_name) == null;

  void setzen({required bool an}) {
    if (an == state) return;
    ref.read(merkerProvider).merken(_name, an ? null : 'ja');
    state = an;
  }
}

final testTippsProvider = NotifierProvider<TestTipps, bool>(TestTipps.new);
