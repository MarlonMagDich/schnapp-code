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
