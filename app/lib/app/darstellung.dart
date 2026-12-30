import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/merker.dart';

/// Appearance chosen in the app; stays on this phone.
@immutable
class Darstellung {
  const new({this.modus = ThemeMode.system, this.wenigerBewegung = false});

  final ThemeMode modus;

  /// In addition to the setting of the system, which always counts.
  final bool wenigerBewegung;

  Darstellung copyWith({ThemeMode? modus, bool? wenigerBewegung}) =>
      Darstellung(
        modus: modus ?? this.modus,
        wenigerBewegung: wenigerBewegung ?? this.wenigerBewegung,
      );
}

final darstellungProvider = NotifierProvider<DarstellungWahl, Darstellung>(
  DarstellungWahl.new,
);

class DarstellungWahl extends Notifier<Darstellung> {
  @override
  Darstellung build() {
    final merker = ref.watch(merkerProvider);
    return Darstellung(
      modus:
          ThemeMode.values.asNameMap()[merker.lesen('modus')] ??
          ThemeMode.system,
      wenigerBewegung: merker.lesen('weniger_bewegung') == 'ja',
    );
  }

  void setzen(Darstellung neu) {
    state = neu;
    ref.read(merkerProvider)
      ..merken('modus', neu.modus.name)
      ..merken('weniger_bewegung', neu.wenigerBewegung ? 'ja' : 'nein');
  }
}
