import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/prototyp/profil.dart';
import 'package:schnapp/prototyp/protokoll.dart';

@immutable
class Messung {
  const new({
    required this.profil,
    required this.beginn,
    this.punkte = 0,
    this.letzter,
    this.genauigkeit,
    this.laengsterAbstand = Duration.zero,
    this.fehler = false,
  });

  final OrtungsProfil profil;
  final DateTime beginn;
  final int punkte;
  final DateTime? letzter;
  final double? genauigkeit;
  final Duration laengsterAbstand;

  /// The phone reported trouble since the last fix, e.g. location switched off.
  final bool fehler;

  Messung mitPunkt(DateTime zeit, double genauigkeit) {
    final abstand = zeit.difference(letzter ?? beginn);
    return Messung(
      profil: profil,
      beginn: beginn,
      punkte: punkte + 1,
      letzter: zeit,
      genauigkeit: genauigkeit,
      laengsterAbstand: abstand > laengsterAbstand ? abstand : laengsterAbstand,
    );
  }

  Messung mitFehler() => Messung(
    profil: profil,
    beginn: beginn,
    punkte: punkte,
    letzter: letzter,
    genauigkeit: genauigkeit,
    laengsterAbstand: laengsterAbstand,
    fehler: true,
  );
}

/// The running measurement, `null` when nothing is located.
class MessungSteuerung extends Notifier<Messung?> {
  StreamSubscription<Position>? _ortung;
  StreamSubscription<SperrStand>? _sperre;
  Protokoll? _protokoll;
  AppLifecycleListener? _leben;
  AppZustand _app = AppZustand.vordergrund;

  /// Fixes are written one after the other, although the battery level comes asynchronously.
  Future<void> _reihe = Future.value();
  bool _startet = false;

  Geraet get _geraet => ref.read(geraetProvider);

  @override
  Messung? build() {
    ref.onDispose(() {
      unawaited(_ortung?.cancel());
      unawaited(_sperre?.cancel());
      _leben?.dispose();
    });
    return null;
  }

  Future<void> starten(
    OrtungsProfil profil, {
    required String titel,
    required String text,
  }) async {
    if (state != null || _startet) return;
    _startet = true;
    try {
      final beginn = _geraet.jetzt();
      final protokoll = Protokoll.neu(await _geraet.ordner(), profil, beginn)
        ..beginn(beginn, profil, await _geraet.akku());
      _protokoll = protokoll;
      _app = AppZustand.vordergrund;
      _leben = AppLifecycleListener(onStateChange: _zustand);
      _sperre = _geraet.sperre().listen(protokoll.sperre, onError: _fehler);
      state = Messung(profil: profil, beginn: beginn);
      _ortung = _geraet
          .ortung(profil.einstellungen(titel: titel, text: text))
          .listen(_punkt, onError: _fehler, onDone: () => unawaited(stoppen()));
    } finally {
      _startet = false;
    }
  }

  /// Ends the location first; only then the file is closed.
  Future<void> stoppen() async {
    final ortung = _ortung;
    final sperre = _sperre;
    final protokoll = _protokoll;
    if (protokoll == null) return;
    _ortung = null;
    _sperre = null;
    _protokoll = null;
    _leben?.dispose();
    _leben = null;
    try {
      await ortung?.cancel();
    } finally {
      await sperre?.cancel();
      await _reihe;
      protokoll.ende(_geraet.jetzt(), await _geraet.akku());
      state = null;
      ref.invalidate(messungenProvider);
    }
  }

  void _punkt(Position position) {
    final messung = state;
    final protokoll = _protokoll;
    if (messung == null || protokoll == null) return;
    final zeit = position.timestamp;
    final abstand = zeit.difference(messung.letzter ?? messung.beginn);
    // Remembered old fixes, and iOS delivering every second
    final zuFrueh = messung.letzter == null
        ? abstand.isNegative
        : abstand < messung.profil.intervall - const Duration(seconds: 1);
    if (zuFrueh) return;
    state = messung.mitPunkt(zeit, position.accuracy);
    final empfangen = _geraet.jetzt();
    final app = _app;
    _reihe = _reihe
        .then((_) async {
          protokoll.punkt(
            zeit: zeit,
            empfangen: empfangen,
            genauigkeit: position.accuracy,
            abstand: abstand,
            app: app,
            akku: await _geraet.akku(),
          );
        })
        .catchError((Object _) {
          state = state?.mitFehler();
        });
  }

  void _fehler(Object fehler) {
    _protokoll?.fehler(_geraet.jetzt(), '$fehler');
    state = state?.mitFehler();
  }

  void _zustand(AppLifecycleState zustand) {
    final neu = switch (zustand) {
      AppLifecycleState.resumed => AppZustand.vordergrund,
      AppLifecycleState.inactive => AppZustand.inaktiv,
      _ => AppZustand.hintergrund,
    };
    if (neu == _app) return;
    _app = neu;
    _protokoll?.app(_geraet.jetzt(), neu);
  }
}

final messungProvider = NotifierProvider<MessungSteuerung, Messung?>(
  MessungSteuerung.new,
);

/// Finished and running recordings, newest first.
final messungenProvider = FutureProvider<List<File>>((ref) async {
  final ordner = await ref.watch(geraetProvider).ordner();
  if (!ordner.existsSync()) return [];
  return ordner
      .listSync()
      .whereType<File>()
      .where((d) => d.path.endsWith('.jsonl'))
      .toList()
    ..sort((a, b) => b.path.compareTo(a.path));
});
