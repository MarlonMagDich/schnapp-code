import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// Longest message in characters, as in `chat.py`.
const chatLaenge = 500;

/// All messages of a game on this phone, oldest first.
final StreamProviderFamily<List<Nachricht>, String> chatProvider =
    StreamProvider.autoDispose.family<List<Nachricht>, String>(
      (ref, spiel) => ref.watch(liveProvider(spiel)).chat,
    );

/// The team of this phone; null: none, or nothing known yet.
String? eigenesTeam(LiveStand stand) {
  final ich = stand.sicht?.spieler[stand.konto];
  return ich is Map ? ich['team'] as String? : null;
}

/// Unread messages: in the own team chat and in the common one. Nobody has to hear from somebody they have blocked.
List<Nachricht> ungelesene(
  List<Nachricht> chat,
  String? meinTeam,
  Set<String> blockiert,
) => [
  for (final n in chat)
    if (!n.gelesen &&
        !blockiert.contains(n.spieler) &&
        (n.team == null || n.team == meinTeam))
      n,
];

({int team, int alle}) gezaehlt(List<Nachricht> neue) {
  final team = neue.where((n) => n.team != null).length;
  return (team: team, alle: neue.length - team);
}

({int team, int alle}) ungelesen(
  List<Nachricht> chat,
  String? meinTeam,
  Set<String> blockiert,
) => gezaehlt(ungelesene(chat, meinTeam, blockiert));

/// A message that is still on this phone: waiting for network, or refused.
class const EigeneOffene(
  final String id,
  final String text, {
  required final bool anTeam,
  required final String? abgelehnt,
}) {
  static List<EigeneOffene> aus(List<Wartend> nachzuegler) => [
    for (final a in nachzuegler)
      if (a.was == Speicher.chat)
        if (jsonDecode(a.daten) case {
          'an': final String an,
          'text': final String text,
        })
          EigeneOffene(
            a.id,
            text,
            anTeam: an == 'team',
            abgelehnt: a.abgelehnt,
          ),
  ];
}

/// Way into the chat for the bar of every page of a game, with the number of unread messages.
class ChatKnopf extends ConsumerWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final live = ref.watch(liveProvider(spiel));
    final chat = ref.watch(chatProvider(spiel)).value ?? const [];
    final blockiert =
        ref.watch(spielDatenProvider(spiel)).value?.blockiert ?? const {};
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) {
        final neu = ungelesen(chat, eigenesTeam(stand), blockiert);
        final zahl = neu.team + neu.alle;
        return IconButton(
          tooltip: t.chatKnopf(zahl),
          onPressed: () => context.push('/spiel/$spiel/chat'),
          icon: Badge(
            isLabelVisible: zahl > 0,
            backgroundColor: farben.gefahr,
            textColor: farben.aufTeam,
            textStyle: Schrift.winzig,
            label: ExcludeSemantics(
              child: Text(
                zahl > 99 ? '99+' : '$zahl',
                textScaler: TextScaler.noScaling,
              ),
            ),
            child: const Icon(Icons.chat_bubble_outline),
          ),
        );
      },
    );
  }
}
