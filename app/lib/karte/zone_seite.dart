import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_ansicht.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';

/// Where the centre of the zone may lie; [code] is the value of the rule `mitte`.
enum Zonenmitte {
  ueberall,
  haltestelle,
  bahnhof;

  String get code => name;
}

typedef ZonenWahl = ({int radius, Zonenmitte mitte});

/// Radii that can be chosen in an area: round steps up to the largest allowed one, with the default.
List<int> zonenStufen(Spielgebiet gebiet) {
  const rund = [
    ...[50, 75, 100, 150, 200, 250, 300, 350, 400, 500, 600, 700, 800],
    ...[1000, 1250, 1500, 2000, 2500, 3000, 4000, 5000],
  ];
  return {
    for (final r in [...rund, gebiet.zoneStandard])
      if (r <= gebiet.zoneHoechstens) r,
  }.toList()..sort();
}

/// Radius of the zone with an example circle in the own area (draft „Zone“).
class ZoneSeite extends StatefulWidget {
  const new({
    required this.gebiet,
    required this.onFertig,
    this.start,
    super.key,
  });

  final Spielgebiet gebiet;

  /// What was chosen before; without it the default of the area.
  final ZonenWahl? start;
  final ValueChanged<ZonenWahl> onFertig;

  @override
  State<ZoneSeite> createState() => _ZoneSeiteState();
}

class _ZoneSeiteState extends State<ZoneSeite> {
  final _steuerung = Kartensteuerung();
  late final List<int> _stufen = {
    ...zonenStufen(widget.gebiet),
    _radius,
  }.toList()..sort();
  late int _radius = widget.start?.radius ?? widget.gebiet.zoneStandard;
  late Ort _beispiel = widget.gebiet.innen;
  late Zonenmitte _mitte = widget.start?.mitte ?? Zonenmitte.ueberall;

  /// The example stays in the area, like every real centre.
  void _verschieben(Ort ort) {
    if (enthaelt(widget.gebiet.form, ort)) setState(() => _beispiel = ort);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final anteil = pi * _radius * _radius / widget.gebiet.flaeche * 100;
    final leise = Schrift.klein.copyWith(color: farben.gedaempft);
    return KartenSeitenrahmen(
      titel: t.zoneTitel,
      karte: KartenAnsicht(
        steuerung: _steuerung,
        start: widget.gebiet.grenzen,
        ganz: widget.gebiet.grenzen,
        hinweis: t.zoneBeispiel,
        inhalt: KartenInhalt(
          gebiet: widget.gebiet.form,
          kreisMitte: _beispiel,
          kreisRadius: _radius.toDouble(),
        ),
        onTippen: _verschieben,
        onZiehen: (_, ort, {required ende}) => _verschieben(ort),
      ),
      unten: [
        Knopf(
          t.zoneUebernehmen,
          onPressed: () => widget.onFertig((radius: _radius, mitte: _mitte)),
        ),
      ],
      kinder: [
        if (_stufen.length > 1)
          Regler(
            name: t.zoneTitel,
            wert: _stufen.indexOf(_radius).toDouble(),
            bis: _stufen.length - 1,
            stufen: _stufen.length - 1,
            text: (i) => entfernungText(t, _stufen[i.round()].toDouble()),
            onChanged: (i) => setState(() => _radius = _stufen[i.round()]),
          )
        else
          Text(entfernungText(t, _radius.toDouble()), style: Schrift.zeile),
        ExcludeSemantics(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: Abstand.m,
            children: [
              Text(t.zoneLeicht, style: leise),
              Text(t.zoneSchwer, style: leise),
            ],
          ),
        ),
        const SizedBox(height: Abstand.s),
        Text(t.zoneHilfe),
        Text(
          t.zoneAnteil(
            NumberFormat(anteil < 1 ? '0.##' : '0', 'de').format(anteil),
          ),
          style: leise,
        ),
        const SizedBox(height: Abstand.l),
        Text(t.zoneMitte, style: Schrift.zeile),
        const SizedBox(height: Abstand.s),
        SymbolWahl(
          werte: {
            Zonenmitte.ueberall: (t.zoneUeberall, Icons.place_outlined),
            Zonenmitte.haltestelle: (
              t.zoneHaltestelle,
              Icons.directions_bus_outlined,
            ),
            Zonenmitte.bahnhof: (t.zoneBahnhof, Icons.train_outlined),
          },
          wert: _mitte,
          onChanged: (m) => setState(() => _mitte = m),
        ),
      ],
    );
  }
}
