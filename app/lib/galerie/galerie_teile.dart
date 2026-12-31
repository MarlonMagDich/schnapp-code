import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zeittafel.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/fluch_teile.dart';
import 'package:schnapp/spiel/grosse_momente.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/karten_bild.dart';

/// A big moment to try out, with played teams.
class Probe {
  const new(this.name, this.signal, this.titel, this.text, this._bau);

  final String name;
  final Signal signal;

  /// Words that have to stand in the middle of it.
  final String titel;
  final String text;
  final Auftritt Function(Texte t, VoidCallback beiBeginn) _bau;

  Auftritt auftritt(VoidCallback beiBeginn) =>
      _bau(lookupTexte(const Locale('de')), beiBeginn);

  Widget bauen(BuildContext context, Animation<double> lauf) =>
      auftritt(() {}).bau(context, lauf);
}

Platz _platz(int platz, Team zeichen, String name, num gesamt) => (
  team: (id: name, name: name, zeichen: zeichen),
  platz: platz,
  zeit: null,
  verstecken: null,
  suchen: null,
  gesamt: gesamt,
);

final proben = [
  Probe(
    'Gefunden',
    Signal.gefunden,
    'Schnapp!',
    'Team Füchse hat euch gefunden.',
    (t, beiBeginn) => schnappAuftritt(
      t,
      text: t.schnappEuch('Füchse'),
      finder: Team.rot,
      beiBeginn: beiBeginn,
    ),
  ),
  Probe(
    'Fluch',
    Signal.fluch,
    'Ein Fluch!',
    'Treppenfluch',
    (t, beiBeginn) =>
        fluchAuftritt(t, const Karte('treppenfluch-1'), beiBeginn: beiBeginn),
  ),
  Probe(
    'Endphase',
    Signal.endphase,
    'Sie sind da!',
    'Sucher sind in eurer Zone. Bleibt, wo ihr seid.',
    (t, beiBeginn) =>
        endphaseAuftritt(t, versteckt: true, beiBeginn: beiBeginn),
  ),
  Probe(
    'Siegerehrung',
    Signal.sieg,
    'Team Die schnellen Dachse gewinnt!',
    'Füchse',
    (t, beiBeginn) => ehrungAuftritt(
      t,
      titel: t.ehrungSieger('Die schnellen Dachse'),
      punkte: true,
      beiBeginn: beiBeginn,
      plaetze: [
        _platz(1, Team.blau, 'Die schnellen Dachse', 83.5),
        _platz(2, Team.rot, 'Füchse', 75),
        _platz(3, Team.gruen, 'Igel', 54),
      ],
    ),
  ),
];

String signalName(Signal s) => switch (s) {
  Signal.tippen => 'Antippen',
  Signal.karte => 'Karte',
  Signal.hinweis => 'Hinweis',
  Signal.countdown => 'Countdown',
  Signal.fehler => 'Fehler',
  Signal.frage => 'Neue Frage',
  Signal.antwort => 'Antwort ist da',
  Signal.fluch => 'Fluch',
  Signal.zeitKnapp => 'Zeit läuft ab',
  Signal.rundenstart => 'Runde beginnt',
  Signal.zoneVerlassen => 'Zone verlassen',
  Signal.endphase => 'Endphase',
  Signal.gefunden => 'Gefunden',
  Signal.sieg => 'Sieg',
  Signal.notfall => 'Notfall',
};

class Abschnitt extends StatelessWidget {
  const new(this.titel, {super.key});

  final String titel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Abstand.xxl, bottom: Abstand.m),
    child: Semantics(
      header: true,
      child: Text(titel, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

class GalerieTeile extends StatefulWidget {
  const new({super.key});

  @override
  State<GalerieTeile> createState() => _GalerieTeileState();
}

class _GalerieTeileState extends State<GalerieTeile> {
  int _dauer = 0;
  int _radius = 1;
  int _reiter = 1;
  double _zone = 500;
  bool _chip = true;
  int _punkte = 120;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    const luecke = SizedBox(height: Abstand.s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Abschnitt('Knöpfe'),
        Knopf('Hier verstecken', icon: Icons.place, onPressed: () {}),
        luecke,
        Knopf('Später', art: KnopfArt.neben, onPressed: () {}),
        luecke,
        Knopf(
          'Spiel verlassen',
          art: KnopfArt.gefahr,
          icon: Icons.logout,
          onPressed: () => frageNach(
            context,
            titel: 'Spiel verlassen?',
            text: 'Dein Team spielt ohne dich weiter.',
            ja: 'Verlassen',
            gefahr: true,
          ),
        ),
        luecke,
        const Knopf('Geht gerade nicht', onPressed: null),
        luecke,
        Knopf(
          'Blatt öffnen',
          art: KnopfArt.neben,
          onPressed: () => zeigeBlatt<void>(
            context,
            titel: 'Radar',
            inhalt: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Ist das Versteck im Umkreis von 500 Metern?'),
                const SizedBox(height: Abstand.l),
                Knopf('Fragen', onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
        ),
        const Abschnitt('Auswahl'),
        Umschalter(
          werte: const {0: 'Stunden', 1: 'Ein Tag', 2: 'Mehrere Tage'},
          wert: _dauer,
          onChanged: (w) => setState(() => _dauer = w),
        ),
        luecke,
        SymbolWahl(
          werte: const {
            0: ('Ort', Icons.place_outlined),
            1: ('Umkreis', Icons.adjust),
            2: ('Zeichnen', Icons.pentagon_outlined),
          },
          wert: _dauer,
          onChanged: (w) => setState(() => _dauer = w),
        ),
        luecke,
        Wrap(
          spacing: Abstand.s,
          runSpacing: Abstand.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            KartenKnopf(Icons.undo, 'Rückgängig', onPressed: () {}),
            const KartenKnopf(Icons.delete_outline, 'Löschen', onPressed: null),
            const KartenHinweis('Beispiel: Verschieb den Kreis'),
            const KartenHinweis('© OpenStreetMap', klein: true),
          ],
        ),
        luecke,
        for (final (i, text) in ['500 Meter', '1 Kilometer'].indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Abstand.s),
            child: Flaeche(
              gewaehlt: _radius == i,
              onTap: () => setState(() => _radius = i),
              child: Text(text, style: Schrift.zeile),
            ),
          ),
        Wrap(
          spacing: Abstand.s,
          runSpacing: Abstand.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            WahlChip(
              'Bus und Bahn',
              gewaehlt: _chip,
              onChanged: (an) => setState(() => _chip = an),
            ),
            WahlChip(
              'Fähre',
              gewaehlt: !_chip,
              onChanged: (an) => setState(() => _chip = !an),
            ),
            const Plakette('1× pro Runde'),
            const Plakette('Geändert', betont: true, icon: Icons.edit),
          ],
        ),
        const Abschnitt('Listen'),
        ZeilenGruppe(
          zeilen: [
            Zeile(
              'Radar',
              untertitel: 'Ist das Versteck im Umkreis?',
              vorne: SymbolKachel(Icons.radar, farbe: farben.teams[0]),
              onTap: () {},
            ),
            Zeile(
              'Foto',
              untertitel: 'Zeig uns, was du siehst',
              vorne: SymbolKachel(
                Icons.photo_camera_outlined,
                farbe: farben.teams[4],
              ),
              onTap: () {},
            ),
            Zeile('Suchradius', wert: '500 Meter', onTap: () {}),
          ],
        ),
        const Abschnitt('Eingaben'),
        const Eingabe(name: 'Dein Name', hinweis: 'Den sehen alle Mitspieler.'),
        const SizedBox(height: Abstand.l),
        const Eingabe(name: 'Spielcode', fehler: 'Diesen Code gibt es nicht.'),
        const SizedBox(height: Abstand.l),
        Regler(
          name: 'Größe der Zone',
          wert: _zone,
          von: 100,
          bis: 1000,
          stufen: 18,
          text: (w) => '${w.round()} Meter',
          onChanged: (w) => setState(() => _zone = w),
        ),
        const Abschnitt('Zeit'),
        const Align(
          alignment: Alignment.centerLeft,
          child: Zeittafel(Duration(hours: 1, minutes: 24, seconds: 9)),
        ),
        luecke,
        const Align(
          alignment: Alignment.centerLeft,
          child: Zeittafel(Duration(seconds: 42), hoehe: 56, knapp: true),
        ),
        const Abschnitt('Teams'),
        for (final (team, name) in [
          (Team.rot, 'Die Füchse'),
          (Team.blau, 'Seeteufel'),
          (Team.gruen, 'Waldgeister'),
          (Team.gelb, 'Blitzer'),
          (Team.lila, 'Nachtfalter'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: Abstand.s),
            child: Row(
              children: [
                TeamMarke(team, spieler: name, groesse: 40),
                const SizedBox(width: Abstand.m),
                Expanded(child: TeamName(team, name)),
              ],
            ),
          ),
        const Abschnitt('Punkte'),
        Row(
          children: [
            Expanded(
              child: Hochzaehlen(wert: _punkte, text: (w) => '$w Punkte'),
            ),
            IconButton(
              tooltip: 'Mehr Punkte',
              onPressed: () => setState(() => _punkte += 80),
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
        const Abschnitt('Reiter'),
        Reiterleiste(
          offen: _reiter,
          onChanged: (i) => setState(() => _reiter = i),
          reiter: const [
            Reiter('Karte', Icons.map_outlined, Icons.map),
            Reiter('Fragen', Icons.help_outline, Icons.help),
            Reiter('Chat', Icons.chat_bubble_outline, Icons.chat, neu: 3),
            Reiter('Team', Icons.group_outlined, Icons.group),
          ],
        ),
      ],
    );
  }
}

class GalerieAugen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Abschnitt('Das Auge'),
      Wrap(
        spacing: Abstand.l,
        runSpacing: Abstand.l,
        children: [
          for (final (art, name) in [
            (AugenArt.schauen, 'schaut'),
            (AugenArt.blinzeln, 'blinzelt'),
            (AugenArt.suchen, 'sucht'),
            (AugenArt.schlafen, 'schläft'),
            (AugenArt.erschrocken, 'erschrickt'),
          ])
            Column(
              children: [
                Auge(art: art),
                const SizedBox(height: Abstand.xs),
                Text(name, style: Schrift.klein),
              ],
            ),
        ],
      ),
    ],
  );
}

/// The whole deck: small for the hand, large to read, and the back.
class GalerieKarten extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Abschnitt('Karten'),
      Wrap(
        spacing: Abstand.s,
        runSpacing: Abstand.s,
        children: [
          for (final art in kartenArten.keys) KartenBild(Karte(art)),
          const SizedBox(
            width: KartenBild.breite,
            height: KartenBild.hoehe,
            child: KartenRuecken(),
          ),
        ],
      ),
      for (final art in kartenArten.keys) ...[
        const SizedBox(height: Abstand.s),
        KartenTafel(Karte(art), gewaehlt: art == 'veto' ? true : null),
      ],
    ],
  );
}

class GalerieZustaende extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Abschnitt('Zustände'),
      for (final zustand in [
        Zustand.laden(onWeg: () {}),
        Zustand.leer(
          titel: 'Noch keine Fragen',
          text: 'Stellt die erste, dann tauchen hier die Antworten auf.',
          weg: 'Frage stellen',
          onWeg: () {},
        ),
        Zustand.offline(onWeg: () {}),
        Zustand.fehler(onWeg: () {}),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: Abstand.m),
          child: Flaeche(polster: EdgeInsets.zero, child: zustand),
        ),
    ],
  );
}

/// Without network, waiting and refused actions, the end of the connection.
class GalerieVerbindung extends StatefulWidget {
  const new({super.key});

  @override
  State<GalerieVerbindung> createState() => _GalerieVerbindungState();
}

class _GalerieVerbindungState extends State<GalerieVerbindung> {
  final Set<String> _gelesen = {};

  Wartend _aktion(String was, {String? abgelehnt}) => Wartend(
    lfd: 0,
    spiel: '',
    id: was,
    was: was,
    zeitMs: 0,
    daten: '{}',
    versuche: 0,
    abgelehnt: abgelehnt,
  );

  @override
  Widget build(BuildContext context) {
    const offline = LiveStand(netz: Netz.offline);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Abschnitt('Verbindung'),
        for (final (stand, liste) in [
          (offline, <Wartend>[]),
          (
            offline,
            [
              for (final was in [
                'fund_melden',
                'pausieren',
                'antwort_senden',
                'fortsetzen',
                'verlassen',
              ])
                _aktion(was),
            ],
          ),
          (
            const LiveStand(netz: Netz.verbunden),
            [
              _aktion(
                'fund_melden',
                abgelehnt: 'Das Spiel steht gerade still.',
              ),
            ],
          ),
          (
            const LiveStand(netz: Netz.beendet, ende: FehlerCode.appVeraltet),
            <Wartend>[],
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: Abstand.l),
            child: VerbindungsAnzeige(
              stand: stand,
              nachzuegler: [
                for (final a in liste)
                  if (!_gelesen.contains(a.id)) a,
              ],
              gelesen: (id) => setState(() => _gelesen.add(id)),
            ),
          ),
      ],
    );
  }
}
