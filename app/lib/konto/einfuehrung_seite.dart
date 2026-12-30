import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/anfang_seiten.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/l10n/texte.dart';

/// The game in five short pages. [nochmal]: opened from the settings.
class EinfuehrungSeite extends ConsumerStatefulWidget {
  const new({this.nochmal = false, super.key});

  final bool nochmal;

  @override
  ConsumerState<EinfuehrungSeite> createState() => _EinfuehrungSeiteState();
}

class _EinfuehrungSeiteState extends ConsumerState<EinfuehrungSeite> {
  int _nr = 0;

  void _fertig() => widget.nochmal
      ? Navigator.pop(context)
      : ref.read(kontoProvider.notifier).einfuehrungGesehen();

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final seiten = [
      (AugenArt.blinzeln, t.einfuehrung1Titel, t.einfuehrung1Text),
      (AugenArt.schauen, t.einfuehrung2Titel, t.einfuehrung2Text),
      (AugenArt.blinzeln, t.einfuehrung3Titel, t.einfuehrung3Text),
      (AugenArt.erschrocken, t.einfuehrung4Titel, t.einfuehrung4Text),
      (AugenArt.schlafen, t.einfuehrung5Titel, t.einfuehrung5Text),
    ];
    final letzte = _nr == seiten.length - 1;
    final (art, titel, text) = seiten[_nr];
    return PopScope(
      canPop: _nr == 0,
      onPopInvokedWithResult: (weg, _) {
        if (!weg) setState(() => _nr--);
      },
      child: Seite(
        mittig: true,
        aktionen: [
          TextButton(onPressed: _fertig, child: Text(t.ueberspringen)),
        ],
        kinder: [
          AnimatedSwitcher(
            duration: bewegungReduziert(context) ? Dauer.schnell : Dauer.normal,
            child: Semantics(
              key: ValueKey(_nr),
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: augenblick(
                  context,
                  titel: titel,
                  text: text,
                  art: art,
                ),
              ),
            ),
          ),
        ],
        unten: [
          Semantics(
            label: t.einfuehrungSeite(_nr + 1, seiten.length),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < seiten.length; i++)
                  AnimatedContainer(
                    duration: Dauer.schnell,
                    margin: const EdgeInsets.all(Abstand.xs),
                    width: i == _nr ? 24 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _nr ? farben.akzent : farben.gedaempft,
                      borderRadius: rund(Rundung.ziffer),
                    ),
                  ),
              ],
            ),
          ),
          Knopf(
            letzte && !widget.nochmal
                ? t.einfuehrungFertig
                : letzte
                ? t.schliessen
                : t.weiter,
            onPressed: letzte ? _fertig : () => setState(() => _nr++),
          ),
        ],
      ),
    );
  }
}
