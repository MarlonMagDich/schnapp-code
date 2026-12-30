import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/gebiet_seite.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/zone_seite.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/regel_teile.dart';
import 'package:schnapp/spiel/regeln.dart';
import 'package:schnapp/spiel/regeln_seite.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// Set up a game (draft „Neu“): the area first, everything else then has a value that fits it.
class NeuesSpielSeite extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<NeuesSpielSeite> createState() => _NeuesSpielSeiteState();
}

class _NeuesSpielSeiteState extends ConsumerState<NeuesSpielSeite>
    with Vorgang {
  GebietWahl? _wahl;
  Regeln? _regeln;
  Spielmodus _modus = Spielmodus.klassisch;

  Future<T?> _oeffnen<T>(Widget Function(BuildContext context) seite) =>
      Navigator.of(context).push(MaterialPageRoute<T>(builder: seite));

  Future<void> _gebiet() async {
    final wahl = await _oeffnen<GebietWahl>(
      (context) =>
          GebietSeite(onFertig: (wahl) => Navigator.pop(context, wahl)),
    );
    if (wahl == null || !mounted) return;
    final gebiet = wahl.gebiet;
    setState(() {
      _wahl = wahl;
      // Another area, other sensible values: start again from its standard
      _regeln = Vorlagen(gebiet.vorlagen)
          .regeln(gebiet.groesse, Vorlage.standard);
    });
  }

  Future<void> _zone(Spielgebiet gebiet, Regeln regeln) async {
    final zone = await _oeffnen<ZonenWahl>(
      (context) => ZoneSeite(
        gebiet: gebiet,
        start: (
          radius: regeln.zahl('zonenradius_m'),
          mitte: Zonenmitte.values.byName(regeln['mitte']! as String),
        ),
        onFertig: (wahl) => Navigator.pop(context, wahl),
      ),
    );
    if (zone == null || !mounted) return;
    setState(
      () => _regeln = regeln.mit({
        'zonenradius_m': zone.radius,
        'mitte': zone.mitte.code,
      }),
    );
  }

  Future<void> _regelnAendern(Vorlagen vorlagen, Regeln regeln) async {
    final neu = await _oeffnen<Regeln>(
      (context) => RegelnSeite(
        start: regeln,
        vorlagen: vorlagen,
        fertig: Texte.of(context).regelnUebernehmen,
      ),
    );
    if (neu != null && mounted) setState(() => _regeln = neu);
  }

  Future<void> _anlegen(GebietWahl wahl, Regeln regeln) async {
    String? spiel;
    await tun('anlegen', () async {
      spiel = await ref
          .read(spielDienstProvider)
          .anlegen(modus: _modus, gebiet: wahl.eingabe, regeln: regeln);
    });
    if (spiel != null && mounted) context.go('/spiel/$spiel');
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final (wahl, regeln) = (_wahl, _regeln);
    return Seite(
      titel: t.neuTitel,
      unten: [
        Meldung(fehler),
        if (wahl == null || regeln == null)
          Knopf(t.neuGebietWaehlen, onPressed: () => unawaited(_gebiet()))
        else
          Knopf(
            t.neuEinladen,
            laedt: laeuft != null,
            onPressed: () => unawaited(_anlegen(wahl, regeln)),
          ),
      ],
      kinder: [
        const _Spielarten(),
        const SizedBox(height: Abstand.l),
        ZeilenGruppe(
          zeilen: [
            Zeile(
              t.neuGebiet,
              vorne: const Icon(Icons.map_outlined),
              untertitel: wahl == null
                  ? t.neuGebietLeer
                  : [
                      wahl.gebiet.name ?? t.neuGebietEigenes,
                      flaecheText(t, wahl.gebiet.flaeche),
                    ].join(', '),
              onTap: () => unawaited(_gebiet()),
            ),
          ],
        ),
        if (wahl != null && regeln != null)
          ..._einzelheiten(t, wahl.gebiet, regeln),
      ],
    );
  }

  List<Widget> _einzelheiten(Texte t, Spielgebiet gebiet, Regeln regeln) {
    final vorlagen = Vorlagen(gebiet.vorlagen);
    final (vorlage, eigene) = regeln.herkunft(vorlagen);
    return [
      Abschnitt(t.dauerTitel),
      DauerWahl(
        regeln: regeln,
        vorlagen: vorlagen,
        onChanged: (r) => setState(() => _regeln = r),
      ),
      Abschnitt(t.neuSuche),
      Umschalter(
        werte: {
          Spielmodus.klassisch: t.modusKlassisch,
          Spielmodus.versus: t.modusVersus,
        },
        wert: _modus,
        onChanged: (m) => setState(() => _modus = m),
      ),
      const SizedBox(height: Abstand.s),
      Text(
        _modus == Spielmodus.versus
            ? t.modusVersusHilfe
            : t.modusKlassischHilfe,
      ),
      const SizedBox(height: Abstand.l),
      Wrap(
        spacing: Abstand.s,
        runSpacing: Abstand.s,
        children: [
          Plakette(
            t.neuVersteckzeit(minutenText(t, regeln.zahl('versteckzeit_min'))),
          ),
          Plakette(
            t.neuAntwort(minutenText(t, regeln.zahl('antwortzeit_min'))),
          ),
          Plakette(t.neuFotos(minutenText(t, regeln.zahl('foto_antwort_min')))),
        ],
      ),
      const SizedBox(height: Abstand.l),
      ZeilenGruppe(
        zeilen: [
          Zeile(
            t.zoneTitel,
            vorne: const Icon(Icons.radio_button_checked),
            untertitel: [
              entfernungText(t, regeln.zahl('zonenradius_m').toDouble()),
              t.regelWahl(regeln['mitte']! as String),
            ].join(', '),
            onTap: () => unawaited(_zone(gebiet, regeln)),
          ),
          Zeile(
            t.regelnTitel,
            vorne: const Icon(Icons.rule),
            untertitel: t.regelnHerkunft(
              vorlage == Vorlage.kurz ? t.regelnKurz : t.regelnStandard,
              eigene.length,
            ),
            onTap: () => unawaited(_regelnAendern(vorlagen, regeln)),
          ),
        ],
      ),
    ];
  }
}

/// Only hiding exists so far; the others are shown as coming.
class _Spielarten extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final leise = Farben.of(context).gedaempft;
    return ZeilenGruppe(
      zeilen: [
        Zeile(
          t.artVerstecken,
          untertitel: t.artVersteckenHilfe,
          vorne: const Icon(Icons.visibility_off_outlined),
          hinten: Icon(Icons.check, semanticLabel: t.artGewaehlt),
        ),
        for (final (name, icon) in [
          (t.artFangen, Icons.directions_run),
          (t.artFlagge, Icons.flag_outlined),
        ])
          Zeile(
            name,
            untertitel: t.artSpaeter,
            vorne: Icon(icon, color: leise),
          ),
      ],
    );
  }
}
