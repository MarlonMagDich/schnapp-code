import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/push_anmeldung.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
import 'package:schnapp/mitteilung/buch.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/spiel/bereitschaft.dart';

final mitteilungsAusgabeProvider = Provider<MitteilungsAusgabe>(
  (_) => GeraeteAusgabe(),
);

/// The kinds somebody has switched off. Stays on this phone; the server is told with the registration.
class AusgeschalteteMitteilungen extends Notifier<Set<Schalter>> {
  static const _name = 'mitteilungen_aus';

  static Set<Schalter> lesen(Merker merker) => {
    for (final name in (merker.lesen(_name) ?? '').split(','))
      if (Schalter.values.asNameMap()[name] case final s? when s.abschaltbar) s,
  };

  @override
  Set<Schalter> build() => lesen(ref.watch(merkerProvider));

  void setzen(Schalter schalter, {required bool an}) {
    if (!schalter.abschaltbar) return;
    state = an ? state.difference({schalter}) : {...state, schalter};
    ref.read(merkerProvider).merken(_name, state.map((s) => s.name).join(','));
  }
}

final ausgeschalteteMitteilungenProvider =
    NotifierProvider<AusgeschalteteMitteilungen, Set<Schalter>>(
      AusgeschalteteMitteilungen.new,
    );

final mitteilungenProvider = Provider<Mitteilungen>((ref) {
  final mitteilungen = Mitteilungen(ref);
  ref.onDispose(mitteilungen.schliessen);
  return mitteilungen;
});

/// Events whose messages have not arrived yet.
typedef _Warten = ({Set<String> offen, Completer<bool> fertig});

/// Decides who speaks, so that nothing is heard twice: in front the app, otherwise the notification.
class Mitteilungen {
  new(this._ref) {
    _leben = AppLifecycleListener(onStateChange: _wechsel);
  }

  final Ref _ref;
  late final AppLifecycleListener _leben;
  final List<StreamSubscription<Object?>> _abos = [];
  final _getippt = StreamController<Getippt>.broadcast();
  final List<Getippt> _wartend = [];

  bool _vorn = true;

  /// So long the app waits for a message under way before it speaks itself.
  static const _geduld = Duration(seconds: 2);

  /// So long after a new connection its events count as caught up on.
  static const _nachholen = Duration(seconds: 2);
  DateTime _nachholenBis = DateTime(0);

  final List<_Warten> _wartende = [];

  /// Done as soon as the app is in front again.
  Completer<void>? _zurueck;
  bool _zu = false;

  /// Names of events whose message came while the app was in front.
  final Set<String> _angekommen = {};

  /// What an iPhone has shown by itself is being written down, then cleared.
  Future<void> _abgleich = Future.value();

  MitteilungsBuch get _buch => _ref.read(mitteilungsBuchProvider);
  MitteilungsAusgabe get _ausgabe => _ref.read(mitteilungsAusgabeProvider);
  final Texte _t = lookupTexte(const Locale('de'));

  bool get vorn => _vorn;

  bool an(Schalter schalter) =>
      !_ref.read(ausgeschalteteMitteilungenProvider).contains(schalter);

  bool get _erlaubt => _ref.read(mitteilungsErlaubnisProvider).value ?? false;

  /// True: notifications tell what happens now; the app keeps silent. Without the permission the app vibrates
  /// in the background as well as it can.
  bool get sprechen => _erlaubt && !_vorn;

  /// What the live connection tells next may have happened before it was there.
  void nachholen() => _nachholenBis = DateTime.now().add(_nachholen);

  /// Whether the app has to tell these events: true unless notifications have told all of them. From then on
  /// they count as told, so that a late message does not repeat them.
  Future<bool> nochZuSagen(List<Ereignis> ereignisse) async {
    // Read now: later it is about other events
    final nachgeholt = DateTime.now().isBefore(_nachholenBis);
    try {
      while (true) {
        if (nachgeholt) await _nachrichtAbwarten(ereignisse);
        if (_zu) return false;
        await _abgleich;
        final neu = await _buch.allein(() async {
          // Left again while waiting for the lock
          if (nachgeholt && _systemZeigt && !_vorn) return null;
          var neu = false;
          for (final e in ereignisse) {
            // Without the permission nobody has seen the notification
            if (_erlaubt && await _buch.kennt(e)) continue;
            neu = true;
            await _buch.gesagt(e);
          }
          return neu;
        });
        if (neu != null) return neu;
      }
    } on Object catch (fehler) {
      debugPrint('Notifications: ${fehler.runtimeType}');
      return true;
    }
  }

  /// An iPhone shows a message by itself as soon as the app is not in front, and nobody can hold it back.
  bool get _systemZeigt =>
      defaultTargetPlatform == TargetPlatform.iOS && _erlaubt;

  /// So what happened while there was no connection waits for its message, which may still be under way: in
  /// front it arrives silently and the app speaks. If the app is left meanwhile, the events stay open until it
  /// is back: then those the system has shown are written down, and the others wait once more.
  Future<void> _nachrichtAbwarten(List<Ereignis> ereignisse) async {
    while (_systemZeigt && !_zu) {
      if (!_vorn) {
        await (_zurueck ??= Completer<void>()).future;
        continue;
      }
      await _abgleich;
      final offen = <String>{};
      for (final e in ereignisse) {
        if (!await _buch.kennt(e) && !_angekommen.contains(e.marke)) {
          offen.add(e.marke);
        }
      }
      if (!_vorn) continue;
      if (offen.isEmpty) return;
      final warten = (offen: offen, fertig: Completer<bool>());
      _wartende.add(warten);
      final frist = Timer(_geduld, () => _fertig(warten));
      final geblieben = await warten.fertig.future;
      frist.cancel();
      if (geblieben) return;
    }
  }

  /// [geblieben] false: the app has been left.
  void _fertig(_Warten w, {bool geblieben = true}) {
    if (_wartende.remove(w)) w.fertig.complete(geblieben);
  }

  void _unterbrechen() {
    for (final w in [..._wartende]) {
      _fertig(w, geblieben: false);
    }
  }

  void _weiter() {
    _zurueck?.complete();
    _zurueck = null;
  }

  /// A message that arrives while the app is in front; the system does not show it.
  void _vonVorn(Map<String, dynamic> daten) {
    unawaited(_sicher(() => _buch.gesehen(daten)));
    final marken = MitteilungsBuch.ereignisse(daten).map((e) => e.marke);
    _angekommen.addAll(marken);
    for (final w in [..._wartende]) {
      w.offen.removeAll(marken);
      if (w.offen.isEmpty) _fertig(w);
    }
  }

  /// The app is in front: clears what is shown, after writing down what it was about.
  void _aufraeumen() => _abgleich = _sicher(() async {
    final gezeigt = await _ausgabe.gezeigtePushs();
    for (final daten in gezeigt) {
      await _merken(daten);
    }
  }).then((_) => _sicher(() => _ausgabe.entfernen(Thema.gesendet)));

  Future<void> _merken(Map<String, dynamic> daten) => _buch.allein(() async {
    for (final e in MitteilungsBuch.ereignisse(daten)) {
      await _buch.gesagt(e);
    }
  });

  /// Once, when the app starts.
  Future<void> starten() async {
    _ref
      ..listen(signalEinstellungProvider, (alt, neu) {
        if (_klang(alt) == _klang(neu)) return;
        unawaited(_sicher(() => _ausgabe.kanaele(_t, neu)));
        unawaited(_ref.read(pushProvider).einstellungenMelden());
      })
      ..listen(ausgeschalteteMitteilungenProvider, (_, _) {
        unawaited(_ref.read(pushProvider).einstellungenMelden());
      });
    final push = _ref.read(pushProvider);
    _abos
      ..add(push.geoeffnet.listen(_vonPush))
      ..add(push.vorn.listen(_vonVorn));
    await _sicher(
      () => _ausgabe.einrichten(
        _t,
        _ref.read(signalEinstellungProvider),
        getippt: melden,
      ),
    );
    _aufraeumen();
    unawaited(_sicher(() => _buch.aufraeumen()));
    await _sicher(() async {
      if (await push.startNachricht() case final daten?) _vonPush(daten);
    });
  }

  static (bool, bool)? _klang(SignalEinstellung? e) =>
      e == null ? null : (e.ton, e.vibration);

  void _wechsel(AppLifecycleState zustand) {
    final vorn =
        zustand == AppLifecycleState.resumed ||
        zustand == AppLifecycleState.inactive;
    if (vorn == _vorn) return;
    _vorn = vorn;
    if (!vorn) {
      _unterbrechen();
      return;
    }
    _aufraeumen();
    _weiter();
    unawaited(_ref.read(mitteilungsErlaubnisProvider.notifier).neuLesen());
    unawaited(_ref.read(pushProvider).nachmelden());
  }

  /// On iPhones: taps on what the system has shown by itself.
  void _vonPush(Map<String, dynamic> daten) {
    final spiel = daten['spiel'];
    if (spiel is! String) return;
    unawaited(_sicher(() => _merken(daten)));
    melden((
      spiel: spiel,
      aktion:
          MitteilungsAktion.values.asNameMap()[daten['aktion']] ??
          MitteilungsAktion.oeffnen,
      thema: int.tryParse('${daten['nr']}'),
      frage: int.tryParse('${daten['frage']}'),
      text: null,
    ));
  }

  /// Taps wait until somebody listens: the app may have been started by them.
  @visibleForTesting
  void melden(Getippt g) =>
      _getippt.hasListener ? _getippt.add(g) : _wartend.add(g);

  StreamSubscription<Getippt> beimTippen(void Function(Getippt) tun) {
    final abo = _getippt.stream.listen(tun);
    _wartend
      ..forEach(_getippt.add)
      ..clear();
    return abo;
  }

  /// A notification of the phone itself.
  Future<void> zeigen(Mitteilung m) async {
    if (!_erlaubt || !an(m.schalter)) return;
    await _sicher(
      () => _ausgabe.zeigen(_t, m, _ref.read(signalEinstellungProvider)),
    );
  }

  Future<void> entfernen(Iterable<int> themen) =>
      _sicher(() => _ausgabe.entfernen(themen));

  /// Trouble with notifications must never disturb the game.
  Future<void> _sicher(Future<void> Function() tun) async {
    try {
      await tun();
    } on Object catch (fehler) {
      debugPrint('Notifications: ${fehler.runtimeType}');
    }
  }

  void schliessen() {
    _zu = true;
    _leben.dispose();
    _unterbrechen();
    _weiter();
    for (final abo in _abos) {
      unawaited(abo.cancel());
    }
    unawaited(_getippt.close());
  }
}

/// Signals of what happens in the game. For what fingers do here and now: `signalgeberProvider`.
class SpielSignale(final Ref _ref) {
  /// [von]: the events it is about, as far as a notification may have told them already.
  void geben(Signal signal, {List<Ereignis> von = const []}) =>
      gruppe(von)(signal);

  /// For several signals about the same events.
  void Function(Signal) gruppe(List<Ereignis> von) {
    Future<bool>? zuSagen;
    return (signal) {
      final mitteilungen = _ref.read(mitteilungenProvider);
      if (mitteilungen.sprechen) return;
      final geber = _ref.read(signalgeberProvider);
      if (von.isEmpty) return geber.geben(signal);
      unawaited(
        (zuSagen ??= mitteilungen.nochZuSagen(von)).then((neu) {
          if (neu) geber.geben(signal);
        }),
      );
    };
  }
}

final spielSignaleProvider = Provider<SpielSignale>(SpielSignale.new);
