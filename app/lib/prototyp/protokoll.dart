import 'dart:convert';
import 'dart:io';

import 'package:schnapp/prototyp/profil.dart';

enum AppZustand { vordergrund, inaktiv, hintergrund }

typedef SperrStand = ({bool gesperrt, DateTime zeit});

typedef AkkuStand = ({int prozent, bool laedt});

/// One measurement as a file with one JSON object per line. Every line is on disk at once, so a
/// killed app loses nothing. Positions are left out on purpose: the evaluation does not need them.
class Protokoll {
  new(this.datei);

  factory neu(Directory ordner, OrtungsProfil profil, DateTime beginn) {
    final stempel = beginn
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(':', '-');
    ordner.createSync(recursive: true);
    return Protokoll(
      File('${ordner.path}/ortung_${stempel}_${profil.name}.jsonl'),
    );
  }

  final File datei;

  void beginn(DateTime zeit, OrtungsProfil profil, AkkuStand? akku) =>
      _zeile('beginn', zeit, {
        // 3: „sperre“ means the phone needs a code, not just a dark screen or a lock screen
        'format': 3,
        'profil': profil.name,
        'intervall_s': profil.intervall.inSeconds,
        'system': Platform.operatingSystem,
        'version': Platform.operatingSystemVersion,
        ..._akku(akku),
      });

  void punkt({
    required DateTime zeit,
    required DateTime empfangen,
    required double genauigkeit,
    required Duration? abstand,
    required AppZustand app,
    required AkkuStand? akku,
  }) => _zeile('punkt', zeit, {
    'empfangen': _iso(empfangen),
    'genauigkeit_m': double.parse(genauigkeit.toStringAsFixed(1)),
    'abstand_s': abstand == null ? null : abstand.inMilliseconds / 1000,
    'app': app.name,
    ..._akku(akku),
  });

  void app(DateTime zeit, AppZustand zustand) =>
      _zeile('app', zeit, {'app': zustand.name});

  void sperre(SperrStand stand) =>
      _zeile('sperre', stand.zeit, {'gesperrt': stand.gesperrt});

  void fehler(DateTime zeit, String text) =>
      _zeile('fehler', zeit, {'text': text});

  void ende(DateTime zeit, AkkuStand? akku) =>
      _zeile('ende', zeit, _akku(akku));

  Map<String, Object?> _akku(AkkuStand? akku) => {
    'akku': akku?.prozent,
    'laedt': akku?.laedt,
  };

  String _iso(DateTime zeit) => zeit.toUtc().toIso8601String();

  void _zeile(String art, DateTime zeit, Map<String, Object?> werte) =>
      datei.writeAsStringSync(
        '${jsonEncode({'art': art, 'zeit': _iso(zeit), ...werte})}\n',
        mode: FileMode.append,
        flush: true,
      );
}
