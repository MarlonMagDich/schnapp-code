import 'dart:async';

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

  /// Whether the app has to tell these events: true unless notifications have told all of them. From then on
  /// they count as told, so that a late message does not repeat them.
  Future<bool> nochZuSagen(List<Ereignis> ereignisse) async {
    var neu = false;
    try {
      await _abgleich;
      for (final e in ereignisse) {
        // Without the permission nobody has seen the notification
        if (_erlaubt && await _buch.kennt(e)) continue;
        neu = true;
        await _buch.gesagt(e);
      }
    } on Object catch (fehler) {
      debugPrint('Notifications: ${fehler.runtimeType}');
      return true;
    }
    return neu;
  }

  /// The app is in front: clears what is shown, after writing down what it was about.
  void _aufraeumen() => _abgleich = _sicher(() async {
    for (final daten in await _ausgabe.gezeigtePushs()) {
      await _merken(daten);
    }
  }).then((_) => _sicher(() => _ausgabe.entfernen(Thema.gesendet)));

  Future<void> _merken(Map<String, dynamic> daten) async {
    if (MitteilungsBuch.ereignis(daten) case final e?) await _buch.gesagt(e);
  }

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
      ..add(
        push.vorn.listen(
          (daten) => unawaited(_sicher(() => _buch.gesehen(daten))),
        ),
      );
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
    if (!vorn) return;
    _aufraeumen();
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
    _leben.dispose();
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
