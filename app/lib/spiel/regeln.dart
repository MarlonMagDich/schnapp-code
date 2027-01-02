import 'package:flutter/foundation.dart';
import 'package:schnapp/karte/masse_text.dart';
import 'package:schnapp/l10n/texte.dart';

/// Length of a game as people think of it; each has its own size of rules (S-10).
enum Dauerart {
  stunden('klein'),
  tag('mittel'),
  tage('gross');

  new(this.groesse);
  final String groesse;

  static Dauerart von(Regeln r) => switch (r['dauer_tage']) {
    null => stunden,
    1 => tag,
    _ => tage,
  };
}

/// The two ready-made sets of the server.
enum Vorlage { standard, kurz }

/// Sets of the server for the own area: size → set → rules.
extension type const Vorlagen(Map<String, Object?> _json) {
  Regeln regeln(String groesse, Vorlage vorlage) => Regeln(
    ((_json[groesse]! as Map)[vorlage.name]! as Map).cast<String, Object?>(),
  );
}

/// The rules with the names and values of the server (`regeln.py`), which checks them; the app only shows and
/// changes them.
@immutable
class const Regeln(final Map<String, Object?> werte) {
  Object? operator [](String name) => werte[name];
  int zahl(String name) => werte[name]! as int;
  String get groesse => werte['groesse']! as String;
  List<String> get verkehrsmittel =>
      (werte['verkehrsmittel']! as List).cast<String>();

  /// Begin and end like „22:00“; null: no night rest.
  (String, String)? get nachtruhe => switch (werte['nachtruhe']) {
    {'beginn': final String von, 'ende': final String bis} => (
      von.substring(0, 5),
      bis.substring(0, 5),
    ),
    _ => null,
  };

  Regeln mit(Map<String, Object?> neu) => Regeln({...werte, ...neu});

  /// Shown in this order; everything else in [werte] belongs to one of them.
  static const namen = [
    ...['dauer', 'durchgaenge', 'rundenstart'],
    ...['versteckort', 'versteckzeit_min'],
    ...['verlaengerung_min', 'zonenradius_m', 'mitte', 'verkehrsmittel'],
    ...['antwortzeit_min', 'foto_antwort_min', 'handkarten'],
    ...['endphase_fuer_sucher', 'nachtruhe'],
  ];

  /// Chosen on pages of their own, so they do not make the rules „eigene“.
  static const eckdaten = {'dauer', 'zonenradius_m', 'mitte'};

  /// Whether a round begins with a ride. A view remembered from an older version does not say it.
  bool get mitAnfahrt => werte['rundenstart'] == 'absetzen';

  Object? _wert(String name) => switch (name) {
    'rundenstart' => mitAnfahrt,
    'dauer' => (werte['dauer_stunden'], werte['dauer_tage']),
    'nachtruhe' => nachtruhe,
    'verkehrsmittel' => ([...verkehrsmittel]..sort()).join(','),
    _ => werte[name],
  };

  /// Names of the rules that differ from [andere].
  List<String> anders(Regeln andere) => [
    for (final n in namen)
      if (_wert(n) != andere._wert(n)) n,
  ];

  /// The set these rules come from: the one with fewer differences, with their names.
  (Vorlage, List<String>) herkunft(Vorlagen vorlagen) {
    List<String> gegen(Vorlage v) => [
      for (final n in anders(vorlagen.regeln(groesse, v)))
        if (!eckdaten.contains(n)) n,
    ];
    final (standard, kurz) = (gegen(Vorlage.standard), gegen(Vorlage.kurz));
    return kurz.length < standard.length
        ? (Vorlage.kurz, kurz)
        : (Vorlage.standard, standard);
  }

  /// Another set; duration and zone stay.
  Regeln ausVorlage(Vorlagen vorlagen, Vorlage vorlage) =>
      vorlagen.regeln(groesse, vorlage).mit({
        for (final n in [
          ...['dauer_stunden', 'dauer_tage', 'zonenradius_m', 'mitte'],
        ])
          n: werte[n],
      })._passend();

  /// Another length brings the values of its size; what somebody has changed stays.
  Regeln mitDauerart(Vorlagen vorlagen, Dauerart art) {
    if (art == Dauerart.von(this)) return this;
    final (vorlage, _) = herkunft(vorlagen);
    final alt = vorlagen.regeln(groesse, vorlage);
    final eigene = anders(alt).where((n) => n != 'dauer');
    return vorlagen.regeln(art.groesse, vorlage).mit({
      for (final n in eigene) n: werte[n],
    })._passend();
  }

  Regeln mitStunden(int n) =>
      mit({'dauer_stunden': n, 'dauer_tage': null})._passend();
  Regeln mitTagen(int n) => mit({'dauer_stunden': null, 'dauer_tage': n});

  /// A game in hours lasts at least the hiding time plus one hour (S-71).
  int get versteckzeitHoechstens => switch (werte['dauer_stunden']) {
    final int stunden => stunden * 60 - 60,
    _ => 360,
  };

  Regeln _passend() => zahl('versteckzeit_min') <= versteckzeitHoechstens
      ? this
      : mit({'versteckzeit_min': versteckzeitHoechstens});

  @override
  bool operator ==(Object other) =>
      other is Regeln && groesse == other.groesse && anders(other).isEmpty;

  @override
  int get hashCode => Object.hashAll([for (final n in namen) _wert(n)]);
}

/// Everything the ticket covers.
const deutschlandticket = {'bus', 'tram', 'ubahn', 'sbahn', 'regionalzug'};
const verkehrsmittelAlle = [
  ...['bus', 'tram', 'ubahn', 'sbahn', 'regionalzug', 'fernzug'],
  ...['faehre', 'rad', 'auto'],
];

String regelName(Texte t, String name) => t.regelName(name);

/// „30 Min.“, „3 Std.“, „1 Std. 30 Min.“
String minutenText(Texte t, int minuten) => minuten < 60
    ? t.regelMinuten(minuten)
    : minuten % 60 == 0
    ? t.regelStunden(minuten ~/ 60)
    : '${t.regelStunden(minuten ~/ 60)} ${t.regelMinuten(minuten % 60)}';

String dauerText(Texte t, Regeln r) => switch (r['dauer_tage']) {
  final int tage => t.regelTage(tage),
  _ => t.regelDauerStunden(r.zahl('dauer_stunden')),
};

String regelWert(Texte t, Regeln r, String name) => switch (name) {
  'dauer' => dauerText(t, r),
  'durchgaenge' => t.regelDurchgaenge(r.zahl(name)),
  'rundenstart' => t.regelWahl(r.mitAnfahrt ? 'absetzen' : 'sofort'),
  'versteckort' || 'mitte' => t.regelWahl(r[name]! as String),
  'versteckzeit_min' ||
  'antwortzeit_min' ||
  'foto_antwort_min' => minutenText(t, r.zahl(name)),
  'verlaengerung_min' =>
    r.zahl(name) == 0 ? t.regelKeine : t.regelHoechstens(r.zahl(name)),
  'zonenradius_m' => entfernungText(t, r.zahl(name).toDouble()),
  'verkehrsmittel' => verkehrsmittelText(t, r.verkehrsmittel),
  'endphase_fuer_sucher' => r[name]! as bool ? t.ja : t.nein,
  'nachtruhe' => switch (r.nachtruhe) {
    (final von, final bis) => t.regelNachtruheVonBis(
      uhrzeitText(von),
      uhrzeitText(bis),
    ),
    null => t.regelKeine,
  },
  _ => '${r[name]}',
};

/// „8“, „22:30“
String uhrzeitText(String zeit) {
  final [stunde, minute] = zeit.split(':');
  return minute == '00'
      ? '${int.parse(stunde)}'
      : '${int.parse(stunde)}:$minute';
}

String verkehrsmittelText(Texte t, List<String> liste) {
  if (liste.isEmpty) return t.regelNurZuFuss;
  final ticket = liste.toSet().containsAll(deutschlandticket);
  return [
    if (ticket) t.regelDeutschlandticket,
    for (final v in verkehrsmittelAlle)
      if (liste.contains(v) && !(ticket && deutschlandticket.contains(v)))
        t.verkehrsmittel(v),
  ].join(', ');
}
