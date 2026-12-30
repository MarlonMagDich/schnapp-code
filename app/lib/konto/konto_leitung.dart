import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/push_anmeldung.dart';

@immutable
class const Konto({
  required final String id,
  required final bool hinweisFaellig,
  final String? name,
  final String? symbol,
}) {
  factory von(Map<String, dynamic> daten) => Konto(
    id: daten['id'] as String,
    name: daten['name'] as String?,
    symbol: daten['symbol'] as String?,
    hinweisFaellig: daten['hinweis_faellig'] as bool,
  );

  Map<String, Object?> alsJson() => {
    'id': id,
    'name': name,
    'symbol': symbol,
    'hinweis_faellig': hinweisFaellig,
  };
}

/// The disclaimer; its text comes from the server, which also knows the current version.
@immutable
class const Hinweis({
  required final int version,
  required final String titel,
  required final List<String> absaetze,
  required final String knopf,
}) {
  factory von(Map<String, dynamic> daten) => Hinweis(
    version: daten['version'] as int,
    titel: daten['titel'] as String,
    absaetze: (daten['absaetze'] as List).cast<String>(),
    knopf: daten['knopf'] as String,
  );
}

/// A game with places the person sent.
@immutable
class const SpielWege({
  required final String spiel,
  required final DateTime beginn,
  required final int orte,
  required final bool loeschbar,
  final String? name,
});

/// What stands between the start of the app and playing, in this order.
enum Schritt {
  laden,

  /// Signed in, but nothing is known yet and the server does not answer.
  offline,
  abgemeldet,
  alter,
  hinweis,
  profil,
  einfuehrung,
  bereit,
}

@immutable
class const KontoStand(
  final Schritt schritt, {
  final Konto? konto,
  final String? meldung,
});

final kontoProvider = NotifierProvider<KontoLeitung, KontoStand>(
  KontoLeitung.new,
);

/// The own account. The last known one is kept on the phone, so that the app also opens without network.
class KontoLeitung extends Notifier<KontoStand> {
  static const _konto = 'konto';
  static const _hinweis = 'hinweis';
  static const _einfuehrung = 'einfuehrung_gesehen';
  static const _imSpiel = 'spiel_laeuft';

  /// Answered before the sign-in; never stored.
  bool _ab16 = false;

  Anmeldung get _anmeldung => ref.read(anmeldungProvider);
  Merker get _merker => ref.read(merkerProvider);

  @override
  KontoStand build() {
    if (!_anmeldung.angemeldet) return const KontoStand(Schritt.abgemeldet);
    unawaited(Future(laden));
    if (_merker.lesen(_konto) case final String text) {
      return _stand(
        Konto.von(jsonDecode(text) as Map<String, dynamic>),
        gemerkt: true,
      );
    }
    return const KontoStand(Schritt.laden);
  }

  /// [gemerkt]: not an answer of the server but the last one known. It cannot be confirmed without network, so
  /// it never stands in front of a game that this phone knows to be running, with its emergency button (FE-08).
  KontoStand _stand(Konto k, {bool gemerkt = false}) => KontoStand(
    k.hinweisFaellig && !(gemerkt && _merker.lesen(_imSpiel) != null)
        ? Schritt.hinweis
        : k.name == null || k.symbol == null
        ? Schritt.profil
        : _merker.lesen(_einfuehrung) == null
        ? Schritt.einfuehrung
        : Schritt.bereit,
    konto: k,
  );

  void _setzen(Konto k) {
    _merker.merken(_konto, jsonEncode(k.alsJson()));
    state = _stand(k);
  }

  /// Told by the connection of the open game, also from the view stored on the phone.
  void imSpiel({required bool an}) {
    if (an == (_merker.lesen(_imSpiel) != null)) return;
    _merker.merken(_imSpiel, an ? 'ja' : null);
    if (!an && (state.konto?.hinweisFaellig ?? false)) {
      unawaited(hinweisPruefen());
    }
  }

  /// One request with the sign-in of this phone.
  Future<Object?> frage(
    String methode,
    String pfad, [
    Map<String, Object?>? inhalt,
  ]) => _mitToken(
    (token) =>
        ref.read(serverProvider)(methode, pfad, inhalt: inhalt, token: token),
  );

  /// The same for pictures: [bild] is sent, the answer are the bytes of another one.
  Future<Uint8List> bild(String methode, String pfad, [Uint8List? bild]) =>
      _mitToken(
        (token) => ref.read(bildServerProvider)(
          methode,
          pfad,
          bild: bild,
          token: token,
        ),
      );

  Future<T> _mitToken<T>(Future<T> Function(String token) fragen) async {
    try {
      return await fragen(await _token());
    } on ServerFehler catch (fehler) {
      // A phone with a wrong clock may keep an expired token
      if (fehler.code != 'anmeldung_ungueltig') rethrow;
      return await fragen(await _token(erneuern: true));
    }
  }

  Future<String> _token({bool erneuern = false}) async {
    try {
      return await _anmeldung.token(erneuern: erneuern);
    } on Object catch (fehler) {
      debugPrint('Token: ${fehler.runtimeType}');
      throw const KeinNetz();
    }
  }

  Konto _lesen(Object? antwort) => Konto.von(antwort! as Map<String, dynamic>);

  /// Asks the server for the account, at every start and after signing in.
  Future<void> laden() async {
    if (state.konto == null) state = const KontoStand(Schritt.laden);
    try {
      _setzen(
        _lesen(
          _ab16
              ? await frage('POST', '/v1/konto', {'ab_16': true})
              : await frage('GET', '/v1/konto'),
        ),
      );
      unawaited(ref.read(pushProvider).anmelden());
    } on ServerFehler catch (fehler) {
      switch (fehler.code) {
        case 'konto_fehlt':
          _merker.merken(_konto, null);
          state = const KontoStand(Schritt.alter);
        case 'anmeldung_ungueltig' || 'anmeldung_fehlt' || 'konto_gesperrt':
          await _aufraeumen(meldung: fehler.meldung);
        default:
          if (state.konto == null) state = const KontoStand(Schritt.offline);
      }
    } on KeinNetz {
      if (state.konto == null) state = const KontoStand(Schritt.offline);
    }
  }

  /// Number of the newest question of [hinweisPruefen], and of the newest one answered.
  int _gefragt = 0;
  int _beantwortet = 0;

  /// Whether the disclaimer has become due, or no longer is because a game has started (D-12). Quiet: without an
  /// answer everything stays, and an answer older than the present state or than another answer counts for nothing.
  Future<void> hinweisPruefen() async {
    final vorher = state;
    if (vorher.schritt != Schritt.bereit && vorher.schritt != Schritt.hinweis) {
      return;
    }
    try {
      final nummer = ++_gefragt;
      final konto = _lesen(await frage('GET', '/v1/konto'));
      if (nummer < _beantwortet) return;
      _beantwortet = nummer;
      if (identical(state, vorher) &&
          (konto.hinweisFaellig != vorher.konto?.hinweisFaellig ||
              _stand(konto).schritt != vorher.schritt)) {
        _setzen(konto);
      }
    } on ServerFehler catch (fehler) {
      debugPrint('Hinweis: ${fehler.code}');
    } on KeinNetz {
      // Next time
    }
  }

  /// „Ja, 16 oder älter“, before or after signing in.
  Future<void> alterBestaetigt() async {
    _ab16 = true;
    if (_anmeldung.angemeldet) await laden();
  }

  /// Nothing may remain of somebody younger, also not the sign-in.
  /// False: the server is still finishing the deletion on its own.
  Future<bool> zuJung() async {
    _ab16 = false;
    if (!_anmeldung.angemeldet) return true;
    final fertig = _fertig(await frage('DELETE', _loeschweg));
    await _aufraeumen();
    return fertig;
  }

  /// Announces that this app understands „not finished yet“; older ones get an error instead.
  static const _loeschweg = '/v1/konto?laeuft=true';

  /// The server answers without content only when nothing is left to delete.
  static bool _fertig(Object? antwort) => switch (antwort) {
    {'stand': 'laeuft'} => false,
    _ => true,
  };

  Future<void> anmelden(Future<void> Function(Anmeldung) wie) async {
    await wie(_anmeldung);
    await laden();
  }

  Future<void> passwortVergessen(String email) =>
      _anmeldung.passwortVergessen(email);

  Future<Hinweis> hinweisLesen() async {
    try {
      final daten = await ref.read(serverProvider)('GET', '/v1/hinweis');
      _merker.merken(_hinweis, jsonEncode(daten));
      return Hinweis.von(daten! as Map<String, dynamic>);
    } on KeinNetz {
      final text = _merker.lesen(_hinweis);
      if (text == null) rethrow;
      return Hinweis.von(jsonDecode(text) as Map<String, dynamic>);
    }
  }

  Future<void> hinweisBestaetigen(int version) async => _setzen(
    _lesen(await frage('PUT', '/v1/konto/hinweis', {'version': version})),
  );

  Future<void> profilSetzen(String name, String symbol) async => _setzen(
    _lesen(
      await frage('PUT', '/v1/konto/profil', {'name': name, 'symbol': symbol}),
    ),
  );

  void einfuehrungGesehen() {
    _merker.merken(_einfuehrung, 'ja');
    if (state.konto case final Konto k) state = _stand(k, gemerkt: true);
  }

  Future<List<SpielWege>> wege() async {
    final daten =
        await frage('GET', '/v1/konto/orte') as Map<String, dynamic>? ??
        const {};
    return [
      for (final s in (daten['spiele'] as List).cast<Map<String, dynamic>>())
        SpielWege(
          spiel: s['id'] as String,
          name: s['name'] as String?,
          beginn: DateTime.parse(s['beginn'] as String).toLocal(),
          orte: s['orte'] as int,
          loeschbar: s['loeschbar'] as bool,
        ),
    ];
  }

  /// On the server and on this phone.
  Future<void> wegeLoeschen(List<String> spiele) async {
    await frage('POST', '/v1/konto/orte/loeschen', {'spiele': spiele});
    for (final spiel in spiele) {
      await ref.read(speicherProvider).vergessen(spiel);
    }
  }

  Future<void> abmelden() async {
    await ref.read(pushProvider).abmelden();
    await _aufraeumen();
  }

  /// [wie] signs in once more; without that the server refuses.
  /// [fertig] is shown on the welcome page afterwards, or [laeuft] while the server still finishes it.
  Future<void> loeschen(
    Future<void> Function(Anmeldung) wie, {
    String? fertig,
    String? laeuft,
  }) async {
    await wie(_anmeldung);
    final antwort = await ref.read(serverProvider)(
      'DELETE',
      _loeschweg,
      token: await _token(erneuern: true),
    );
    // The server has already removed the phone; this ends it at Firebase as well
    await ref.read(pushProvider).abmelden();
    await _aufraeumen(meldung: _fertig(antwort) ? fertig : laeuft);
  }

  /// Everything of the account on this phone; settings of the phone stay.
  Future<void> _aufraeumen({String? meldung}) async {
    _ab16 = false;
    _merker
      ..merken(_konto, null)
      ..merken(_imSpiel, null);
    try {
      await ref.read(speicherProvider).leeren();
    } on Object catch (fehler) {
      debugPrint('Storage: ${fehler.runtimeType}');
    }
    try {
      await _anmeldung.abmelden();
    } on Object catch (fehler) {
      debugPrint('Sign-out: ${fehler.runtimeType}');
    }
    state = KontoStand(Schritt.abgemeldet, meldung: meldung);
  }
}
