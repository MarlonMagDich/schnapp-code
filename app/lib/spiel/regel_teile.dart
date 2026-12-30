import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/regeln.dart';

/// All rules in words; those in [geaendert] with a badge, so own changes are found at once.
class RegelListe extends StatelessWidget {
  const new(this.regeln, {this.geaendert = const [], super.key});

  final Regeln regeln;
  final List<String> geaendert;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final gross = grosseSchrift(context);
    return ZeilenGruppe(
      zeilen: [
        for (final n in Regeln.namen)
          Zeile(
            regelName(t, n),
            untertitel: gross && geaendert.contains(n)
                ? '${regelWert(t, regeln, n)}\n${t.regelGeaendert}'
                : regelWert(t, regeln, n),
            hinten: !gross && geaendert.contains(n)
                ? Plakette(t.regelGeaendert)
                : null,
          ),
      ],
    );
  }
}

/// What has changed since the last round: old and new value.
class RegelAenderungen extends StatelessWidget {
  const new({required this.vorher, required this.jetzt, super.key});

  final Regeln vorher;
  final Regeln jetzt;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return ZeilenGruppe(
      zeilen: [
        for (final n in jetzt.anders(vorher))
          Zeile(
            regelName(t, n),
            untertitel: t.regelVorherJetzt(
              regelWert(t, vorher, n),
              regelWert(t, jetzt, n),
            ),
          ),
      ],
    );
  }
}

/// Hours, one day or several days, and how many of them.
class DauerWahl extends StatelessWidget {
  const new({
    required this.regeln,
    required this.vorlagen,
    required this.onChanged,
    super.key,
  });

  final Regeln regeln;
  final Vorlagen vorlagen;
  final ValueChanged<Regeln> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final art = Dauerart.von(regeln);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Umschalter(
          werte: {
            Dauerart.stunden: t.dauerStunden,
            Dauerart.tag: t.dauerTag,
            Dauerart.tage: t.dauerTage,
          },
          wert: art,
          onChanged: (a) => onChanged(regeln.mitDauerart(vorlagen, a)),
        ),
        const SizedBox(height: Abstand.m),
        if (art == Dauerart.stunden)
          Regler(
            name: t.dauerWieLange,
            wert: regeln.zahl('dauer_stunden').toDouble(),
            von: 1,
            bis: 24,
            stufen: 23,
            text: (w) => t.regelDauerStunden(w.round()),
            onChanged: (w) => onChanged(regeln.mitStunden(w.round())),
          )
        else if (art == Dauerart.tage)
          Regler(
            name: t.dauerWieLange,
            wert: regeln.zahl('dauer_tage').toDouble(),
            von: 2,
            bis: 14,
            stufen: 12,
            text: (w) => t.regelTage(w.round()),
            onChanged: (w) => onChanged(regeln.mitTagen(w.round())),
          ),
      ],
    );
  }
}

/// Slider over fixed steps; a value of its own in between is kept as a step.
class StufenRegler extends StatelessWidget {
  const new({
    required this.name,
    required this.wert,
    required this.stufen,
    required this.text,
    required this.onChanged,
    super.key,
  });

  final String name;
  final int wert;
  final List<int> stufen;
  final String Function(int wert) text;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final alle = {...stufen, wert}.toList()..sort();
    if (alle.length < 2) return Zeile(name, wert: text(wert));
    return Regler(
      name: name,
      wert: alle.indexOf(wert).toDouble(),
      bis: alle.length - 1,
      stufen: alle.length - 1,
      text: (i) => text(alle[i.round()]),
      onChanged: (i) => onChanged(alle[i.round()]),
    );
  }
}
