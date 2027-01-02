import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Small values shared by the app and its background part, which run side by side: always read anew.
abstract interface class BuchAblage {
  Future<String?> lesen(String name);
  Future<void> merken(String name, String wert);
  Future<void> vergessen(String name);
  Future<Set<String>> namen();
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
}

/// Something that happened, as the message and the live connection both name it.
typedef Ereignis = ({String spiel, int thema, String marke});

/// What this phone has told already, and how new the last message about every subject was. Messages may arrive
/// late and in the wrong order, and the same event comes over the live connection too.
class MitteilungsBuch {
  new(this._ablage, {this._jetzt = DateTime.now});

  static const vorsatz = 'mitteilung/';

  /// So many of the last events about one subject are remembered.
  static const _marken = 8;
  static const _haltbar = Duration(days: 14);

  final BuchAblage _ablage;
  final DateTime Function() _jetzt;

  static String _folge(String spiel, int thema) => '$vorsatz$spiel/$thema/f';
  static String _gesagt(String spiel, int thema) => '$vorsatz$spiel/$thema/m';

  /// Those of [themen] about which nothing newer has arrived. [folge] null: from an older server.
  Future<Set<int>> offen(String spiel, Iterable<int> themen, int? folge) async {
    if (folge == null) return themen.toSet();
    return {
      for (final thema in themen)
        if (folge >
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

  /// The event a push message is about; null: none, or from an older server.
  static Ereignis? ereignis(Map<String, dynamic> daten) => switch ((
    daten['spiel'],
    int.tryParse('${daten['nr']}'),
    daten['marke'],
  )) {
    (final String spiel, final int thema, final String marke) => (
      spiel: spiel,
      thema: thema,
      marke: marke,
    ),
    _ => null,
  };

  /// A message that is not shown because the app is in front: nothing older may appear later.
  Future<void> gesehen(Map<String, dynamic> daten) => angewandt(
    '${daten['spiel']}',
    {...Mitteilung.ueberholt(daten), ?int.tryParse('${daten['nr']}')},
    Mitteilung.folge(daten),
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
