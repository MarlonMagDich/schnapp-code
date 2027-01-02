import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/live/leitung.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/karten.dart';

/// The question a photo was taken for; a later one never gets it. With [fluch] it is the curse [nr] of the team
/// [fuer] instead (S-141).
class const FotoFrage({
  required final String spiel,
  required final String fuer,
  required final int runde,
  required final int nr,
  final bool fluch = false,
}) {
  factory vonJson(Map<String, Object?> j) => FotoFrage(
    spiel: j['spiel']! as String,
    fuer: j['fuer']! as String,
    runde: j['runde']! as int,
    nr: j['nr']! as int,
    fluch: j['fluch'] == true,
  );

  Map<String, Object?> get json => {
    'spiel': spiel,
    'fuer': fuer,
    'runde': runde,
    'nr': nr,
    if (fluch) 'fluch': true,
  };

  String pfad(String id) => fluch
      ? '/v1/spiele/$spiel/fotos/fluch?runde=$runde&nr=$nr&id=$id'
      : '/v1/spiele/$spiel/fotos?fuer=$fuer&runde=$runde&nr=$nr&id=$id';

  /// Whether somebody still waits for this photo.
  bool offen(Map<String, dynamic>? sicht) {
    if (sicht?['nr'] != runde) return false;
    return fluch
        ? fluecheAus(sicht).any((f) => f.nr == nr && f.foto)
        : offeneAus(sicht)[fuer]?.nr == nr;
  }

  /// As in notifications.
  int get nummer => Thema.nummer(spiel, runde, fuer, nr);

  bool gleich(FotoFrage? f) =>
      f != null &&
      f.spiel == spiel &&
      f.fuer == fuer &&
      f.runde == runde &&
      f.nr == nr &&
      f.fluch == fluch;
}

/// A photo on its way. [abgelehnt]: why the server did not take it, until the person has read it.
class const WartendesFoto(
  final String id,
  final FotoFrage frage, {
  final String? abgelehnt,
});

/// Photos wait here until there is network, also after a restart. The same id counts only once.
class FotoAusgang extends Notifier<List<WartendesFoto>> {
  static const _name = 'foto_ausgang';
  static const _kamera = 'foto_kamera';
  static const _ordner = 'foto_ordner';
  static const _rest = 'foto_aufraeumen';

  /// Up to repair 2 the photos lay directly in the folder for all games; nothing is written there any more.
  static const _frueher = '.';
  static const _pause = Duration(seconds: 10);

  Timer? _spaeter;
  bool _laeuft = false;
  bool _nochmal = false;
  Future<void> _aufraeumung = Future.value();
  Future<void> _kameraFrei = Future.value();

  @override
  List<WartendesFoto> build() {
    ref.onDispose(() => _spaeter?.cancel());
    final merker = ref.read(merkerProvider);
    // Clearing up after an earlier game was interrupted or failed
    final rest = _restLesen(merker);
    if (rest.ordner.isNotEmpty || rest.kamera) {
      // Ended between the two notes of [leeren]: a later game never gets a folder that is to go
      if (rest.ordner.contains(merker.lesen(_ordner))) {
        merker
          ..merken(_ordner, null)
          ..merken(_name, null)
          ..merken(_kamera, null);
      }
      // With a note on a question the photo in the camera folder is one of a later game
      unawaited(
        _aufraeumen(kamera: rest.kamera && merker.lesen(_kamera) == null),
      );
    }
    final text = merker.lesen(_name);
    if (text == null) return const [];
    // Waiting since the time before the folders: the game gets its folder now
    _spielOrdner();
    return [
      for (final j in (jsonDecode(text) as List).cast<Map<String, Object?>>())
        WartendesFoto(
          j['id']! as String,
          FotoFrage.vonJson(j),
          abgelehnt: j['abgelehnt'] as String?,
        ),
    ];
  }

  void _setzen(List<WartendesFoto> neu) {
    state = neu;
    ref
        .read(merkerProvider)
        .merken(
          _name,
          neu.isEmpty
              ? null
              : jsonEncode([
                  for (final f in neu)
                    {'id': f.id, ...f.frage.json, 'abgelehnt': ?f.abgelehnt},
                ]),
        );
  }

  /// Each game has a folder of its own, so that clearing up late never meets the photos of the next one.
  String _spielOrdner() {
    final merker = ref.read(merkerProvider);
    final alt = merker.lesen(_ordner);
    if (alt != null) return alt;
    final neu = neueKennung();
    merker.merken(_ordner, neu);
    return neu;
  }

  Future<File> _datei(String id) async {
    final ordner = _spielOrdner();
    final alle = await ref.read(geraetProvider).fotoOrdner();
    final frueher = File('${alle.path}/$id.jpg');
    return frueher.existsSync()
        ? frueher
        : File('${alle.path}/$ordner/$id.jpg');
  }

  /// Moves a photo into the own folder, so that no second copy stays behind.
  Future<File> _holen(File foto, String id) async {
    final ziel = await _datei(id);
    await ziel.parent.create(recursive: true);
    try {
      return await foto.rename(ziel.path);
    } on FileSystemException {
      // Another file system
      await foto.copy(ziel.path);
      await foto.delete();
      return ziel;
    }
  }

  /// Null and deleted, if the game of [ordner] has ended, also while the photo is being moved.
  Future<File?> _uebernehmen(File foto, String id, String ordner) async {
    bool vorbei() => !_spielLaeuft(ordner);
    var hier = foto;
    if (!vorbei()) {
      try {
        hier = await _holen(foto, id);
      } on FileSystemException {
        if (!vorbei()) rethrow;
      }
      if (!vorbei()) return hier;
    }
    await verwerfen(hier);
    return null;
  }

  Future<void> verwerfen(File foto) async {
    try {
      await foto.delete();
    } on FileSystemException {
      // Already gone with the end of the game
    }
  }

  Future<void> senden(FotoFrage frage, File foto) async {
    final id = neueKennung();
    // The folder tells the game the photo was taken in
    final segmente = foto.parent.uri.pathSegments;
    final ordner = segmente.lastWhere((s) => s.isNotEmpty);
    if (await _uebernehmen(foto, id, ordner) == null) return;
    _setzen([
      // A new photo for the same question takes back what was said about the old one
      for (final f in state)
        if (f.abgelehnt == null || !f.frage.gleich(frage)) f,
      WartendesFoto(id, frage),
    ]);
    unawaited(jetztVersuchen());
  }

  void gelesen(String id) => _setzen([
    for (final f in state)
      if (f.id != id) f,
  ]);

  /// Nothing of a game stays on the phone after its end or after signing out.
  Future<void> leeren() async {
    _spaeter?.cancel();
    final merker = ref.read(merkerProvider);
    // All notes before the first wait: what comes afterwards belongs to the next game
    _restMerken(merker, {
      ..._restLesen(merker).ordner,
      ?merker.lesen(_ordner),
      _frueher,
    }, kamera: true);
    merker
      ..merken(_ordner, null)
      ..merken(_kamera, null);
    if (state.isNotEmpty) _setzen(const []);
    await _aufraeumen(kamera: true);
  }

  static ({Set<String> ordner, bool kamera}) _restLesen(Merker merker) {
    final text = merker.lesen(_rest);
    if (text == null) return (ordner: const {}, kamera: false);
    // Written by the version before the folders
    if (text == 'ja') return (ordner: const {_frueher}, kamera: true);
    final j = jsonDecode(text) as Map<String, Object?>;
    return (
      ordner: (j['ordner']! as List).cast<String>().toSet(),
      kamera: j['kamera']! as bool,
    );
  }

  static void _restMerken(
    Merker merker,
    Set<String> ordner, {
    required bool kamera,
  }) => merker.merken(
    _rest,
    ordner.isEmpty && !kamera
        ? null
        : jsonEncode({'ordner': ordner.toList(), 'kamera': kamera}),
  );

  /// The own folders do not wait for an open camera, its folder does.
  Future<void> _aufraeumen({required bool kamera}) => Future.wait([
    _aufraeumung = _aufraeumung.then((_) => _ordnerRaeumen()),
    if (kamera) _nurEiner(_kameraRaeumen),
  ]);

  /// Everything that touches the camera or its folder, across games: the next one starts only when the one
  /// before has moved its photo away or given up, so nobody deletes the photo of another.
  Future<T> _nurEiner<T>(Future<T> Function() arbeit) {
    final ergebnis = _kameraFrei.then((_) => arbeit());
    _kameraFrei = ergebnis.then<void>((_) {}, onError: (_) {});
    return ergebnis;
  }

  /// What fails stays noted and is tried again at the next start.
  Future<void> _ordnerRaeumen() async {
    if (!ref.mounted) return;
    final merker = ref.read(merkerProvider);
    final geraet = ref.read(geraetProvider);
    final weg = <String>{};
    for (final name in _restLesen(merker).ordner) {
      final gut = await _versucht(() async {
        if (name == _frueher) return await _fruehereLoeschen(geraet);
        final ordner = Directory('${(await geraet.fotoOrdner()).path}/$name');
        if (ordner.existsSync()) await ordner.delete(recursive: true);
      });
      if (gut) weg.add(name);
    }
    final rest = _restLesen(merker);
    _restMerken(merker, rest.ordner.difference(weg), kamera: rest.kamera);
  }

  Future<void> _kameraRaeumen() async {
    if (!ref.mounted) return;
    final merker = ref.read(merkerProvider);
    final geraet = ref.read(geraetProvider);
    final verloren = await _versucht(() async {
      final foto = await geraet.verlorenesFoto();
      if (foto != null) await verwerfen(foto);
    });
    final originale = await _versucht(() => _kameraLoeschen(geraet));
    _restMerken(
      merker,
      _restLesen(merker).ordner,
      kamera: !verloren || !originale,
    );
  }

  /// What still waits to be sent belongs to the running game and stays.
  Future<void> _fruehereLoeschen(Geraet geraet) async {
    final alle = await geraet.fotoOrdner();
    if (!alle.existsSync()) return;
    for (final f in alle.listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      final wartet = state.any((w) => name == '${w.id}.jpg');
      if (name.endsWith('.jpg') && !wartet) await f.delete();
    }
  }

  /// One step that fails never keeps the others from running.
  Future<bool> _versucht(Future<void> Function() schritt) async {
    try {
      await schritt();
      return true;
    } on Object catch (fehler) {
      debugPrint('Photos: ${fehler.runtimeType}');
      return false;
    }
  }

  /// Originals whose way into the own folder was interrupted: they are found by looking, not by a note.
  Future<void> _kameraLoeschen(Geraet geraet) async {
    final ordner = await geraet.kameraOrdner();
    if (!ordner.existsSync()) return;
    for (final f in ordner.listSync().whereType<File>()) {
      if (f.path.endsWith('.jpg')) await f.delete();
    }
  }

  /// Called when there is network again; otherwise it tries by itself every few seconds.
  Future<void> jetztVersuchen() async {
    if (_laeuft) {
      _nochmal = true;
      return;
    }
    _laeuft = true;
    _spaeter?.cancel();
    try {
      do {
        _nochmal = false;
        for (final f in state) {
          if (f.abgelehnt == null) await _abliefern(f);
          if (!ref.mounted) return;
        }
      } while (_nochmal);
    } on KeinNetz {
      if (ref.mounted) {
        _spaeter = Timer(_pause, () => unawaited(jetztVersuchen()));
      }
    } finally {
      _laeuft = false;
    }
  }

  Future<void> _abliefern(WartendesFoto f) async {
    String? grund;
    final datei = await _datei(f.id);
    if (datei.existsSync()) {
      try {
        await ref
            .read(kontoProvider.notifier)
            .bild('POST', f.frage.pfad(f.id), await datei.readAsBytes());
      } on ServerFehler catch (fehler) {
        if (const {'zu_viele_anfragen', 'serverfehler'}.contains(fehler.code)) {
          throw const KeinNetz();
        }
        grund = fehler.meldung;
      }
      if (datei.existsSync()) await datei.delete();
    }
    if (!ref.mounted) return;
    _setzen([
      for (final a in state)
        if (a.id != f.id)
          a
        else if (grund != null)
          WartendesFoto(f.id, f.frage, abgelehnt: grund),
    ]);
  }

  // --- camera ---

  bool _spielLaeuft(String ordner) =>
      ref.mounted && ref.read(merkerProvider).lesen(_ordner) == ordner;

  /// Remembers the question first: Android may end the app while the camera is open.
  Future<File?> aufnehmen(FotoFrage frage) {
    // Bound to the running game before the first wait
    final spielOrdner = _spielOrdner();
    return _nurEiner(() => _aufnehmen(frage, spielOrdner));
  }

  /// Asks before each step whether the game still runs: after its end nothing here is its own any more.
  Future<File?> _aufnehmen(FotoFrage frage, String spielOrdner) async {
    if (!_spielLaeuft(spielOrdner)) return null;
    final merker = ref.read(merkerProvider);
    final geraet = ref.read(geraetProvider);
    // A photo nobody asked for again, because its question is over
    if (merker.lesen(_kamera) != null) {
      merker.merken(_kamera, null);
      await _versucht(() async {
        final foto = await geraet.verlorenesFoto();
        if (foto != null) await verwerfen(foto);
      });
      if (!_spielLaeuft(spielOrdner)) return null;
    }
    await _versucht(() => _kameraLoeschen(geraet));
    if (!_spielLaeuft(spielOrdner)) return null;
    merker.merken(_kamera, jsonEncode(frage.json));
    final File? foto;
    try {
      foto = await geraet.fotoAufnehmen();
    } finally {
      merker.merken(_kamera, null);
    }
    if (foto == null) return null;
    return await _uebernehmen(foto, neueKennung(), spielOrdner);
  }

  /// The photo for [frage] taken just before the app was ended. Left untouched if it belongs to another one.
  Future<File?> verlorenes(FotoFrage frage) {
    final spielOrdner = _spielOrdner();
    return _nurEiner(() async {
      if (!_spielLaeuft(spielOrdner)) return null;
      final merker = ref.read(merkerProvider);
      final text = merker.lesen(_kamera);
      if (text == null) return null;
      final alt = FotoFrage.vonJson((jsonDecode(text) as Map).cast());
      if (!alt.gleich(frage)) return null;
      merker.merken(_kamera, null);
      final foto = await ref.read(geraetProvider).verlorenesFoto();
      return foto == null
          ? null
          : await _uebernehmen(foto, neueKennung(), spielOrdner);
    });
  }
}

final fotoAusgangProvider = NotifierProvider<FotoAusgang, List<WartendesFoto>>(
  FotoAusgang.new,
);

/// Address of a photo that came as an answer.
typedef FotoAdresse = ({String spiel, String foto});

final FutureProviderFamily<Uint8List, FotoAdresse> fotoProvider = FutureProvider
    .autoDispose
    .family<Uint8List, FotoAdresse>(
      (ref, wo) => ref
          .read(kontoProvider.notifier)
          .bild('GET', '/v1/spiele/${wo.spiel}/fotos/${wo.foto}'),
      retry: nochmalOhneNetz,
    );
