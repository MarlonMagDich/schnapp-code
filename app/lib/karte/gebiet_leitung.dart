import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/karte/zeichnung.dart';
import 'package:schnapp/konto/server.dart';

enum GebietArt { ort, umkreis, zeichnen }

/// What went wrong last; [server] comes with a text of the server.
enum GebietFehler { keinNetz, kreuzt, nichtsGefunden, ohneGrenze, server }

class const GebietStand({
  final GebietArt art = GebietArt.ort,
  final Treffer? ort,
  final Ort? mitte,
  final double radius = 3000,
  final Zeichnung zeichnung = const Zeichnung(),
  final List<List<Ort>> gesperrt = const [],

  /// The blocked area being drawn.
  final Zeichnung? sperre,
  final Spielgebiet? geprueft,
  final bool prueft = false,
  final List<Treffer>? treffer,
  final bool sucht = false,
  final GebietFehler? fehler,
  final String? fehlerText,
}) {
  /// The drawing the fingers work on, if any.
  Zeichnung? get offen =>
      sperre ?? (art == GebietArt.zeichnen ? zeichnung : null);

  /// What the server gets; also what creating the game sends. Null: not complete yet.
  Map<String, Object?>? get eingabe {
    final wahl = switch (art) {
      GebietArt.ort when ort?.osm != null => {'art': 'ort', 'osm': ort!.osm},
      GebietArt.umkreis when mitte != null => {
        'art': 'umkreis',
        'mitte': mitte!.alsJson,
        'radius_m': radius.round(),
      },
      GebietArt.zeichnen when zeichnung.fertig => {
        'art': 'zeichnung',
        'punkte': [for (final p in zeichnung.punkte) p.alsJson],
      },
      _ => null,
    };
    if (wahl == null) return null;
    final name = art == GebietArt.zeichnen ? null : ort?.name;
    return {
      ...wahl,
      'name': ?name,
      if (gesperrt.isNotEmpty)
        'ohne': [
          for (final ring in gesperrt) [for (final p in ring) p.alsJson],
        ],
    };
  }

  bool get uebernehmbar =>
      geprueft != null && !prueft && sperre == null && eingabe != null;
}

const Object _gleich = Object();

extension on GebietStand {
  GebietStand mit({
    GebietArt? art,
    Object? ort = _gleich,
    Object? mitte = _gleich,
    double? radius,
    Zeichnung? zeichnung,
    List<List<Ort>>? gesperrt,
    Object? sperre = _gleich,
    Object? geprueft = _gleich,
    bool? prueft,
    Object? treffer = _gleich,
    bool? sucht,
    // A message belongs to the last step only
    GebietFehler? fehler,
    String? fehlerText,
  }) => GebietStand(
    art: art ?? this.art,
    ort: identical(ort, _gleich) ? this.ort : ort as Treffer?,
    mitte: identical(mitte, _gleich) ? this.mitte : mitte as Ort?,
    radius: radius ?? this.radius,
    zeichnung: zeichnung ?? this.zeichnung,
    gesperrt: gesperrt ?? this.gesperrt,
    sperre: identical(sperre, _gleich) ? this.sperre : sperre as Zeichnung?,
    geprueft: identical(geprueft, _gleich)
        ? this.geprueft
        : geprueft as Spielgebiet?,
    prueft: prueft ?? this.prueft,
    treffer: identical(treffer, _gleich)
        ? this.treffer
        : treffer as List<Treffer>?,
    sucht: sucht ?? this.sucht,
    fehler: fehler,
    fehlerText: fehlerText,
  );
}

/// Choosing the game area: place, circle or drawing, with blocked areas; the server has the last word.
class GebietLeitung extends Notifier<GebietStand> {
  Timer? _bald;
  int _nummer = 0;
  int _suche = 0;

  @override
  GebietStand build() {
    ref.onDispose(() => _bald?.cancel());
    return const GebietStand();
  }

  void artWaehlen(GebietArt art) {
    state = state.mit(art: art, sperre: null);
    _aendern();
  }

  Future<void> suchen(String text) async {
    final gesucht = text.trim();
    if (gesucht.length < 2) return;
    final nummer = ++_suche;
    state = state.mit(sucht: true, treffer: null);
    try {
      final treffer = await ref.read(kartenDienstProvider).suchen(gesucht);
      if (nummer != _suche || !ref.mounted) return;
      state = state.mit(
        sucht: false,
        treffer: treffer,
        fehler: treffer.isEmpty ? GebietFehler.nichtsGefunden : null,
      );
    } on Exception catch (fehler) {
      if (nummer != _suche || !ref.mounted) return;
      _melden(fehler, state.mit(sucht: false));
    }
  }

  void trefferWaehlen(Treffer treffer) {
    final ohneGrenze = state.art == GebietArt.ort && treffer.osm == null;
    state = state.mit(
      ort: treffer,
      mitte: treffer.mitte,
      treffer: null,
      art: ohneGrenze ? GebietArt.umkreis : null,
    );
    if (state.art != GebietArt.zeichnen) _aendern();
    if (ohneGrenze) state = state.mit(fehler: GebietFehler.ohneGrenze);
  }

  void radiusSetzen(double radius) {
    state = state.mit(radius: radius);
    _aendern();
  }

  /// A tap on the map away from every corner.
  void tippen(Ort ort) {
    if (state.offen case final offen?) {
      _zeichnen(offen.setzen(ort));
    } else if (state.art == GebietArt.umkreis) {
      // The name of a place found before no longer fits
      state = state.mit(mitte: ort, ort: null);
      _aendern();
    }
  }

  void eckeWaehlen(int nummer) {
    final offen = state.offen;
    if (offen == null || nummer >= offen.punkte.length) return;
    _ablegen(offen.waehlen(offen.gewaehlt == nummer ? null : nummer));
  }

  void eckeZiehen(int nummer, Ort ort) {
    final offen = state.offen;
    if (offen == null || nummer >= offen.punkte.length) return;
    _zeichnen(offen.verschieben(nummer, ort));
  }

  void mitteZiehen(Ort ort) {
    state = state.mit(mitte: ort, ort: null);
    _aendern();
  }

  void eckeLoeschen() => _zeichnen(state.offen?.loeschen());

  void rueckgaengig() {
    if (state.offen case final offen?) _zeichnen(offen.zurueck());
  }

  void sperreBeginnen() => state = state.mit(sperre: const Zeichnung());

  void sperreAbbrechen() => state = state.mit(sperre: null);

  void sperreFertig() {
    final sperre = state.sperre;
    if (sperre == null || !sperre.fertig) return;
    state = state.mit(
      gesperrt: [...state.gesperrt, sperre.punkte],
      sperre: null,
    );
    _aendern();
  }

  void sperreLoeschen(int nummer) {
    state = state.mit(gesperrt: [...state.gesperrt]..removeAt(nummer));
    _aendern();
  }

  void nochmal() => _aendern();

  void _zeichnen(Zeichnung? neu) {
    if (neu == null) {
      _ablegen(state.offen!, GebietFehler.kreuzt);
      return;
    }
    final sperre = state.sperre != null;
    _ablegen(neu);
    if (!sperre) _aendern();
  }

  void _ablegen(Zeichnung neu, [GebietFehler? fehler]) =>
      state = state.sperre != null
      ? state.mit(sperre: neu, fehler: fehler)
      : state.mit(zeichnung: neu, fehler: fehler);

  void _aendern() {
    _bald?.cancel();
    final nummer = ++_nummer;
    if (state.eingabe == null) {
      state = state.mit(geprueft: null, prueft: false);
      return;
    }
    state = state.mit(prueft: true);
    _bald = Timer(Dauer.eingabe, () => unawaited(_pruefen(nummer)));
  }

  Future<void> _pruefen(int nummer) async {
    try {
      final gebiet = await ref
          .read(kartenDienstProvider)
          .pruefen(state.eingabe!);
      if (nummer != _nummer || !ref.mounted) return;
      state = state.mit(
        geprueft: gebiet,
        prueft: false,
        fehler: state.fehler,
        fehlerText: state.fehlerText,
      );
    } on Exception catch (fehler) {
      if (nummer != _nummer || !ref.mounted) return;
      _melden(fehler, state.mit(geprueft: null, prueft: false));
    }
  }

  void _melden(Exception fehler, GebietStand stand) => state = switch (fehler) {
    ServerFehler(:final meldung) => stand.mit(
      fehler: GebietFehler.server,
      fehlerText: meldung,
    ),
    KeinNetz() => stand.mit(fehler: GebietFehler.keinNetz),
    _ => throw fehler,
  };
}

// The type with `autoDispose` has no public name worth writing here
// ignore: specify_nonobvious_property_types
final gebietProvider = NotifierProvider.autoDispose<GebietLeitung, GebietStand>(
  GebietLeitung.new,
);
