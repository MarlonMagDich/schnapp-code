import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';

/// The part of Firebase this needs; replaced in tests.
abstract interface class PushDienst {
  /// The id follows in [registriert].
  Future<void> registrieren();
  Stream<String> get registriert;
  Future<void> abmelden();

  /// Data of a message somebody tapped. Only on iPhones, where the system shows them by itself.
  Stream<Map<String, dynamic>> get geoeffnet;

  /// The same for the tap that started the app.
  Future<Map<String, dynamic>?> startNachricht();

  /// Data of a message that arrives while the app is in front; nothing shows it.
  Stream<Map<String, dynamic>> get vorn;
}

class const FirebasePush() implements PushDienst {
  @override
  Future<void> registrieren() => FirebaseMessaging.instance.register();

  @override
  Stream<String> get registriert => FirebaseMessaging.instance.onRegistered;

  @override
  Future<void> abmelden() => FirebaseMessaging.instance.unregister();

  @override
  Stream<Map<String, dynamic>> get geoeffnet =>
      FirebaseMessaging.onMessageOpenedApp.map((n) => n.data);

  @override
  Future<Map<String, dynamic>?> startNachricht() async =>
      (await FirebaseMessaging.instance.getInitialMessage())?.data;

  @override
  Stream<Map<String, dynamic>> get vorn =>
      FirebaseMessaging.onMessage.map((n) => n.data);
}

/// Sends a request to the server and returns the status.
typedef Anfrage = Future<int> Function(
  String methode,
  String pfad,
  Map<String, Object?> inhalt,
  String token,
);

Future<int> serverAnfrage(
  String methode,
  String pfad,
  Map<String, Object?> inhalt,
  String token,
) async {
  final netz = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final anfrage = await netz.openUrl(methode, serverAdresse.resolve(pfad));
    anfrage.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set(protokollKopfzeile, '$protokoll');
    anfrage.write(jsonEncode(inhalt));
    final antwort = await anfrage.close().timeout(const Duration(seconds: 20));
    await antwort.drain<void>();
    return antwort.statusCode;
  } finally {
    netz.close();
  }
}

/// Tells the server which phone belongs to the account. The sign-in (BA-07) calls [anmelden] at every start
/// and [abmelden] before signing out.
class PushAnmeldung {
  new({
    required this._dienst,
    required this._token,
    required this._anfrage,
    this._einstellungen,
  });

  final PushDienst _dienst;
  final TokenHolen _token;
  final Anfrage _anfrage;
  StreamSubscription<String>? _abo;
  String? _fid;

  /// What the server has to know of the settings: kinds switched off, sound, vibration.
  final Map<String, Object?> Function()? _einstellungen;

  /// The server does not know the newest settings yet.
  bool _offen = false;

  Stream<Map<String, dynamic>> get geoeffnet => _dienst.geoeffnet;
  Stream<Map<String, dynamic>> get vorn => _dienst.vorn;
  Future<Map<String, dynamic>?> startNachricht() => _dienst.startNachricht();

  /// The settings have changed.
  Future<void> einstellungenMelden() async {
    if (_fid case final fid? when _abo != null) await _melden(fid);
  }

  /// Once more what did not get through.
  Future<void> nachmelden() async {
    if (_offen) await einstellungenMelden();
  }

  /// Never fails: without push the app still works, and the next start tries again.
  Future<void> anmelden() async {
    _abo ??= _dienst.registriert.listen((fid) => unawaited(_melden(fid)));
    try {
      await _dienst.registrieren();
    } on Object catch (fehler) {
      debugPrint('Push: ${fehler.runtimeType}');
    }
  }

  Future<void> _melden(String fid) async {
    _fid = fid;
    _offen = true;
    try {
      final status = await _anfrage('PUT', '/v1/geraet', {
        'fid': fid,
        'system': defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios'
            : 'android',
        ...?_einstellungen?.call(),
      }, await _token());
      _offen = status >= 400;
      if (_offen) debugPrint('Push: status $status');
    } on Object catch (fehler) {
      debugPrint('Push: ${fehler.runtimeType}');
    }
  }

  /// Also ends the registration at Firebase, so nothing arrives for the old account even if the server
  /// cannot be reached.
  Future<void> abmelden() async {
    await _abo?.cancel();
    _abo = null;
    try {
      if (_fid case final String fid) {
        await _anfrage('POST', '/v1/geraet/abmelden', {
          'fid': fid,
        }, await _token());
      }
    } on Object catch (fehler) {
      debugPrint('Push: ${fehler.runtimeType}');
    }
    try {
      await _dienst.abmelden();
    } on Object catch (fehler) {
      debugPrint('Push: ${fehler.runtimeType}');
    }
  }
}

final pushProvider = Provider<PushAnmeldung>(
  (ref) => PushAnmeldung(
    dienst: const FirebasePush(),
    token: ref.watch(tokenProvider),
    anfrage: serverAnfrage,
    einstellungen: () {
      final klang = ref.read(signalEinstellungProvider);
      return {
        'aus': [
          for (final s in ref.read(ausgeschalteteMitteilungenProvider)) s.name,
        ],
        'ton': klang.ton,
        'vibration': klang.vibration,
      };
    },
  ),
);
