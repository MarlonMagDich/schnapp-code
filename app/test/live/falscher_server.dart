import 'dart:async';
import 'dart:convert';

import 'package:schnapp/live/leitung.dart';

/// The server side of the connection, played by the test.
class FalscherServer {
  final List<FalscheLeitung> leitungen = [];
  bool erreichbar = true;

  /// New connections confirm every action at once, as the real server does.
  bool quittiert = false;

  FalscheLeitung get leitung => leitungen.last;

  Future<Leitung> oeffnen() async {
    if (!erreichbar) throw StateError('no network');
    final leitung = FalscheLeitung()..quittiert = quittiert;
    leitungen.add(leitung);
    return leitung;
  }
}

class FalscheLeitung implements Leitung {
  final StreamController<String> _zumHandy = StreamController();
  final List<Map<String, dynamic>> bekommen = [];
  bool quittiert = false;

  @override
  Stream<String> get empfang => _zumHandy.stream;

  @override
  void senden(String text) {
    final n = jsonDecode(text) as Map<String, dynamic>;
    bekommen.add(n);
    if (quittiert && n['art'] == 'aktion') quittiere(n['id'] as String);
  }

  @override
  Future<void> schliessen() async {
    if (!_zumHandy.isClosed) unawaited(_zumHandy.close());
  }

  void sage(Map<String, Object?> n) => _zumHandy.add(jsonEncode(n));

  Iterable<Map<String, dynamic>> get aktionen =>
      bekommen.where((n) => n['art'] == 'aktion');

  void begruesse({
    String strom = 's1',
    bool vonVorn = false,
    String zeit = '2027-06-01T10:00:00Z',
    int takt = 1,
    Map<String, Object?> felder = const {'phase': 'suchen'},
  }) {
    sage({
      'art': 'willkommen',
      'konto': 'k1',
      'strom': strom,
      'von_vorn': vonVorn,
      'zeit': zeit,
      'takt': takt,
    });
    sage({'art': 'sicht', 'voll': true, 'felder': felder});
  }

  void melde(List<int> nummern) => sage({
    'art': 'ereignisse',
    'liste': [
      for (final nr in nummern) {'nr': nr, 'art': 'pause_begonnen'},
    ],
  });

  void quittiere(String id, {String? fehler, bool endgueltig = true}) => sage({
    'art': 'quittung',
    'id': id,
    'ok': fehler == null,
    'endgueltig': endgueltig,
    'fehler': ?fehler,
    if (fehler != null) 'meldung': 'Text zu $fehler',
  });
}
