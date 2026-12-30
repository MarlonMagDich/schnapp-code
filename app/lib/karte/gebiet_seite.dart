import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/gebiet_leitung.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/karte/zeichnung.dart';
import 'package:schnapp/l10n/texte.dart';

/// Radii of „Umkreis“ in metres; steps that feel alike from a park to a country.
const umkreisStufen = <double>[
  ...[200, 300, 500, 750, 1000, 1500, 2000, 3000, 4000, 5000, 7500, 10000],
  ...[15000, 20000, 30000, 50000, 75000, 100000, 150000, 200000, 300000],
  500000,
];

/// The chosen area: what creating the game sends, and what the server made of it.
typedef GebietWahl = ({Map<String, Object?> eingabe, Spielgebiet gebiet});

/// „Wo spielt ihr?“ (draft „Gebiet“).
class GebietSeite extends ConsumerStatefulWidget {
  const new({required this.onFertig, this.start, super.key});

  final ValueChanged<GebietWahl> onFertig;

  /// Where the map opens; without it the whole world, nothing is made for one town.
  final Grenzen? start;

  @override
  ConsumerState<GebietSeite> createState() => _GebietSeiteState();
}

class _GebietSeiteState extends ConsumerState<GebietSeite> {
  static const _welt = Grenzen(-120, -45, 150, 68);

  final _steuerung = Kartensteuerung();
  final _suchtext = TextEditingController();

  /// A corner or the centre under the finger; becomes part of the area when it is let go.
  (String, Ort)? _zug;

  GebietLeitung get _leitung => ref.read(gebietProvider.notifier);

  @override
  void dispose() {
    _suchtext.dispose();
    super.dispose();
  }

  void _suchen() {
    FocusScope.of(context).unfocus();
    unawaited(_leitung.suchen(_suchtext.text));
  }

  void _treffer(Treffer treffer) {
    _suchtext.text = treffer.name;
    _leitung.trefferWaehlen(treffer);
    // A boundary is shown as soon as the server has answered
    if (ref.read(gebietProvider).art != GebietArt.ort) {
      _steuerung.gehe(treffer.mitte, stufe: 12);
    }
  }

  void _ziehen(String id, Ort ort, {required bool ende}) {
    setState(() => _zug = ende ? null : (id, ort));
    if (!ende) return;
    if (id == KartenInhalt.kreisId) {
      _leitung.mitteZiehen(ort);
    } else if (int.tryParse(id) case final nummer?) {
      _leitung.eckeZiehen(nummer, ort);
    }
  }

  void _neu(GebietStand? alt, GebietStand neu) {
    // The map moves only when a place brings its boundary, not while people draw or set a circle
    if (neu.art == GebietArt.ort &&
        neu.geprueft != null &&
        neu.geprueft != alt?.geprueft &&
        neu.gesperrt.length == alt?.gesperrt.length) {
      _steuerung.zeige(neu.geprueft!.grenzen);
    }
    if (neu.fehler == GebietFehler.ohneGrenze && alt?.fehler != neu.fehler) {
      _steuerung.gehe(neu.mitte!, stufe: 12);
    }
  }

  KartenInhalt _inhalt(GebietStand s) {
    final offen = s.offen;
    var ecken = offen?.punkte ?? const <Ort>[];
    final kreis = s.art == GebietArt.umkreis && s.sperre == null;
    var mitte = kreis ? s.mitte : null;
    if (_zug case (final id, final ort)) {
      final nummer = int.tryParse(id);
      if (id == KartenInhalt.kreisId) {
        mitte = ort;
      } else if (nummer != null && nummer < ecken.length) {
        ecken = [...ecken]..[nummer] = ort.nahe(ecken[nummer]);
      }
    }
    return KartenInhalt(
      // Under the fingers the outline itself is shown, the checked area follows a moment later
      gebiet: s.prueft && s.art != GebietArt.ort || _zug != null
          ? const []
          : s.geprueft?.form ?? const [],
      zeichnung: ecken,
      gewaehlt: offen?.gewaehlt,
      sperrt: s.sperre != null,
      gesperrt: s.gesperrt,
      kreisMitte: mitte,
      kreisRadius: s.radius,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(gebietProvider, _neu);
    final t = Texte.of(context);
    final s = ref.watch(gebietProvider);
    final offen = s.offen;
    return KartenSeitenrahmen(
      titel: t.gebietTitel,
      schritt: s.sperre != null,
      karte: KartenAnsicht(
        steuerung: _steuerung,
        start: widget.start ?? _welt,
        inhalt: _inhalt(s),
        ganz: s.geprueft?.grenzen,
        onTippen: _leitung.tippen,
        onPunkt: (id) {
          if (int.tryParse(id) case final n?) _leitung.eckeWaehlen(n);
        },
        onZiehen: _ziehen,
        knoepfe: [
          if (offen != null) ...[
            KartenKnopf(
              Icons.delete_outline,
              t.gebietEckeLoeschen,
              onPressed: offen.gewaehlt == null ? null : _leitung.eckeLoeschen,
            ),
            KartenKnopf(
              Icons.undo,
              t.gebietRueckgaengig,
              onPressed: offen.kannZurueck ? _leitung.rueckgaengig : null,
            ),
          ],
        ],
      ),
      unten: s.sperre != null
          ? [
              Knopf(
                t.gebietAusschliessenFertig,
                onPressed: s.sperre!.fertig ? _leitung.sperreFertig : null,
              ),
              Knopf(
                t.abbrechen,
                art: KnopfArt.neben,
                onPressed: _leitung.sperreAbbrechen,
              ),
            ]
          : [
              Knopf(
                t.gebietUebernehmen,
                laedt: s.prueft,
                onPressed: s.uebernehmbar
                    ? () => widget.onFertig((
                        eingabe: s.eingabe!,
                        gebiet: s.geprueft!,
                      ))
                    : null,
              ),
            ],
      kinder: s.sperre != null
          ? [
              Ueberschrift(t.gebietAusschliessen),
              const SizedBox(height: Abstand.s),
              Text(t.gebietAusschliessenHilfe),
              _FehltNoch(s.sperre!),
              Meldung(_fehler(t, s)),
            ]
          : _wahl(t, s),
    );
  }

  List<Widget> _wahl(Texte t, GebietStand s) => [
    Ueberschrift(t.gebietFrage),
    const SizedBox(height: Abstand.m),
    _Suche(steuerung: _suchtext, sucht: s.sucht, onSuchen: _suchen),
    if (s.treffer case final treffer? when treffer.isNotEmpty) ...[
      const SizedBox(height: Abstand.s),
      ZeilenGruppe(
        zeilen: [
          for (final o in treffer)
            Zeile(o.name, untertitel: o.lage, onTap: () => _treffer(o)),
        ],
      ),
    ],
    const SizedBox(height: Abstand.m),
    SymbolWahl(
      werte: {
        GebietArt.ort: (t.gebietOrt, Icons.place_outlined),
        GebietArt.umkreis: (t.gebietUmkreis, Icons.adjust),
        GebietArt.zeichnen: (t.gebietZeichnen, Icons.pentagon_outlined),
      },
      wert: s.art,
      onChanged: _leitung.artWaehlen,
    ),
    const SizedBox(height: Abstand.m),
    ...switch (s.art) {
      GebietArt.ort => [if (s.ort == null) Text(t.gebietOrtHilfe)],
      GebietArt.umkreis => [
        if (s.mitte == null) Text(t.gebietUmkreisHilfe),
        if (s.mitte != null)
          Regler(
            name: t.gebietRadius,
            wert: umkreisStufen.indexOf(s.radius).toDouble(),
            bis: umkreisStufen.length - 1,
            stufen: umkreisStufen.length - 1,
            text: (i) => entfernungText(t, umkreisStufen[i.round()]),
            onChanged: (i) => _leitung.radiusSetzen(umkreisStufen[i.round()]),
          ),
      ],
      GebietArt.zeichnen => [
        if (!s.zeichnung.fertig) Text(t.gebietZeichnenHilfe),
        _FehltNoch(s.zeichnung),
      ],
    },
    if (s.eingabe != null) _Groesse(s),
    Meldung(_fehler(t, s)),
    if (s.fehler == GebietFehler.keinNetz && s.eingabe != null)
      Knopf(t.gebietNochmal, art: KnopfArt.neben, onPressed: _leitung.nochmal),
    if (s.geprueft?.teileWeggelassen ?? false) Text(t.gebietTeileWeg),
    if (s.eingabe != null) ...[
      for (final (i, _) in s.gesperrt.indexed)
        Row(
          children: [
            Icon(Icons.block, color: Farben.of(context).gefahr),
            const SizedBox(width: Abstand.s),
            Expanded(child: Text(t.gebietAusgeschlossen(i + 1))),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: t.gebietAusgeschlossenWeg(i + 1),
              onPressed: () => _leitung.sperreLoeschen(i),
            ),
          ],
        ),
      if (s.gesperrt.length < 10)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(t.gebietAusschliessen),
            onPressed: _leitung.sperreBeginnen,
          ),
        ),
    ],
  ];

  static String? _fehler(Texte t, GebietStand s) => switch (s.fehler) {
    null => null,
    GebietFehler.keinNetz => t.gebietKeinNetz,
    GebietFehler.kreuzt => t.gebietKreuzt,
    GebietFehler.nichtsGefunden => t.gebietNichtsGefunden,
    GebietFehler.ohneGrenze => t.gebietOhneGrenze(s.ort?.name ?? ''),
    GebietFehler.server => s.fehlerText,
  };
}

class _Suche extends StatelessWidget {
  const new({
    required this.steuerung,
    required this.sucht,
    required this.onSuchen,
  });

  final TextEditingController steuerung;
  final bool sucht;
  final VoidCallback onSuchen;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Semantics(
      label: t.gebietSuche,
      child: TextField(
        controller: steuerung,
        textInputAction: TextInputAction.search,
        maxLength: 100,
        onSubmitted: (_) => onSuchen(),
        decoration: InputDecoration(
          hintText: t.gebietSucheHinweis,
          counterText: '',
          suffixIcon: sucht
              ? const Padding(
                  padding: EdgeInsets.all(Abstand.m),
                  child: SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                )
              : IconButton(
                  icon: const Icon(Icons.search),
                  tooltip: t.gebietSuchen,
                  onPressed: onSuchen,
                ),
        ),
      ),
    );
  }
}

/// How many corners are missing until there is an area.
class _FehltNoch extends StatelessWidget {
  const new(this.zeichnung);

  final Zeichnung zeichnung;

  @override
  Widget build(BuildContext context) =>
      zeichnung.punkte.isEmpty || zeichnung.fertig
      ? const SizedBox()
      : Padding(
          padding: const EdgeInsets.only(top: Abstand.s),
          child: Text(
            Texte.of(context).gebietZeichnenMehr(3 - zeichnung.punkte.length),
            style: Schrift.zeile,
          ),
        );
}

/// „9 km²“ and „Passt für 2 bis 4 Stunden“.
class _Groesse extends StatelessWidget {
  const new(this.stand);

  final GebietStand stand;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final gebiet = stand.geprueft;
    if (stand.prueft || gebiet == null) {
      return stand.prueft ? Text(t.gebietWirdGeprueft) : const SizedBox();
    }
    final passt = switch (gebiet.passt) {
      Passt.stunden1bis2 => t.gebietPasst1bis2,
      Passt.stunden2bis4 => t.gebietPasst2bis4,
      Passt.stunden4bis8 => t.gebietPasst4bis8,
      Passt.einTag => t.gebietPasstTag,
      Passt.mehrereTage => t.gebietPasstTage,
    };
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Abstand.m,
      children: [
        Text(flaecheText(t, gebiet.flaeche), style: Schrift.zeile),
        Text(passt, style: TextStyle(color: Farben.of(context).gedaempft)),
      ],
    );
  }
}
