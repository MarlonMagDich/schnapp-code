import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/prototyp/messung.dart';
import 'package:schnapp/prototyp/profil.dart';

import 'falsches_geraet.dart';

void main() {
  final bindung = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory ordner;
  late FalschesGeraet geraet;
  late ProviderContainer behaelter;
  late MessungSteuerung steuerung;

  setUp(() {
    ordner = Directory.systemTemp.createTempSync('schnapp');
    geraet = FalschesGeraet(ordner);
    behaelter = ProviderContainer(
      overrides: [geraetProvider.overrideWithValue(geraet)],
    );
    steuerung = behaelter.read(messungProvider.notifier);
  });

  tearDown(() {
    behaelter.dispose();
    ordner.deleteSync(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> starten([OrtungsProfil profil = OrtungsProfil.normal]) =>
      steuerung.starten(profil, titel: 'Titel', text: 'Text');

  List<Map<String, Object?>> zeilen() => [
    for (final z
        in ordner.listSync().whereType<File>().single.readAsLinesSync())
      jsonDecode(z) as Map<String, Object?>,
  ];

  test('records every fix without a position, then the end', () async {
    await starten();
    final beginn = geraet.uhr;
    geraet.punkt(beginn.add(const Duration(seconds: 5)), genauigkeit: 6.04);
    await pumpEventQueue();
    bindung
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
    geraet
      ..akkustand = (prozent: 79, laedt: false)
      ..punkt(beginn.add(const Duration(seconds: 95)));
    await pumpEventQueue();

    expect(behaelter.read(messungProvider)!.punkte, 2);
    expect(
      behaelter.read(messungProvider)!.laengsterAbstand,
      const Duration(seconds: 90),
    );
    await steuerung.stoppen();

    final alle = zeilen();
    expect(alle.first, containsPair('format', 3));
    expect(alle.map((z) => z['art']), [
      'beginn',
      'punkt',
      'app',
      'app',
      'punkt',
      'ende',
    ]);
    expect(alle[1], {
      'art': 'punkt',
      'zeit': '2027-01-02T10:00:05.000Z',
      'empfangen': '2027-01-02T10:00:05.000Z',
      'genauigkeit_m': 6.0,
      'abstand_s': 5.0,
      'app': 'vordergrund',
      'akku': 80,
      'laedt': false,
    });
    expect(alle[4], containsPair('app', 'hintergrund'));
    expect(alle[4], containsPair('akku', 79));
    expect(jsonEncode(alle), isNot(contains('47.68')));
    bindung
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  test('stopping ends the location completely', () async {
    await starten();
    expect(geraet.ortet, isTrue);
    await steuerung.stoppen();
    expect(geraet.ortet, isFalse);
    expect(behaelter.read(messungProvider), isNull);
  });

  test('records locking and unlocking until stopped', () async {
    await starten();
    final beginn = geraet.uhr;
    geraet.sperrQuelle!
      ..add((gesperrt: false, zeit: beginn))
      ..add((gesperrt: true, zeit: beginn.add(const Duration(seconds: 8))));
    await pumpEventQueue();
    await steuerung.stoppen();
    expect(geraet.sperrQuelle!.hasListener, isFalse);
    expect(zeilen().where((z) => z['art'] == 'sperre'), [
      {'art': 'sperre', 'zeit': '2027-01-02T10:00:00.000Z', 'gesperrt': false},
      {'art': 'sperre', 'zeit': '2027-01-02T10:00:08.000Z', 'gesperrt': true},
    ]);
  });

  test('disposing ends the location', () async {
    await starten();
    behaelter.dispose();
    await pumpEventQueue();
    expect(geraet.ortet, isFalse);
  });

  test('starting twice locates only once', () async {
    await Future.wait([starten(), starten()]);
    expect(ordner.listSync(), hasLength(1));
  });

  test('skips remembered old fixes and thins out to the interval', () async {
    await starten(OrtungsProfil.sparsam);
    final beginn = geraet.uhr;
    for (final s in [-60, 1, 2, 3, 20, 31, 32, 61]) {
      geraet.punkt(beginn.add(Duration(seconds: s)));
    }
    await pumpEventQueue();
    expect(behaelter.read(messungProvider)!.punkte, 3);
  });

  test('trouble is shown and recorded, the next fix clears it', () async {
    await starten();
    final beginn = geraet.uhr;
    geraet.quelle!.addError(const LocationServiceDisabledException());
    await pumpEventQueue();
    expect(behaelter.read(messungProvider)!.fehler, isTrue);
    geraet.punkt(beginn.add(const Duration(seconds: 40)));
    await pumpEventQueue();
    expect(behaelter.read(messungProvider)!.fehler, isFalse);
    await steuerung.stoppen();
    expect(zeilen().map((z) => z['art']), [
      'beginn',
      'fehler',
      'punkt',
      'ende',
    ]);
  });

  test('both platforms show the running location', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    for (final profil in OrtungsProfil.values) {
      final android =
          profil.einstellungen(titel: 'T', text: 'X') as AndroidSettings;
      expect(android.foregroundNotificationConfig, isNotNull);
      expect(android.distanceFilter, 0);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    for (final profil in OrtungsProfil.values) {
      final ios = profil.einstellungen(titel: 'T', text: 'X') as AppleSettings;
      expect(ios.showBackgroundLocationIndicator, isTrue);
      expect(ios.pauseLocationUpdatesAutomatically, isFalse);
      expect(ios.distanceFilter, 0);
    }
  });
}
