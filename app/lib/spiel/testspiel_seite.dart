import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/prototyp/berechtigung.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/spiel/notfall.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// A game alone against simulated players: choose the side, then one tap on the place starts it.
class TestspielSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<TestspielSeite> createState() => _TestspielSeiteState();
}

class _TestspielSeiteState extends ConsumerState<TestspielSeite> {
  bool _sucht = true;

  /// Which of the two buttons works; null: none.
  bool? _hier;
  String? _fehler;

  Future<void> _starten({required bool hier}) async {
    final t = Texte.of(context);
    setState(() {
      _hier = hier;
      _fehler = null;
    });
    String? fehler;
    try {
      final ort = hier ? await _ort() : null;
      final spiel = await ref
          .read(spielDienstProvider)
          .testspiel(sucht: _sucht, ort: ort);
      if (mounted) context.go('/spiel/$spiel');
    } on ServerFehler catch (e) {
      fehler = e.meldung;
    } on KeinNetz {
      fehler = t.zustandOfflineText;
    } on Object catch (e) {
      debugPrint('Test game: ${e.runtimeType}');
      fehler = t.testOhneOrt;
    }
    if (mounted) {
      setState(() {
        _hier = null;
        _fehler = fehler;
      });
    }
  }

  /// Asked for once, only to choose the area; during the game nothing is located.
  Future<Map<String, Object?>> _ort() async {
    var erlaubnis = await ref.read(erlaubnisProvider.future);
    if (const {Erlaubnis.offen, Erlaubnis.abgelehnt}.contains(erlaubnis)) {
      await ref.read(erlaubnisProvider.notifier).fragen();
      erlaubnis = await ref.read(erlaubnisProvider.future);
    }
    if (!erlaubnis.genuegt && erlaubnis != Erlaubnis.ungenau) {
      throw StateError('not allowed');
    }
    final p = await ref.read(geraetProvider).standort();
    return {
      'lat': p.latitude,
      'lon': p.longitude,
      'genauigkeit_m': p.accuracy.clamp(0, 100000),
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    // Another game would lose the location of this phone
    final belegt =
        ref.watch(laufendesSpielProvider) != null &&
        !ref.watch(imTestspielProvider);
    return Seite(
      titel: t.testTitel,
      kinder: [
        Text(t.testText),
        Abschnitt(t.testRolle),
        Umschalter(
          werte: {true: t.testSuchen, false: t.testVerstecken},
          wert: _sucht,
          onChanged: (sucht) => setState(() => _sucht = sucht),
        ),
        const SizedBox(height: Abstand.m),
        Text(_sucht ? t.testSuchenText : t.testVersteckenText),
        Abschnitt(t.testOrt),
        Text(t.testOrtText),
      ],
      unten: [
        Meldung(belegt ? t.testBelegt : _fehler),
        Knopf(
          t.testHier,
          icon: Icons.my_location,
          laedt: _hier ?? false,
          onPressed: belegt || _hier != null
              ? null
              : () => unawaited(_starten(hier: true)),
        ),
        Knopf(
          t.testBeispiel,
          art: KnopfArt.neben,
          laedt: !(_hier ?? true),
          onPressed: belegt || _hier != null
              ? null
              : () => unawaited(_starten(hier: false)),
        ),
      ],
    );
  }
}
