import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';

/// Belongs on top of every page of a game: connection, waiting and refused actions.
class SpielVerbindung extends ConsumerWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(liveProvider(spiel));
    final wartend = ref.watch(nachzueglerProvider(spiel)).value ?? const [];
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) => VerbindungsAnzeige(
        stand: stand,
        nachzuegler: wartend,
        gelesen: (id) => unawaited(live.gelesen(id)),
      ),
    );
  }
}

/// Nothing at all while everything works.
class VerbindungsAnzeige extends StatelessWidget {
  const new({
    required this.stand,
    required this.nachzuegler,
    required this.gelesen,
    super.key,
  });

  static const _hoechstens = 3;

  final LiveStand stand;
  final List<Wartend> nachzuegler;

  /// The person has read why an action was refused.
  final void Function(String id) gelesen;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final offline = stand.netz == Netz.offline;
    final offen = [
      // Messages show in the chat itself what became of them
      for (final a in nachzuegler)
        if (a.was != Speicher.chat)
          // With network an action is gone at once; only one that is stuck is worth a line
          if (a.abgelehnt == null && (offline || a.versuche > 0)) a,
    ];
    final teile = [
      if (stand.netz == Netz.beendet)
        _Hinweis(
          icon: stand.ende == FehlerCode.appVeraltet
              ? Icons.system_update
              : Icons.link_off,
          titel: stand.ende == FehlerCode.appVeraltet
              ? t.liveVeraltet
              : t.liveBeendet,
          text: stand.ende == FehlerCode.appVeraltet
              ? t.liveVeraltetText
              : stand.meldung,
        )
      else if (offline)
        _Hinweis(
          icon: Icons.wifi_off,
          titel: t.zustandOffline,
          text: t.liveOfflineText,
        ),
      for (final a in offen.take(_hoechstens))
        _Hinweis(
          icon: Icons.schedule,
          titel: t.aktionName(a.was),
          text: t.liveNachgereicht,
        ),
      if (offen.length > _hoechstens)
        _Hinweis(
          icon: Icons.more_horiz,
          titel: t.liveWeitere(offen.length - _hoechstens),
        ),
      for (final a in nachzuegler)
        if (a.abgelehnt case final String grund when a.was != Speicher.chat)
          _Hinweis(
            key: ValueKey(a.id),
            icon: Icons.error_outline,
            titel: t.liveAbgelehnt(t.aktionName(a.was)),
            text: grund,
            verstanden: () => gelesen(a.id),
          ),
    ];
    if (teile.isEmpty) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Material(
        color: Farben.of(context).flaeche2,
        borderRadius: rund(Rundung.flaeche),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Abstand.l,
            vertical: Abstand.s,
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: teile),
        ),
      ),
    );
  }
}

class _Hinweis extends StatelessWidget {
  const new({
    required this.icon,
    required this.titel,
    this.text,
    this.verstanden,
    super.key,
  });

  final IconData icon;
  final String titel;
  final String? text;
  final VoidCallback? verstanden;

  @override
  Widget build(BuildContext context) {
    final schrift = Theme.of(context).textTheme;
    final farben = Farben.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Abstand.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: farben.tinte),
              const SizedBox(width: Abstand.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titel, style: schrift.titleSmall),
                    if (text case final String zeile)
                      Text(
                        zeile,
                        style: schrift.bodyMedium?.copyWith(
                          color: farben.gedaempft,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (verstanden != null) ...[
            const SizedBox(height: Abstand.s),
            Knopf(
              Texte.of(context).verstanden,
              art: KnopfArt.neben,
              onPressed: verstanden,
            ),
          ],
        ],
      ),
    );
  }
}
