import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/app/testfassung.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';

/// Eye, heading and a few words: the pages without anything to fill in.
List<Widget> augenblick(
  BuildContext context, {
  required String titel,
  required String text,
  AugenArt art = AugenArt.schauen,
}) => [
  Center(child: Auge(art: art, groesse: 144)),
  const SizedBox(height: Abstand.xl),
  Ueberschrift(titel, mittig: true),
  const SizedBox(height: Abstand.m),
  Text(text, textAlign: TextAlign.center),
];

class WillkommenSeite extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    return Seite(
      mittig: true,
      kinder: [
        Text(
          t.appName,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: Abstand.l),
        ...augenblick(
          context,
          titel: t.willkommenTitel,
          text: t.willkommenText,
        ),
        Meldung(ref.watch(kontoProvider).meldung, fehler: false),
      ],
      unten: [
        Knopf(t.willkommenNeu, onPressed: () => context.push('/alter')),
        Knopf(
          t.willkommenKonto,
          art: KnopfArt.neben,
          onPressed: () => context.push('/anmelden'),
        ),
        // The location test needs no account
        if (testfassung)
          TextButton(
            onPressed: () => context.push('/ortung'),
            child: Text(t.startOrtungTesten),
          ),
      ],
    );
  }
}

/// Before the account is created. Both answers look the same, so that nobody is led to one of them.
class AlterSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<AlterSeite> createState() => _AlterSeiteState();
}

class _AlterSeiteState extends ConsumerState<AlterSeite> with Vorgang {
  Future<void> _ja() async {
    final angemeldet = ref.read(anmeldungProvider).angemeldet;
    final gut = await tun(
      'ja',
      ref.read(kontoProvider.notifier).alterBestaetigt,
    );
    if (gut && !angemeldet && mounted) context.pushReplacement('/anmelden?neu');
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Seite(
      titel: '',
      kinder: [
        Ueberschrift(t.alterTitel),
        const SizedBox(height: Abstand.m),
        Text(t.alterText),
        const SizedBox(height: Abstand.xl),
        Knopf(
          t.alterJa,
          art: KnopfArt.neben,
          laedt: laeuft == 'ja',
          onPressed: _ja,
        ),
        const SizedBox(height: Abstand.m),
        Knopf(
          t.alterNein,
          art: KnopfArt.neben,
          onPressed: laeuft == null ? () => context.go('/zu-jung') : null,
        ),
        Meldung(fehler),
      ],
    );
  }
}

/// Friendly end. If there is a sign-in already, it is deleted here.
class ZuJungSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ZuJungSeite> createState() => _ZuJungSeiteState();
}

class _ZuJungSeiteState extends ConsumerState<ZuJungSeite> with Vorgang {
  late bool _sauber = !ref.read(anmeldungProvider).angemeldet;

  /// The server finishes the deletion on its own; nothing left to do here.
  bool _offen = false;

  @override
  void initState() {
    super.initState();
    if (!_sauber) unawaited(Future(_raeumen));
  }

  Future<void> _raeumen() async {
    final leitung = ref.read(kontoProvider.notifier);
    var fertig = true;
    final gut = await tun('weg', () async => fertig = await leitung.zuJung());
    if (gut && mounted) {
      setState(() {
        _sauber = true;
        _offen = !fertig;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Seite(
      mittig: true,
      kinder: augenblick(
        context,
        titel: t.zuJungTitel,
        text: _offen
            ? t.zuJungOffen
            : _sauber
            ? t.zuJungText
            : laeuft != null
            ? t.zuJungRaeumt
            : t.zuJungFehler,
        art: AugenArt.blinzeln,
      ),
      unten: [
        if (_sauber)
          Knopf(
            t.zuJungZurueck,
            art: KnopfArt.neben,
            onPressed: () => context.go('/willkommen'),
          )
        else
          Knopf(t.nochmal, laedt: laeuft != null, onPressed: _raeumen),
      ],
    );
  }
}

/// While the account is being fetched for the first time on this phone.
class LadenSeite extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leitung = ref.read(kontoProvider.notifier);
    final offline = ref.watch(kontoProvider).schritt == Schritt.offline;
    return Scaffold(
      body: SafeArea(
        child: offline
            ? Zustand.offline(
                text: Texte.of(context).kontoOffline,
                onWeg: leitung.laden,
              )
            : Zustand.laden(onWeg: leitung.abmelden),
      ),
    );
  }
}
