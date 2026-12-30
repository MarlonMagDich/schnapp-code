import 'dart:async';

import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/auge.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';

enum ZustandArt { laden, leer, offline, fehler }

/// Loading, empty, offline, error: eye, words and always a way out ([onWeg]).
/// Fills the space it gets and scrolls when the text is large.
class Zustand extends StatefulWidget {
  /// [onWeg] cancels or goes back; the button appears when loading takes long.
  const new laden({
    required this.onWeg,
    this.titel,
    this.text,
    this.weg,
    super.key,
  }) : art = ZustandArt.laden;

  /// Nothing there yet: [titel], [text] and [weg] say what to do about it.
  const new leer({
    required String this.titel,
    required String this.text,
    required String this.weg,
    required this.onWeg,
    super.key,
  }) : art = ZustandArt.leer;

  /// [onWeg] tries again.
  const new offline({
    required this.onWeg,
    this.titel,
    this.text,
    this.weg,
    super.key,
  }) : art = ZustandArt.offline;

  /// [onWeg] tries again. Never put technical messages into [text].
  const new fehler({
    required this.onWeg,
    this.titel,
    this.text,
    this.weg,
    super.key,
  }) : art = ZustandArt.fehler;

  final ZustandArt art;
  final String? titel;
  final String? text;
  final String? weg;
  final VoidCallback onWeg;

  @override
  State<Zustand> createState() => _ZustandState();
}

class _ZustandState extends State<Zustand> {
  Timer? _uhr;
  bool _lang = false;

  @override
  void initState() {
    super.initState();
    _stellen();
  }

  @override
  void didUpdateWidget(Zustand alt) {
    super.didUpdateWidget(alt);
    if (alt.art != widget.art) _stellen();
  }

  void _stellen() {
    _uhr?.cancel();
    _lang = false;
    if (widget.art != ZustandArt.laden) return;
    _uhr = Timer(Dauer.geduld, () => setState(() => _lang = true));
  }

  @override
  void dispose() {
    _uhr?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final thema = Theme.of(context).textTheme;
    final (auge, titel, text, weg) = switch (widget.art) {
      ZustandArt.laden => (
        AugenArt.suchen,
        t.zustandLaden,
        _lang ? t.zustandLadenLang : null,
        t.abbrechen,
      ),
      ZustandArt.leer => (AugenArt.schlafen, '', null, ''),
      ZustandArt.offline => (
        AugenArt.schlafen,
        t.zustandOffline,
        t.zustandOfflineText,
        t.nochmal,
      ),
      ZustandArt.fehler => (
        AugenArt.erschrocken,
        t.zustandFehler,
        t.zustandFehlerText,
        t.nochmal,
      ),
    };
    final untertext = widget.text ?? text;
    return LayoutBuilder(
      builder: (context, platz) => SingleChildScrollView(
        padding: const EdgeInsets.all(Abstand.xl),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: platz.hasBoundedHeight
                ? (platz.maxHeight - 2 * Abstand.xl).clamp(0, double.infinity)
                : 0,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                children: [
                  Auge(art: auge, groesse: 112),
                  if (widget.art == ZustandArt.offline)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Farben.of(context).tafel,
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(Abstand.s),
                          child: Icon(
                            Icons.wifi_off,
                            size: 20,
                            color: Farben.of(context).aufTafel,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: Abstand.xl),
              // Read out when the state changes
              Semantics(
                liveRegion: true,
                child: Column(
                  children: [
                    Text(
                      widget.titel ?? titel,
                      textAlign: TextAlign.center,
                      style: thema.titleLarge,
                    ),
                    if (untertext != null) ...[
                      const SizedBox(height: Abstand.s),
                      Text(
                        untertext,
                        textAlign: TextAlign.center,
                        style: thema.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.art != ZustandArt.laden || _lang) ...[
                const SizedBox(height: Abstand.xl),
                Knopf(
                  widget.weg ?? weg,
                  art: widget.art == ZustandArt.laden
                      ? KnopfArt.neben
                      : KnopfArt.haupt,
                  onPressed: widget.onWeg,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
