import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/spiel/notfall.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Above every page while a game runs: whether this phone is located, and the emergency button. It lies outside
/// the pages, so no page, sheet, keyboard or dialog can cover it.
class SpielLeiste extends ConsumerStatefulWidget {
  const new(this.live, {required this.zumSpiel, super.key});

  final LiveVerbindung live;

  /// Opens the game, whatever page is there.
  final ValueChanged<String> zumSpiel;

  @override
  ConsumerState<SpielLeiste> createState() => _SpielLeisteState();
}

class _SpielLeisteState extends ConsumerState<SpielLeiste> {
  /// What the button has to say just now.
  String? _hinweis;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final (soll, fehlt) = ref.watch(
      ortungProvider.select((o) => (o.soll, o.fehlt)),
    );
    final wartend =
        ref.watch(nachzueglerProvider(widget.live.spiel)).value ?? const [];
    final unterwegs = wartend.any(
      (a) => a.was == Speicher.notfall && a.abgelehnt == null,
    );
    final test = ref.watch(imTestspielProvider);
    return ValueListenableBuilder(
      valueListenable: widget.live.stand,
      builder: (context, stand, _) {
        final notfall = notfallLaeuft(stand);
        final (icon, text) = switch (_hinweis) {
          final hinweis? => (Icons.touch_app, hinweis),
          _ when unterwegs && stand.netz != Netz.verbunden => (
            Icons.schedule,
            t.notfallWartet,
          ),
          _ when notfall => (Icons.sos, t.notfallLeiste),
          _ when test => (Icons.smart_toy_outlined, t.testLeiste(stand.takt)),
          _ when soll && fehlt => (Icons.location_off, t.leisteSpielFehlt),
          _ when soll => (Icons.my_location, t.leisteSpiel),
          _ => (null, t.leisteSpielLaeuft),
        };
        final (grund, auf) = notfall
            ? (farben.gefahr, farben.aufTeam)
            : soll && !fehlt
            ? (farben.akzent, farben.aufAkzent)
            : (farben.tafel, farben.aufTafel);
        final worte = Semantics(
          liveRegion: _hinweis != null || unterwegs || notfall,
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: auf),
                const SizedBox(width: Abstand.s),
              ],
              Expanded(
                child: Text(text, style: Schrift.klein.copyWith(color: auf)),
              ),
            ],
          ),
        );
        // Without network the start page knows no games: this is then the way back into it
        final links = _hinweis == null
            ? InkWell(
                onTap: () => widget.zumSpiel(widget.live.spiel),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: Mass.tippen),
                  child: worte,
                ),
              )
            : worte;
        final knopf = NotfallKnopf(
          hinweis: (h) {
            if (mounted) setState(() => _hinweis = h);
          },
          ausloesen: () => notfallAusloesen(ref, widget.live),
        );
        return Material(
          color: grund,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.only(
                left: Abstand.seite,
                right: Abstand.s,
              ),
              child: grosseSchrift(context)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        links,
                        Align(alignment: Alignment.centerRight, child: knopf),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(child: links),
                        const SizedBox(width: Abstand.s),
                        knopf,
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }
}
