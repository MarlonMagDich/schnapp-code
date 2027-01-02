import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';
import 'package:schnapp/spiel/regeln.dart';

enum _Teil { ablauf, fragen, karten }

/// One rule in words. `werte`: names of the rules of a game it depends on.
typedef _Eintrag = ({
  _Teil teil,
  String titel,
  String text,
  List<String> werte,
  FragenArt? frage,
  Karte? karte,
});

List<_Eintrag> _alle(Texte t) {
  _Eintrag ablauf(
    String titel,
    String text, [
    List<String> werte = const [],
    _Teil teil = _Teil.ablauf,
  ]) => (
    teil: teil,
    titel: titel,
    text: text,
    werte: werte,
    frage: null,
    karte: null,
  );
  return [
    ablauf(t.nachZiel, t.nachZielText, ['dauer', 'durchgaenge']),
    ablauf(t.nachStart, t.nachStartText, ['rundenstart']),
    ablauf(t.nachAbsetzen, t.nachAbsetzenText, ['rundenstart']),
    ablauf(t.nachVerstecken, t.nachVersteckenText, [
      ...['versteckzeit_min', 'versteckort', 'verkehrsmittel'],
      'verlaengerung_min',
    ]),
    ablauf(t.nachZone, t.nachZoneText, ['zonenradius_m', 'mitte']),
    ablauf(t.nachEndphase, t.nachEndphaseText, ['endphase_fuer_sucher']),
    ablauf(t.nachFund, t.nachFundText),
    ablauf(t.nachKlassisch, t.nachKlassischText),
    ablauf(t.nachVersus, t.nachVersusText),
    ablauf(t.nachPause, t.nachPauseText, ['nachtruhe']),
    ablauf(t.nachNotfall, t.nachNotfallText),
    ablauf(t.nachNetz, t.nachNetzText),
    ablauf(t.nachFragen, t.nachFragenText, [
      ...['antwortzeit_min', 'foto_antwort_min'],
    ], _Teil.fragen),
    for (final f in FragenArt.values)
      if (f != FragenArt.unbekannt)
        (
          teil: _Teil.fragen,
          titel: t.frageArt(f.name),
          text: t.nachFrage(f.name),
          werte: const [],
          frage: f,
          karte: null,
        ),
    ablauf(t.nachKarten, t.nachKartenText, ['handkarten'], _Teil.karten),
    for (final code in kartenArten.keys)
      (
        teil: _Teil.karten,
        titel: Karte(code).titel(t),
        text: Karte(code).text(t),
        werte: const [],
        frage: null,
        karte: Karte(code),
      ),
  ];
}

/// What is different in this game for an entry that has no value of its own; null: nothing.
String? _besonders(Texte t, Regeln r, _Eintrag e) =>
    e.frage == FragenArt.tentakel && r.groesse == 'klein' ||
        (e.karte?.bonus ?? 0) >= 15 && r.zahl('versteckzeit_min') <= 15
    ? t.nachNichtDabei
    : null;

/// All rules, questions and cards in words, with a search. [spiel]: with the values that are valid there.
class NachschlagenSeite extends ConsumerStatefulWidget {
  const new({this.spiel, super.key});

  final String? spiel;

  @override
  ConsumerState<NachschlagenSeite> createState() => _NachschlagenSeiteState();
}

class _NachschlagenSeiteState extends ConsumerState<NachschlagenSeite> {
  final _suche = TextEditingController();
  _Teil? _teil;

  @override
  void dispose() {
    _suche.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final spiel = widget.spiel;
    final sicht = spiel == null
        ? null
        : ref.watch(liveProvider(spiel)).stand.value.sicht;
    final regeln = sicht == null ? null : Regeln(sicht.regeln);
    final worte = _suche.text
        .toLowerCase()
        .split(' ')
        .where((w) => w.isNotEmpty);
    bool passt(_Eintrag e) {
      final alles = [
        e.titel,
        e.text,
        if (e.karte case final k?) t.kartenSorteLang(k.sorte.name),
        for (final n in e.werte) regelName(t, n),
      ].join(' ').toLowerCase();
      return (_teil == null || e.teil == _teil) && worte.every(alles.contains);
    }

    final treffer = _alle(t).where(passt).toList();
    return Seite(
      titel: t.nachTitel,
      kinder: [
        Text(regeln == null ? t.nachText : t.nachTextSpiel),
        const SizedBox(height: Abstand.l),
        Eingabe(
          name: t.nachSuche,
          steuerung: _suche,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: Abstand.m),
        Umschalter<_Teil?>(
          werte: {
            null: t.nachAlles,
            _Teil.ablauf: t.nachAblauf,
            _Teil.fragen: t.nachNurFragen,
            _Teil.karten: t.nachNurKarten,
          },
          wert: _teil,
          onChanged: (teil) => setState(() => _teil = teil),
        ),
        Semantics(
          liveRegion: true,
          child: worte.isEmpty
              ? const SizedBox(height: Abstand.m, width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: Abstand.m),
                  child: Text(t.nachTreffer(treffer.length)),
                ),
        ),
        for (final e in treffer) ...[
          if (e.karte case final karte?)
            MergeSemantics(child: KartenTafel(karte))
          else
            _Regel(e, regeln),
          if (regeln != null)
            if (_besonders(t, regeln, e) case final satz?)
              Padding(
                padding: const EdgeInsets.only(top: Abstand.xs),
                child: Text(satz, style: Schrift.klein),
              ),
          const SizedBox(height: Abstand.m),
        ],
        if (_teil == null || _teil == _Teil.ablauf)
          ZeilenGruppe(
            zeilen: [
              Zeile(
                t.hinweisZeile,
                vorne: const Icon(Icons.health_and_safety_outlined),
                untertitel: t.nachHinweis,
                onTap: () => unawaited(context.push('/einstellungen/hinweis')),
              ),
            ],
          ),
      ],
    );
  }
}

class _Regel extends StatelessWidget {
  const new(this.eintrag, this.regeln);

  final _Eintrag eintrag;
  final Regeln? regeln;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final regeln = this.regeln;
    return Flaeche(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Abstand.m,
        children: [
          if (eintrag.frage case final f? when !grosseSchrift(context))
            f.kachel(context),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(eintrag.titel, style: Schrift.zeile),
                ),
                const SizedBox(height: Abstand.xs),
                Text(eintrag.text),
                if (regeln != null)
                  for (final n in eintrag.werte)
                    Padding(
                      padding: const EdgeInsets.only(top: Abstand.xs),
                      child: Text(
                        t.nachWert(regelName(t, n), regelWert(t, regeln, n)),
                        style: Schrift.klein.copyWith(
                          color: Farben.of(context).akzent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
