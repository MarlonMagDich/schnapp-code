import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';

class _Protokoll implements Motor, Lautsprecher {
  final vibriert = <Signal>[];
  final gespielt = <(Signal, double)>[];
  bool kaputt = false;
  int verstummt = 0;

  @override
  Future<void> vibrieren(Signal signal) async {
    if (kaputt) throw PlatformException(code: 'kaputt');
    vibriert.add(signal);
  }

  @override
  Future<void> spielen(Signal signal, double lautstaerke) async =>
      gespielt.add((signal, lautstaerke));

  @override
  Future<void> verstummen() async => verstummt++;

  @override
  Future<void> schliessen() async {}
}

class _Spieler implements AudioPlayer {
  final aufrufe = <String>[];

  @override
  Future<void> stop() async => aufrufe.add('stop');

  @override
  Future<void> setVolume(double volume) async => aufrufe.add('volume');

  @override
  Future<void> resume() async => aufrufe.add('resume');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What a hand in the pocket can tell apart: short, middle, long pushes and long breaks.
String rhythmus(List<Puls> muster) => [
  for (final (ms, kraft) in muster)
    if (kraft == 0) ...[
      if (ms >= 300) '_',
    ] else if (ms < 150)
      '.'
    else if (ms < 400)
      '-'
    else
      '=',
].join();

void main() {
  test('important patterns differ in rhythm even without strength', () {
    final wichtig = Signal.values.where(
      (s) => s.rang >= 2 || s == Signal.fehler,
    );
    final rhythmen = {
      for (final s in wichtig) s.name: rhythmus(s.fuerSchwachenMotor),
    };
    expect(
      rhythmen.values.toSet(),
      hasLength(rhythmen.length),
      reason: '$rhythmen',
    );
  });

  test('pushes are long enough for a weak motor, patterns stay short', () {
    for (final s in Signal.values) {
      expect(s.muster.first.$2, greaterThan(0));
      for (final (i, (ms, kraft)) in s.fuerSchwachenMotor.indexed) {
        expect(kraft > 0, i.isEven, reason: s.name);
        expect(ms, greaterThanOrEqualTo(kraft > 0 ? 70 : 100));
      }
      expect(s.laenge, lessThan(const Duration(milliseconds: 3300)));
    }
  });

  test('every signal has its sound and no file is left over', () {
    final dateien = {
      for (final d in Directory('toene').listSync()) d.uri.pathSegments.last,
    };
    expect(dateien, {
      for (final s in Signal.values) s.datei,
      GeraeteAusgabe.stille,
    });
  });

  group('signal giver', () {
    late _Protokoll geraet;
    late SignalEinstellung einstellung;
    late DateTime uhr;
    late Signalgeber geber;
    setUp(() {
      geraet = _Protokoll();
      einstellung = const SignalEinstellung();
      uhr = DateTime.utc(2027);
      geber = Signalgeber(
        motor: geraet,
        lautsprecher: geraet,
        einstellung: () => einstellung,
        jetzt: () => uhr,
      );
    });

    test('hiding is silent by default, vibration stays', () {
      einstellung = einstellung.copyWith(versteckt: true);
      geber.geben(Signal.frage);
      expect(geraet.vibriert, [Signal.frage]);
      expect(geraet.gespielt, isEmpty);
      einstellung = einstellung.copyWith(tonImVersteck: true);
      geber.geben(Signal.frage);
      expect(geraet.gespielt, [(Signal.frage, 0.7)]);
    });

    test('sound, volume and vibration are separate', () {
      einstellung = const SignalEinstellung(vibration: false, lautstaerke: 0.2);
      geber.geben(Signal.karte);
      expect(geraet.vibriert, isEmpty);
      expect(geraet.gespielt, [(Signal.karte, 0.2)]);
      einstellung = const SignalEinstellung(ton: false, tonImVersteck: true);
      geber.geben(Signal.karte);
      expect(geraet.vibriert, [Signal.karte]);
      expect(geraet.gespielt, hasLength(1));
    });

    test('a call for help sounds whatever is set', () {
      einstellung = const SignalEinstellung(
        ton: false,
        lautstaerke: 0,
        versteckt: true,
      );
      geber
        ..geben(Signal.frage)
        ..geben(Signal.notfall);
      expect(geraet.gespielt, [(Signal.notfall, 0.7)]);
    });

    test('something small does not interrupt something important', () {
      geber
        ..geben(Signal.notfall)
        ..geben(Signal.tippen);
      expect(geraet.vibriert, [Signal.notfall]);
      uhr = uhr.add(Signal.notfall.laenge);
      geber.geben(Signal.tippen);
      expect(geraet.vibriert.last, Signal.tippen);
    });

    test('a broken motor is reported, the sound still plays', () async {
      final gemeldet = <FlutterErrorDetails>[];
      final vorher = FlutterError.onError;
      FlutterError.onError = gemeldet.add;
      geraet.kaputt = true;
      geber.geben(Signal.frage);
      await pumpEventQueue();
      FlutterError.onError = vorher;
      expect(gemeldet, hasLength(1));
      expect(geraet.gespielt, hasLength(1));
    });
  });

  test('muting and hiding stop what is playing', () {
    final geraet = _Protokoll();
    final raum = ProviderContainer(
      overrides: [
        motorProvider.overrideWithValue(geraet),
        lautsprecherProvider.overrideWithValue(geraet),
      ],
    );
    addTearDown(raum.dispose);
    final wahl = raum.read(signalEinstellungProvider.notifier);
    raum.read(signalgeberProvider).geben(Signal.gefunden);
    wahl.setzen(const SignalEinstellung(lautstaerke: 0.3));
    expect(geraet.verstummt, 0);
    wahl.setzen(const SignalEinstellung(ton: false));
    expect(geraet.verstummt, 1);
    wahl.setzen(const SignalEinstellung(versteckt: true));
    expect(geraet.verstummt, 2);
    wahl.setzen(const SignalEinstellung(lautstaerke: 0));
    expect(geraet.verstummt, 3);
  });

  test('a sound that is still loading stays silent after muting', () async {
    final geladen = Completer<AudioPlayer>();
    final spieler = _Spieler();
    final lautsprecher = GeraeteLautsprecher(laden: (_) => geladen.future);
    final spielt = lautsprecher.spielen(Signal.gefunden, 0.7);
    final still = lautsprecher.verstummen();
    geladen.complete(spieler);
    await Future.wait([spielt, still]);
    expect(spieler.aufrufe, isNot(contains('resume')));

    await lautsprecher.spielen(Signal.gefunden, 0.7);
    expect(spieler.aufrufe.last, 'resume');
    await lautsprecher.verstummen();
    expect(spieler.aufrufe.last, 'stop');
  });

  test('sound context: obeys the mute switch, leaves other music alone', () {
    final k = GeraeteLautsprecher.kontext;
    expect(k.iOS.category, AVAudioSessionCategory.ambient);
    expect(k.android.audioFocus, AndroidAudioFocus.none);
    expect(k.android.usageType, AndroidUsageType.notification);
  });

  group('what the plugin gets', () {
    final aufrufe = <MethodCall>[];
    void geraet({required bool regelbar}) {
      TestWidgetsFlutterBinding.ensureInitialized();
      aufrufe.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('vibration'), (
            a,
          ) async {
            aufrufe.add(a);
            return !(a.method == 'hasAmplitudeControl') || regelbar;
          });
    }

    for (final regelbar in [true, false]) {
      test('strength control: $regelbar', () async {
        geraet(regelbar: regelbar);
        await GeraeteMotor().vibrieren(Signal.fluch);
        final werte = aufrufe.last.arguments as Map;
        expect(aufrufe.last.method, 'vibrate');
        expect(
          werte['pattern'],
          regelbar ? [0, 140, 140, 240, 180, 450] : [0, 520, 180, 450],
        );
        expect(
          werte['intensities'],
          regelbar ? [0, 80, 150, 255, 0, 255] : isEmpty,
        );
      });
    }
  });
}
