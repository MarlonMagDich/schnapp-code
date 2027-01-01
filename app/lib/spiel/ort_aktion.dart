import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Sends [was] with the place of this phone; returns why it could not be sent. The server decides; a refusal
/// appears on top of the page of the game. [noch]: the page is still there.
Future<String?> aktionMitOrt(
  WidgetRef ref,
  LiveVerbindung live,
  Texte t,
  AktionArt was, {
  required bool Function() noch,
  Map<String, Object?> daten = const {},
}) async {
  final runde = live.stand.value.sicht?.runde?['nr'];
  // A pause while the phone is still looking makes its answer worthless, even if the game goes on by then
  var gilt = true;
  void pruefen() {
    final stand = live.stand.value;
    gilt &= Ortung.erlaubt(stand) && stand.sicht?.runde?['nr'] == runde;
  }

  live.stand.addListener(pruefen);
  try {
    pruefen();
    if (!gilt) throw StateError('not located now');
    final p = await ref.read(ortungsGeraetProvider).standort();
    pruefen();
    if (!gilt || !noch()) throw StateError('too late');
    await live.tun(
      was,
      daten: daten,
      ort: {
        'lat': p.latitude,
        'lon': p.longitude,
        'genauigkeit_m': p.accuracy.clamp(0, 100000),
      },
    );
    return null;
  } on Object catch (e) {
    debugPrint('Place: ${e.runtimeType}');
    return gilt ? t.zoneOrtFehlt : t.zoneOrtVerworfen;
  } finally {
    live.stand.removeListener(pruefen);
  }
}
