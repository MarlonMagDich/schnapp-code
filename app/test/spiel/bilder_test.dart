import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/gebiet_seite.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/spiel/antworten_seite.dart';
import 'package:schnapp/spiel/einladung_seite.dart';
import 'package:schnapp/spiel/fragen_seite.dart';
import 'package:schnapp/spiel/karten_seite.dart';
import 'package:schnapp/spiel/nachschlagen.dart';
import 'package:schnapp/spiel/neues_spiel_seite.dart';
import 'package:schnapp/spiel/regeln.dart';
import 'package:schnapp/spiel/regeln_seite.dart';
import 'package:schnapp/spiel/runde_anfahrt.dart';
import 'package:schnapp/spiel/spiel_regeln_seite.dart';
import 'package:schnapp/spiel/spiel_seite.dart';
import 'package:schnapp/spiel/testspiel_seite.dart';
import 'package:schnapp/start/start_seite.dart';
import 'package:schnapp/statistik/statistik_seite.dart';

import '../gestaltung/hilfe.dart';
import '../karte/hilfe.dart';
import 'fragen_hilfe.dart';
import 'hilfe.dart';
import 'runde_hilfe.dart';
import 'statistik_hilfe.dart';

/// Comparison pictures: light, dark, and 200 % text on a narrow phone. Renew after a wanted change:
/// flutter test --update-goldens test/spiel/bilder_test.dart
void main() {
  setUpAll(() async {
    await initializeDateFormatting('de');
    await schriftenLaden();
  });

  final alle = Vorlagen(vorlagen());
  final eigene = alle.regeln('klein', Vorlage.standard).mit({
    'handkarten': 8,
    'nachtruhe': {'beginn': '20:00:00', 'ende': '09:00:00'},
  });
  final volleLobby = lobby(
    teams: {
      't1': team('Füchse', 'rot', 'kreis'),
      't2': team('Die schnellen Dachse', 'blau', 'quadrat'),
    },
    spieler: {
      'k1': person(team: 't1', bereit: true),
      'k2': person(team: 't2', fehlt: ['standort', 'mitteilungen']),
      'k3': person(),
    },
  );
  final wechsel = {
    ...lobby(gastgeber: 'k2'),
    'phase': 'wechsel',
    'naechstes_team': 't1',
    'regeln': eigene.werte,
    'regeln_vorher': regeln(),
  };

  final sucherOrte = {
    't1': {
      'ort': {'lat': 47.6605, 'lon': 9.171},
      'zeit': '2027-06-01T09:59:50Z',
    },
    't2': {
      'ort': {'lat': 47.654, 'lon': 9.178},
      'zeit': '2027-06-01T09:58:00Z',
    },
  };

  final beantwortet = [
    antwort('radar', 'nein', parameter: {'radius_m': 500}),
    antwort('thermometer', 'waermer', nummer: 2, parameter: {'strecke_m': 500}),
    antwort(
      'vergleich',
      'nein',
      nummer: 3,
      parameter: {'ortsart': 'museum'},
      ziel: 'Stadtmuseum',
    ),
  ];
  Map<String, Object?> offen(String art, Map<String, Object?> parameter) => {
    'art': art,
    'parameter': parameter,
    'foto': art == 'foto',
    'faellig_s': 2592,
  };
  const wo = Ort(9.171, 47.6605);
  final dunkleFlaechen = flaechen(
    [
      (1, flaeche(wo, 490), wo),
      (2, flaeche(const Ort(9.158, 47.656), 700), wo),
      (3, flaeche(const Ort(9.185, 47.665), 500), wo),
    ],
    gesamt: {
      'type': 'MultiPolygon',
      'coordinates': [
        for (final f in [
          flaeche(wo, 490),
          flaeche(const Ort(9.158, 47.656), 500),
          flaeche(const Ort(9.185, 47.665), 400),
        ])
          ...f['coordinates']! as List,
      ],
    },
  );

  final seiten = <String, (Widget, double, Map<String, Object?>?)>{
    'start': (const StartSeite(), 1000, null),
    'neu': (const NeuesSpielSeite(), 1300, null),
    'testspiel': (const TestspielSeite(), 900, null),
    'test-verstecken': (
      const SpielSeite(spiel),
      1100,
      runde(
        versteckt: true,
        phase: 'verstecken',
        mitte: null,
        spielzeit: 600,
        laeuft: false,
      ),
    ),
    'anfahrt-verstecker': (
      const SpielSeite(spiel),
      1100,
      {...anfahrt(versteckt: true), 'orte': sucherOrte},
    ),
    'anfahrt-frage': (
      const SpielSeite(spiel),
      900,
      {...anfahrt(versteckt: true), 'orte': sucherOrte},
    ),
    'anfahrt-sucher': (const SpielSeite(spiel), 1100, anfahrt()),
    'anfahrt-zurueck': (
      const SpielSeite(spiel),
      1100,
      runde(
        versteckt: true,
        phase: 'verstecken',
        mitte: null,
        spielzeit: 0,
        laeuft: false,
        mehr: {'zuruecknehmen_bis': '2027-06-01T10:01:30Z'},
      ),
    ),
    'test-suchen': (const SpielSeite(spiel), 1000, runde(laeuft: false)),
    'test-ende': (const SpielSeite(spiel), 1300, nachSpiel()),
    'statistik': (const StatistikSeite(), 1000, null),
    'statistik-leer': (const StatistikSeite(), 844, null),
    'rueckblick': (const RueckblickSeite(spiel), 1300, null),
    'rueckblick-runde': (const RueckblickSeite(spiel), 1500, null),
    'nachschlagen': (const NachschlagenSeite(), 844, null),
    'nachschlagen-suche': (const NachschlagenSeite(), 844, null),
    'regeln': (
      RegelnSeite(start: eigene, vorlagen: alle, fertig: 'Regeln übernehmen'),
      1500,
      null,
    ),
    'nachschlagen-spiel': (
      const NachschlagenSeite(spiel: spiel),
      1700,
      volleLobby,
    ),
    'regeln-lesen': (const SpielRegelnSeite(spiel), 1500, wechsel),
    'einladung': (const EinladungSeite(code), 844, null),
    'code': (const CodeSeite(), 844, null),
    'lobby': (const SpielSeite(spiel), 1700, volleLobby),
    'wechsel': (const SpielSeite(spiel), 1700, wechsel),
    'ergebnis': (const SpielSeite(spiel), 2300, nachRunde()),
    'ergebnis-klassisch': (
      const SpielSeite(spiel),
      1900,
      nachRunde(versus: false),
    ),
    'ehrung': (const SpielSeite(spiel), 1300, nachSpiel()),
    'ehrung-ohne': (
      const SpielSeite(spiel),
      1100,
      {...nachRunde(), 'phase': 'ende', 'ende_grund': 'abgebrochen'},
    ),
    'endphase-verstecker': (
      const SpielSeite(spiel),
      1100,
      runde(
        versteckt: true,
        phase: 'endphase',
        laeuft: false,
        mehr: {'vom_platz': true},
      ),
    ),
    'endphase-sucher': (
      const SpielSeite(spiel),
      1000,
      runde(phase: 'endphase', laeuft: false),
    ),
    'fund-verstecker': (
      const SpielSeite(spiel),
      1300,
      runde(
        versteckt: true,
        phase: 'endphase',
        laeuft: false,
        mehr: {
          'funde': {'t2': fund()},
        },
      ),
    ),
    'fund-sucher': (
      const SpielSeite(spiel),
      1300,
      {
        ...runde(
          phase: 'endphase',
          laeuft: false,
          mehr: {
            'funde': {'t1': fund(stand: 'streit')},
          },
        ),
        'stopps': ['streit'],
      },
    ),
    'runde-verstecken': (
      const SpielSeite(spiel),
      1100,
      runde(
        versteckt: true,
        phase: 'verstecken',
        mitte: null,
        spielzeit: 600,
        laeuft: false,
      ),
    ),
    'runde-verstecker': (
      const SpielSeite(spiel),
      1300,
      {...runde(versteckt: true, laeuft: false), 'orte': sucherOrte},
    ),
    'runde-draussen': (
      const SpielSeite(spiel),
      1300,
      {
        ...runde(
          versteckt: true,
          laeuft: false,
          handy: 'k3',
          mehr: {'ausserhalb_seit_s': 2370},
        ),
        'orte': sucherOrte,
        'ortung': {'handy': 'k3', 'akku': 9, 'still': false},
      },
    ),
    'karten-hand': (
      const SpielSeite(spiel),
      1500,
      {
        ...runde(
          versteckt: true,
          laeuft: false,
          mehr: {
            'hand': [
              'zeit10-3',
              'veto-1',
              'treppenfluch-2',
              'umzug-1',
              'zeit5-1',
              'farbenfluch-1',
            ],
            'ziehungen': [
              {
                'nr': 2,
                'karten': ['zeit5-4', 'tausch-1'],
                'behalten': 1,
              },
            ],
            'flueche': [fluch('schweigefluch', 't2', bis: 3000)],
          },
        ),
        'orte': sucherOrte,
      },
    ),
    'karten-wahl': (
      const KartenSeite(spiel),
      1300,
      runde(
        versteckt: true,
        laeuft: false,
        mehr: {
          'hand': ['zeit10-3', 'veto-1'],
          'handlimit': 2,
          'ziehungen': [
            {
              'nr': 2,
              'karten': ['zeit5-4', 'tausch-1', 'gaensefluch-1'],
              'behalten': 1,
            },
          ],
        },
      ),
    ),
    'karten-fluch': (
      const SpielSeite(spiel),
      1500,
      runde(
        laeuft: false,
        mehr: {
          'flueche': [
            fluch('treppenfluch', 't1', bis: 3000),
            fluch('touristenfluch', 't1', nr: 2),
          ],
        },
      ),
    ),
    'karten-umzug': (
      const SpielSeite(spiel),
      1000,
      runde(
        phase: 'verstecken',
        umzug: true,
        laeuft: false,
        spielzeit: 1200,
        mehr: {
          'alte_zonen': [
            {'lat': 47.66, 'lon': 9.17},
          ],
        },
      ),
    ),
    'runde-sucher': (const SpielSeite(spiel), 1000, runde(laeuft: false)),
    'fragen-menue': (
      const FragenSeite(spiel),
      1500,
      {...runde(laeuft: false), 'orte': sucherOrte},
    ),
    'fragen-reichweite': (
      const FragenSeite(spiel),
      1700,
      {...runde(laeuft: false), 'orte': sucherOrte},
    ),
    'fragen-fahrplan': (
      const FragenSeite(spiel),
      800,
      {...runde(laeuft: false), 'orte': sucherOrte},
    ),
    'fragen-warten': (
      const SpielSeite(spiel),
      1300,
      {
        ...runde(
          laeuft: false,
          mehr: {
            'fragen': {
              't1': offen('radar', {'radius_m': 1000}),
            },
            'antworten': beantwortet,
          },
        ),
        'orte': sucherOrte,
      },
    ),
    'fragen-eingang': (
      const SpielSeite(spiel),
      1300,
      {
        ...runde(
          versteckt: true,
          laeuft: false,
          mehr: {
            'fragen': {
              't2': {
                ...offen('radar', {'radius_m': 1000}),
                'nr': 1,
                'antwort': 'ja',
              },
            },
          },
        ),
        'orte': sucherOrte,
      },
    ),
    'fragen-foto': (
      const SpielSeite(spiel),
      1300,
      {
        ...runde(
          versteckt: true,
          laeuft: false,
          mehr: {
            'fragen': {
              't2': {
                ...offen('foto', {'motiv': 'weg'}),
                'nr': 1,
                'antwort': null,
              },
            },
          },
        ),
        'orte': sucherOrte,
      },
    ),
    'fragen-liste': (
      const AntwortenSeite(spiel),
      1700,
      {
        ...runde(laeuft: false, mehr: {'antworten': beantwortet}),
        'orte': sucherOrte,
      },
    ),
  };

  for (final MapEntry(key: name, value: (seite, hoehe, felder))
      in seiten.entries) {
    for (final (art, dunkel, text) in [
      ('hell', false, 1.0),
      ('dunkel', true, 1.0),
      ('gross', false, 2.0),
    ]) {
      testWidgets('$name $art', (tester) async {
        final gross = text > 1;
        telefon(
          tester,
          breite: gross ? 320 : 390,
          hoehe: gross ? hoehe * 2.4 : hoehe,
        );
        final u = SpielUmgebung()
          ..namen = {
            'k1': {'name': 'Mia', 'symbol': 'hase'},
            'k2': {'name': 'Benjamin', 'symbol': 'anker'},
            'k3': {'name': 'Kim', 'symbol': 'baum'},
          }
          ..meine = [
            {
              'spiel': spiel,
              'name': null,
              'gebiet': 'Musterstadt',
              'modus': 'klassisch',
              'stand': 'lobby',
              'gastgeber': true,
              'spieler': 3,
            },
          ];
        if (name.startsWith('fragen')) {
          u
            ..katalog = katalog(radarFaktor: 2)
            ..kartendaten = kartendatenMitOrten
            ..flaechen = dunkleFlaechen;
        }
        u
          ..statistik = name.endsWith('leer') ? leereStatistik : volleStatistik
          ..rueckblick = rueckblick();
        if (name.startsWith('test-')) {
          u.umgebung.merker
            ..merken('testspiel', '$spiel 10')
            ..merken('offenes_spiel', spiel);
        }
        await tester.pumpWidget(
          ProviderScope(
            overrides: u.ersatz,
            child: rahmen(dunkel: dunkel, text: text, ruhig: true, seite),
          ),
        );
        await echt(tester);
        if (name == 'neu') {
          await tippe(tester, 'Gebiet wählen');
          tester.widget<GebietSeite>(find.byType(GebietSeite)).onFertig((
            eingabe: const {},
            gebiet: Spielgebiet.vonJson(
              gebietAntwort(const [
                [9.0, 47.0],
                [9.1, 47.0],
                [9.1, 47.1],
              ]),
            ),
          ));
          await echt(tester);
        }
        if (felder != null) {
          u.begruesse(felder, takt: name.startsWith('test-') ? 10 : 1);
          await echt(tester);
        }
        if (name == 'anfahrt-frage') await tippe(tester, 'Hier absetzen');
        if (name == 'nachschlagen-suche') {
          await tester.enterText(find.byType(TextField), 'selfie foto');
          await echt(tester);
        }
        if (name == 'rueckblick-runde') {
          await tippe(tester, 'Die schnellen Dachse');
        }
        if (name == 'karten-wahl') {
          await tippe(
            tester,
            art == 'gross' ? 'Karten-tausch' : 'Kartentausch',
          );
        }
        if (name == 'fragen-reichweite' || name == 'fragen-fahrplan') {
          await tippe(tester, 'Reichweite');
        }
        if (name == 'fragen-fahrplan') {
          u.server.langsam['POST /v1/spiele/$spiel/reichweite'] = Completer();
          await tippe(tester, 'Reichweite fragen');
        }
        await tester.pump(const Duration(seconds: 1));
        if (name == 'anfahrt-zurueck') {
          // The countdown follows the real clock: start it right before the picture, however slow the computer is
          final jetzt = tester
              .widget<AbsetzenZuruecknehmen>(find.byType(AbsetzenZuruecknehmen))
              .jetzt();
          await u.aendere(tester, {
            'runde': {
              ...felder!['runde']! as Map<String, Object?>,
              'zuruecknehmen_bis': jetzt
                  .add(const Duration(seconds: 90))
                  .toIso8601String(),
            },
          });
        }
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('bilder/$name-$art.png'),
        );
        await u.ende(tester);
      });
    }
  }
}
