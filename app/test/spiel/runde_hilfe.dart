import 'hilfe.dart';

/// View of a running round as the server sends it. `k1` is this phone in team `t1` with `k3`; `k2` is in `t2`.
/// The zone lies around 9.17, 47.66 with a radius of 400 m.
Map<String, Object?> runde({
  bool versteckt = false,
  String phase = 'suchen',
  String handy = 'k1',
  Object? mitte = const {'lat': 47.66, 'lon': 9.17},
  double spielzeit = 2400,
  bool laeuft = true,
  bool umzug = false,
  Map<String, Object?> mehr = const {},
}) => {
  ...lobby(),
  'phase': phase,
  'regeln': {...regeln(), 'zonenradius_m': 400},
  'spieler': {
    'k1': {'team': 't1'},
    'k2': {'team': 't2'},
    'k3': {'team': 't1'},
  },
  'reihenfolge': ['t1', 't2'],
  'gestartet': '2027-06-01T09:00:00Z',
  'spieluhr': {
    'stand_s': spielzeit,
    'seit': laeuft ? '2027-06-01T10:00:00Z' : null,
  },
  'ortung': {'handy': handy, 'akku': 80, 'still': false},
  'runde': {
    'nr': 1,
    'team': versteckt ? 't1' : 't2',
    'startpunkt': {'lat': 47.66, 'lon': 9.17},
    'versteck_ende_s': 1800,
    'verlaengert': false,
    'suche_ab_s': phase == 'verstecken' ? null : 1800,
    'fragen': <String, Object?>{},
    'antworten': <Object?>[],
    'thermometer': <String, Object?>{},
    'funde': <String, Object?>{},
    'umzug': phase == 'verstecken' && umzug,
    'umzug_dauer_s': 0,
    'alte_zonen': <Object?>[],
    'flueche': <Object?>[],
    'beweise': <Object?>[],
    if (versteckt) ...{
      'mitte': mitte,
      'mitte_gesetzt': mitte != null,
      'im_verkehrsmittel': false,
      'ausserhalb_seit_s': null,
      'steht_seit_s': null,
      'gestanden_s': 0,
      'sucher_in_zone': <String>[],
      'hand': <String>[],
      'handlimit': 6,
      'ziehungen': <Object?>[],
    },
    ...mehr,
  },
};

/// The app with a server that confirms every action.
SpielUmgebung rundenUmgebung() => SpielUmgebung()
  ..spielserver.quittiert = true
  ..namen['k3'] = {'name': 'Kim', 'symbol': 'baum'};

Map<String, Object?> fluch(String art, String fuer, {int nr = 1, num? bis}) => {
  'nr': nr,
  'art': art,
  'fuer': fuer,
  'bis_s': bis,
  'sperrt': bis == null,
};

/// A claim after 10 min of hiding; the host may decide it long ago or, with [offen], not for a long time.
Map<String, Object?> fund({String stand = 'offen', bool offen = false}) => {
  'stand': stand,
  'spielzeit_s': 2400,
  'eingang_s': 2400,
  'versteckt_s': 605.4,
  'entscheiden_ab': offen ? '2099-06-01T10:05:00Z' : '2027-06-01T09:05:00Z',
};

/// Between two rounds: `t2` was found after 1:10:05 by `t1`, `t3` was in the zone; `t1` is next.
Map<String, Object?> nachRunde({bool versus = true}) => {
  ...lobby(),
  'modus': versus ? 'versus' : 'klassisch',
  'phase': 'wechsel',
  'runde': null,
  'naechstes_team': 't1',
  'teams': {
    't1': team('Füchse', 'rot', 'kreis'),
    't2': team('Die schnellen Dachse', 'blau', 'quadrat'),
    't3': team('Igel', 'gruen', 'dreieck'),
  },
  'spieler': {
    'k1': {'team': 't1'},
    'k2': {'team': 't2'},
    'k3': {'team': 't3'},
  },
  'ergebnisse': [
    {
      'nr': 1,
      'team': 't2',
      'ende': 'gefunden',
      'gesucht': true,
      'versteckt_s': 4205.2,
      'gestanden_s': 180.0,
      'zeitbonus_min': 15,
      'zeit_s': 5105,
      'finder': ['t1'],
      'sucher': ['t1', 't3'],
      'fragen': {'t1': 1, 't3': 4},
      'hand': ['zeit10-1', 'zeit5-1', 'veto-2'],
      'gespielt': ['veto-1', 'treppenfluch-1', 'treppenfluch-2'],
      'suchpunkte': versus ? {'t1': 100, 't3': 50} : null,
      'regeln_version': 1,
    },
  ],
  'wertung': [
    {
      'team': 't2',
      'platz': 1,
      'zeit_s': 5105,
      if (versus) ...{'verstecken': 100, 'suchen': null, 'gesamt': 50.0},
    },
    {
      'team': 't1',
      'platz': versus ? 1 : null,
      'zeit_s': null,
      if (versus) ...{'verstecken': null, 'suchen': 100, 'gesamt': 50.0},
    },
    {
      'team': 't3',
      'platz': versus ? 3 : null,
      'zeit_s': null,
      if (versus) ...{'verstecken': null, 'suchen': 50, 'gesamt': 25.0},
    },
  ],
  'sieger': <String>[],
};

/// After three rounds, with numbers as the server works them out (S-152 to S-154): `t2` wins.
Map<String, Object?> nachSpiel() {
  final danach = nachRunde();
  final erste = (danach['ergebnisse']! as List).first as Map<String, Object?>;
  Map<String, Object?> weitere(
    int nr,
    String team,
    int zeit,
    Map<String, int> punkte,
  ) => {
    ...erste,
    'nr': nr,
    'team': team,
    'versteckt_s': zeit.toDouble(),
    'gestanden_s': 0.0,
    'zeitbonus_min': 0,
    'zeit_s': zeit,
    'finder': [
      for (final p in punkte.entries)
        if (p.value == 100) p.key,
    ],
    'sucher': [...punkte.keys],
    'fragen': {for (final wer in punkte.keys) wer: 2},
    'suchpunkte': punkte,
  };
  Map<String, Object?> stand(
    String team,
    int platz,
    int zeit,
    int verstecken,
    int suchen,
  ) => {
    'team': team,
    'platz': platz,
    'zeit_s': zeit,
    'verstecken': verstecken,
    'suchen': suchen,
    'gesamt': (verstecken + suchen) / 2,
  };
  return {
    ...danach,
    'phase': 'ende',
    'naechstes_team': null,
    'ende_grund': 'alle_dran',
    'sieger': ['t2'],
    'ergebnisse': [
      erste,
      weitere(2, 't1', 2042, {'t2': 100, 't3': 50}),
      weitere(3, 't3', 1276, {'t1': 100, 't2': 50}),
    ],
    'wertung': [
      stand('t2', 1, 5105, 100, 75),
      stand('t1', 2, 2042, 40, 100),
      stand('t3', 3, 1276, 25, 50),
    ],
  };
}

/// Everybody rides along; `t1` or `t2` hides afterwards. Locations come as `orte`, only for the hiders.
Map<String, Object?> anfahrt({
  bool versteckt = false,
  List<String> stopps = const ['anfahrt'],
  Map<String, Object?> mehr = const {},
}) {
  final felder = runde(
    versteckt: versteckt,
    phase: 'anfahrt',
    mitte: null,
    spielzeit: 0,
    laeuft: false,
  );
  return {
    ...felder,
    'regeln': {...regeln(), 'zonenradius_m': 400, 'rundenstart': 'absetzen'},
    'stopps': stopps,
    'runde': {
      ...felder['runde']! as Map<String, Object?>,
      'startpunkt': null,
      'suche_ab_s': null,
      'fahrt_pause': false,
      if (versteckt) 'zuruecknehmen_bis': null,
      ...mehr,
    },
  };
}
