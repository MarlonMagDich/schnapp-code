import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// Type in the code of an invitation.
class CodeSeite extends StatefulWidget {
  const new({super.key});

  @override
  State<CodeSeite> createState() => _CodeSeiteState();
}

class _CodeSeiteState extends State<CodeSeite> {
  final _eingabe = TextEditingController();
  String? _fehler;

  @override
  void dispose() {
    _eingabe.dispose();
    super.dispose();
  }

  void _weiter() {
    // A pasted link counts as well
    final text = _eingabe.text.trim();
    final code =
        (GemerkteEinladung.ausPfad(Uri.tryParse(text)?.path ?? '') ?? text)
            .replaceAll(RegExp(r'[\s\-]'), '')
            .toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{8}$').hasMatch(code)) {
      setState(() => _fehler = Texte.of(context).codeFehler);
      return;
    }
    context.go('/e/$code');
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Seite(
      titel: t.codeTitel,
      unten: [Knopf(t.weiter, onPressed: _weiter)],
      kinder: [
        Text(t.codeHilfe),
        const SizedBox(height: Abstand.l),
        Eingabe(
          name: t.codeName,
          steuerung: _eingabe,
          fehler: _fehler,
          onFertig: _weiter,
        ),
      ],
    );
  }
}

/// What the person is invited to, and joining. Reached by the link and by the code.
class EinladungSeite extends ConsumerStatefulWidget {
  const new(this.code, {super.key});

  final String code;

  @override
  ConsumerState<EinladungSeite> createState() => _EinladungSeiteState();
}

class _EinladungSeiteState extends ConsumerState<EinladungSeite> with Vorgang {
  Einblick? _einblick;
  Object? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  @override
  void didUpdateWidget(EinladungSeite alt) {
    super.didUpdateWidget(alt);
    // A second link while the first one is open
    if (alt.code != widget.code) _nochmal();
  }

  void _nochmal() {
    setState(() => _einblick = _problem = null);
    unawaited(_laden());
  }

  Future<void> _laden() async {
    final code = widget.code;
    try {
      final einblick = await ref
          .read(spielDienstProvider)
          .einladungAnsehen(code);
      if (!mounted || code != widget.code) return;
      if (einblick.dabei) return _oeffnen(einblick.spiel);
      setState(() => _einblick = einblick);
    } on Object catch (fehler) {
      if (!mounted || code != widget.code) return;
      _hinweis(fehler);
      setState(() => _problem = fehler);
    }
  }

  /// The disclaimer has a new version this phone does not know yet: the router then asks for it and comes
  /// back here.
  void _hinweis(Object fehler) {
    if (fehler is ServerFehler && fehler.code == 'hinweis_fehlt') {
      unawaited(ref.read(kontoProvider.notifier).hinweisPruefen());
    }
  }

  void _oeffnen(String spiel) => context.go('/spiel/$spiel');

  Future<void> _mitspielen() async {
    String? spiel;
    await tun('mitspielen', () async {
      try {
        spiel = await ref
            .read(spielDienstProvider)
            .einladungAnnehmen(widget.code);
      } on ServerFehler catch (fehler) {
        _hinweis(fehler);
        rethrow;
      }
    });
    if (spiel != null && mounted) _oeffnen(spiel!);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final einblick = _einblick;
    if (einblick == null) {
      return Scaffold(
        appBar: AppBar(title: Text(t.einladungTitel)),
        body: switch (_problem) {
          null => Zustand.laden(onWeg: () => context.go('/')),
          KeinNetz() => Zustand.offline(onWeg: _nochmal),
          final fehler => Zustand.fehler(
            titel: t.einladungGehtNicht,
            text: fehlerText(t, fehler),
            weg: t.zumStart,
            onWeg: () => context.go('/'),
          ),
        },
      );
    }
    return Seite(
      titel: t.einladungTitel,
      unten: [
        Meldung(fehler),
        Knopf(
          t.einladungMitspielen,
          laedt: laeuft != null,
          onPressed: () => unawaited(_mitspielen()),
        ),
      ],
      kinder: [
        Ueberschrift(t.einladungVon(einblick.gastgeber)),
        const SizedBox(height: Abstand.l),
        ZeilenGruppe(
          zeilen: [
            if (einblick.name case final name?)
              Zeile(t.einladungSpiel, untertitel: name),
            Zeile(
              t.neuGebiet,
              untertitel: einblick.gebiet ?? t.neuGebietEigenes,
            ),
            Zeile(
              t.neuSuche,
              untertitel: einblick.modus == Spielmodus.versus
                  ? t.modusVersus
                  : t.modusKlassisch,
            ),
            Zeile(
              t.einladungDabei,
              untertitel: t.spielerAnzahl(einblick.spieler),
            ),
          ],
        ),
        if (einblick.laeuft) ...[
          const SizedBox(height: Abstand.l),
          Text(t.einladungLaeuft),
        ],
      ],
    );
  }
}

/// An address the app does not know, for example from a damaged link.
class UnbekanntSeite extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Scaffold(
      body: SafeArea(
        child: Zustand.fehler(
          titel: t.unbekanntTitel,
          text: t.unbekanntText,
          weg: t.zumStart,
          onWeg: () => context.go('/'),
        ),
      ),
    );
  }
}
