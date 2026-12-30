import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/prototyp/geraet.dart';

enum Erlaubnis {
  /// Location is switched off for the whole phone.
  dienstAus,

  /// Not asked yet: explain first.
  offen,

  /// Refused, the system would ask again.
  abgelehnt,

  /// Refused for good: only the settings help.
  gesperrt,
  ungenau,

  /// Enough: a measurement started in the app goes on with a locked screen.
  nurBeimVerwenden,
  immer;

  bool get genuegt => this == nurBeimVerwenden || this == immer;
}

class ErlaubnisSteuerung extends AsyncNotifier<Erlaubnis> {
  /// Android reports „denied“ before the first question and after a refusal alike.
  bool _gefragt = false;

  /// Android knows „for good“ only right after the question, later it says „denied“.
  bool _gesperrt = false;

  Geraet get _geraet => ref.read(geraetProvider);

  @override
  Future<Erlaubnis> build() => _lesen();

  Future<Erlaubnis> _lesen() async {
    if (!await _geraet.dienstAn()) return Erlaubnis.dienstAus;
    final erlaubnis = await _geraet.erlaubnis();
    switch (erlaubnis) {
      case LocationPermission.denied || LocationPermission.unableToDetermine:
        if (_gesperrt) return Erlaubnis.gesperrt;
        return _gefragt ? Erlaubnis.abgelehnt : Erlaubnis.offen;
      case LocationPermission.deniedForever:
        return Erlaubnis.gesperrt;
      case LocationPermission.whileInUse || LocationPermission.always:
        if (await _geraet.genauigkeit() == LocationAccuracyStatus.reduced) {
          return Erlaubnis.ungenau;
        }
        return erlaubnis == LocationPermission.always
            ? Erlaubnis.immer
            : Erlaubnis.nurBeimVerwenden;
    }
  }

  /// Also after coming back from the settings.
  Future<void> neuLesen() async => state = await AsyncValue.guard(_lesen);

  Future<void> fragen() async {
    final antwort = await _geraet.fragen();
    _gefragt = true;
    _gesperrt = antwort == LocationPermission.deniedForever;
    await neuLesen();
  }

  Future<void> genauFragen() async {
    await _geraet.genauFragen();
    await neuLesen();
    // The system does not ask twice: then only the settings help
    if (state.value == Erlaubnis.ungenau) await _geraet.appEinstellungen();
  }

  Future<void> einstellungen() =>
      state.value == Erlaubnis.dienstAus &&
          defaultTargetPlatform == TargetPlatform.android
      ? _geraet.ortungsEinstellungen()
      : _geraet.appEinstellungen();
}

final erlaubnisProvider = AsyncNotifierProvider<ErlaubnisSteuerung, Erlaubnis>(
  ErlaubnisSteuerung.new,
);
