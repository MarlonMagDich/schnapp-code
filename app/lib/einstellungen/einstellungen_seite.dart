import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:schnapp/app/darstellung.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/profil_symbole.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/testspiel.dart';

final versionProvider = FutureProvider<String>((_) async {
  final paket = await PackageInfo.fromPlatform();
  return '${paket.version} (${paket.buildNumber})';
});

class EinstellungenSeite extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final konto = ref.watch(kontoProvider).konto;
    final signal = ref.watch(signalEinstellungProvider);
    final signale = ref.read(signalEinstellungProvider.notifier);
    final bild = ref.watch(darstellungProvider);
    final bilder = ref.read(darstellungProvider.notifier);
    void zu(String pfad) => unawaited(context.push('/einstellungen/$pfad'));

    return Seite(
      titel: t.einstellungenTitel,
      kinder: [
        Abschnitt(t.einstellungenKonto),
        ZeilenGruppe(
          zeilen: [
            Zeile(
              konto?.name ?? '',
              untertitel: t.profilAendern,
              vorne: Icon(profilSymbole[konto?.symbol]?.$1 ?? Icons.person),
              onTap: () => zu('profil'),
            ),
            Zeile(t.wegeTitel, onTap: () => zu('wege')),
            Zeile(t.blockierteTitel, onTap: () => zu('blockiert')),
            Zeile(t.abmelden, onTap: () => unawaited(_abmelden(context, ref))),
            Zeile(t.loeschenTitel, onTap: () => zu('konto-loeschen')),
          ],
        ),
        Abschnitt(t.einstellungenSignale),
        ZeilenGruppe(
          zeilen: [
            Zeile(t.mitteilungenTitel, onTap: () => zu('mitteilungen')),
            SchalterZeile(
              t.ton,
              an: signal.ton,
              onChanged: (an) => signale.setzen(signal.copyWith(ton: an)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Abstand.seite,
                Abstand.m,
                Abstand.seite,
                0,
              ),
              child: Regler(
                name: t.lautstaerke,
                wert: signal.lautstaerke,
                stufen: 10,
                text: (wert) => t.prozent((wert * 100).round()),
                onChanged: signal.ton
                    ? (wert) =>
                          signale.setzen(signal.copyWith(lautstaerke: wert))
                    : null,
              ),
            ),
            SchalterZeile(
              t.tonImVersteck,
              untertitel: t.tonImVersteckText,
              an: signal.tonImVersteck,
              onChanged: signal.ton
                  ? (an) => signale.setzen(signal.copyWith(tonImVersteck: an))
                  : null,
            ),
            SchalterZeile(
              t.vibration,
              an: signal.vibration,
              onChanged: (an) {
                signale.setzen(signal.copyWith(vibration: an));
                if (an) ref.read(signalgeberProvider).geben(Signal.tippen);
              },
            ),
          ],
        ),
        Abschnitt(t.einstellungenAussehen),
        Umschalter<ThemeMode>(
          werte: {
            ThemeMode.system: t.modusSystem,
            ThemeMode.light: t.modusHell,
            ThemeMode.dark: t.modusDunkel,
          },
          wert: bild.modus,
          onChanged: (modus) => bilder.setzen(bild.copyWith(modus: modus)),
        ),
        const SizedBox(height: Abstand.m),
        ZeilenGruppe(
          zeilen: [
            SchalterZeile(
              t.wenigerBewegung,
              untertitel: t.wenigerBewegungText,
              an: bild.wenigerBewegung,
              onChanged: (an) =>
                  bilder.setzen(bild.copyWith(wenigerBewegung: an)),
            ),
          ],
        ),
        Abschnitt(t.einstellungenHilfe),
        ZeilenGruppe(
          zeilen: [
            Zeile(t.einfuehrungTitel, onTap: () => zu('einfuehrung')),
            Zeile(
              t.nachTitel,
              onTap: () => unawaited(context.push('/nachschlagen')),
            ),
            SchalterZeile(
              t.testTippsTitel,
              untertitel: t.testTippsText,
              an: ref.watch(testTippsProvider),
              onChanged: (an) =>
                  ref.read(testTippsProvider.notifier).setzen(an: an),
            ),
            Zeile(t.hinweisZeile, onTap: () => zu('hinweis')),
            Zeile(t.hilfeTitel, onTap: () => zu('hilfe')),
            Zeile(t.kontakt, onTap: () => zu('kontakt')),
            Zeile(t.datenschutz, onTap: () => zu('datenschutz')),
            Zeile(t.impressum, onTap: () => zu('impressum')),
            Zeile(
              t.lizenzen,
              onTap: () =>
                  showLicensePage(context: context, applicationName: t.appName),
            ),
            Zeile(t.version, wert: ref.watch(versionProvider).value ?? '–'),
          ],
        ),
      ],
    );
  }

  Future<void> _abmelden(BuildContext context, WidgetRef ref) async {
    final t = Texte.of(context);
    final leitung = ref.read(kontoProvider.notifier);
    if (await frageNach(
      context,
      titel: t.abmeldenFrage,
      text: t.abmeldenText,
      ja: t.abmelden,
    )) {
      await leitung.abmelden();
    }
  }
}

class HilfeSeite extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Seite(
      titel: t.hilfeTitel,
      kinder: [
        for (final (frage, antwort) in [
          (t.hilfe1Frage, t.hilfe1Antwort),
          (t.hilfe2Frage, t.hilfe2Antwort),
          (t.hilfe3Frage, t.hilfe3Antwort),
          (t.hilfe4Frage, t.hilfe4Antwort),
          (t.hilfe5Frage, t.hilfe5Antwort),
        ]) ...[Abschnitt(frage), Text(antwort)],
      ],
    );
  }
}

/// One text; privacy text and imprint are placeholders until BA-21.
class TextSeite extends StatelessWidget {
  const new({required this.titel, required this.text, super.key});

  final String titel;
  final String text;

  @override
  Widget build(BuildContext context) =>
      Seite(titel: titel, kinder: [Text(text)]);
}
