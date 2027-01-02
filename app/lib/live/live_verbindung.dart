import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:schnapp/live/leitung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';

enum Netz { verbindet, verbunden, offline, beendet }

/// Something that happened: kind, name and what the server tells about it.
typedef Neues = ({String art, String marke, Map<String, dynamic> daten});

/// What the views need to know about the connection and the game.
@immutable
class LiveStand {
  const new({
    this.netz = Netz.verbindet,
    this.sicht,
    this.konto,
    this.ende,
    this.meldung,
    this.versatz = Duration.zero,
    this.takt = 1,
    this.gemessen,
    this.neues = const [],
    this.nachgeholt = false,
    this.folge,
  });

  final Netz netz;

  /// The last known view, also without network.
  final SpielSicht? sicht;

  /// The events between the view before and [sicht], oldest first.
  final List<Neues> neues;

  /// [sicht] is the first one of a connection: [neues] may have happened long ago.
  final bool nachgeholt;

  /// How new [sicht] is, in the same order as the push messages (`MitteilungsBuch`).
  final int? folge;
  final String? konto;

  /// Why there will be no further attempt, with the German text of the server.
  final FehlerCode? ende;
  final String? meldung;

  /// Server time minus clock of the phone, for countdowns.
  final Duration versatz;

  /// So many times faster than real time the clock of the game runs; more than 1 only in a test game.
  final int takt;

  /// By the clock of the phone: when [versatz] was right.
  final DateTime? gemessen;

  /// The clock of the game now. All times of the view belong to it.
  DateTime jetzt() {
    final handy = DateTime.now();
    final seither = handy.difference(gemessen ?? handy) * (takt - 1);
    return handy.add(versatz + seither);
  }

  LiveStand mit({
    Netz? netz,
    SpielSicht? sicht,
    String? konto,
    Duration? versatz,
    int? takt,
    DateTime? gemessen,
    List<Neues>? neues,
    bool? nachgeholt,
    int? folge,
  }) => LiveStand(
    neues: neues ?? this.neues,
    nachgeholt: nachgeholt ?? this.nachgeholt,
    folge: folge ?? this.folge,
    netz: netz ?? this.netz,
    sicht: sicht ?? this.sicht,
    konto: konto ?? this.konto,
    ende: ende,
    meldung: meldung,
    versatz: versatz ?? this.versatz,
    takt: takt ?? this.takt,
    gemessen: gemessen ?? this.gemessen,
  );
}

/// [erneuern] asks for a fresh sign-in instead of the remembered one.
typedef TokenHolen = Future<String> Function({bool erneuern});

/// Keeps one game in step with the server: docs/schnittstelle.md.
class LiveVerbindung {
  new({
    required this.spiel,
    required this._speicher,
    required this._token,
    required this._oeffnen,
    this._uhr = DateTime.now,
    this._quittungFrist = const Duration(seconds: 20),
  });

  static const _tokenAlter = Duration(minutes: 45);
  static const _laengstePause = Duration(seconds: 30);
  static const _nachsicht = Duration(seconds: 3);
  static const _serverfehlerHoechstens = 5;
  static const _folge = 'folge';

  final String spiel;
  final Speicher _speicher;
  final TokenHolen _token;
  final LeitungOeffnen _oeffnen;
  final DateTime Function() _uhr;
  final Duration _quittungFrist;

  final ValueNotifier<LiveStand> _stand = ValueNotifier(const LiveStand());
  ValueListenable<LiveStand> get stand => _stand;

  final _takt = Stopwatch()..start();

  /// When actions of this start of the app happened, by a clock nobody can set.
  final Map<String, Duration> _geschehen = {};

  Leitung? _leitung;
  StreamIterator<String>? _empfang;
  Completer<void>? _pause;
  (String, Completer<Map<String, dynamic>>)? _unterwegs;
  Map<String, dynamic> _sicht = {};

  /// Arrived since the last view.
  final List<Neues> _neues = [];
  Timer? _offlineBald;
  bool _pumpt = false;
  bool _zu = false;
  int _abgewiesen = 0;
  DateTime? _pingUm;

  /// Shows the stored view and connects. Ends with [schliessen] or a final error.
  Future<void> starten() async {
    final alt = await _speicher.stand(spiel);
    if (alt?.sicht case final String sicht) {
      _sicht = jsonDecode(sicht) as Map<String, dynamic>;
      _setzen(
        _stand.value.mit(
          sicht: SpielSicht(_sicht),
          konto: alt!.konto,
          folge: _sicht[_folge] as int?,
        ),
      );
    }
    var fehlversuche = 0;
    while (!_zu) {
      final verbunden = await _einmal();
      if (_zu || _stand.value.netz == Netz.beendet) return;
      fehlversuche = verbunden ? 0 : fehlversuche + 1;
      if (verbunden) {
        // Often back at once; no message for that
        _offlineBald ??= Timer(_nachsicht, _offline);
      } else {
        _offline();
      }
      await _warten(fehlversuche);
    }
  }

  void _offline() {
    if (_stand.value.netz != Netz.beendet) {
      _setzen(_stand.value.mit(netz: Netz.offline));
    }
  }

  void _setzen(LiveStand neu) {
    if (!_zu) _stand.value = neu;
  }

  Future<void> _warten(int fehlversuche) async {
    final sekunden = min(_laengstePause.inSeconds, 1 << min(fehlversuche, 5));
    final pause = _pause = Completer<void>();
    final wecker = Timer(Duration(seconds: sekunden), jetztVersuchen);
    await pause.future;
    wecker.cancel();
    _pause = null;
  }

  /// The app comes to the front or the phone has network again: do not wait any longer.
  void jetztVersuchen() {
    if (_pause case final pause? when !pause.isCompleted) pause.complete();
  }

  Future<void> schliessen() async {
    _zu = true;
    _offlineBald?.cancel();
    jetztVersuchen();
    await _leitung?.schliessen();
    _stand.dispose();
  }

  // --- one connection ---

  /// True if the server let us in.
  Future<bool> _einmal() async {
    Timer? ping;
    Timer? erneuern;
    var drin = false;
    try {
      final token = await _token(erneuern: _abgewiesen > 0);
      final leitung = _leitung = await _oeffnen().timeout(_quittungFrist);
      if (_zu) return false;
      final alt = await _speicher.stand(spiel);
      _senden({
        'art': 'anmelden',
        'protokoll': protokoll,
        'token': token,
        'spiel': spiel,
        if (alt != null) 'strom': alt.strom,
        if (alt != null) 'nr': await _speicher.letzteNr(spiel),
        'chat': await _speicher.chatStaende(spiel),
      });
      ping = Timer.periodic(puls, (_) {
        _pingUm = _uhr();
        _senden({'art': 'ping'});
      });
      erneuern = Timer.periodic(_tokenAlter, (_) => unawaited(_erneuern()));
      final empfang = _empfang = StreamIterator(
        leitung.empfang.timeout(stille),
      );
      while (await empfang.moveNext()) {
        if (_zu) break;
        final n = jsonDecode(empfang.current) as Map<String, dynamic>;
        if (n['art'] == 'sicht') drin = true;
        await _verarbeiten(n);
        if (_stand.value.netz == Netz.beendet) break;
      }
    } on Object catch (fehler) {
      // No network, server away, silence: all the same for the person. The type only, no contents
      debugPrint('Live: ${fehler.runtimeType}');
    } finally {
      ping?.cancel();
      erneuern?.cancel();
      _pingUm = null;
      final leitung = _leitung;
      if (leitung != null) _trennen(leitung);
      _leitung = null;
      _empfang = null;
      if (_unterwegs case (_, final offen) when !offen.isCompleted) {
        offen.completeError(const _Abgerissen());
      }
    }
    return drin;
  }

  void _senden(Map<String, dynamic> n) {
    final leitung = _leitung;
    try {
      leitung?.senden(jsonEncode(n));
    } on Object {
      // Closed meanwhile, and the end has not been reported yet
      if (leitung != null) _trennen(leitung);
    }
  }

  /// Ends the reading at once, so that [starten] connects again. Nothing waits for the line itself:
  /// a dead one may take for ever to close and never report its end.
  void _trennen(Leitung leitung) {
    if (identical(leitung, _leitung)) {
      unawaited(_empfang?.cancel().catchError((_) {}));
    }
    unawaited(leitung.schliessen().catchError((_) {}));
  }

  Future<void> _erneuern() async {
    try {
      final token = await _token(erneuern: true);
      _senden({'art': 'token', 'token': token});
    } on Object catch (fehler) {
      // The server ends the connection when the old one has run out
      debugPrint('Live: token ${fehler.runtimeType}');
    }
  }

  Future<void> _verarbeiten(Map<String, dynamic> n) async {
    switch (n['art']) {
      case 'willkommen':
        _abgewiesen = 0;
        final konto = n['konto'] as String;
        await _speicher.begruesst(
          spiel,
          n['strom'] as String,
          konto,
          vonVorn: n['von_vorn'] as bool,
        );
        final jetzt = _uhr();
        _setzen(
          _stand.value.mit(
            konto: konto,
            versatz: _versatz(n['zeit'], jetzt),
            takt: n['takt'] as int?,
            gemessen: jetzt,
          ),
        );
      case 'ereignisse':
        final liste = (n['liste'] as List).cast<Map<String, dynamic>>();
        await _speicher.merken(spiel, liste);
        _neues.addAll([
          for (final e in liste)
            if ((e['art'], e['marke']) case (
              final String art,
              final String marke,
            ))
              (
                art: art,
                marke: marke,
                daten: (e['daten'] as Map?)?.cast() ?? const {},
              ),
        ]);
      case 'sicht':
        final felder = (n['felder'] as Map).cast<String, dynamic>();
        final voll = n['voll'] as bool;
        _sicht = {
          if (!voll) ..._sicht,
          ...felder,
          // Kept with the view on the phone
          _folge: ?n['folge'],
        };
        await _speicher.sichtMerken(spiel, _sicht);
        _offlineBald?.cancel();
        _offlineBald = null;
        _setzen(
          _stand.value.mit(
            netz: Netz.verbunden,
            sicht: SpielSicht(_sicht),
            neues: [..._neues],
            nachgeholt: voll,
            folge: _sicht[_folge] as int?,
          ),
        );
        _neues.clear();
        unawaited(_pumpen());
      case 'chat':
        await _speicher.chatMerken(
          spiel,
          (n['liste'] as List).cast<Map<String, dynamic>>(),
          konto: _stand.value.konto,
        );
      case 'quittung':
        if (_unterwegs case (final id, final offen)
            when id == n['id'] && !offen.isCompleted) {
          offen.complete(n);
        }
      case 'pong':
        final jetzt = _uhr();
        if (_pingUm case final ab?) {
          final mitte = ab.add(jetzt.difference(ab) ~/ 2);
          _setzen(
            _stand.value.mit(
              versatz: _versatz(n['zeit'], mitte),
              gemessen: mitte,
            ),
          );
        }
      case 'fehler':
        await _fehler(FehlerCode.von(n['fehler']), n['meldung'] as String?);
    }
  }

  Duration _versatz(Object? serverzeit, DateTime handyzeit) =>
      DateTime.parse(serverzeit! as String).difference(handyzeit);

  Future<void> _fehler(FehlerCode code, String? meldung) async {
    // Once with a fresh sign-in; refused again, the person has to sign in
    final abgemeldet =
        code == FehlerCode.anmeldungUngueltig && ++_abgewiesen > 1;
    if (!abgemeldet && !endgueltigeFehler.contains(code)) return;
    if (code == FehlerCode.nichtDabei) {
      await _speicher.vergessen(spiel);
      _sicht = {};
      _setzen(LiveStand(netz: Netz.beendet, ende: code, meldung: meldung));
      return;
    }
    final alt = _stand.value;
    _setzen(
      LiveStand(
        netz: Netz.beendet,
        sicht: alt.sicht,
        konto: alt.konto,
        ende: code,
        meldung: meldung,
        versatz: alt.versatz,
        takt: alt.takt,
        gemessen: alt.gemessen,
      ),
    );
  }

  // --- actions ---

  /// Stores the action first and then sends it as soon as there is network, all in their order.
  Future<void> tun(
    AktionArt was, {
    Map<String, Object?> daten = const {},
    Map<String, double>? ort,
  }) async {
    final id = neueKennung();
    _geschehen[id] = _takt.elapsed;
    await _speicher.einreihen(
      AusgangCompanion.insert(
        spiel: spiel,
        id: id,
        was: was.code,
        zeitMs: _uhr().millisecondsSinceEpoch,
        daten: jsonEncode(daten),
        ort: Value(ort == null ? null : jsonEncode(ort)),
      ),
      ausser: _unterwegs?.$1,
    );
    unawaited(_pumpen());
  }

  /// Pause or end: a place that is still waiting must not leave any more.
  Future<void> standorteVergessen() async {
    if (!_zu) await _speicher.standorteVergessen(spiel, ausser: _unterwegs?.$1);
  }

  /// Clears a refused action after the person has read why.
  Future<void> gelesen(String id) => _speicher.erledigt(id);

  /// Takes an action back that is still waiting for network; false: it is on its way already.
  Future<bool> zurueckziehen(String id) async {
    if (_unterwegs?.$1 == id) return false;
    await _speicher.erledigt(id);
    _geschehen.remove(id);
    return true;
  }

  Stream<List<Nachricht>> get chat => _speicher.chatVerlauf(spiel);

  /// The person has the messages of this chat in front of them; null: common chat.
  Future<void> chatGelesen(String? team) => _speicher.chatGelesen(spiel, team);

  Stream<List<Wartend>> get nachzuegler => _speicher.nachzuegler(spiel);

  /// One action after the other, the next one only after the receipt: this keeps the order.
  Future<void> _pumpen() async {
    if (_pumpt) return;
    _pumpt = true;
    var stumm = false;
    try {
      while (!_zu && _stand.value.netz == Netz.verbunden && _leitung != null) {
        final a = await _speicher.naechste(spiel);
        if (a == null) return;
        await _abliefern(a);
      }
    } on _Abgerissen {
      // Stays in the outbox; the same id counts only once
    } on TimeoutException {
      // This line is dead; the next one starts again
      stumm = true;
      if (_leitung case final leitung?) _trennen(leitung);
    } finally {
      _unterwegs = null;
      _pumpt = false;
    }
    // Added or connected again while this run was ending
    if (!stumm &&
        !_zu &&
        _stand.value.netz == Netz.verbunden &&
        _leitung != null &&
        await _speicher.naechste(spiel) != null) {
      unawaited(_pumpen());
    }
  }

  Future<void> _abliefern(Wartend a) async {
    final offen = Completer<Map<String, dynamic>>();
    _unterwegs = (a.id, offen);
    final gesendet = _uhr().toUtc();
    _senden({
      'art': 'aktion',
      'id': a.id,
      'was': a.was,
      'zeit': gesendet.subtract(_alter(a, gesendet)).toIso8601String(),
      'gesendet': gesendet.toIso8601String(),
      'daten': jsonDecode(a.daten),
      if (a.ort != null) 'ort': jsonDecode(a.ort!),
    });
    final q = await offen.future.timeout(_quittungFrist);
    _unterwegs = null;
    final versuche = a.versuche + 1;
    if (q['ok'] == true) {
      await _speicher.erledigt(a.id);
    } else if (q['endgueltig'] == true ||
        (FehlerCode.von(q['fehler']) == FehlerCode.serverfehler &&
            versuche >= _serverfehlerHoechstens)) {
      // Nobody needs to hear about a location that came too late
      Speicher.nurOrt.contains(a.was)
          ? await _speicher.erledigt(a.id)
          : await _speicher.ablehnen(a.id, q['meldung'] as String? ?? '');
    } else {
      await _speicher.versucht(a.id, versuche);
      await Future<void>.delayed(const Duration(seconds: 5));
      return;
    }
    _geschehen.remove(a.id);
  }

  /// How long ago it happened. The running clock stands while the phone sleeps, the other one can be set:
  /// the longer time is right unless somebody set the clock forward.
  Duration _alter(Wartend a, DateTime jetzt) {
    final uhr = Duration(milliseconds: jetzt.millisecondsSinceEpoch - a.zeitMs);
    final takt = switch (_geschehen[a.id]) {
      final ab? => _takt.elapsed - ab,
      null => Duration.zero,
    };
    return uhr > takt ? uhr : takt;
  }
}

class const _Abgerissen() implements Exception;
