import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:vibration/vibration.dart';

final signalEinstellungProvider =
    NotifierProvider<SignalEinstellungen, SignalEinstellung>(
      SignalEinstellungen.new,
    );

/// Stays on this phone, except `versteckt`: that belongs to the running game.
class SignalEinstellungen extends Notifier<SignalEinstellung> {
  @override
  SignalEinstellung build() => lesen(ref.watch(merkerProvider));

  static SignalEinstellung lesen(Merker merker) {
    const vorgabe = SignalEinstellung();
    bool an(String name, {required bool sonst}) => switch (merker.lesen(name)) {
      null => sonst,
      final w => w == 'ja',
    };
    return SignalEinstellung(
      ton: an('ton', sonst: vorgabe.ton),
      vibration: an('vibration', sonst: vorgabe.vibration),
      tonImVersteck: an('ton_im_versteck', sonst: vorgabe.tonImVersteck),
      lautstaerke:
          double.tryParse(merker.lesen('lautstaerke') ?? '') ??
          vorgabe.lautstaerke,
    );
  }

  /// Set by the game: silent as soon as the own team is in its hiding place.
  void verstecken({required bool an}) {
    if (state.versteckt != an) setzen(state.copyWith(versteckt: an));
  }

  /// Becoming silent also ends what is playing or still loading.
  void setzen(SignalEinstellung neu) {
    state = neu;
    String wort({required bool an}) => an ? 'ja' : 'nein';
    ref.read(merkerProvider)
      ..merken('ton', wort(an: neu.ton))
      ..merken('vibration', wort(an: neu.vibration))
      ..merken('ton_im_versteck', wort(an: neu.tonImVersteck))
      ..merken('lautstaerke', '${neu.lautstaerke}');
    if (neu.lautstaerkeJetzt == 0) ref.read(signalgeberProvider).verstummen();
  }
}

final motorProvider = Provider<Motor>((_) => GeraeteMotor());
final lautsprecherProvider = Provider<Lautsprecher>((ref) {
  final lautsprecher = GeraeteLautsprecher();
  ref.onDispose(() => unawaited(lautsprecher.schliessen()));
  return lautsprecher;
});

final signalgeberProvider = Provider<Signalgeber>(
  (ref) => Signalgeber(
    motor: ref.watch(motorProvider),
    lautsprecher: ref.watch(lautsprecherProvider),
    einstellung: () => ref.read(signalEinstellungProvider),
  ),
);

/// `ref.read(signalgeberProvider).geben(Signal.frage)` – the only way to vibrate or make a
/// sound. Never the only message: the view shows the same in words.
class Signalgeber {
  new({
    required this.motor,
    required this.lautsprecher,
    required this.einstellung,
    DateTime Function()? jetzt,
  }) : _jetzt = jetzt ?? DateTime.now;

  final Motor motor;
  final Lautsprecher lautsprecher;
  final SignalEinstellung Function() einstellung;
  final DateTime Function() _jetzt;

  int _rang = 0;
  DateTime _bis = DateTime.utc(1970);

  void geben(Signal signal) {
    final jetzt = _jetzt();
    if (jetzt.isBefore(_bis) && signal.rang < _rang) return;
    _rang = signal.rang;
    _bis = jetzt.add(signal.laenge);
    final e = einstellung();
    if (e.vibration) unawaited(_sicher(() => motor.vibrieren(signal)));
    final laut = e.lautstaerkeFuer(signal);
    if (laut > 0) {
      unawaited(_sicher(() => lautsprecher.spielen(signal, laut)));
    }
  }

  void verstummen() => unawaited(_sicher(lautsprecher.verstummen));

  /// A phone without motor or a busy sound system must never disturb the game.
  Future<void> _sicher(Future<void> Function() tun) async {
    try {
      await tun();
    } on Object catch (fehler, stapel) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: fehler,
          stack: stapel,
          library: 'schnapp signal',
          silent: true,
        ),
      );
    }
  }
}

// Interfaces, so tests run without a phone.
abstract interface class Motor {
  Future<void> vibrieren(Signal signal);
}

class GeraeteMotor implements Motor {
  late final Future<(bool, bool)> _kann = () async {
    return (
      await Vibration.hasVibrator(),
      await Vibration.hasAmplitudeControl(),
    );
  }();

  @override
  Future<void> vibrieren(Signal signal) async {
    final (vorhanden, regelbar) = await _kann;
    if (!vorhanden) return;
    final muster = regelbar ? signal.muster : signal.fuerSchwachenMotor;
    await Vibration.vibrate(
      // Android reads a pattern as break, push, break …; the strengths say which is which
      pattern: [0, for (final (ms, _) in muster) ms],
      intensities: regelbar ? [0, for (final (_, k) in muster) k] : const [],
      sharpness: 0.6,
    );
  }
}

abstract interface class Lautsprecher {
  Future<void> spielen(Signal signal, double lautstaerke);

  /// Stops everything, including sounds that are still loading.
  Future<void> verstummen();
  Future<void> schliessen();
}

class GeraeteLautsprecher implements Lautsprecher {
  new({@visibleForTesting Future<AudioPlayer> Function(Signal)? laden})
    : _ladenTest = laden;

  final Future<AudioPlayer> Function(Signal)? _ladenTest;

  /// Both obey the mute switch and leave music of other apps alone: iOS „ambient“, Android
  /// the channel of notifications without asking for the audio focus.
  static final kontext = AudioContext(
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.notification,
      audioFocus: AndroidAudioFocus.none,
    ),
  );

  static final _ablage = AudioCache(prefix: 'toene/');

  late final Future<void> _bereit = AudioPlayer.global.setAudioContext(kontext);
  final Map<Signal, Future<AudioPlayer>> _spieler = {};

  /// Rises with every silence; an older [spielen] must not start any more.
  int _stille = 0;

  Future<AudioPlayer> _laden(Signal signal) async {
    await _bereit;
    final spieler = AudioPlayer()..audioCache = _ablage;
    await spieler.setAudioContext(kontext);
    await spieler.setPlayerMode(PlayerMode.lowLatency);
    await spieler.setReleaseMode(ReleaseMode.stop);
    await spieler.setSource(AssetSource(signal.datei));
    return spieler;
  }

  @override
  Future<void> spielen(Signal signal, double lautstaerke) async {
    final stille = _stille;
    final spieler = await (_spieler[signal] ??= (_ladenTest ?? _laden)(signal));
    if (stille != _stille) return;
    await spieler.stop();
    await spieler.setVolume(lautstaerke);
    if (stille != _stille) return;
    await spieler.resume();
  }

  @override
  Future<void> verstummen() async {
    _stille++;
    await Future.wait([
      for (final spieler in _spieler.values.toList())
        spieler.then((s) => s.stop()),
    ]);
  }

  @override
  Future<void> schliessen() async {
    for (final spieler in _spieler.values.toList()) {
      await (await spieler).dispose();
    }
    _spieler.clear();
  }
}
