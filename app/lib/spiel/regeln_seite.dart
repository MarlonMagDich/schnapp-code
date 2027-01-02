import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/regel_teile.dart';
import 'package:schnapp/spiel/regeln.dart';

/// Rule editor (draft „Regeln“). Returns the new rules with the button at the bottom, null with „back“.
class RegelnSeite extends StatefulWidget {
  const new({
    required this.start,
    required this.vorlagen,
    required this.fertig,
    this.zoneHoechstens,
    super.key,
  });

  final Regeln start;
  final Vorlagen vorlagen;

  /// Name of the button at the bottom.
  final String fertig;

  /// Set: duration and zone are changed here too, because no other page does.
  final int? zoneHoechstens;

  @override
  State<RegelnSeite> createState() => _RegelnSeiteState();
}

class _RegelnSeiteState extends State<RegelnSeite> {
  late Regeln _regeln = widget.start;

  void _setzen(String name, Object? wert) =>
      setState(() => _regeln = _regeln.mit({name: wert}));

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final (vorlage, eigene) = _regeln.herkunft(widget.vorlagen);
    final wahl = eigene.isEmpty ? vorlage : null;
    final hoechstens = widget.zoneHoechstens;
    final gross = grosseSchrift(context);
    Zeile zeile(String name, VoidCallback onTap) => Zeile(
      regelName(t, name),
      untertitel: gross && eigene.contains(name)
          ? '${regelWert(t, _regeln, name)}\n${t.regelGeaendert}'
          : regelWert(t, _regeln, name),
      hinten: gross
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (eigene.contains(name)) Plakette(t.regelGeaendert),
                const Icon(Icons.chevron_right),
              ],
            ),
      onTap: onTap,
    );
    Zeile minuten(String name, List<int> stufen, {String? hilfe}) => zeile(
      name,
      () => _stufen(
        name,
        stufen,
        (w) => name == 'verlaengerung_min' && w == 0
            ? t.regelKeine
            : minutenText(t, w),
        hilfe: hilfe,
      ),
    );
    return Seite(
      titel: t.regelnTitel,
      unten: [
        Knopf(widget.fertig, onPressed: () => Navigator.pop(context, _regeln)),
      ],
      kinder: [
        Text(t.regelnWer),
        const SizedBox(height: Abstand.l),
        Umschalter<Vorlage?>(
          werte: {
            Vorlage.standard: t.regelnStandard,
            Vorlage.kurz: t.regelnKurz,
            null: t.regelnEigene,
          },
          wert: wahl,
          // „Eigene“ follows from changing a rule below
          onChanged: (v) {
            if (v == null) return;
            setState(() => _regeln = _regeln.ausVorlage(widget.vorlagen, v));
          },
        ),
        const SizedBox(height: Abstand.s),
        Text(
          wahl == null
              ? t.regelnEigeneHilfe(eigene.length)
              : wahl == Vorlage.kurz
              ? t.regelnKurzHilfe
              : t.regelnStandardHilfe,
          style: Schrift.klein.copyWith(color: Farben.of(context).gedaempft),
        ),
        if (hoechstens != null) ...[
          Abschnitt(t.dauerTitel),
          DauerWahl(
            regeln: _regeln,
            vorlagen: widget.vorlagen,
            onChanged: (r) => setState(() => _regeln = r),
          ),
          Abschnitt(t.zoneTitel),
          StufenRegler(
            name: t.regelName('zonenradius_m'),
            wert: _regeln.zahl('zonenradius_m'),
            stufen: [
              for (final r in const [
                ...[50, 100, 150, 200, 300, 400, 500, 600, 800, 1000],
                ...[1500, 2000, 3000, 4000, 5000],
              ])
                if (r <= hoechstens) r,
            ],
            text: (w) => entfernungText(t, w.toDouble()),
            onChanged: (w) => _setzen('zonenradius_m', w),
          ),
          Text(t.zoneMitte, style: Schrift.zeile),
          const SizedBox(height: Abstand.s),
          Wrap(
            spacing: Abstand.s,
            children: [
              for (final m in const ['ueberall', 'haltestelle', 'bahnhof'])
                WahlChip(
                  t.regelWahl(m),
                  gewaehlt: _regeln['mitte'] == m,
                  onChanged: (_) => _setzen('mitte', m),
                ),
            ],
          ),
        ],
        Abschnitt(t.regelnVersteckort),
        RadioGroup<String>(
          groupValue: _regeln['versteckort']! as String,
          onChanged: (v) => _setzen('versteckort', v),
          child: ZeilenGruppe(
            zeilen: [
              for (final (wert, name, hilfe) in [
                ('draussen', t.versteckortDraussen, t.versteckortDraussenHilfe),
                (
                  'oeffentlich',
                  t.versteckortOeffentlich,
                  t.versteckortOeffentlichHilfe,
                ),
                ('ueberall', t.versteckortUeberall, t.versteckortUeberallHilfe),
              ])
                RadioListTile(
                  value: wert,
                  title: Text(name),
                  subtitle: Text(hilfe),
                ),
            ],
          ),
        ),
        Abschnitt(regelName(t, 'rundenstart')),
        RadioGroup<String>(
          groupValue: _regeln.mitAnfahrt ? 'absetzen' : 'sofort',
          onChanged: (v) => _setzen('rundenstart', v),
          child: ZeilenGruppe(
            zeilen: [
              for (final (wert, hilfe) in [
                ('sofort', t.rundenstartSofortHilfe),
                ('absetzen', t.rundenstartAbsetzenHilfe),
              ])
                RadioListTile(
                  value: wert,
                  title: Text(t.regelWahl(wert)),
                  subtitle: Text(hilfe),
                ),
            ],
          ),
        ),
        if (_regeln.mitAnfahrt && _regeln['dauer_tage'] != null) ...[
          const SizedBox(height: Abstand.s),
          Text(t.rundenstartTage),
        ],
        Abschnitt(t.regelnAblauf),
        ZeilenGruppe(
          zeilen: [
            zeile(
              'versteckzeit_min',
              () => _stufen('versteckzeit_min', [
                for (final m in const [
                  ...[5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 300, 360],
                ])
                  if (m <= _regeln.versteckzeitHoechstens) m,
              ], (w) => minutenText(t, w)),
            ),
            minuten('verlaengerung_min', const [
              0,
              5,
              10,
            ], hilfe: t.regelVerlaengerungHilfe),
            zeile('verkehrsmittel', _verkehrsmittel),
            zeile(
              'durchgaenge',
              () => _stufen('durchgaenge', [
                for (var i = 1; i <= 10; i++) i,
              ], t.regelDurchgaenge),
            ),
          ],
        ),
        Abschnitt(t.regelnFragen),
        ZeilenGruppe(
          zeilen: [
            minuten('antwortzeit_min', const [1, 2, 3, 5, 10, 15, 20, 30, 60]),
            minuten('foto_antwort_min', const [
              ...[2, 5, 10, 15, 20, 30, 45, 60, 90, 120],
            ]),
            zeile(
              'handkarten',
              () => _stufen('handkarten', [
                for (var i = 1; i <= 12; i++) i,
              ], (w) => '$w'),
            ),
            SchalterZeile(
              regelName(t, 'endphase_fuer_sucher'),
              untertitel: t.regelEndphaseHilfe,
              an: _regeln['endphase_fuer_sucher']! as bool,
              onChanged: (an) => _setzen('endphase_fuer_sucher', an),
            ),
            zeile('nachtruhe', _nachtruhe),
          ],
        ),
      ],
    );
  }

  Future<void> _stufen(
    String name,
    List<int> stufen,
    String Function(int wert) text, {
    String? hilfe,
  }) => zeigeBlatt<void>(
    context,
    titel: regelName(Texte.of(context), name),
    inhalt: (context) => StatefulBuilder(
      builder: (context, neu) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hilfe != null) ...[Text(hilfe), const SizedBox(height: 16)],
          StufenRegler(
            name: regelName(Texte.of(context), name),
            wert: _regeln.zahl(name),
            stufen: stufen,
            text: text,
            onChanged: (w) {
              _setzen(name, w);
              neu(() {});
            },
          ),
          Knopf(
            Texte.of(context).fertig,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    ),
  );

  Future<void> _verkehrsmittel() => zeigeBlatt<void>(
    context,
    titel: regelName(Texte.of(context), 'verkehrsmittel'),
    inhalt: (context) => StatefulBuilder(
      builder: (context, neu) {
        final t = Texte.of(context);
        final jetzt = _regeln.verkehrsmittel.toSet();
        void setzen(Set<String> auswahl) {
          _setzen('verkehrsmittel', [
            for (final v in verkehrsmittelAlle)
              if (auswahl.contains(v)) v,
          ]);
          neu(() {});
        }

        final ticket =
            jetzt.length == deutschlandticket.length &&
            jetzt.containsAll(deutschlandticket);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.regelVerkehrHilfe),
            const SizedBox(height: Abstand.m),
            Wrap(
              spacing: Abstand.s,
              children: [
                WahlChip(
                  t.regelDeutschlandticket,
                  gewaehlt: ticket,
                  onChanged: (_) => setzen(deutschlandticket),
                ),
                WahlChip(
                  t.regelNurZuFuss,
                  gewaehlt: jetzt.isEmpty,
                  onChanged: (_) => setzen({}),
                ),
              ],
            ),
            const SizedBox(height: Abstand.m),
            ZeilenGruppe(
              zeilen: [
                for (final v in verkehrsmittelAlle)
                  SchalterZeile(
                    t.verkehrsmittel(v),
                    an: jetzt.contains(v),
                    onChanged: (an) =>
                        setzen(an ? {...jetzt, v} : ({...jetzt}..remove(v))),
                  ),
              ],
            ),
            const SizedBox(height: Abstand.l),
            Knopf(t.fertig, onPressed: () => Navigator.pop(context)),
          ],
        );
      },
    ),
  );

  Future<void> _nachtruhe() => zeigeBlatt<void>(
    context,
    titel: regelName(Texte.of(context), 'nachtruhe'),
    inhalt: (context) => StatefulBuilder(
      builder: (context, neu) {
        final t = Texte.of(context);
        final ruhe = _regeln.nachtruhe;
        void setzen((String, String)? zeit) {
          _setzen(
            'nachtruhe',
            zeit == null
                ? null
                : {'beginn': '${zeit.$1}:00', 'ende': '${zeit.$2}:00'},
          );
          neu(() {});
        }

        Future<void> stellen({required bool beginn}) async {
          final [h, m] = (beginn ? ruhe!.$1 : ruhe!.$2).split(':');
          final neueZeit = await showTimePicker(
            context: context,
            helpText: beginn ? t.regelNachtruheVon : t.regelNachtruheBis,
            initialTime: TimeOfDay(hour: int.parse(h), minute: int.parse(m)),
          );
          if (neueZeit == null) return;
          String zwei(int n) => '$n'.padLeft(2, '0');
          final text = '${zwei(neueZeit.hour)}:${zwei(neueZeit.minute)}';
          // The same time twice would be no rest or a whole day
          if (text == (beginn ? ruhe.$2 : ruhe.$1)) return;
          setzen(beginn ? (text, ruhe.$2) : (ruhe.$1, text));
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.regelNachtruheHilfe),
            const SizedBox(height: Abstand.m),
            ZeilenGruppe(
              zeilen: [
                SchalterZeile(
                  regelName(t, 'nachtruhe'),
                  an: ruhe != null,
                  onChanged: (an) => setzen(an ? ('22:00', '08:00') : null),
                ),
                if (ruhe != null) ...[
                  Zeile(
                    t.regelNachtruheVon,
                    wert: t.uhrzeit(uhrzeitText(ruhe.$1)),
                    onTap: () => stellen(beginn: true),
                  ),
                  Zeile(
                    t.regelNachtruheBis,
                    wert: t.uhrzeit(uhrzeitText(ruhe.$2)),
                    onTap: () => stellen(beginn: false),
                  ),
                ],
              ],
            ),
            const SizedBox(height: Abstand.l),
            Knopf(t.fertig, onPressed: () => Navigator.pop(context)),
          ],
        );
      },
    ),
  );
}
