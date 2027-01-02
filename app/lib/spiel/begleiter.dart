import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/buehne.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/mitteilung/buch.dart';
import 'package:schnapp/mitteilung/erinnerungen.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';
import 'package:schnapp/ortung/ortung.dart';
import 'package:schnapp/ortung/ortung_plan.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/fluch_teile.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/fund.dart';
import 'package:schnapp/spiel/grosse_momente.dart';
import 'package:schnapp/spiel/karten.dart';
import 'package:schnapp/spiel/notfall.dart';
import 'package:schnapp/spiel/siegerehrung.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Above every page: keeps the connection of the open game until its end, wherever the person is in the app.
/// Only so a new disclaimer is asked right after the game (FE-07), and the start reaches everybody.
class Spielbegleiter extends ConsumerWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spiel = ref.watch(offenesSpielProvider);
    final bereit = ref.watch(
      kontoProvider.select((k) => k.schritt == Schritt.bereit),
    );
    return Stack(
      children: [
        child,
        if (spiel != null && bereit) _Wache(spiel, key: ValueKey(spiel)),
      ],
    );
  }
}

class _Wache extends ConsumerStatefulWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  ConsumerState<_Wache> createState() => _WacheState();
}

class _WacheState extends ConsumerState<_Wache> {
  /// After this the start is over; a phone that comes back later only shows the game.
  static const _frisch = Duration(seconds: 30);

  late final LiveVerbindung _live;
  late final ProviderSubscription<LiveVerbindung> _abo;
  String? _phase;

  /// Centre and zone as last told by a signal; `null`: nothing seen of this game yet.
  ({Object? mitte, bool draussen, bool rand})? _zone;

  /// Round, open questions and number of answers as last told by a signal.
  ({Object? runde, Set<String> offen, int antworten})? _fragen;
  bool _verbunden = false;

  /// Round, curses and draws as last told by a signal, and whether the hiders were moving.
  ({Object? runde, Set<int> flueche, Set<int> ziehungen, bool umzug})? _karten;

  /// Phase, claims and finds as last told by a signal, and the round whose final phase had its moment.
  ({
    String phase,
    Object? runde,
    Set<String> funde,
    Set<String> gefunden,
    bool weg,
  })?
  _ende;
  Object? _endphaseGezeigt;

  /// Round and whether everybody was riding along, as last told by a signal.
  ({Object? runde, bool faehrt})? _fahrt;

  /// Calls for help of others as last told by a signal, and whether an emergency was running then.
  Set<String> _rufe = const {};
  bool _notfall = false;

  /// Unread messages as last told by a signal; null: nothing read from the phone yet.
  ({int team, int alle})? _ungelesen;

  /// The view told last, and the events that came with it.
  SpielSicht? _gelesen;
  List<Neues> _neues = const [];
  late final Ortung _ortung;
  late final SignalEinstellungen _signal;
  late final Erinnerungen _erinnerungen;
  late final Mitteilungen _mitteilungen;

  @override
  void initState() {
    super.initState();
    _ortung = ref.read(ortungProvider.notifier);
    _signal = ref.read(signalEinstellungProvider.notifier);
    _erinnerungen = ref.read(erinnerungenProvider);
    _mitteilungen = ref.read(mitteilungenProvider);
    _abo = ref.listenManual(liveProvider(widget.spiel), (_, _) {});
    _live = _abo.read();
    _live.stand.addListener(_neu);
    _phase = _live.stand.value.sicht?.phase;
    // Not while the page is being built
    scheduleMicrotask(() {
      if (mounted) _folgen(_live.stand.value);
    });
  }

  @override
  void dispose() {
    _live.stand.removeListener(_neu);
    _abo.close();
    final (ortung, signal) = (_ortung, _signal);
    _erinnerungen.beenden();
    // The game is over or somebody else signed in: from now on nobody is located
    scheduleMicrotask(() {
      if (!ortung.lebt) return;
      unawaited(ortung.beenden());
      signal.verstecken(an: false);
    });
    super.dispose();
  }

  /// Location and signals of the running round, wherever the person is in the app.
  void _folgen(LiveStand stand) {
    final t = Texte.of(context);
    // Before anything is located: a test game never asks for the real place
    ref.read(testspielProvider.notifier).folgen(widget.spiel, stand);
    unawaited(
      _ortung.folgen(
        _live,
        titel: t.spielMitteilungTitel,
        text: t.spielMitteilungText,
      ),
    );
    final sicht = stand.sicht;
    if (sicht == null) return;
    final alt = identical(sicht, _gelesen);
    _neues = alt ? const [] : stand.neues;
    if (!alt && stand.nachgeholt) _mitteilungen.nachholen();
    _gelesen = sicht;
    if (stand.netz != Netz.beendet) {
      ref.read(kontoProvider.notifier).imSpiel(an: spielLaeuft(stand));
    }
    final ich = sicht.spieler[stand.konto];
    final team = ich is Map ? ich['team'] : null;
    // The start is still heard on the way; silent from the hiding place on, at the latest when the search begins
    final platz = switch (sicht.phase) {
      'anfahrt' => false,
      'verstecken' => sicht.runde?['mitte'] != null,
      _ => true,
    };
    final gefunden = sicht.phase == 'gefunden';
    _signal.verstecken(
      an: !gefunden && platz && team != null && team == sicht.runde?['team'],
    );
    _erinnerungen.folgen(widget.spiel, stand);
    _notfallMelden(sicht, stand.konto);
    _fahrtMelden(sicht, stand.konto);
    _zoneMelden(sicht);
    _fragenMelden(sicht, stand.konto);
    _kartenMelden(sicht, stand.konto);
    _endeMelden(sicht, stand.konto);
    // Photos taken in a dead zone leave as soon as there is network
    final verbunden = stand.netz == Netz.verbunden;
    if (verbunden && !_verbunden) {
      unawaited(ref.read(fotoAusgangProvider.notifier).jetztVersuchen());
    }
    _verbunden = verbunden;
  }

  Ereignis _ereignis(int thema, String marke) =>
      (spiel: widget.spiel, thema: thema, marke: marke);

  /// The events a signal tells, by kind; notifications may have told them already. [nur]: those of them that
  /// changed what the signal is about. Not simply the last of the subject: one before it may be new.
  List<Ereignis> _von(
    Set<String> arten, [
    bool Function(Map<String, dynamic> daten)? nur,
  ]) => [
    for (final (:art, :marke, :daten) in _neues)
      if (arten.contains(art) && (nur == null || nur(daten)))
        _ereignis(Thema.jeEreignis[art]!, marke),
  ];

  /// Everybody hears a call for help, also the hiders and whoever opens the app only now; the caller already has.
  void _notfallMelden(SpielSicht sicht, String? konto) {
    final rufe = {
      for (final MapEntry(:key, :value)
          in ((sicht.notfall?['rufe'] as Map?) ?? const {}).entries)
        if (key != konto) '$key $value',
    };
    final alt = _rufe;
    _rufe = sicht.notfall == null ? const {} : {...alt, ...rufe};
    final signale = ref.read(spielSignaleProvider);
    if (rufe.difference(alt).isEmpty) {
      if (_notfall && sicht.notfall == null) {
        signale.geben(Signal.hinweis, von: _von(const {'notfall_beendet'}));
      }
      _notfall = sicht.notfall != null;
      return;
    }
    _notfall = true;
    final t = Texte.of(context);
    ref.read(buehneProvider)
      ..leeren()
      ..zeigen(
        Auftritt(
          ansage: '${t.notfallTitel}. ${t.notfallSteht}',
          bau: (context, lauf) => Moment(
            lauf: lauf,
            farbe: Farben.of(context).gefahr,
            titel: t.notfallTitel,
            text: t.notfallSteht,
          ),
        ),
      );
    // Not only with the stage: that shows nothing in the background
    signale.geben(Signal.notfall, von: _von(const {'notfall_ausgeloest'}));
  }

  /// The drop is for everybody, hiders too: from now on the time runs. Taken back: only a hint.
  void _fahrtMelden(SpielSicht sicht, String? konto) {
    final neu = (runde: sicht.runde?['nr'], faehrt: sicht.phase == 'anfahrt');
    final alt = _fahrt;
    _fahrt = neu;
    if (alt == null || alt.runde != neu.runde || alt.faehrt == neu.faehrt) {
      return;
    }
    final signale = ref.read(spielSignaleProvider);
    if (neu.faehrt) {
      signale.geben(
        Signal.hinweis,
        von: _von(const {'absetzen_zurueckgenommen'}),
      );
      return;
    }
    final t = Texte.of(context);
    final ich = sicht.spieler[konto];
    final team = beteiligt(sicht, sicht.runde?['team'] as String?);
    final satz = ich is Map && ich['team'] == team.id
        ? t.anfahrtMomentIhr
        : t.startVersteckt(team.name);
    ref
        .read(buehneProvider)
        .zeigen(
          Auftritt(
            ansage: '${t.anfahrtMoment} $satz',
            bau: (context, lauf) => Moment(
              lauf: lauf,
              farbe: team.zeichen.farbe(context),
              titel: t.anfahrtMoment,
              text: satz,
              team: team.zeichen,
            ),
          ),
        );
    // Not only with the stage: that shows nothing in the background
    signale.geben(Signal.rundenstart, von: _von(const {'abgesetzt'}));
  }

  /// Hiders hear a new question, seekers a new answer.
  void _fragenMelden(SpielSicht sicht, String? konto) {
    final runde = sicht.runde;
    final ich = sicht.spieler[konto];
    final team = ich is Map ? ich['team'] : null;
    final versteckt = team != null && team == runde?['team'];
    final neu = (
      runde: runde?['nr'],
      offen: {
        for (final MapEntry(:key, :value) in offeneAus(runde).entries)
          '$key ${value.nr}',
      },
      antworten: antwortenAus(runde).length,
    );
    final alt = _fragen;
    _fragen = neu;
    if (alt == null || alt.runde != neu.runde || team == null) return;
    final signale = ref.read(spielSignaleProvider);
    if (versteckt) {
      final frisch = neu.offen.difference(alt.offen);
      if (frisch.isNotEmpty) {
        signale.geben(
          Signal.frage,
          // Not one that has been settled meanwhile
          von: _von(const {
            'frage_gestellt',
          }, (d) => frisch.contains('${d['team']} ${d['nr']}')),
        );
      }
    } else if (neu.antworten > alt.antworten) {
      signale.geben(
        Signal.antwort,
        von: _von(const {
          'antwort_gesendet',
          'frage_vetiert',
          'frage_verfallen',
        }),
      );
    }
  }

  /// Hiders hear that there are cards to choose from; seekers get a curse as a moment of its own, everybody an
  /// „Umzug“. The words stand in the view of the round.
  void _kartenMelden(SpielSicht sicht, String? konto) {
    final runde = sicht.runde;
    final ich = sicht.spieler[konto];
    final team = ich is Map ? ich['team'] : null;
    final versteckt = team != null && team == runde?['team'];
    final flueche = fluecheAus(runde);
    final neu = (
      runde: runde?['nr'],
      flueche: {for (final f in flueche) f.nr},
      ziehungen: {for (final z in ziehungenAus(runde)) z.nr},
      umzug: runde?['umzug'] == true,
    );
    final alt = _karten;
    _karten = neu;
    if (alt == null || alt.runde != neu.runde || team == null) return;
    final t = Texte.of(context);
    final signale = ref.read(spielSignaleProvider);
    if (neu.umzug && !alt.umzug) {
      signale.geben(Signal.hinweis, von: _von(const {'umzug_begonnen'}));
      final name =
          teamsAus(sicht)
              .where((x) => x.id == runde?['team'])
              .firstOrNull
              ?.name ??
          '';
      final satz = versteckt ? t.umzugIhr : t.umzugSie(name);
      ref
          .read(buehneProvider)
          .zeigen(
            Auftritt(
              ansage: '${t.umzugMoment} $satz',
              bau: (context, lauf) => Moment(
                lauf: lauf,
                farbe: Farben.of(context).akzent,
                titel: t.umzugMoment,
                text: satz,
              ),
            ),
          );
    }
    if (versteckt) {
      final gezogen = neu.ziehungen.difference(alt.ziehungen);
      if (gezogen.isNotEmpty) {
        signale.geben(
          Signal.karte,
          von: _von(const {'karten_gezogen'}, (d) => gezogen.contains(d['nr'])),
        );
      }
      return;
    }
    final frisch = neu.flueche.difference(alt.flueche);
    if (frisch.isEmpty) {
      final vorbei = alt.flueche.difference(neu.flueche);
      if (vorbei.isNotEmpty) {
        signale.geben(
          Signal.hinweis,
          von: _von(const {'fluch_beendet'}, (d) => vorbei.contains(d['nr'])),
        );
      }
      return;
    }
    // Not only with the stage: that shows nothing in the background
    signale.geben(
      Signal.fluch,
      von: _von(const {'fluch_verhaengt'}, (d) => frisch.contains(d['nr'])),
    );
    for (final f in flueche) {
      if (frisch.contains(f.nr)) {
        ref.read(buehneProvider).zeigen(fluchAuftritt(t, f.karte));
      }
    }
  }

  /// Final phase, claim, find and award ceremony. The words stand in the views.
  void _endeMelden(SpielSicht sicht, String? konto) {
    final runde = sicht.runde;
    final ich = sicht.spieler[konto];
    final team = ich is Map ? ich['team'] as String? : null;
    final versteckt = team != null && team == runde?['team'];
    final neu = (
      phase: sicht.phase,
      runde: runde?['nr'],
      funde: {
        for (final f in fundeAus(runde))
          if (f.stand != FundStand.bestaetigt) '${f.team} ${f.stand.name}',
      },
      gefunden: gefundenAus(sicht),
      weg: runde?['vom_platz'] == true,
    );
    final alt = _ende;
    _ende = neu;
    if (alt == null) return;
    final t = Texte.of(context);
    final signale = ref.read(spielSignaleProvider);
    final buehne = ref.read(buehneProvider);
    final frisch = neu.gefunden.difference(alt.gefunden);
    if (frisch.isNotEmpty) {
      _schnapp(t, sicht, team, frisch, alt.gefunden);
    } else if (neu.phase == 'endphase' && alt.phase != 'endphase') {
      signale.geben(Signal.endphase, von: _von(const {'endphase_begonnen'}));
      // Seekers at the edge of the zone go in and out: the big moment only once per round
      if (_endphaseGezeigt != neu.runde) {
        buehne.zeigen(endphaseAuftritt(t, versteckt: versteckt));
      }
      _endphaseGezeigt = neu.runde;
    } else if (neu.runde == alt.runde) {
      if (neu.funde.difference(alt.funde).isNotEmpty) {
        // The hiders have to answer
        signale.geben(
          versteckt ? Signal.frage : Signal.hinweis,
          von: _von(const {'fund_gemeldet', 'fund_bestritten'}),
        );
      } else if (alt.funde.length > neu.funde.length ||
          alt.phase == 'endphase' && neu.phase == 'suchen' ||
          neu.weg && !alt.weg) {
        signale.geben(
          Signal.hinweis,
          von: [
            if (alt.funde.length > neu.funde.length)
              ..._von(const {'fund_verworfen', 'fund_bestaetigt'}),
            if (alt.phase == 'endphase' && neu.phase == 'suchen')
              ..._von(const {'endphase_vorbei'}),
            if (neu.weg && !alt.weg) ..._von(const {'platz_verlassen'}),
          ],
        );
      }
    }
    if (neu.phase == 'ende' && alt.phase != 'ende') {
      final satz = siegerSatz(t, sicht, team);
      if (satz == null) return;
      final ende = _von(const {'spiel_beendet'});
      buehne.zeigen(
        ehrungAuftritt(
          t,
          titel: satz,
          plaetze: wertungAus(sicht),
          punkte: mitPunkten(sicht),
          // After the last find: both together would be noise
          beiBeginn: () => signale.geben(Signal.sieg, von: ende),
        ),
      );
    }
  }

  /// „Schnapp!“ for everybody at the first find of a round; another team within the minute has its own.
  void _schnapp(
    Texte t,
    SpielSicht sicht,
    String? team,
    Set<String> frisch,
    Set<String> alte,
  ) {
    ({String nr, String team}) teile(String fund) {
      final [nr, wer] = fund.split(' ');
      return (nr: nr, team: wer);
    }

    final funde = frisch.map(teile).toList();
    final fund = funde.where((f) => f.team == team).firstOrNull ?? funde.first;
    final schon = alte.map(teile).any((f) => f.nr == fund.nr);
    if (schon && fund.team != team) return;
    final gefunden = '${sicht.runde?['nr']}' == fund.nr
        ? sicht.runde!['team'] as String?
        : ergebnisseAus(sicht)
              .where((r) => '${r.nr}' == fund.nr)
              .firstOrNull
              ?.team;
    final finder = beteiligt(sicht, fund.team);
    final name = beteiligt(sicht, gefunden).name;
    ref
        .read(buehneProvider)
        .zeigen(
          schnappAuftritt(
            t,
            finder: finder.zeichen,
            text: team != null && team == gefunden
                ? t.schnappEuch(finder.name)
                : fund.team == team
                ? t.schnappIhr(name)
                : t.schnappAndere(finder.name, name),
          ),
        );
    // Not only with the stage: that shows nothing in the background
    ref
        .read(spielSignaleProvider)
        .geben(Signal.gefunden, von: _von(const {'fund_bestaetigt'}));
  }

  /// In the pocket only the vibration tells: zone set, edge close, outside. The words are in the view.
  void _zoneMelden(SpielSicht sicht) {
    final runde = sicht.runde;
    final lage = ref.read(ortungProvider).lage;
    final sucht = const {'suchen', 'endphase'}.contains(sicht.phase);
    final neu = (
      mitte: jsonEncode(runde?['mitte']),
      draussen:
          sucht &&
          (runde?['ausserhalb_seit_s'] != null || lage == ZonenLage.draussen),
      rand: sucht && lage == ZonenLage.rand,
    );
    final alt = _zone;
    _zone = neu;
    if (alt == null) return;
    final signale = ref.read(spielSignaleProvider);
    if (alt.draussen && !neu.draussen) {
      unawaited(_mitteilungen.entfernen(const [Thema.zone]));
    }
    if (neu.draussen && !alt.draussen) {
      signale.geben(Signal.zoneVerlassen, von: _von(const {'zone_verlassen'}));
      _zoneMitteilen();
    } else if (neu.rand && !alt.rand && !alt.draussen) {
      // Only this phone knows: no notification tells it
      if (_mitteilungen.vorn || _mitteilungen.an(Schalter.zone)) {
        ref.read(signalgeberProvider).geben(Signal.hinweis);
      }
    } else if (runde?['mitte'] != null && neu.mitte != alt.mitte) {
      signale.geben(Signal.hinweis, von: _von(const {'mitte_gesetzt'}));
    }
  }

  /// The located phone tells itself, also without network; the others of the team hear it from the server.
  void _zoneMitteilen() {
    if (_mitteilungen.vorn || !ref.read(ortungProvider).laeuft) return;
    final t = Texte.of(context);
    unawaited(
      _mitteilungen.zeigen(
        Mitteilung(
          spiel: widget.spiel,
          thema: Thema.zone,
          titel: t.zoneVerlassenTitel,
          text: t.zoneVerlassenText,
          schalter: Schalter.zone,
          leise: ref.read(signalEinstellungProvider).versteckt,
        ),
      ),
    );
  }

  void _neu() {
    final stand = _live.stand.value;
    final LiveStand(:sicht, :ende) = stand;
    _folgen(stand);
    final phase = sicht?.phase;
    if (phase == 'ende' &&
        sicht?.endeGrund != 'abgebrochen' &&
        ref.read(imTestspielProvider)) {
      ref.read(testTippsProvider.notifier).setzen(an: false);
    }
    if (ende == FehlerCode.nichtDabei || phase == 'ende') {
      // Not while the connection still tells its listeners
      scheduleMicrotask(() {
        if (mounted) {
          ref.read(offenesSpielProvider.notifier).schliessen(widget.spiel);
        }
      });
      return;
    }
    if (sicht == null) return;
    final vorher = _phase;
    _phase = phase;
    if (vorher != 'lobby' || phase == 'lobby') return;
    final start = DateTime.tryParse(sicht.gestartet ?? '');
    if (start == null) return;
    if (stand.jetzt().difference(start) < _frisch) _anzaehlen(sicht);
  }

  void _anzaehlen(SpielSicht sicht) {
    final t = Texte.of(context);
    // One event, several signals
    final geben = ref
        .read(spielSignaleProvider)
        .gruppe(_von(const {'runde_begonnen'}));
    final team = teamsAus(sicht)
        .where((team) => team.id == sicht.runde?['team'])
        .firstOrNull;
    final satz = team == null
        ? null
        : sicht.phase == 'anfahrt'
        ? t.startFahrt(team.name)
        : t.startVersteckt(team.name);
    ref.read(buehneProvider)
      ..zeigen(
        Auftritt(
          ansage: t.startAnsage,
          dauer: Dauer.auftrittMax,
          standbild: 0.1,
          bau: (_, lauf) => Startzahlen(
            lauf,
            beiZahl: () {
              geben(Signal.countdown);
            },
          ),
        ),
      )
      ..zeigen(
        Auftritt(
          ansage: '${t.startLos} ${satz ?? ''}',
          beiBeginn: () => geben(Signal.rundenstart),
          bau: (context, lauf) => Moment(
            lauf: lauf,
            farbe: team?.zeichen.farbe(context) ?? Farben.of(context).akzent,
            titel: t.startLos,
            text: satz,
            team: team?.zeichen,
          ),
        ),
      );
  }

  void _chatMelden(List<Nachricht> chat) {
    final neue = ungelesene(
      chat,
      eigenesTeam(_live.stand.value),
      ref.read(spielDatenProvider(widget.spiel)).value?.blockiert ?? const {},
    );
    final neu = gezaehlt(neue);
    final zahl = neu.team + neu.alle;
    if (_ungelesen case final alt? when zahl > alt.team + alt.alle) {
      // The newest message of each chat with something new
      List<Ereignis> letzte(int thema, {required bool team}) {
        final n = neue.where((n) => (n.team != null) == team).lastOrNull;
        return n == null ? const [] : [_ereignis(thema, n.id)];
      }

      ref
          .read(spielSignaleProvider)
          .geben(
            Signal.hinweis,
            von: [
              if (neu.team > alt.team) ...letzte(Thema.chatTeam, team: true),
              if (neu.alle > alt.alle) ...letzte(Thema.chatAlle, team: false),
            ],
          );
    }
    _ungelesen = neu;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(chatProvider(widget.spiel), (_, neu) {
      if (neu.value case final chat?) _chatMelden(chat);
    });
    ref.listen(ortungProvider.select((o) => o.lage), (_, _) {
      final sicht = _live.stand.value.sicht;
      _neues = const [];
      if (sicht != null) _zoneMelden(sicht);
    });
    return const SizedBox.shrink();
  }
}

/// „3, 2, 1“, one second each, with a tick for each number.
class Startzahlen extends StatefulWidget {
  const new(this.lauf, {required this.beiZahl, super.key});

  final Animation<double> lauf;
  final VoidCallback beiZahl;

  @override
  State<Startzahlen> createState() => _StartzahlenState();
}

class _StartzahlenState extends State<Startzahlen> {
  int? _zahl;

  int get _jetzt => 3 - (widget.lauf.value * 3).floor().clamp(0, 2);

  @override
  void initState() {
    super.initState();
    widget.lauf.addListener(_weiter);
    _weiter();
  }

  void _weiter() {
    if (_zahl == _jetzt) return;
    _zahl = _jetzt;
    widget.beiZahl();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.lauf.removeListener(_weiter);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final ruhig = bewegungReduziert(context);
    return ColoredBox(
      color: farben.tafel,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(Abstand.xxl),
          child: TweenAnimationBuilder(
            key: ValueKey(_zahl),
            tween: Tween<double>(begin: ruhig ? 1 : 1.5, end: 1),
            duration: Dauer.ruhig,
            curve: Kurve.kommen,
            builder: (_, groesse, kind) =>
                Transform.scale(scale: groesse, child: kind),
            child: Text(
              '$_zahl',
              textScaler: TextScaler.noScaling,
              style: Schrift.gross.copyWith(
                fontSize: 160,
                color: farben.aufTafel,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
