import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/ortung/ortung_plan.dart';
import 'package:schnapp/prototyp/berechtigung.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/prototyp/protokoll.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Where this phone is and since when, as long as it locates its team.
@immutable
class const EigenerOrt(
  final Ort ort,
  final double genauigkeit,
  final DateTime zeit,
);

@immutable
class const OrtungsStand({
  /// This phone is to be located now.
  final bool soll = false,
  final bool laeuft = false,

  /// The phone reported trouble since the last place, e.g. location switched off.
  final bool fehler = false,
  final EigenerOrt? ort,
  final ZonenLage? lage,
}) {
  /// It should locate and does not: permission missing, or the system allows it only with the app in front.
  bool get fehlt => soll && (!laeuft || fehler);
}

/// Locates this phone exactly while the view of the server asks for it: a running game, no pause, no night rest,
/// and this phone is the one of its team (S-86). Nothing else starts it, and nothing is kept on the phone.
class Ortung extends Notifier<OrtungsStand> {
  StreamSubscription<Position>? _strom;
  late AppLifecycleListener _leben;
  LiveVerbindung? _live;
  late ({String titel, String text}) _worte;
  OrtungsTakt? _gps;
  bool _vorn = true;

  /// False once the whole app is closed; then nothing may be told to it any more.
  bool lebt = true;
  bool _startet = false;
  bool _imNotfall = false;

  DateTime? _gesendetUm;
  ZonenLage? _gesendeteLage;
  (Ort, DateTime)? _anker;
  AkkuStand? _akku;
  DateTime? _akkuUm;

  Geraet get _geraet => ref.read(ortungsGeraetProvider);

  @override
  OrtungsStand build() {
    _leben = AppLifecycleListener(
      onStateChange: (zustand) {
        _vorn = zustand == AppLifecycleState.resumed;
        // The system starts a location only for an app in front; what had to wait is made up for now
        if (!_vorn) return;
        if (state.fehlt) {
          // Allowed in the settings meanwhile, or the location is switched on again
          _gps = null;
          unawaited(ref.read(erlaubnisProvider.notifier).neuLesen());
        }
        unawaited(_angleichen());
      },
    );
    ref
      ..listen(erlaubnisProvider, (_, _) => unawaited(_angleichen()))
      ..onDispose(() {
        lebt = false;
        _leben.dispose();
        unawaited(_strom?.cancel());
      });
    return const OrtungsStand();
  }

  /// Whether [stand] asks this phone for its place; in an emergency every one is asked (S-88).
  static bool gefragt(LiveStand stand) =>
      erlaubt(stand) &&
      stand.konto != null &&
      (_fuerTeam(stand) || _notfall(stand.sicht));

  static bool _fuerTeam(LiveStand stand) =>
      stand.sicht?.ortung?['handy'] == stand.konto;

  static bool _notfall(SpielSicht? sicht) =>
      sicht?.stopps.contains('notfall') ?? false;

  /// Whether the game may have any place at all: not in a pause, the night rest or after the end.
  static bool erlaubt(LiveStand stand) {
    final sicht = stand.sicht;
    if (sicht == null || stand.netz == Netz.beendet) return false;
    if (const {'lobby', 'ende'}.contains(sicht.phase)) return false;
    final stopps = sicht.stopps;
    return stopps.contains('notfall') ||
        !(stopps.contains('pause') || stopps.contains('nachtruhe'));
  }

  /// Called with every change of the game. [titel] and [text] are shown by the system while it locates.
  Future<void> folgen(
    LiveVerbindung live, {
    required String titel,
    required String text,
  }) async {
    if (!identical(live, _live)) _vergessen();
    _live = live;
    _worte = (titel: titel, text: text);
    final soll = gefragt(live.stand.value);
    if (soll != state.soll) _setzen(soll: soll);
    // Only places from after the call are shown: the next one must not wait for its turn
    final notfall = _notfall(live.stand.value.sicht);
    if (notfall && !_imNotfall) _gesendetUm = null;
    _imNotfall = notfall;
    await _angleichen();
  }

  /// No game any more on this phone.
  Future<void> beenden() async {
    _live = null;
    _setzen(soll: false);
    await _angleichen();
  }

  void _setzen({bool? soll, bool? laeuft, bool? fehler}) =>
      state = OrtungsStand(
        soll: soll ?? state.soll,
        laeuft: laeuft ?? state.laeuft,
        fehler: fehler ?? state.fehler,
        ort: state.ort,
        lage: state.lage,
      );

  void _vergessen() {
    _gesendetUm = null;
    _gesendeteLage = null;
    _anker = null;
  }

  /// Brings the location of the system in line with what is wanted.
  Future<void> _angleichen() async {
    if (!state.soll) return await _anhalten();
    if (_startet || !_vorn) return;
    final takt = _takt();
    // A restart needs the app in front as well; until then only the sending gets rarer
    if (_strom != null && _gps == takt) return;
    _startet = true;
    try {
      // The future still holds the old answer while listeners are told of a new one
      final geladen = await ref.read(erlaubnisProvider.future);
      final erlaubnis = ref.read(erlaubnisProvider).value ?? geladen;
      final erlaubt = erlaubnis.genuegt || ref.read(imTestspielProvider);
      if (!erlaubt || !state.soll || !_vorn) return;
      if (_strom case final alt?) {
        _strom = null;
        await alt.cancel();
        if (!state.soll || !_vorn) return _setzen(laeuft: false);
      }
      _gps = takt;
      _strom = _geraet
          .ortung(
            takt.profil.einstellungen(
              titel: _worte.titel,
              text: _worte.text,
              alle: takt.abstand,
            ),
          )
          .listen(
            _punkt,
            onError: (Object fehler) {
              debugPrint('Location: ${fehler.runtimeType}');
              _setzen(fehler: true);
            },
            onDone: () {
              _strom = null;
              _setzen(laeuft: false);
            },
          );
      _setzen(laeuft: true, fehler: false);
    } finally {
      _startet = false;
    }
    // The game may have changed while the system was asked
    if (!state.soll || _takt() != _gps) await _angleichen();
  }

  Future<void> _anhalten() async {
    final strom = _strom;
    _strom = null;
    _gps = null;
    _vergessen();
    if (state.laeuft || state.ort != null) {
      state = const OrtungsStand();
    }
    await strom?.cancel();
    // What could not be sent before the pause or the end is not sent afterwards
    await _live?.standorteVergessen();
  }

  OrtungsTakt _takt() {
    final sicht = _live?.stand.value.sicht;
    final akku = _akku;
    final notfall = _notfall(sicht);
    return ortungsTakt(
      OrtungsLage(
        phase: notfall ? 'notfall' : sicht?.phase ?? '',
        versteckt: !notfall && _verstecktMit(sicht),
        amRand: const {ZonenLage.rand, ZonenLage.draussen}.contains(state.lage),
        still: _stehtStill,
        akku: akku == null || akku.laedt ? null : akku.prozent,
      ),
    );
  }

  bool _verstecktMit(SpielSicht? sicht) {
    final ich = sicht?.spieler[_live?.stand.value.konto];
    final team = ich is Map ? ich['team'] : null;
    return team != null && team == sicht?.runde?['team'];
  }

  bool get _stehtStill => switch ((_anker, state.ort)) {
    ((_, final seit), final hier?) =>
      hier.zeit.difference(seit) >= OrtungsWerte.stillNach,
    _ => false,
  };

  void _punkt(Position p) {
    final live = _live;
    final alt = state.ort;
    // Remembered old places, and those arriving after the end
    if (live == null ||
        !state.soll ||
        alt != null && !p.timestamp.isAfter(alt.zeit)) {
      return;
    }
    final hier = EigenerOrt(
      Ort(p.longitude, p.latitude),
      p.accuracy,
      p.timestamp,
    );
    if (_anker case (final ort, _)
        when entfernung(ort, hier.ort) - hier.genauigkeit <=
            OrtungsWerte.stillUmkreis) {
      // Still there
    } else {
      _anker = (hier.ort, hier.zeit);
    }
    state = OrtungsStand(
      soll: true,
      laeuft: true,
      ort: hier,
      lage: _lage(live, hier),
    );
    unawaited(_melden(live, hier));
  }

  ZonenLage? _lage(LiveVerbindung live, EigenerOrt hier) {
    final sicht = live.stand.value.sicht;
    final mitte = sicht?.runde?['mitte'];
    final radius = sicht?.regeln['zonenradius_m'];
    if (mitte is! Map || radius is! num) return null;
    final neu = zonenLage(
      mitte: Ort(
        (mitte['lon'] as num).toDouble(),
        (mitte['lat'] as num).toDouble(),
      ),
      radius: radius.toDouble(),
      ort: hier.ort,
      genauigkeit: hier.genauigkeit,
    );
    // A rough place does not take a warning back
    return neu == ZonenLage.unklar ? state.lage ?? neu : neu;
  }

  Future<void> _melden(LiveVerbindung live, EigenerOrt hier) async {
    if (hier.genauigkeit > OrtungsWerte.brauchbar) return;
    final zuletzt = _gesendetUm;
    // iOS delivers every second; a second of tolerance for a phone that is a little early
    final faellig =
        zuletzt == null ||
        hier.zeit.difference(zuletzt) >=
            _takt().abstand - const Duration(seconds: 1);
    if (!faellig && state.lage == _gesendeteLage) return;
    _gesendetUm = hier.zeit;
    _gesendeteLage = state.lage;
    await _akkuLesen(hier.zeit);
    // Ended while the battery was read
    if (!state.soll || !identical(live, _live)) return;
    final fuerTeam = _fuerTeam(live.stand.value);
    await live.tun(
      fuerTeam ? AktionArt.standort : AktionArt.notfallStandort,
      daten: fuerTeam
          ? {'akku': ?_akku?.prozent, 'laedt': _akku?.laedt ?? false}
          : const {},
      ort: {
        'lat': hier.ort.breite,
        'lon': hier.ort.laenge,
        'genauigkeit_m': hier.genauigkeit,
      },
    );
    // The interval may have changed with battery or movement
    await _angleichen();
  }

  Future<void> _akkuLesen(DateTime jetzt) async {
    final um = _akkuUm;
    if (um != null && jetzt.difference(um) < OrtungsWerte.akkuAbfrage) return;
    _akkuUm = jetzt;
    _akku = await _geraet.akku();
  }
}

final ortungProvider = NotifierProvider<Ortung, OrtungsStand>(Ortung.new);
