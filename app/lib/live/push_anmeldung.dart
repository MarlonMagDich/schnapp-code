import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';

/// The part of Firebase this needs; replaced in tests.
abstract interface class PushDienst {
  /// The id follows in [registriert].
  Future<void> registrieren();
  Stream<String> get registriert;
  Future<void> abmelden();
}

class const FirebasePush() implements PushDienst {
  @override
  Future<void> registrieren() => FirebaseMessaging.instance.register();

  @override
  Stream<String> get registriert => FirebaseMessaging.instance.onRegistered;

  @override
  Future<void> abmelden() => FirebaseMessaging.instance.unregister();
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
/// and [abmelden] before signing out; asking for the permission belongs to the notifications (BA-16).
class PushAnmeldung {
  new({required this._dienst, required this._token, required this._anfrage});

  final PushDienst _dienst;
  final TokenHolen _token;
  final Anfrage _anfrage;
  StreamSubscription<String>? _abo;
  String? _fid;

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
    try {
      final status = await _anfrage('PUT', '/v1/geraet', {
        'fid': fid,
        'system': defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios'
            : 'android',
      }, await _token());
      if (status >= 400) debugPrint('Push: status $status');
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
  ),
);
