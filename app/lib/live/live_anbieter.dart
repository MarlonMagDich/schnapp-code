import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/live/leitung.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/speicher.dart';

final Uri serverAdresse = Uri.parse(
  const String.fromEnvironment(
    'SERVER',
    defaultValue: 'https://schnapp.marlonmagdich.de',
  ),
);

final speicherProvider = Provider<Speicher>((ref) {
  final speicher = Speicher();
  ref.onDispose(speicher.close);
  return speicher;
});

/// Sign-in for the server; fails while nobody is signed in.
final tokenProvider = Provider<TokenHolen>(
  (ref) => ref.watch(anmeldungProvider).token,
);

final leitungProvider = Provider<LeitungOeffnen>(
  (ref) =>
      () => leitungOeffnen(
        serverAdresse.replace(
          scheme: serverAdresse.isScheme('http') ? 'ws' : 'wss',
          path: '/v1/live',
        ),
      ),
);

/// The connection of a game; open as long as something shows it.
final ProviderFamily<LiveVerbindung, String> liveProvider = Provider.autoDispose
    .family<LiveVerbindung, String>((ref, spiel) {
      final live = LiveVerbindung(
        spiel: spiel,
        speicher: ref.watch(speicherProvider),
        token: ref.watch(tokenProvider),
        oeffnen: ref.watch(leitungProvider),
      );
      final leben = AppLifecycleListener(onResume: live.jetztVersuchen);
      // A new disclaimer never stands in front of a running game and is asked right after it (D-12)
      bool? lief;
      live.stand.addListener(() {
        final LiveStand(:netz, :sicht) = live.stand.value;
        if (sicht == null) return;
        final laeuft = sicht.phase != 'lobby' && sicht.phase != 'ende';
        if (lief == null) {
          lief = laeuft;
        } else if (laeuft != lief && netz == Netz.verbunden) {
          lief = laeuft;
          unawaited(ref.read(kontoProvider.notifier).hinweisPruefen());
        }
      });
      ref
        ..onDispose(live.schliessen)
        ..onDispose(leben.dispose);
      unawaited(live.starten());
      return live;
    });

final StreamProviderFamily<List<Wartend>, String> nachzueglerProvider =
    StreamProvider.autoDispose.family<List<Wartend>, String>(
      (ref, spiel) => ref.watch(liveProvider(spiel)).nachzuegler,
    );
