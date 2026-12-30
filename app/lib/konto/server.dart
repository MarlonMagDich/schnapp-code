import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/schnittstelle.g.dart';

/// The server refused: a fixed code and a German text for people.
class const ServerFehler(final String code, final String meldung)
    implements Exception;

/// No answer: no network, or the server is down.
class const KeinNetz() implements Exception;

/// One request; returns the decoded answer, null without content.
typedef ServerFrage = Future<Object?> Function(
  String methode,
  String pfad, {
  Map<String, Object?>? inhalt,
  String? token,
});

Future<Object?> frageServer(
  String methode,
  String pfad, {
  Map<String, Object?>? inhalt,
  String? token,
}) => _anfrage(
  methode,
  pfad,
  token: token,
  inhalt: inhalt == null
      ? null
      : (ContentType.json, utf8.encode(jsonEncode(inhalt))),
  lesen: (bytes) =>
      bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes)) as Object?,
);

/// Sends or fetches a picture; returns the bytes of the answer.
typedef BildFrage = Future<Uint8List> Function(
  String methode,
  String pfad, {
  Uint8List? bild,
  String? token,
});

Future<Uint8List> frageBild(
  String methode,
  String pfad, {
  Uint8List? bild,
  String? token,
}) => _anfrage(
  methode,
  pfad,
  token: token,
  inhalt: bild == null ? null : (ContentType('image', 'jpeg'), bild),
  // A picture over a weak network
  geduld: const Duration(seconds: 75),
  lesen: (bytes) => bytes,
);

Future<T> _anfrage<T>(
  String methode,
  String pfad, {
  required T Function(Uint8List bytes) lesen,
  required (ContentType, List<int>)? inhalt,
  required String? token,
  Duration geduld = const Duration(seconds: 30),
}) async {
  final netz = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final anfrage = await netz.openUrl(methode, serverAdresse.resolve(pfad));
    anfrage.headers.set(protokollKopfzeile, '$protokoll');
    if (token != null) {
      anfrage.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (inhalt case (final art, final bytes)) {
      anfrage
        ..headers.contentType = art
        ..contentLength = bytes.length
        ..add(bytes);
    }
    final antwort = await anfrage.close().timeout(geduld);
    final sammler = BytesBuilder(copy: false);
    await antwort.forEach(sammler.add).timeout(geduld);
    final bytes = sammler.takeBytes();
    if (antwort.statusCode < 400) return lesen(bytes);
    if (bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes))
        case {'fehler': final String code, 'meldung': final String meldung}
        when code != 'nicht_verfuegbar') {
      throw ServerFehler(code, meldung);
    }
    throw const KeinNetz();
  } on IOException {
    throw const KeinNetz();
  } on TimeoutException {
    throw const KeinNetz();
  } on FormatException {
    throw const KeinNetz(); // a page of the network provider instead of the server
  } finally {
    netz.close(force: true);
  }
}

final bildServerProvider = Provider<BildFrage>((_) => frageBild);

final serverProvider = Provider<ServerFrage>((_) => frageServer);
