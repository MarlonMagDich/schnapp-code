import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';

/// [neu]: creates an account; the age question was answered before.
class AnmeldenSeite extends ConsumerStatefulWidget {
  const new({required this.neu, super.key});

  final bool neu;

  @override
  ConsumerState<AnmeldenSeite> createState() => _AnmeldenSeiteState();
}

class _AnmeldenSeiteState extends ConsumerState<AnmeldenSeite> with Vorgang {
  final _email = TextEditingController();
  final _passwort = TextEditingController();
  bool _gesendet = false;

  @override
  void dispose() {
    _email.dispose();
    _passwort.dispose();
    super.dispose();
  }

  KontoLeitung get _konto => ref.read(kontoProvider.notifier);

  // On success the account changes and the router leaves this page
  Future<void> _mitEmail() => tun(
    'email',
    () => _konto.anmelden(
      (a) => a.mitEmail(_email.text.trim(), _passwort.text, neu: widget.neu),
    ),
  );

  Future<void> _vergessen() async {
    setState(() => _gesendet = false);
    final gut = await tun(
      'vergessen',
      () => _konto.passwortVergessen(_email.text.trim()),
    );
    if (gut && mounted) setState(() => _gesendet = true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final frei = laeuft == null;
    return Seite(
      titel: '',
      kinder: [
        Ueberschrift(widget.neu ? t.anmeldenNeuTitel : t.anmeldenTitel),
        const SizedBox(height: Abstand.xl),
        // Apple only on iPhones; Android offers Google and email
        if (defaultTargetPlatform == TargetPlatform.iOS) ...[
          Knopf(
            t.anmeldenApple,
            art: KnopfArt.neben,
            icon: Icons.apple,
            laedt: laeuft == 'apple',
            onPressed: frei
                ? () => tun('apple', () => _konto.anmelden((a) => a.mitApple()))
                : null,
          ),
          const SizedBox(height: Abstand.m),
        ],
        Knopf(
          t.anmeldenGoogle,
          art: KnopfArt.neben,
          laedt: laeuft == 'google',
          onPressed: frei
              ? () => tun('google', () => _konto.anmelden((a) => a.mitGoogle()))
              : null,
        ),
        Abschnitt(t.anmeldenOder),
        AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Eingabe(
                name: t.email,
                steuerung: _email,
                tastatur: TextInputType.emailAddress,
                ausfuellen: const [AutofillHints.email],
              ),
              const SizedBox(height: Abstand.l),
              Eingabe(
                name: t.passwort,
                steuerung: _passwort,
                geheim: true,
                hinweis: widget.neu ? t.passwortHinweis : null,
                ausfuellen: [
                  if (widget.neu)
                    AutofillHints.newPassword
                  else
                    AutofillHints.password,
                ],
                onFertig: _mitEmail,
              ),
            ],
          ),
        ),
        Meldung(_gesendet ? t.passwortGesendet : fehler, fehler: !_gesendet),
        const SizedBox(height: Abstand.l),
        Knopf(
          widget.neu ? t.kontoErstellen : t.anmeldenTitel,
          laedt: laeuft == 'email',
          onPressed: frei ? _mitEmail : null,
        ),
        if (!widget.neu)
          TextButton(
            onPressed: frei ? _vergessen : null,
            child: Text(t.passwortVergessen),
          ),
        TextButton(
          onPressed: frei
              ? () =>
                    context.pushReplacement(widget.neu ? '/anmelden' : '/alter')
              : null,
          child: Text(widget.neu ? t.anmeldenWechselAlt : t.anmeldenWechselNeu),
        ),
        const SizedBox(height: Abstand.l),
        Text(t.anmeldenDaten, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
