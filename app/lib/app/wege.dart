import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/app/testfassung.dart';
import 'package:schnapp/einstellungen/blockiert_seite.dart';
import 'package:schnapp/einstellungen/einstellungen_seite.dart';
import 'package:schnapp/einstellungen/konto_loeschen_seite.dart';
import 'package:schnapp/einstellungen/mitteilungen_seite.dart';
import 'package:schnapp/einstellungen/wege_seite.dart';
import 'package:schnapp/galerie/galerie_seite.dart';
import 'package:schnapp/karte/karten_test_seite.dart';
import 'package:schnapp/konto/anfang_seiten.dart';
import 'package:schnapp/konto/anmelden_seite.dart';
import 'package:schnapp/konto/einfuehrung_seite.dart';
import 'package:schnapp/konto/hinweis_seite.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/profil_seite.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/prototyp/prototyp_seite.dart';
import 'package:schnapp/spiel/antworten_seite.dart';
import 'package:schnapp/spiel/chat_seite.dart';
import 'package:schnapp/spiel/einladung_seite.dart';
import 'package:schnapp/spiel/fragen_seite.dart';
import 'package:schnapp/spiel/karten_seite.dart';
import 'package:schnapp/spiel/nachschlagen.dart';
import 'package:schnapp/spiel/neues_spiel_seite.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/spiel_regeln_seite.dart';
import 'package:schnapp/spiel/spiel_seite.dart';
import 'package:schnapp/spiel/testspiel_seite.dart';
import 'package:schnapp/start/start_seite.dart';
import 'package:schnapp/statistik/statistik_seite.dart';

/// Pages that need no account.
const _immer = {
  if (testfassung) ...{'/ortung', '/karte', '/galerie'},
};

/// Where somebody has to be instead of [ort]; null: may stay. Nothing leads past the disclaimer, a link
/// into the app included.
String? umleitung(Schritt schritt, String ort) {
  if (_immer.contains(ort)) return null;
  final erlaubt = switch (schritt) {
    Schritt.laden || Schritt.offline => const {'/laden'},
    Schritt.abgemeldet => const {
      '/willkommen',
      '/alter',
      '/zu-jung',
      '/anmelden',
    },
    Schritt.alter => const {'/alter', '/zu-jung'},
    Schritt.hinweis => const {'/hinweis'},
    Schritt.profil => const {'/profil'},
    Schritt.einfuehrung => const {'/einfuehrung'},
    Schritt.bereit => null,
  };
  if (erlaubt != null) return erlaubt.contains(ort) ? null : erlaubt.first;
  return _davor.contains(ort) ? '/' : null;
}

const _davor = {
  '/laden',
  '/willkommen',
  '/alter',
  '/zu-jung',
  '/anmelden',
  '/hinweis',
  '/profil',
  '/einfuehrung',
};

GoRouter wege({
  required Schritt Function() schritt,
  required Listenable aenderung,
  required GemerkteEinladung einladung,
}) => GoRouter(
  refreshListenable: aenderung,
  redirect: (_, ziel) {
    final (stand, ort) = (schritt(), ziel.uri.path);
    final code = GemerkteEinladung.ausPfad(ort);
    if (code != null) {
      stand == Schritt.bereit ? einladung.vergessen() : einladung.merken(code);
    }
    final weg = umleitung(stand, ort);
    // Ready to play now: on to the invitation the person came with
    if (weg == '/' && einladung.code != null) return '/e/${einladung.code}';
    return weg;
  },
  errorBuilder: (context, _) => const UnbekanntSeite(),
  routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => const StartSeite(),
      routes: [
        GoRoute(path: 'neu', builder: (_, _) => const NeuesSpielSeite()),
        GoRoute(path: 'testspiel', builder: (_, _) => const TestspielSeite()),
        GoRoute(path: 'code', builder: (_, _) => const CodeSeite()),
        GoRoute(
          path: 'e/:code',
          builder: (_, ziel) => EinladungSeite(ziel.pathParameters['code']!),
        ),
        GoRoute(
          path: 'spiel/:id',
          builder: (_, ziel) => SpielSeite(ziel.pathParameters['id']!),
          routes: [
            GoRoute(
              path: 'fragen',
              builder: (_, ziel) => FragenSeite(ziel.pathParameters['id']!),
            ),
            GoRoute(
              path: 'karten',
              builder: (_, ziel) => KartenSeite(ziel.pathParameters['id']!),
            ),
            GoRoute(
              path: 'antworten',
              builder: (_, ziel) => AntwortenSeite(ziel.pathParameters['id']!),
            ),
            GoRoute(
              path: 'chat',
              builder: (_, ziel) => ChatSeite(ziel.pathParameters['id']!),
            ),
            GoRoute(
              path: 'nachschlagen',
              builder: (_, ziel) =>
                  NachschlagenSeite(spiel: ziel.pathParameters['id']),
            ),
            GoRoute(
              path: 'regeln',
              builder: (_, ziel) =>
                  SpielRegelnSeite(ziel.pathParameters['id']!),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/nachschlagen',
      builder: (_, _) => const NachschlagenSeite(),
    ),
    GoRoute(
      path: '/statistik',
      builder: (_, _) => const StatistikSeite(),
      routes: [
        GoRoute(
          path: ':id',
          builder: (_, ziel) => RueckblickSeite(ziel.pathParameters['id']!),
        ),
      ],
    ),
    GoRoute(path: '/laden', builder: (_, _) => const LadenSeite()),
    GoRoute(path: '/willkommen', builder: (_, _) => const WillkommenSeite()),
    GoRoute(path: '/alter', builder: (_, _) => const AlterSeite()),
    GoRoute(path: '/zu-jung', builder: (_, _) => const ZuJungSeite()),
    GoRoute(
      path: '/anmelden',
      builder: (_, ziel) =>
          AnmeldenSeite(neu: ziel.uri.queryParameters.containsKey('neu')),
    ),
    GoRoute(path: '/hinweis', builder: (_, _) => const HinweisSeite()),
    GoRoute(path: '/profil', builder: (_, _) => const ProfilSeite()),
    GoRoute(path: '/einfuehrung', builder: (_, _) => const EinfuehrungSeite()),
    GoRoute(
      path: '/einstellungen',
      builder: (_, _) => const EinstellungenSeite(),
      routes: [
        GoRoute(
          path: 'profil',
          builder: (_, _) => const ProfilSeite(aendern: true),
        ),
        GoRoute(path: 'blockiert', builder: (_, _) => const BlockiertSeite()),
        GoRoute(
          path: 'mitteilungen',
          builder: (_, _) => const MitteilungenSeite(),
        ),
        GoRoute(path: 'wege', builder: (_, _) => const WegeSeite()),
        GoRoute(
          path: 'konto-loeschen',
          builder: (_, _) => const KontoLoeschenSeite(),
        ),
        GoRoute(
          path: 'einfuehrung',
          builder: (_, _) => const EinfuehrungSeite(nochmal: true),
        ),
        GoRoute(
          path: 'hinweis',
          builder: (_, _) => const HinweisSeite(nurLesen: true),
        ),
        GoRoute(path: 'hilfe', builder: (_, _) => const HilfeSeite()),
        for (final (pfad, titel, text)
            in <(String, String Function(Texte), String Function(Texte))>[
              ('kontakt', (t) => t.kontakt, (t) => t.kontaktText),
              ('datenschutz', (t) => t.datenschutz, (t) => t.datenschutzText),
              ('impressum', (t) => t.impressum, (t) => t.impressumText),
            ])
          GoRoute(
            path: pfad,
            builder: (context, _) {
              final t = Texte.of(context);
              return TextSeite(titel: titel(t), text: text(t));
            },
          ),
      ],
    ),
    GoRoute(path: '/ortung', builder: (_, _) => const PrototypSeite()),
    if (testfassung) ...[
      GoRoute(path: '/karte', builder: (_, _) => const KartenTestSeite()),
    ],
    if (testfassung)
      GoRoute(path: '/galerie', builder: (_, _) => const GalerieSeite()),
  ],
);
