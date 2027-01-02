import 'dart:async';

import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/einstellungen/einstellungen_seite.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/push_anmeldung.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
import 'package:schnapp/mitteilung/buch.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';

class FalscheAnmeldung implements Anmeldung {
  new({this.angemeldet = false, this.wege = const {Weg.email}});

  @override
  bool angemeldet;
  @override
  Set<Weg> wege;
  @override
  String? email = 'mia@example.org';

  AnmeldeFehler? fehler;
  final List<String> getan = [];

  Future<void> _an(String was) async {
    if (fehler case final AnmeldeFehler f) throw AnmeldeAusnahme(f);
    getan.add(was);
    angemeldet = true;
  }

  @override
  Future<void> mitApple() => _an('apple');
  @override
  Future<void> mitGoogle() => _an('google');
  @override
  Future<void> mitEmail(String email, String passwort, {required bool neu}) =>
      _an('${neu ? 'neu' : 'alt'} $email $passwort');
  @override
  Future<void> passwortVergessen(String email) async {
    if (fehler case final AnmeldeFehler f) throw AnmeldeAusnahme(f);
    getan.add('vergessen $email');
  }

  @override
  Future<void> nochmal(Weg weg, {String? passwort}) =>
      _an('nochmal ${weg.name} $passwort');
  @override
  Future<String> token({bool erneuern = false}) async =>
      erneuern ? 'frisch' : 't';
  @override
  Future<void> abmelden() async => angemeldet = false;
}

/// Answers like `konto.py`.
class FalscherServer {
  Map<String, Object?>? konto;
  bool netz = true;
  int version = 1;

  /// Version the account has confirmed; null: `konto` alone says whether the disclaimer is due.
  int? bestaetigt;

  /// In a running game: the disclaimer is not due, as in `konto.py`.
  bool imSpiel = false;
  ServerFehler? fehler;

  /// The server cannot finish a deletion at once.
  bool loeschenOffen = false;
  List<Map<String, Object?>> spiele = [];
  final List<String> anfragen = [];

  /// Answers that come later, by method and path.
  final Map<String, Completer<Object?>> langsam = {};

  /// Answers of other parts of the server; null: not theirs.
  Object? Function(String methode, String pfad, Map<String, Object?>? inhalt)?
  weiteres;

  static Map<String, Object?> fertig({bool hinweis = false}) => {
    'id': 'k1',
    'name': 'Mia',
    'symbol': 'hase',
    'hinweis_faellig': hinweis,
  };

  Future<Object?> frage(
    String methode,
    String pfad, {
    Map<String, Object?>? inhalt,
    String? token,
  }) async {
    if (!netz) throw const KeinNetz();
    anfragen.add('$methode $pfad${token == 'frisch' ? ' frisch' : ''}');
    if (fehler case final ServerFehler f) throw f;
    if (langsam['$methode $pfad'] case final spaeter?) {
      return await spaeter.future;
    }
    final weitere = weiteres?.call(methode, pfad, inhalt);
    if (weitere != null) return weitere;
    if (pfad == '/v1/hinweis') {
      return {
        'version': version,
        'titel': 'Bevor es losgeht',
        'absaetze': [
          'Du spielst auf eigene Verantwortung. Schnapp haftet nicht für Unfälle und Schäden beim Spielen.',
          'Bleib von Privatgrundstücken weg.',
          'Handy nur im Stehen benutzen. Nicht beim Laufen, Radfahren oder Fahren.',
        ],
        'knopf': 'Verstanden',
      };
    }
    if (methode == 'POST' && pfad == '/v1/konto') {
      konto ??= {...fertig(hinweis: true), 'name': null, 'symbol': null};
    }
    if (methode == 'DELETE') {
      konto = null;
      return loeschenOffen ? <String, dynamic>{'stand': 'laeuft'} : null;
    }
    final k = konto;
    if (k == null) throw const ServerFehler('konto_fehlt', 'Kein Konto.');
    switch (pfad) {
      case '/v1/spiele':
        return <String, Object?>{'spiele': <Object?>[]};
      case '/v1/konto/hinweis':
        if (inhalt!['version'] != version) {
          throw const ServerFehler('hinweis_veraltet', 'Neue Fassung.');
        }
        k['hinweis_faellig'] = false;
        if (bestaetigt != null) bestaetigt = version;
      case '/v1/konto/profil':
        k.addAll(inhalt!);
      case '/v1/konto/orte':
        return <String, dynamic>{'spiele': spiele};
      case '/v1/konto/orte/loeschen':
        spiele = [
          for (final s in spiele)
            if (!(inhalt!['spiele']! as List).contains(s['id'])) s,
        ];
        return null;
    }
    if (bestaetigt case final int b) {
      k['hinweis_faellig'] = b != version && !imSpiel;
    }
    return <String, dynamic>{...k};
  }
}

class StillerPush implements PushDienst {
  @override
  Stream<Map<String, dynamic>> get geoeffnet => const Stream.empty();
  @override
  Future<Map<String, dynamic>?> startNachricht() async => null;
  final StreamController<Map<String, dynamic>> ankunft =
      StreamController.broadcast();
  @override
  Stream<Map<String, dynamic>> get vorn => ankunft.stream;
  bool abgemeldet = false;
  @override
  Future<void> registrieren() async {}
  @override
  Stream<String> get registriert => const Stream.empty();
  @override
  Future<void> abmelden() async => abgemeldet = true;
}

class FalscherSpeicher implements Speicher {
  final List<String> vergessene = [];
  bool leer = false;

  @override
  Future<void> vergessen(String spiel) async => vergessene.add(spiel);
  @override
  Future<void> leeren() async => leer = true;
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation aufruf) => super.noSuchMethod(aufruf);
}

/// Remembers what the phone would show.
class FalscheAusgabe implements MitteilungsAusgabe {
  void Function(Getippt)? getippt;
  final Map<int, Mitteilung> gezeigt = {};
  final Map<int, (Mitteilung, DateTime)> geplant = {};
  final List<String> verlauf = [];
  bool puenktlich = true;

  @override
  Future<void> einrichten(
    Texte t,
    SignalEinstellung e, {
    void Function(Getippt)? getippt,
  }) async => this.getippt = getippt;

  @override
  Future<void> kanaele(Texte t, SignalEinstellung e) async =>
      verlauf.add('kanaele');

  @override
  Future<void> zeigen(Texte t, Mitteilung m, SignalEinstellung e) async {
    gezeigt[m.thema] = m;
    verlauf.add('zeigen ${m.titel}');
  }

  @override
  Future<void> planen(
    Texte t,
    Mitteilung m,
    DateTime wann,
    SignalEinstellung e,
  ) async {
    geplant[m.thema] = (m, wann);
    verlauf.add('planen ${m.titel}');
  }

  @override
  Future<void> entfernen(Iterable<int> themen) async {
    for (final nr in themen) {
      gezeigt.removeWhere((id, _) => Thema.meint(nr, id));
      geplant.removeWhere((id, _) => Thema.meint(nr, id));
    }
  }

  /// What an iPhone shows by itself.
  List<Map<String, dynamic>> pushs = [];
  @override
  Future<List<Map<String, dynamic>>> gezeigtePushs() async => pushs;

  @override
  Future<bool> genau() async => puenktlich;

  @override
  Future<void> genauErlauben() async => puenktlich = true;
}

class StillerMotor implements Motor {
  @override
  Future<void> vibrieren(Signal signal) async {}
}

class FluechtigeBuchAblage implements BuchAblage {
  final Map<String, String> werte = {};

  @override
  Future<String?> lesen(String name) async => werte[name];
  @override
  Future<void> merken(String name, String wert) async => werte[name] = wert;
  @override
  Future<void> vergessen(String name) async => werte.remove(name);
  @override
  Future<Set<String>> namen() async => werte.keys.toSet();

  bool _zu = false;
  final List<Completer<void>> _wartende = [];

  /// Without a chain of futures: those of a widget test stand still while real time runs.
  @override
  Future<T> allein<T>(Future<T> Function() tun) async {
    if (_zu) {
      final dran = Completer<void>();
      _wartende.add(dran);
      await dran.future;
    }
    _zu = true;
    try {
      return await tun();
    } finally {
      if (_wartende.isEmpty) {
        _zu = false;
      } else {
        _wartende.removeAt(0).complete();
      }
    }
  }
}

/// Everything around the account replaced.
class Umgebung {
  new({bool angemeldet = false, Map<String, String>? gemerkt})
    : anmeldung = FalscheAnmeldung(angemeldet: angemeldet),
      merker = FluechtigerMerker(gemerkt);

  final FalscheAnmeldung anmeldung;
  final FluechtigerMerker merker;
  final FalscherServer server = FalscherServer();
  final StillerPush push = StillerPush();
  final FalscheAusgabe ausgabe = FalscheAusgabe();
  final MitteilungsBuch buch = MitteilungsBuch(FluechtigeBuchAblage());
  Motor motor = StillerMotor();
  final FalscherSpeicher speicher = FalscherSpeicher();

  /// For tests with the connection of a game, instead of [speicher].
  Speicher? echterSpeicher;

  List<Override> get ersatz => [
    anmeldungProvider.overrideWithValue(anmeldung),
    merkerProvider.overrideWithValue(merker),
    serverProvider.overrideWithValue(server.frage),
    speicherProvider.overrideWithValue(echterSpeicher ?? speicher),
    motorProvider.overrideWithValue(motor),
    mitteilungsAusgabeProvider.overrideWithValue(ausgabe),
    mitteilungsBuchProvider.overrideWithValue(buch),
    versionProvider.overrideWith((_) async => '1.2.3 (45)'),
    pushProvider.overrideWithValue(
      PushAnmeldung(
        dienst: push,
        token: ({erneuern = false}) async => 't',
        anfrage: (_, _, _, _) async => 204,
      ),
    ),
  ];
}

/// Account complete: the app opens on the start page.
Umgebung fertigeUmgebung({Map<String, String>? gemerkt}) {
  final u = Umgebung(
    angemeldet: true,
    gemerkt: {'einfuehrung_gesehen': 'ja', ...?gemerkt},
  );
  u.server.konto = FalscherServer.fertig();
  return u;
}
