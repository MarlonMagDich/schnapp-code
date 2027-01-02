import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/bausteine/team_marke.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';
import 'package:schnapp/prototyp/berechtigung.dart';
import 'package:schnapp/spiel/bereitschaft.dart';
import 'package:schnapp/spiel/chat.dart';
import 'package:schnapp/spiel/einladung_teil.dart';
import 'package:schnapp/spiel/ergebnis.dart';
import 'package:schnapp/spiel/ergebnis_teile.dart';
import 'package:schnapp/spiel/notfall.dart';
import 'package:schnapp/spiel/notfall_ansicht.dart';
import 'package:schnapp/spiel/regel_teile.dart';
import 'package:schnapp/spiel/regeln.dart';
import 'package:schnapp/spiel/runde_ansicht.dart';
import 'package:schnapp/spiel/sicherheit.dart';
import 'package:schnapp/spiel/siegerehrung.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';
import 'package:schnapp/spiel/team_teile.dart';
import 'package:schnapp/spiel/teams.dart';
import 'package:schnapp/spiel/test_tipps.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// A game from the lobby to its end; a running round has its own view (`runde_ansicht.dart`).
class SpielSeite extends ConsumerStatefulWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  ConsumerState<SpielSeite> createState() => _SpielSeiteState();
}

class _SpielSeiteState extends ConsumerState<SpielSeite> {
  /// Until the host may be replaced (S-08).
  static const _gastgeberFrist = Duration(minutes: 10);

  late final AppLifecycleListener _leben;
  late final ProviderSubscription<LiveVerbindung> _abo;
  late final LiveVerbindung _live;

  /// Players whose names have been asked for, so an unknown one does not ask forever.
  Set<String> _gefragt = {};

  /// Last report of this phone; the view follows only after the answer of the server.
  String? _gemeldet;
  Timer? _frist;
  bool _startet = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    _abo = ref.listenManual(liveProvider(widget.spiel), (_, _) {});
    _live = _abo.read();
    _live.stand.addListener(_neu);
    // Permissions are changed in the settings of the phone
    _leben = AppLifecycleListener(
      onResume: () {
        unawaited(ref.read(erlaubnisProvider.notifier).neuLesen());
        unawaited(ref.read(mitteilungsErlaubnisProvider.notifier).neuLesen());
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(offenesSpielProvider.notifier).oeffnen(widget.spiel);
      _neu();
    });
  }

  @override
  void dispose() {
    _frist?.cancel();
    _live.stand.removeListener(_neu);
    _abo.close();
    _leben.dispose();
    super.dispose();
  }

  void _neu() {
    final sicht = _live.stand.value.sicht;
    if (sicht == null) return;
    _namenHolen(sicht);
    _fehltMelden(sicht);
    _fristStellen(sicht);
  }

  void _namenHolen(SpielSicht sicht) {
    final daten = ref.read(spielDatenProvider(widget.spiel)).value;
    if (daten == null) return;
    final fremd = {
      for (final s in mitspielerAus(sicht))
        if (!daten.spieler.containsKey(s.id)) s.id,
    };
    if (_gefragt.containsAll(fremd)) return;
    _gefragt = {..._gefragt, ...fremd};
    ref.invalidate(spielDatenProvider(widget.spiel));
  }

  /// Everybody sees who still has to allow something, also before that person is ready.
  void _fehltMelden(SpielSicht sicht) {
    final fehlt = ref.read(fehltProvider);
    final stand = _live.stand.value;
    if (fehlt == null ||
        sicht.phase != 'lobby' ||
        stand.netz != Netz.verbunden) {
      return;
    }
    final ich = _ich(sicht, stand.konto);
    if (ich == null) return;
    final neu = fehlt.join(',');
    if (neu == ich.fehlt.join(',') || neu == _gemeldet) return;
    _gemeldet = neu;
    unawaited(_bereitMelden(bereit: ich.bereit));
  }

  Future<void> _bereitMelden({required bool bereit}) => _live.tun(
    AktionArt.bereitMelden,
    daten: {'bereit': bereit, 'fehlt': ref.read(fehltProvider) ?? const []},
  );

  /// Shows the button to take over as soon as it is allowed.
  void _fristStellen(SpielSicht sicht) {
    _frist?.cancel();
    final rest = _bisUebernahme(sicht);
    if (rest == null || rest <= Duration.zero) return;
    _frist = Timer(rest + const Duration(seconds: 1), () => setState(() {}));
  }

  Duration? _bisUebernahme(SpielSicht sicht) {
    final seit = DateTime.tryParse(sicht.gastgeberWegSeit ?? '');
    if (seit == null) return null;
    return _gastgeberFrist - _live.stand.value.jetzt().difference(seit);
  }

  static Mitspieler? _ich(SpielSicht sicht, String? konto) =>
      mitspielerAus(sicht).where((s) => s.id == konto).firstOrNull;

  Future<void> _starten(SpielSicht sicht) async {
    final t = Texte.of(context);
    final warten = [
      for (final s in mitspielerAus(sicht))
        if (!s.bereit || s.team == null) s,
    ];
    if (warten.isNotEmpty) {
      final namen = ref.read(spielDatenProvider(widget.spiel)).value?.spieler;
      final trotzdem = await frageNach(
        context,
        titel: t.startNichtBereit,
        text: t.startNichtBereitText(
          [for (final s in warten) namen?[s.id]?.name ?? t.spielerUnbekannt]
              .join(', '),
        ),
        ja: t.startTrotzdem,
      );
      if (!trotzdem || !mounted) return;
    }
    setState(() {
      _startet = true;
      _fehler = null;
    });
    String? fehler;
    try {
      await _live.tun(AktionArt.spielStarten, ort: await _startpunkt(sicht));
    } on Object catch (e) {
      debugPrint('Start point: ${e.runtimeType}');
      fehler = t.startOhneOrt;
    }
    if (mounted) {
      setState(() {
        _startet = false;
        _fehler = fehler;
      });
    }
  }

  /// Where this phone is; null with a ride, which finds the start point on the way (S-167).
  Future<Map<String, double>?> _startpunkt(SpielSicht sicht) async {
    if (Regeln(sicht.regeln).mitAnfahrt) return null;
    final ort = await ref.read(ortungsGeraetProvider).standort();
    return {
      'lat': ort.latitude,
      'lon': ort.longitude,
      'genauigkeit_m': ort.accuracy.clamp(0, 100000),
    };
  }

  Future<void> _verlassen({required bool letzter}) async {
    final t = Texte.of(context);
    final ja = await frageNach(
      context,
      titel: t.verlassenTitel,
      text: letzter ? t.verlassenLetzter : t.verlassenText,
      ja: t.verlassenJa,
      gefahr: true,
    );
    if (ja) await _live.tun(AktionArt.verlassen);
  }

  Future<void> _beenden() async {
    final t = Texte.of(context);
    final ja = await frageNach(
      context,
      titel: t.beendenTitel,
      text: t.beendenText,
      ja: t.beendenJa,
      gefahr: true,
    );
    if (ja) await _live.tun(AktionArt.spielAbbrechen);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    ref
      ..listen(fehltProvider, (_, _) => _neu())
      ..listen(spielDatenProvider(widget.spiel), (_, _) => _neu());
    final daten = ref.watch(spielDatenProvider(widget.spiel)).value;
    return ValueListenableBuilder(
      valueListenable: _live.stand,
      builder: (context, stand, _) {
        final sicht = stand.sicht;
        if (stand.ende == FehlerCode.nichtDabei) {
          return _Schluss(titel: t.nichtMehrDabei, text: t.nichtMehrDabeiText);
        }
        if (sicht == null) {
          return Scaffold(
            appBar: AppBar(title: Text(t.spielTitel)),
            body: stand.netz == Netz.offline
                ? Zustand.offline(onWeg: _live.jetztVersuchen)
                : Zustand.laden(onWeg: () => context.go('/')),
          );
        }
        if (sicht.phase == 'ende' && sicht.ergebnisse.isNotEmpty) {
          return SiegerehrungSeite(
            sicht: sicht,
            meinTeam: _ich(sicht, stand.konto)?.team,
            test: ref.read(testspielProvider)?.spiel == widget.spiel,
          );
        }
        if (sicht.phase == 'ende') {
          return _Schluss(
            titel: t.spielVorbei,
            text: sicht.endeGrund == 'notfall'
                ? t.spielVorbeiNotfall
                : t.spielVorbeiText,
          );
        }
        return _spiel(t, stand, sicht, daten);
      },
    );
  }

  Widget _spiel(Texte t, LiveStand stand, SpielSicht sicht, SpielDaten? daten) {
    final lobby = sicht.phase == 'lobby';
    final alle = mitspielerAus(sicht);
    final ich = _ich(sicht, stand.konto);
    final host = stand.konto == sicht.gastgeber;
    final teams = teamsAus(sicht);
    final mindestens = daten?.mindestTeams ?? 2;
    final uebernahme = _bisUebernahme(sicht);
    final fehlt = ref.watch(fehltProvider) ?? const <String>[];
    final vorher = sicht.regelnVorher;
    final runde = sicht.runde != null;
    final test = ref.watch(imTestspielProvider);
    final mehr = [
      if (uebernahme != null && !host) ...[
        const SizedBox(height: Abstand.s),
        Text(t.gastgeberWeg),
        const SizedBox(height: Abstand.s),
        if (uebernahme <= Duration.zero)
          Knopf(
            t.gastgeberUebernehmen,
            art: KnopfArt.neben,
            onPressed: () =>
                unawaited(_live.tun(AktionArt.gastgeberUebernehmen)),
          )
        else
          Text(t.gastgeberWegFrist),
      ],
      if (vorher != null) ...[
        Abschnitt(t.regelnNeu),
        RegelAenderungen(vorher: Regeln(vorher), jetzt: Regeln(sicht.regeln)),
      ],
      if (daten != null && !runde && !test)
        EinladungTeil(spiel: widget.spiel, daten: daten, host: host),
      if (fehlt.isNotEmpty) ...[
        Abschnitt(t.fehltTitel),
        ZeilenGruppe(
          zeilen: [
            for (final was in fehlt)
              Zeile(
                t.fehltWas(was),
                untertitel: t.fehltWarum(was),
                vorne: const Icon(Icons.warning_amber),
                onTap: () => unawaited(fehlendesErlauben(ref, was)),
              ),
          ],
        ),
      ],
      if (daten != null && runde && !test)
        EinladungTeil(spiel: widget.spiel, daten: daten, host: host),
      Abschnitt(t.teamsTitel),
      TeamListe(
        live: _live,
        teams: teams,
        ohneTeam: [
          for (final s in alle)
            if (s.team == null) s,
        ],
        ich: ich,
        gastgeber: sicht.gastgeber,
        namen: daten?.spieler ?? const {},
        lobby: lobby,
        // Later nobody changes sides; whoever comes late still has to choose
        wechseln: ich != null && (lobby || ich.team == null),
        gruenden:
            ich != null &&
            (lobby || sicht.phase == 'wechsel' && ich.team == null),
      ),
      if (ich?.team != null) ...[
        const SizedBox(height: Abstand.m),
        ZeilenGruppe(
          zeilen: [
            SchalterZeile(
              t.treppenTitel,
              untertitel: t.treppenText,
              an: sicht.ohneTreppen,
              onChanged: (an) => unawaited(
                _live.tun(AktionArt.treppenWaehlen, daten: {'ohne': an}),
              ),
            ),
          ],
        ),
      ],
      if (lobby && teams.length < mindestens) ...[
        const SizedBox(height: Abstand.m),
        Text(
          mindestens > 2 ? t.lobbyVersusTeams(mindestens) : t.lobbyZweiTeams,
        ),
      ],
      const SizedBox(height: Abstand.xl),
      ZeilenGruppe(
        zeilen: [
          Zeile(
            t.regelnTitel,
            vorne: const Icon(Icons.rule),
            untertitel: t.regelnLesen,
            onTap: () => context.go('/spiel/${widget.spiel}/regeln'),
          ),
          Zeile(
            t.verlassenTitel,
            vorne: const Icon(Icons.logout),
            onTap: () => unawaited(_verlassen(letzter: alle.length < 2)),
          ),
          if (host)
            Zeile(
              t.beendenTitel,
              vorne: const Icon(Icons.stop_circle_outlined),
              onTap: () => unawaited(_beenden()),
            ),
        ],
      ),
    ];
    if (notfallLaeuft(stand)) {
      return NotfallAnsicht(
        spiel: widget.spiel,
        live: _live,
        stand: stand,
        sicht: sicht,
        daten: daten,
        mehr: mehr,
      );
    }
    if (runde) {
      return RundeAnsicht(
        spiel: widget.spiel,
        live: _live,
        stand: stand,
        sicht: sicht,
        daten: daten,
        mehr: mehr,
      );
    }
    return Seite(
      titel: daten?.name ?? daten?.gebiet ?? t.spielTitel,
      aktionen: [ChatKnopf(widget.spiel)],
      unten: [
        Meldung(_fehler),
        if (!lobby &&
            ich != null &&
            (host || ich.team != null && ich.team == sicht.naechstesTeam))
          Knopf(
            t.naechsteStarten,
            icon: Icons.play_arrow,
            laedt: _startet,
            onPressed: sicht.stopps.isNotEmpty
                ? null
                : () => unawaited(_rundeStarten(sicht)),
          ),
        if (lobby && ich != null) ...[
          if (host)
            Knopf(
              t.startKnopf,
              laedt: _startet,
              onPressed: teams.length < mindestens
                  ? null
                  : () => unawaited(_starten(sicht)),
            ),
          Knopf(
            ich.bereit ? t.lobbyDochNicht : t.lobbyBereit,
            art: host || ich.bereit ? KnopfArt.neben : KnopfArt.haupt,
            icon: ich.bereit ? null : Icons.check,
            onPressed: ich.team == null
                ? null
                : () => unawaited(_bereitMelden(bereit: !ich.bereit)),
          ),
        ],
      ],
      kinder: [
        SpielVerbindung(widget.spiel),
        TestTipp(sicht: sicht, konto: stand.konto),
        if (lobby) SicherZeile(widget.spiel),
        if (!lobby) ..._wechsel(t, sicht, ich, host: host),
        ...mehr,
      ],
    );
  }

  /// Between two rounds: how the last one went, who leads, who is next. A running round has its own view.
  List<Widget> _wechsel(
    Texte t,
    SpielSicht sicht,
    Mitspieler? ich, {
    required bool host,
  }) {
    final letzte = ergebnisseAus(sicht).lastOrNull;
    final dran = beteiligt(sicht, sicht.naechstesTeam);
    final wir = ich?.team != null && ich?.team == dran.id;
    final fahrt = Regeln(sicht.regeln).mitAnfahrt;
    return [
      if (letzte != null) ...[
        RundenBericht(sicht: sicht, runde: letzte),
        if (wertungAus(sicht).any((p) => p.platz != null)) ...[
          Abschnitt(t.zwischenstand),
          Rangliste(sicht: sicht, meinTeam: ich?.team),
          if (mitPunkten(sicht)) ...[
            const SizedBox(height: Abstand.s),
            Text(t.zwischenstandText),
          ],
        ],
      ],
      Abschnitt(t.naechsteTitel),
      Flaeche(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TeamName(dran.zeichen, dran.name, groesse: 44),
            const SizedBox(height: Abstand.m),
            Text(switch ((wir, host)) {
              (true, _) => fahrt ? t.naechsteIhrFahrt : t.naechsteIhr,
              (_, true) => fahrt ? t.naechsteHostFahrt : t.naechsteHost,
              _ => fahrt ? t.naechsteWartenFahrt : t.naechsteWarten,
            }),
          ],
        ),
      ),
    ];
  }

  /// The host or a member of the next hiding team starts where everybody meets, or the ride (S-04).
  Future<void> _rundeStarten(SpielSicht sicht) async {
    final t = Texte.of(context);
    setState(() {
      _startet = true;
      _fehler = null;
    });
    String? fehler;
    try {
      final ort = await _startpunkt(sicht);
      // Somebody else may have started meanwhile
      if (_live.stand.value.sicht?.phase == 'wechsel') {
        await _live.tun(AktionArt.rundeStarten, ort: ort);
      }
    } on Object catch (e) {
      debugPrint('Start point: ${e.runtimeType}');
      fehler = t.naechsteOhneOrt;
    }
    if (mounted) {
      setState(() {
        _startet = false;
        _fehler = fehler;
      });
    }
  }
}

class _Schluss extends StatelessWidget {
  const new({required this.titel, required this.text});

  final String titel;
  final String text;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Zustand.leer(
        titel: titel,
        text: text,
        weg: Texte.of(context).zumStart,
        onWeg: () => context.go('/'),
      ),
    ),
  );
}
