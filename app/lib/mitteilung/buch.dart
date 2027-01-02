import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Small values shared by the app and its background part, which run side by side: always read anew.
abstract interface class BuchAblage {
  Future<String?> lesen(String name);
  Future<void> merken(String name, String wert);
  Future<void> vergessen(String name);
  Future<Set<String>> namen();

  /// Runs [tun] while nobody else does, neither the app nor its background part. Never one inside another.
  Future<T> allein<T>(Future<T> Function() tun);
}

class GeraeteBuchAblage implements BuchAblage {
  late final _ablage = SharedPreferencesAsync();

  @override
  Future<String?> lesen(String name) => _ablage.getString(name);
  @override
  Future<void> merken(String name, String wert) =>
      _ablage.setString(name, wert);
  @override
  Future<void> vergessen(String name) => _ablage.remove(name);
  @override
  Future<Set<String>> namen() async => {
    for (final name in await _ablage.getKeys())
      if (name.startsWith(MitteilungsBuch.vorsatz)) name,
  };

  @override
  Future<T> allein<T>(Future<T> Function() tun) => Tuer.allein(tun);
}

/// A lock between the isolates of the app, which are all in one process. Only one of them can register the
/// name; the file locks of Dart hold between processes, not here.
abstract final class Tuer {
  static const _name = 'schnapp/mitteilung';

  /// Held while the name is taken away, so that nobody takes away that of a successor.
  static const _raeumt = 'schnapp/mitteilung/raeumt';

  /// So often nobody has answered: gone, without having cleaned up. Counted in looks, not in time: while the
  /// system lets the app sleep, nobody can answer.
  static const _stumm = 250;

  /// A hanging call to the system must not hold up those who wait for it for ever. It keeps the lock until it
  /// really ends; waiting for it, or for the lock, ends with a [TimeoutException].
  static const _laengstens = Duration(seconds: 30);

  static Future<T> allein<T>(
    Future<T> Function() tun, {
    Duration laengstens = _laengstens,
  }) async {
    final ich = RawReceivePort((Object? wer) => (wer! as SendPort).send(null));
    final seit = Stopwatch()..start();
    try {
      while (!IsolateNameServer.registerPortWithName(ich.sendPort, _name)) {
        if (seit.elapsed > laengstens) throw TimeoutException('lock');
        final wer = IsolateNameServer.lookupPortByName(_name);
        if (wer != null && !await _antwortet(wer)) await _raeumen(wer);
        await Future<void>.delayed(Dauer.tuerTakt);
      }
    } on Object {
      ich.close();
      rethrow;
    }
    return await _halten(ich, tun).timeout(laengstens);
  }

  static Future<T> _halten<T>(
    RawReceivePort ich,
    Future<T> Function() tun,
  ) async {
    try {
      return await tun();
    } finally {
      await _raeumen(ich.sendPort);
      ich.close();
    }
  }

  /// Takes the name away from [wer]. Without a pause between the first and the last step, so whoever does it
  /// cannot end in between.
  static Future<void> _raeumen(SendPort wer) async {
    while (!IsolateNameServer.registerPortWithName(wer, _raeumt)) {
      await Future<void>.delayed(Dauer.tuerTakt);
    }
    if (IsolateNameServer.lookupPortByName(_name) == wer) {
      IsolateNameServer.removePortNameMapping(_name);
    }
    IsolateNameServer.removePortNameMapping(_raeumt);
  }

  /// False: [wer] still has the name, but its isolate has ended.
  static Future<bool> _antwortet(SendPort wer) async {
    var da = false;
    final antwort = RawReceivePort((_) => da = true);
    wer.send(antwort.sendPort);
    bool besetzt() => IsolateNameServer.lookupPortByName(_name) == wer;
    for (var n = 0; !da && besetzt() && n < _stumm; n++) {
      await Future<void>.delayed(Dauer.tuerTakt);
    }
    antwort.close();
    return da || !besetzt();
  }
}

/// Something that happened, as the message and the live connection both name it.
typedef Ereignis = ({String spiel, int thema, String marke});

/// What this phone has told already, and how new the last message about every subject was. Messages may arrive
/// late and in the wrong order, and the same event comes over the live connection too.
///
/// Reading and then acting on it belongs into one [allein], up to the notification itself.
class MitteilungsBuch {
  new(this._ablage, {this._jetzt = DateTime.now});

  static const vorsatz = 'mitteilung/';

  /// So many of the last events about one subject are remembered.
  static const _marken = 32;
  static const _haltbar = Duration(days: 14);

  final BuchAblage _ablage;
  final DateTime Function() _jetzt;

  static String _folge(String spiel, int thema) => '$vorsatz$spiel/$thema/f';
  static String _gesagt(String spiel, int thema) => '$vorsatz$spiel/$thema/m';

  Future<T> allein<T>(Future<T> Function() tun) => _ablage.allein(tun);

  /// Those of [themen] about which nothing newer has arrived. [folge] null: from an older server.
  /// [auchGleich]: for the view, which shows the same moment as the message that came before it.
  Future<Set<int>> offen(
    String spiel,
    Iterable<int> themen,
    int? folge, {
    bool auchGleich = false,
  }) async {
    if (folge == null) return themen.toSet();
    return {
      for (final thema in themen)
        if (folge + (auchGleich ? 1 : 0) >
            (int.tryParse(await _ablage.lesen(_folge(spiel, thema)) ?? '') ??
                0))
          thema,
    };
  }

  Future<void> angewandt(String spiel, Iterable<int> themen, int? folge) async {
    if (folge == null) return;
    for (final thema in await offen(spiel, themen, folge)) {
      await _ablage.merken(_folge(spiel, thema), '$folge');
    }
  }

  Future<List<String>> _lesen(Ereignis e) async {
    final wert = await _ablage.lesen(_gesagt(e.spiel, e.thema));
    return wert == null ? const [] : wert.split(',').skip(1).toList();
  }

  Future<bool> kennt(Ereignis e) async => (await _lesen(e)).contains(e.marke);

  /// The person has been told of it, by a notification or by the app.
  Future<void> gesagt(Ereignis e) async {
    final alt = await _lesen(e);
    if (alt.contains(e.marke)) return;
    final neu = [...alt, e.marke];
    await _ablage.merken(
      _gesagt(e.spiel, e.thema),
      [
        _jetzt().microsecondsSinceEpoch,
        ...neu.skip(neu.length > _marken ? neu.length - _marken : 0),
      ].join(','),
    );
  }

  /// The events a push message is about; empty: none, or from an older server.
  static List<Ereignis> ereignisse(Map<String, dynamic> daten) => switch ((
    daten['spiel'],
    int.tryParse('${daten['nr']}'),
    daten['marke'],
  )) {
    (final String spiel, final int thema, final String marken) => [
      for (final marke in marken.split(','))
        (spiel: spiel, thema: thema, marke: marke),
    ],
    _ => const [],
  };

  /// A message that is not shown because the app is in front: nothing older may appear later.
  Future<void> gesehen(Map<String, dynamic> daten) => allein(
    () => angewandt('${daten['spiel']}', {
      ...Mitteilung.ueberholt(daten),
      ?int.tryParse('${daten['nr']}'),
    }, Mitteilung.folge(daten)),
  );

  /// Forgets old games. Every value begins with its time.
  Future<void> aufraeumen() async {
    final alt = _jetzt().subtract(_haltbar).microsecondsSinceEpoch;
    for (final name in await _ablage.namen()) {
      final wert = await _ablage.lesen(name) ?? '';
      if ((int.tryParse(wert.split(',').first) ?? 0) < alt) {
        await _ablage.vergessen(name);
      }
    }
  }
}

final mitteilungsBuchProvider = Provider<MitteilungsBuch>(
  (_) => MitteilungsBuch(GeraeteBuchAblage()),
);
