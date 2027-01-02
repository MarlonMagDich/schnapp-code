import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/live/push_anmeldung.dart';

class FalscherDienst implements PushDienst {
  @override
  Stream<Map<String, dynamic>> get geoeffnet => const Stream.empty();
  @override
  Future<Map<String, dynamic>?> startNachricht() async => null;
  @override
  Stream<Map<String, dynamic>> get vorn => const Stream.empty();
  final StreamController<String> ids = StreamController.broadcast();
  bool kaputt = false;
  bool abgemeldet = false;

  @override
  Future<void> registrieren() async {
    if (kaputt) throw StateError('no Google services');
    ids.add('g1');
  }

  @override
  Stream<String> get registriert => ids.stream;

  @override
  Future<void> abmelden() async => abgemeldet = true;
}

void main() {
  late FalscherDienst dienst;
  late List<(String, String, Map<String, Object?>)> anfragen;
  late PushAnmeldung push;
  var netz = true;

  setUp(() {
    netz = true;
    dienst = FalscherDienst();
    anfragen = [];
    push = PushAnmeldung(
      dienst: dienst,
      token: ({erneuern = false}) async => 't',
      anfrage: (methode, pfad, inhalt, token) async {
        if (!netz) throw StateError('no network');
        anfragen.add((methode, pfad, inhalt));
        return 204;
      },
    );
  });

  test('reports the phone, also when Firebase changes the id', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await push.anmelden();
    dienst.ids.add('g2');
    await pumpEventQueue();
    expect(anfragen.map((a) => a.$3['fid']), ['g1', 'g2']);
    expect((anfragen.first.$1, anfragen.first.$2), ('PUT', '/v1/geraet'));
    expect(anfragen.first.$3['system'], 'ios');
  });

  test('new settings are told, later if there is no network now', () async {
    var aus = <String>[];
    push = PushAnmeldung(
      dienst: dienst,
      token: ({erneuern = false}) async => 't',
      anfrage: (methode, pfad, inhalt, token) async {
        if (!netz) throw StateError('no network');
        anfragen.add((methode, pfad, inhalt));
        return 204;
      },
      einstellungen: () => {'aus': aus},
    );
    await push.einstellungenMelden();
    expect(anfragen, isEmpty, reason: 'this phone is not signed in yet');
    await push.anmelden();
    await pumpEventQueue();
    netz = false;
    aus = ['chat'];
    await push.einstellungenMelden();
    netz = true;
    await push.nachmelden();
    await push.nachmelden();
    expect(anfragen.map((a) => a.$3['aus']), [
      <String>[],
      ['chat'],
    ]);
  });

  test('no Google services or no network: no error', () async {
    netz = false;
    await push.anmelden();
    await pumpEventQueue();
    dienst.kaputt = true;
    await push.anmelden();
    expect(anfragen, isEmpty);
  });

  test('signing off, also without network', () async {
    await push.anmelden();
    await pumpEventQueue();
    await push.abmelden();
    expect(anfragen.last.$2, '/v1/geraet/abmelden');
    expect(anfragen.last.$3, {'fid': 'g1'});
    netz = false;
    dienst.abgemeldet = false;
    await push.abmelden();
    expect(dienst.abgemeldet, isTrue);
    netz = true;
    dienst.ids.add('g2');
    await pumpEventQueue();
    expect(anfragen, hasLength(2), reason: 'no longer reported');
  });
}
