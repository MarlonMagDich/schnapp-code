import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/flaechen.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/fragen_teile.dart';
import 'package:schnapp/spiel/karte_in_worten.dart';
import 'package:schnapp/spiel/spiel_karte.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// All questions of the round with answer and effect on the map, and the map in words.
class AntwortenSeite extends ConsumerStatefulWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  ConsumerState<AntwortenSeite> createState() => _AntwortenSeiteState();
}

class _AntwortenSeiteState extends ConsumerState<AntwortenSeite> {
  final _steuerung = Kartensteuerung();

  /// Team and number of the answer shown alone; null: all together.
  (String, int)? _nur;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final live = ref.watch(liveProvider(widget.spiel));
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) {
        final sicht = stand.sicht;
        final runde = sicht?.runde;
        final antworten = antwortenAus(runde);
        if (sicht == null || runde == null || antworten.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: Text(t.listeTitel)),
            body: Zustand.leer(
              titel: t.listeLeer,
              text: t.listeLeerText,
              weg: t.listeZurKarte,
              onWeg: () => context.pop(),
            ),
          );
        }
        final geladen = ref.watch(flaechenProvider(widget.spiel));
        final flaechen = geladen.value?.fuer(runde['nr']);
        final teams = {for (final x in teamsAus(sicht)) x.id: x.name};
        final fragende = {for (final a in antworten) a.team};
        final gewaehlt = antworten
            .where((a) => (a.team, a.nummer) == _nur)
            .firstOrNull;
        final karte = ref.watch(spielKarteProvider(widget.spiel));
        final gebiet = karte.value?.gebiet;
        final hier = ref.watch(ortungProvider.select((o) => o.ort))?.ort;
        final worte = gebiet == null || flaechen == null
            ? const <String>[]
            : KarteInWorten(
                gebiet: gebiet.form,
                flaechen: flaechen,
                hier: hier,
              ).saetze(t);
        final radius = (sicht.regeln['zonenradius_m'] as num? ?? 0).toDouble();
        final einzeln = gewaehlt == null ? null : flaechen?.zu(gewaehlt);
        return KartenSeitenrahmen(
          titel: t.listeTitel,
          aktionen: [ChatKnopf(widget.spiel)],
          anteil: 0.62,
          karte: gebiet == null
              ? (karte.hasError
                    ? Zustand.offline(
                        text: t.kartenOffline,
                        onWeg: () =>
                            ref.invalidate(spielKarteProvider(widget.spiel)),
                      )
                    : Zustand.laden(
                        onWeg: () =>
                            ref.invalidate(spielKarteProvider(widget.spiel)),
                      ))
              : KartenAnsicht(
                  steuerung: _steuerung,
                  figur: ref.watch(testFigurProvider)?.ort,
                  start: gebiet.grenzen,
                  ganz: gebiet.grenzen,
                  beschreibung: gewaehlt == null
                      ? worte.join(' ')
                      : gewaehlt.sinn(t),
                  hinweis: gewaehlt == null
                      ? null
                      : _nummer(t, gewaehlt, teams, fragende.length),
                  inhalt: KartenInhalt(
                    gebiet: gebiet.form,
                    dunkel: Verdunkelung(
                      vorher: gewaehlt == null
                          ? flaechen?.gesamt
                          : einzeln?.flaeche,
                      grenze: gewaehlt == null ? flaechen?.rand : null,
                    ),
                    skizze: [
                      if ((einzeln?.start, einzeln?.ort) case (
                        final Ort start,
                        final Ort ort,
                      ))
                        KartenForm([start, ort.nahe(start)]),
                    ],
                    stellen: [
                      if (einzeln?.start case final start?)
                        KartenStelle(start, ''),
                      if (einzeln?.ort case final ort?)
                        KartenStelle(ort, '', hervor: true),
                    ],
                  ),
                ),
          kinder: [
            SpielVerbindung(widget.spiel),
            if (flaechen == null && geladen.hasError)
              Meldung(t.listeWirkungFehlt),
            Text(t.listeZeigen),
            const SizedBox(height: Abstand.m),
            if (gewaehlt != null) ...[
              Knopf(
                t.listeAlle,
                art: KnopfArt.neben,
                onPressed: () => setState(() => _nur = null),
              ),
              const SizedBox(height: Abstand.m),
            ],
            // The newest first
            for (final a in antworten.reversed) ...[
              _Antwort(
                spiel: widget.spiel,
                frage: a,
                nummer: _nummer(t, a, teams, fragende.length),
                flaeche: flaechen?.zu(a),
                gewaehlt: a == gewaehlt,
                onTap: () => setState(
                  () => _nur = a == gewaehlt ? null : (a.team, a.nummer),
                ),
              ),
              const SizedBox(height: Abstand.s),
            ],
            if (worte.isNotEmpty) ...[
              Abschnitt(t.worteTitel),
              for (final satz in worte) ...[
                Text(satz),
                const SizedBox(height: Abstand.s),
              ],
              if (flaechen?.rand != null)
                Text(t.worteGrenze(entfernungText(t, radius))),
            ],
          ],
        );
      },
    );
  }

  static String _nummer(
    Texte t,
    Frage a,
    Map<String, String> teams,
    int fragende,
  ) => fragende > 1
      ? t.listeNummerTeam(a.nummer, teams[a.team] ?? '')
      : t.listeNummer(a.nummer);
}

class _Antwort extends StatelessWidget {
  const new({
    required this.spiel,
    required this.frage,
    required this.nummer,
    required this.flaeche,
    required this.gewaehlt,
    required this.onTap,
  });

  final String spiel;
  final Frage frage;
  final String nummer;
  final AntwortFlaeche? flaeche;
  final bool gewaehlt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final schrift = Theme.of(context).textTheme;
    final sinn = frage.sinn(t);
    final f = flaeche;
    final leise = schrift.bodyMedium?.copyWith(
      color: Farben.of(context).gedaempft,
    );
    final kopf = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!grosseSchrift(context)) ...[
          frage.art.kachel(context),
          const SizedBox(width: Abstand.m),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(nummer, style: leise),
              Text(frage.satz(t)),
              Text(frage.wort(t), style: schrift.titleMedium),
              if (sinn.isNotEmpty) Text(sinn, style: leise),
              if (f != null && frage.art != FragenArt.foto && frage.gueltig)
                Text(
                  f.anteil == 0
                      ? t.listeNichts
                      : t.listeAusgeschlossen(ausgeschlossenProzent(f.anteil)),
                  style: leise,
                ),
            ],
          ),
        ),
      ],
    );
    if (frage.art != FragenArt.foto) {
      return Flaeche(
        gewaehlt: gewaehlt,
        onTap: onTap,
        polster: const EdgeInsets.all(Abstand.m),
        child: kopf,
      );
    }
    return Flaeche(
      polster: const EdgeInsets.all(Abstand.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Abstand.s,
        children: [
          kopf,
          if (frage.fotoKennung != null)
            FotoAntwort(
              spiel: spiel,
              foto: frage.fotoKennung!,
              name: t.fotoVon(frage.motivName(t)),
            ),
        ],
      ),
    );
  }
}
