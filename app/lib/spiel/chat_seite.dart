import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:schnapp/gestaltung/bausteine/auswahl.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/melden.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/teams.dart';

/// Team chat and common chat (S-120 to S-123). Which one is written to always stands above the field, and each
/// keeps its own draft: nothing meant for the team ends up with everybody.
class ChatSeite extends ConsumerStatefulWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  ConsumerState<ChatSeite> createState() => _ChatSeiteState();
}

class _ChatSeiteState extends ConsumerState<ChatSeite> {
  final _entwurf = {
    true: TextEditingController(),
    false: TextEditingController(),
  };

  /// Null until something is known: then the chat with news, else the one of the team.
  bool? _team;

  @override
  void dispose() {
    for (final e in _entwurf.values) {
      e.dispose();
    }
    super.dispose();
  }

  void _senden(LiveVerbindung live, {required bool anTeam}) {
    final feld = _entwurf[anTeam]!;
    final text = feld.text.trim();
    if (text.isEmpty) return;
    feld.clear();
    unawaited(
      live.tun(
        AktionArt.chatSenden,
        daten: {'an': anTeam ? 'team' : 'alle', 'text': text},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final live = ref.watch(liveProvider(widget.spiel));
    final chat = ref.watch(chatProvider(widget.spiel)).value;
    final daten = ref.watch(spielDatenProvider(widget.spiel)).value;
    final offen = EigeneOffene.aus(
      ref.watch(nachzueglerProvider(widget.spiel)).value ?? const [],
    );
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) {
        final sicht = stand.sicht;
        if (sicht == null || chat == null) {
          return Scaffold(
            appBar: AppBar(title: Text(t.chatTitel)),
            body: Zustand.laden(onWeg: () => context.pop()),
          );
        }
        final meinTeam = eigenesTeam(stand);
        final blockiert = daten?.blockiert ?? const <String>{};
        final neu = ungelesen(chat, meinTeam, blockiert);
        final team =
            meinTeam != null && (_team ??= neu.team > 0 || neu.alle == 0);
        final hier = team ? meinTeam : null;
        final liste = [
          for (final n in chat)
            if (n.team == hier) n,
        ];
        if (liste.any((n) => !n.gelesen) &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.paused) {
          scheduleMicrotask(() => live.chatGelesen(hier));
        }
        final da = {for (final n in liste) n.id};
        final unterwegs = [
          for (final o in offen)
            if (o.anTeam == team && !da.contains(o.id)) o,
        ];
        final eng =
            MediaQuery.viewInsetsOf(context).bottom > 0 &&
            grosseSchrift(context);
        return Scaffold(
          appBar: AppBar(title: Text(t.chatTitel)),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!eng)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Abstand.seite,
                      Abstand.s,
                      Abstand.seite,
                      Abstand.s,
                    ),
                    child: meinTeam == null
                        ? Text(t.chatOhneTeam)
                        : Umschalter<bool>(
                            werte: {
                              true: t.chatTeam(neu.team),
                              false: t.chatAlle(neu.alle),
                            },
                            wert: team,
                            onChanged: (team) => setState(() => _team = team),
                          ),
                  ),
                Expanded(
                  child: liste.isEmpty && unterwegs.isEmpty
                      ? _Leer(team ? t.chatLeerTeam : t.chatLeerAlle)
                      : _Verlauf(
                          key: ValueKey(team),
                          liste: liste,
                          unterwegs: unterwegs,
                          stand: stand,
                          daten: daten,
                          mitTeam: !team,
                          spiel: widget.spiel,
                          verwerfen: (id) => unawaited(live.gelesen(id)),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Abstand.seite,
                  ),
                  child: SpielVerbindung(widget.spiel),
                ),
                _Schreibfeld(
                  key: ValueKey('feld $team'),
                  name: team ? t.chatAnTeam : t.chatAnAlle,
                  steuerung: _entwurf[team]!,
                  senden: () => _senden(live, anTeam: team),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Leer extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(Abstand.xl),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Schrift.text.copyWith(color: Farben.of(context).gedaempft),
      ),
    ),
  );
}

/// The newest message at the bottom; the list opens there.
class _Verlauf extends StatelessWidget {
  const new({
    required this.liste,
    required this.unterwegs,
    required this.stand,
    required this.daten,
    required this.mitTeam,
    required this.verwerfen,
    required this.spiel,
    super.key,
  });

  final String spiel;
  final List<Nachricht> liste;
  final List<EigeneOffene> unterwegs;
  final LiveStand stand;
  final SpielDaten? daten;

  /// In the common chat every name comes with the mark of its team.
  final bool mitTeam;
  final void Function(String id) verwerfen;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final teams = {
      for (final team in teamsAus(stand.sicht!))
        for (final s in team.spieler) s.id: team.zeichen,
    };
    final anzahl = liste.length + unterwegs.length;
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(
        horizontal: Abstand.seite,
        vertical: Abstand.s,
      ),
      itemCount: anzahl,
      itemBuilder: (context, i) {
        final stelle = anzahl - 1 - i;
        if (stelle >= liste.length) {
          final o = unterwegs[stelle - liste.length];
          return _Blase(
            text: o.text,
            eigene: true,
            unten: o.abgelehnt == null
                ? stand.netz == Netz.verbunden
                      ? t.chatUnterwegs
                      : t.chatWartet
                : t.chatNichtGesendet(o.abgelehnt!),
            fehler: o.abgelehnt != null,
            verwerfen: o.abgelehnt == null ? null : () => verwerfen(o.id),
          );
        }
        final n = liste[stelle];
        final eigene = n.spieler == stand.konto;
        final zeit = DateTime.parse(n.zeit).toLocal();
        final davor = stelle == 0
            ? null
            : DateTime.parse(liste[stelle - 1].zeit).toLocal();
        final neuerTag = davor == null || !DateUtils.isSameDay(davor, zeit);
        final gesperrt = daten?.blockiert.contains(n.spieler) ?? false;
        final name = daten?.spieler[n.spieler]?.name ?? t.spielerUnbekannt;
        final blase = _Blase(
          mehr: eigene
              ? null
              : () => unawaited(
                  zeigeBlatt<void>(
                    context,
                    titel: name,
                    inhalt: (_) => PersonKnoepfe((
                      spiel: spiel,
                      id: n.spieler,
                      name: name,
                    ), nachricht: n.id),
                  ),
                ),
          text: gesperrt ? t.chatBlockiert : n.inhalt ?? t.chatEntfernt,
          leise: gesperrt || n.inhalt == null,
          eigene: eigene,
          name: eigene ? null : name,
          team: mitTeam && !eigene ? teams[n.spieler] : null,
          unten: DateFormat.Hm('de').format(zeit),
        );
        if (!neuerTag) return blase;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Abstand.s),
              child: Text(
                DateFormat('EEEE, d. MMMM', 'de').format(zeit),
                textAlign: TextAlign.center,
                style: Schrift.klein.copyWith(
                  color: Farben.of(context).gedaempft,
                ),
              ),
            ),
            blase,
          ],
        );
      },
    );
  }
}

/// One message. Links stay plain text: nobody ends up on a strange page by a tap (S-121).
class _Blase extends StatelessWidget {
  const new({
    required this.text,
    required this.eigene,
    required this.unten,
    this.name,
    this.team,
    this.leise = false,
    this.fehler = false,
    this.verwerfen,
    this.mehr,
  });

  final String text;
  final bool eigene;
  final String unten;
  final String? name;
  final Team? team;
  final bool leise;
  final bool fehler;
  final VoidCallback? verwerfen;

  /// Reporting and blocking, for messages of others.
  final VoidCallback? mehr;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    final auf = eigene ? farben.aufAkzent : farben.tinte;
    final klein = Schrift.klein.copyWith(
      color: eigene ? farben.aufAkzent : farben.gedaempft,
    );
    return Align(
      alignment: eigene ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(
          top: Abstand.xs,
          bottom: Abstand.xs,
          left: eigene ? Abstand.xl : 0,
          right: eigene ? 0 : Abstand.xl,
        ),
        child: MergeSemantics(
          child: Material(
            color: eigene ? farben.akzent : farben.flaeche2,
            borderRadius: rund(Rundung.flaeche),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: mehr,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Abstand.m,
                  vertical: Abstand.s,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (eigene)
                      Semantics(label: t.spielerDu)
                    else if (name != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (team != null) ...[
                            TeamMarke(team!, groesse: 20),
                            const SizedBox(width: Abstand.xs),
                          ],
                          Flexible(
                            child: Text(
                              name!,
                              style: Schrift.klein.copyWith(
                                color: farben.tinte,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    Text(
                      text,
                      style: Schrift.text.copyWith(
                        color: auf,
                        fontStyle: leise ? FontStyle.italic : null,
                      ),
                    ),
                    const SizedBox(height: Abstand.xs),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (fehler) ...[
                          Icon(Icons.error_outline, size: 16, color: auf),
                          const SizedBox(width: Abstand.xs),
                        ],
                        Flexible(child: Text(unten, style: klein)),
                        if (mehr != null) ...[
                          const SizedBox(width: Abstand.s),
                          Icon(
                            Icons.more_horiz,
                            size: 16,
                            color: farben.gedaempft,
                            semanticLabel: t.chatMehr,
                          ),
                        ],
                      ],
                    ),
                    if (verwerfen != null)
                      Knopf(
                        t.chatVerwerfen,
                        art: KnopfArt.neben,
                        onPressed: verwerfen,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Schreibfeld extends StatelessWidget {
  const new({
    required this.name,
    required this.steuerung,
    required this.senden,
    super.key,
  });

  final String name;
  final TextEditingController steuerung;
  final VoidCallback senden;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final farben = Farben.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Abstand.seite,
        Abstand.s,
        Abstand.s,
        Abstand.s,
      ),
      child: ValueListenableBuilder(
        valueListenable: steuerung,
        builder: (context, wert, _) {
          final rest = chatLaenge - wert.text.characters.length;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Text(
                  rest <= 100 ? '$name · ${t.chatRest(max(0, rest))}' : name,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Semantics(
                      label: name,
                      child: TextField(
                        controller: steuerung,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(chatLaenge),
                        ],
                        style: Schrift.text,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: t.chatSenden,
                    color: farben.akzent,
                    onPressed: wert.text.trim().isEmpty ? null : senden,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
