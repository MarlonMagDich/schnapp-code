import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/app/darstellung.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/app/wege.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/thema.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/mitteilung/antippen.dart';
import 'package:schnapp/prototyp/ortungs_leiste.dart';
import 'package:schnapp/spiel/begleiter.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

class SchnappApp extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SchnappApp> createState() => _SchnappAppState();
}

class _SchnappAppState extends ConsumerState<SchnappApp> {
  final ValueNotifier<Schritt> _schritt = ValueNotifier(Schritt.laden);
  late final GoRouter _wege = wege(
    schritt: () => ref.read(kontoProvider).schritt,
    aenderung: _schritt,
    einladung: GemerkteEinladung(ref.read(merkerProvider)),
  );

  /// A new disclaimer is asked for once the game is over, also if the app was never closed.
  late final AppLifecycleListener _leben;

  @override
  void initState() {
    super.initState();
    _leben = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(kontoProvider.notifier).hinweisPruefen()),
    );
  }

  @override
  void dispose() {
    _leben.dispose();
    _wege.dispose();
    _schritt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(kontoProvider, (_, neu) => _schritt.value = neu.schritt);
    final darstellung = ref.watch(darstellungProvider);
    return MaterialApp.router(
      themeMode: darstellung.modus,
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => Texte.of(context).appName,
      theme: themaHell(),
      darkTheme: themaDunkel(),
      locale: const Locale('de'),
      supportedLocales: Texte.supportedLocales,
      localizationsDelegates: Texte.localizationsDelegates,
      routerConfig: _wege,
      // On every page: nobody is located without seeing it
      builder: (context, seite) => Bewegungsrahmen(
        weniger: darstellung.wenigerBewegung,
        child: Buehne(
          child: Spielbegleiter(
            child: Antippen(
              gehen: _wege.go,
              child: OrtungsLeiste(
                zumSpiel: (spiel) => _wege.go('/spiel/$spiel'),
                child: seite!,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
