import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/prototyp/protokoll.dart';

/// Phone without a phone: the test decides on time, location and consent.
class FalschesGeraet implements Geraet {
  new(this._ordner);

  final Directory _ordner;
  DateTime uhr = DateTime.utc(2027, 1, 2, 10);
  AkkuStand akkustand = (prozent: 80, laedt: false);
  StreamController<Position>? quelle;
  StreamController<SperrStand>? sperrQuelle;
  LocationSettings? einstellungen;

  bool dienst = true;
  bool genau = true;
  LocationPermission erlaubt = LocationPermission.whileInUse;
  LocationPermission antwort = LocationPermission.whileInUse;
  int gefragt = 0;
  int einstellungenOffen = 0;
  bool mitteilungen = true;
  final geteilt = <File>[];

  bool get ortet => quelle?.hasListener ?? false;

  void punkt(DateTime zeit, {double genauigkeit = 5, double breite = 47.68}) {
    uhr = zeit;
    quelle!.add(
      Position(
        longitude: 9.17,
        latitude: breite,
        timestamp: zeit,
        accuracy: genauigkeit,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      ),
    );
  }

  @override
  DateTime jetzt() => uhr;

  @override
  Stream<Position> ortung(LocationSettings neue) {
    einstellungen = neue;
    return (quelle = StreamController<Position>()).stream;
  }

  @override
  Stream<SperrStand> sperre() =>
      (sperrQuelle = StreamController<SperrStand>()).stream;

  @override
  Future<AkkuStand?> akku() async => akkustand;

  @override
  Future<Directory> ordner() async => _ordner;

  /// What the camera takes next; null: cancelled.
  File? foto;
  File? verloren;
  void Function()? beimAufnehmen;
  int kameraGeoeffnet = 0;

  /// Holds only the next recovery, or every open camera, until it is completed.
  Future<void>? verlorenWartet;
  Future<void>? kameraWartet;
  PlatformException? kameraFehler;

  @override
  Future<File?> fotoAufnehmen() async {
    kameraGeoeffnet++;
    if (kameraFehler case final f?) throw f;
    beimAufnehmen?.call();
    await kameraWartet;
    return foto;
  }

  @override
  Future<File?> verlorenesFoto() async {
    final wartet = verlorenWartet;
    verlorenWartet = null;
    await wartet;
    if (kameraFehler case final f?) throw f;
    return verloren;
  }

  Directory? kamera;

  @override
  Future<Directory> kameraOrdner() async =>
      kamera ?? Directory('${_ordner.path}/kamera');

  @override
  Future<Directory> fotoOrdner() async {
    if (ordnerFehler case final f?) throw f;
    return fotos;
  }

  Directory get fotos => Directory('${_ordner.path}/fotos');

  FileSystemException? ordnerFehler;

  bool gemeldetWerden = true;
  final texte = <String>[];

  /// Null: no location arrives.
  (double, double)? ort = (47.66, 9.17);

  /// Set: the location arrives only when this is completed.
  Completer<void>? ortWartet;

  @override
  Future<Position> standort() async {
    await ortWartet?.future;
    return _position();
  }

  Position _position() => switch (ort) {
    (final breite, final laenge) => Position(
      longitude: laenge,
      latitude: breite,
      timestamp: uhr,
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    ),
    null => throw TimeoutException('no location'),
  };

  @override
  Future<bool?> mitteilungenErlaubt() async => gemeldetWerden;

  @override
  Future<void> mitteilungenFragen() async => gemeldetWerden = true;

  @override
  Future<void> textTeilen(String text, Rect ursprung) async => texte.add(text);

  @override
  Future<bool> dienstAn() async => dienst;

  @override
  Future<LocationPermission> erlaubnis() async => erlaubt;

  @override
  Future<LocationPermission> fragen() async {
    gefragt++;
    // Like Android: „for good“ is only the answer, afterwards it says „denied“
    erlaubt = antwort == LocationPermission.deniedForever
        ? LocationPermission.denied
        : antwort;
    return antwort;
  }

  @override
  Future<LocationAccuracyStatus> genauigkeit() async =>
      genau ? LocationAccuracyStatus.precise : LocationAccuracyStatus.reduced;

  @override
  Future<void> genauFragen() async {}

  @override
  Future<void> appEinstellungen() async => einstellungenOffen++;

  @override
  Future<void> ortungsEinstellungen() async => einstellungenOffen++;

  @override
  Future<bool> benachrichtigungErlauben() async => mitteilungen;

  @override
  Future<void> teilen(File datei, Rect ursprung) async => geteilt.add(datei);
}
