import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';

/// Signing in again is the confirmation; after success the router leaves for the welcome page.
class KontoLoeschenSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<KontoLoeschenSeite> createState() => _KontoLoeschenSeiteState();
}

class _KontoLoeschenSeiteState extends ConsumerState<KontoLoeschenSeite>
    with Vorgang {
  final _passwort = TextEditingController();

  @override
  void dispose() {
    _passwort.dispose();
    super.dispose();
  }

  Future<void> _loeschen(Weg weg) async {
    final t = Texte.of(context);
    final leitung = ref.read(kontoProvider.notifier);
    if (await frageNach(
      context,
      titel: t.loeschenFrage,
      text: t.loeschenFrageText,
      ja: t.loeschenTitel,
      gefahr: true,
    )) {
      await tun(
        weg.name,
        () => leitung.loeschen(
          (a) => a.nochmal(weg, passwort: _passwort.text),
          fertig: t.loeschenFertig,
          laeuft: t.loeschenNochOffen,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final wege = ref.read(anmeldungProvider).wege;
    Widget knopf(Weg weg, String text) => Knopf(
      text,
      art: KnopfArt.gefahr,
      laedt: laeuft == weg.name,
      onPressed: laeuft == null ? () => _loeschen(weg) : null,
    );
    return Seite(
      titel: t.loeschenTitel,
      kinder: [
        Abschnitt(t.loeschenWeg),
        Text(t.loeschenWegText),
        Abschnitt(t.loeschenBleibt),
        Text(t.loeschenBleibtText),
        const SizedBox(height: Abstand.l),
        Text(t.loeschenLaeuft),
        const SizedBox(height: Abstand.l),
        Text(t.loeschenAnmelden),
        if (wege.contains(Weg.email)) ...[
          const SizedBox(height: Abstand.l),
          Eingabe(
            name: t.passwort,
            steuerung: _passwort,
            geheim: true,
            ausfuellen: const [AutofillHints.password],
          ),
        ],
        Meldung(fehler),
      ],
      unten: [
        if (wege.contains(Weg.email)) knopf(Weg.email, t.loeschenEmail),
        if (wege.contains(Weg.google)) knopf(Weg.google, t.loeschenGoogle),
        if (wege.contains(Weg.apple)) knopf(Weg.apple, t.loeschenApple),
      ],
    );
  }
}
