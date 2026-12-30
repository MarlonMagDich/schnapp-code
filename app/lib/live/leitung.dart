import 'dart:io';
import 'dart:math';

/// One open connection; replaced in tests.
abstract interface class Leitung {
  Stream<String> get empfang;
  void senden(String text);
  Future<void> schliessen();
}

typedef LeitungOeffnen = Future<Leitung> Function();

/// The real connection to the server.
Future<Leitung> leitungOeffnen(Uri adresse) async =>
    _Netzleitung(await WebSocket.connect(adresse.toString()));

class _Netzleitung(final WebSocket _netz) implements Leitung {
  @override
  Stream<String> get empfang => _netz.where((n) => n is String).cast<String>();

  @override
  void senden(String text) => _netz.add(text);

  @override
  Future<void> schliessen() => _netz.close();
}

final _zufall = Random.secure();

/// Random id (UUID version 4) for an action.
String neueKennung() {
  final b = List.generate(16, (_) => _zufall.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
