import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:schnapp/prototyp/protokoll.dart';
import 'package:share_plus/share_plus.dart';

/// Everything the prototype asks of the phone; tests replace it.
class Geraet {
  const new();

  static const _kanal = MethodChannel('schnapp/benachrichtigung');

  static const _sperre = EventChannel('schnapp/sperre');

  /// Screen locked or not: the state now, then every change.
  Stream<SperrStand> sperre() => _sperre.receiveBroadcastStream().map((daten) {
    final stand = daten as Map<Object?, Object?>;
    return (
      gesperrt: stand['gesperrt']! as bool,
      zeit: DateTime.fromMillisecondsSinceEpoch(stand['zeit']! as int),
    );
  });

  DateTime jetzt() => DateTime.now();

  Stream<Position> ortung(LocationSettings einstellungen) =>
      Geolocator.getPositionStream(locationSettings: einstellungen);

  Future<AkkuStand?> akku() async {
    try {
      final akku = Battery();
      final zustand = await akku.batteryState;
      return (
        prozent: await akku.batteryLevel,
        laedt: zustand == BatteryState.charging || zustand == BatteryState.full,
      );
    } on PlatformException {
      return null;
    }
  }

  Future<Directory> ordner() async =>
      Directory('${(await getApplicationDocumentsDirectory()).path}/messungen');

  /// Where the phone is now, for an action that needs a place.
  Future<Position> standort() => Geolocator.getCurrentPosition(
    locationSettings: const LocationSettings(timeLimit: Duration(seconds: 20)),
  );

  /// Opens the camera and returns the file, null after a cancel. A JPEG small enough for a weak network; the
  /// server makes a new picture of it without location and camera data.
  Future<File?> fotoAufnehmen() async {
    final bild = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
      requestFullMetadata: false,
    );
    return bild == null ? null : File(bild.path);
  }

  /// Android may end the app while the camera is open; the photo waits here after the restart.
  Future<File?> verlorenesFoto() async {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    final bild = (await ImagePicker().retrieveLostData()).files?.firstOrNull;
    if (bild == null) return null;
    // Made smaller on this way, the plugin leaves the large one behind
    const klein = 'scaled_';
    if (bild.name.startsWith(klein)) {
      final gross = File(
        '${File(bild.path).parent.path}/${bild.name.substring(klein.length)}',
      );
      if (gross.existsSync()) await gross.delete();
    }
    return File(bild.path);
  }

  /// Where the camera plugin puts its files (read in its source): the cache, on the iPhone the folder for
  /// temporary files. Nothing else in the app writes a `.jpg` there.
  Future<Directory> kameraOrdner() async =>
      defaultTargetPlatform == TargetPlatform.android
      ? await getTemporaryDirectory()
      : Directory.systemTemp;

  /// Photos that could not be sent yet.
  Future<Directory> fotoOrdner() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/fotos');

  /// Null: cannot be found out (no Firebase in this build).
  Future<bool?> mitteilungenErlaubt() async {
    try {
      return _erlaubt(
        await FirebaseMessaging.instance.getNotificationSettings(),
      );
    } on Object catch (fehler) {
      debugPrint('Notifications: ${fehler.runtimeType}');
      return null;
    }
  }

  Future<void> mitteilungenFragen() async {
    // The system asks only once; afterwards only the settings help
    if (!_erlaubt(await FirebaseMessaging.instance.requestPermission())) {
      await appEinstellungen();
    }
  }

  static bool _erlaubt(NotificationSettings e) =>
      e.authorizationStatus == AuthorizationStatus.authorized ||
      e.authorizationStatus == AuthorizationStatus.provisional;

  Future<void> textTeilen(String text, Rect ursprung) => SharePlus.instance
      .share(ShareParams(text: text, sharePositionOrigin: ursprung));

  Future<bool> dienstAn() => Geolocator.isLocationServiceEnabled();
  Future<LocationPermission> erlaubnis() => Geolocator.checkPermission();
  Future<LocationPermission> fragen() => Geolocator.requestPermission();
  Future<LocationAccuracyStatus> genauigkeit() =>
      Geolocator.getLocationAccuracy();
  Future<void> appEinstellungen() => Geolocator.openAppSettings();
  Future<void> ortungsEinstellungen() => Geolocator.openLocationSettings();

  /// iOS asks for precise location until the app closes; Android asks for the upgrade itself.
  Future<void> genauFragen() => defaultTargetPlatform == TargetPlatform.iOS
      ? Geolocator.requestTemporaryFullAccuracy(purposeKey: 'Messung')
      : Geolocator.requestPermission();

  /// Whether the notification of the running location is visible; asks from Android 13 on.
  Future<bool> benachrichtigungErlauben() async =>
      defaultTargetPlatform != TargetPlatform.android ||
      (await _kanal.invokeMethod<bool>('erlauben') ?? false);

  Future<void> teilen(File datei, Rect ursprung) => SharePlus.instance.share(
    ShareParams(
      files: [XFile(datei.path, mimeType: 'application/x-ndjson')],
      sharePositionOrigin: ursprung,
    ),
  );
}

final geraetProvider = Provider<Geraet>((ref) => const Geraet());
