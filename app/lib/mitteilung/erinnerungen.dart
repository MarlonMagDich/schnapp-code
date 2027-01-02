import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
import 'package:schnapp/mitteilung/buch.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/spieluhr.dart';

/// One reminder and when it is due, by the clock of the phone. In the past: it has come and still holds.
typedef Erinnerung = ({Mitteilung was, DateTime wann});

/// What the hiders have to be reminded of, worked out from the view; nothing while the clock stands.
Map<int, Erinnerung> erinnerungen(
  Texte t,
  String spiel,
  LiveStand stand, {
  required DateTime jetzt,
  required bool leise,
}) {
  final sicht = stand.sicht;
  final runde = sicht?.runde;
  final team = eigenesTeam(stand);
  if (sicht == null || runde == null || team == null) return const {};
  if (team != runde['team'] || sicht.stopps.isNotEmpty) return const {};
  final uhr = Spieluhr.von(sicht);
  if (!uhr.laeuft) return const {};

  /// By the clock of the phone: [vorher] before the game clock shows [spielzeit]. Null: that is over.
  DateTime? wann(Duration? spielzeit, Duration vorher) {
    final ende = spielzeit == null ? null : uhr.wann(spielzeit);
    if (ende == null) return null;
    final noch = ende.difference(stand.jetzt());
    if (noch <= Duration.zero) return null;
    return jetzt.add((noch - vorher) ~/ stand.takt);
  }

  final plan = <int, Erinnerung>{};
  void dazu(
    int thema,
    DateTime? wann,
    String titel,
    String text,
    MitteilungsAktion aktion, {
    int? frage,
  }) {
    if (wann == null) return;
    plan[thema] = (
      wann: wann,
      was: Mitteilung(
        spiel: spiel,
        thema: thema,
        titel: titel,
        text: text,
        schalter: Schalter.zeit,
        aktion: aktion,
        leise: leise,
        frage: frage,
      ),
    );
  }

  if (sicht.phase == 'verstecken') {
    dazu(
      Thema.zeitVersteck,
      wann(
        Spieluhr.sekunden(runde['versteck_ende_s']),
        const Duration(minutes: 5),
      ),
      t.zeitVersteckTitel,
      t.zeitVersteckText,
      MitteilungsAktion.oeffnen,
    );
  }
  // Every question has its own: without network the later ones must come too
  for (final MapEntry(key: fuer, value: f) in offeneAus(runde).entries) {
    final foto = f.foto;
    final nummer = Thema.nummer(
      spiel,
      (runde['nr'] as num?)?.toInt() ?? 0,
      fuer,
      f.nr ?? 0,
    );
    dazu(
      nummer,
      wann(Spieluhr.sekunden(f.faellig), Duration(minutes: foto ? 2 : 1)),
      foto ? t.zeitFotoTitel : t.zeitFrageTitel,
      foto ? t.zeitFotoText : t.zeitFrageText,
      foto ? MitteilungsAktion.foto : MitteilungsAktion.frage,
      frage: nummer,
    );
  }
  return plan;
}

/// Keeps the reminders planned on the phone in step with the game.
class Erinnerungen {
  new(this._ref)
    : _ausgabe = _ref.read(mitteilungsAusgabeProvider),
      _buch = _ref.read(mitteilungsBuchProvider);

  /// The clock of the phone is measured anew with every connection; less is no change.
  static const _ungenau = Duration(seconds: 2);

  final Ref _ref;
  final Map<int, Erinnerung> _plan = {};
  final Map<int, Timer> _wecker = {};
  Future<void> _schlange = Future.value();

  final MitteilungsAusgabe _ausgabe;
  final MitteilungsBuch _buch;
  final Texte _t = lookupTexte(const Locale('de'));

  /// Those planned before the app was started again are not in [_plan].
  bool _erstes = true;

  void folgen(String spiel, LiveStand stand) {
    final an = _ref.read(mitteilungenProvider).an(Schalter.zeit);
    _angleichen(
      an
          ? erinnerungen(
              _t,
              spiel,
              stand,
              jetzt: DateTime.now(),
              leise: _ref.read(signalEinstellungProvider).versteckt,
            )
          : const {},
      stand.folge,
    );
  }

  /// The game is over or left.
  void beenden() => _angleichen(const {});

  /// [stand]: how new the view is the plan is made from.
  void _angleichen(Map<int, Erinnerung> soll, [int? stand]) {
    if (_erstes) {
      _erstes = false;
      const alle = [Thema.zeitVersteck, Thema.zeitFrage];
      _reihen(() => _ausgabe.entfernen(alle));
    }
    for (final thema in {..._plan.keys, ...soll.keys}) {
      final (alt, neu) = (_plan[thema], soll[thema]);
      if (neu == null) {
        // Also one that has come
        if (_plan.remove(thema) != null) _reihen(() => _streichen(thema));
      } else if (alt == null || !_gleich(alt, neu)) {
        _plan[thema] = neu;
        final klang = _ref.read(signalEinstellungProvider);
        final themen = {
          thema,
          if (Thema.meint(Thema.zeitFrage, thema)) Thema.zeitFrage,
        };
        final spiel = neu.was.spiel;
        _reihen(
          () => _buch.allein(() async {
            final offen = await _buch.offen(
              spiel,
              themen,
              stand,
              auchGleich: true,
            );
            if (offen.length < themen.length) {
              // A message newer than this view has taken it away; the next view decides
              _wecker.remove(thema)?.cancel();
              if (identical(_plan[thema], neu)) _plan.remove(thema);
              return;
            }
            await _planen(thema, neu, klang);
            // A message from before that arrives late must not take it away
            await _buch.angewandt(spiel, themen, stand);
          }),
        );
      }
    }
  }

  static bool _gleich(Erinnerung a, Erinnerung b) =>
      a.wann.difference(b.wann).abs() < _ungenau &&
      a.was.text == b.was.text &&
      (a.was.leise == b.was.leise || !b.wann.isAfter(DateTime.now()));

  Future<void> _streichen(int thema) async {
    _wecker.remove(thema)?.cancel();
    await _ausgabe.entfernen([thema]);
  }

  Future<void> _planen(int thema, Erinnerung e, SignalEinstellung klang) async {
    await _streichen(thema);
    if (!e.wann.isAfter(DateTime.now())) return;
    await _ausgabe.planen(_t, e.was, e.wann, klang);
    if (await _ausgabe.genau()) return;
    // Android may be minutes late without the permission: as long as the app runs, it is on time itself
    _wecker[thema] = Timer(e.wann.difference(DateTime.now()), () {
      _wecker.remove(thema);
      _reihen(() async {
        if (_plan[thema] != e) return;
        await _ausgabe.entfernen([thema]);
        await _ausgabe.zeigen(_t, e.was, klang);
      });
    });
  }

  /// One after the other, so that planning never overtakes taking away.
  void _reihen(Future<void> Function() tun) {
    _schlange = _schlange.then((_) => tun()).catchError((Object fehler) {
      debugPrint('Reminder: ${fehler.runtimeType}');
    });
    unawaited(_schlange);
  }

  void schliessen() {
    for (final w in _wecker.values) {
      w.cancel();
    }
  }
}

final erinnerungenProvider = Provider<Erinnerungen>((ref) {
  final e = Erinnerungen(ref);
  ref.onDispose(e.schliessen);
  return e;
});
