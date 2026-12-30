import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/offline_karte.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/prototyp/geraet.dart';

import '../konto/hilfe.dart';
import '../prototyp/falsches_geraet.dart';

/// Stands in for the map package: draws the same content with straight lines, without streets.
class FalscheKarte {
  KartenAuftrag? auftrag;
  final List<Object> fahrten = [];
  late Grenzen _ausschnitt;

  KartenInhalt get inhalt => auftrag!.inhalt;

  Widget bauen(KartenAuftrag neu) {
    final erste = auftrag?.steuerung != neu.steuerung;
    auftrag = neu;
    if (erste) {
      _ausschnitt = neu.start;
      // As with the real map, only after the first frame
      neu.steuerung.anschliessen((grenzen, ort) {
        fahrten.add(grenzen ?? ort ?? 'andere');
        if (grenzen != null) _ausschnitt = grenzen;
        if (ort != null) {
          _ausschnitt = Grenzen(
            ort.laenge - 0.06,
            ort.breite - 0.04,
            ort.laenge + 0.06,
            ort.breite + 0.04,
          );
        }
      });
    }
    return Builder(
      builder: (context) => CustomPaint(
        painter: _Maler(neu.inhalt, () => _ausschnitt, Farben.of(context)),
        size: Size.infinite,
      ),
    );
  }
}

class const _Maler(
  final KartenInhalt inhalt,
  final Grenzen Function() ausschnitt,
  final Farben farben,
) extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final g = ausschnitt();
    final mitte = g.mitte;
    final hoehe = Ort(0, g.nord).y - Ort(0, g.sued).y;
    final breite = g.ost - g.west;
    final mass =
        (size.width / breite < size.height / hoehe
            ? size.width / breite
            : size.height / hoehe) *
        0.85;
    Offset stelle(Object? punkt) {
      final [l, b] = (punkt! as List).cast<num>();
      return Offset(
        size.width / 2 + (l - mitte.laenge) * mass,
        size.height / 2 - (Ort(0, b.toDouble()).y - mitte.y) * mass,
      );
    }

    Path weg(Iterable<Object?> ringe, {required bool zu}) {
      final p = Path()..fillType = PathFillType.evenOdd;
      for (final ring in ringe) {
        p.addPolygon([for (final o in ring! as List) stelle(o)], zu);
      }
      return p;
    }

    canvas.drawColor(const Color(0xffb8c4a8), BlendMode.src);
    final quellen = inhalt.quellen();
    void je(
      String name,
      void Function(Map<String, Object?> teil, List<Object?> ecken) malen,
    ) {
      for (final teil
          in (quellen[name]!.geojson['features']! as List)
              .cast<Map<String, Object?>>()) {
        malen(
          teil['properties']! as Map<String, Object?>,
          (teil['geometry']! as Map)['coordinates'] as List,
        );
      }
    }

    Paint strich(Color farbe) => Paint()
      ..color = farbe
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;

    je(
      'aussen',
      (_, e) => canvas.drawPath(
        weg(e, zu: true),
        Paint()..color = const Color(0x8c0b1424),
      ),
    );
    for (final (name, deckung) in [
      ('dunkel', 0.5 * (1 - inhalt.dunkel.blende)),
      ('dunkel-neu', 0.5 * inhalt.dunkel.blende),
    ]) {
      je(name, (_, e) {
        for (final vieleck in e) {
          canvas.drawPath(
            weg(vieleck! as List, zu: true),
            Paint()..color = const Color(0xff0b1424).withValues(alpha: deckung),
          );
        }
      });
    }
    je('grenze', (_, e) {
      for (final vieleck in e) {
        canvas.drawPath(
          weg(vieleck! as List, zu: true),
          strich(farben.tinte)..strokeWidth = 1.5,
        );
      }
    });
    je('skizze', (mehr, e) {
      final linie = (e.first! as List).first is num;
      final farbe = farben.akzent.withValues(alpha: mehr['kraft']! as double);
      if (!linie) {
        canvas.drawPath(
          weg(e, zu: true),
          Paint()..color = farbe.withValues(alpha: 0.15),
        );
      }
      canvas.drawPath(weg(linie ? [e] : e, zu: !linie), strich(farbe));
    });
    je(
      'stellen',
      (mehr, e) => canvas.drawCircle(
        stelle(e),
        mehr['hervor'] == true ? 10 : 6,
        Paint()..color = farben.akzent,
      ),
    );
    je(
      'rand',
      (_, e) => canvas.drawPath(weg([e], zu: true), strich(farben.akzent)),
    );
    je('gesperrt', (_, e) {
      canvas
        ..drawPath(
          weg(e, zu: true),
          Paint()..color = farben.gefahr.withValues(alpha: 0.25),
        )
        ..drawPath(weg(e, zu: true), strich(farben.gefahr));
    });
    for (final name in ['kreis', 'zeichnung']) {
      je(name, (mehr, e) {
        final farbe = mehr['sperrt'] == true ? farben.gefahr : farben.akzent;
        final linie = e.first is List && (e.first! as List).first is num;
        if (!linie) {
          canvas.drawPath(
            weg(e, zu: true),
            Paint()..color = farbe.withValues(alpha: 0.2),
          );
        }
        canvas.drawPath(weg(linie ? [e] : e, zu: !linie), strich(farbe));
      });
    }
    je(
      'netz-linien',
      (_, e) => canvas.drawPath(weg(e, zu: false), strich(farben.tinte)),
    );
    je(
      'netz-halte',
      (_, e) => canvas.drawCircle(stelle(e), 4, Paint()..color = farben.tinte),
    );
    je('punkte', (mehr, e) {
      final an = mehr['gewaehlt'] == true;
      canvas
        ..drawCircle(
          stelle(e),
          an ? 14 : 11,
          Paint()..color = an ? farben.flaeche : farben.akzent,
        )
        ..drawCircle(
          stelle(e),
          an ? 10 : 7,
          Paint()..color = an ? farben.akzent : farben.flaeche,
        );
    });
    je(
      'marken',
      (_, e) =>
          canvas.drawCircle(stelle(e), 14, Paint()..color = farben.gefahr),
    );
  }

  @override
  bool shouldRepaint(_Maler alt) => true;
}

const Map<String, Object?> treffer = {
  'orte': [
    {
      'name': 'Musterstadt',
      'lage': 'Landkreis Muster, Deutschland',
      'mitte': [9.05, 47.05],
      'osm': 'R1',
    },
    {
      'name': 'Musterhof',
      'lage': 'Gemeinde Muster, Deutschland',
      'mitte': [9.2, 47.1],
      'osm': null,
    },
  ],
};

/// What the real server answers for a simple area.
Map<String, Object?> gebietAntwort(
  List<List<double>> ring, {
  List<Object?> loecher = const [],
  double flaeche = 9e6,
  String passt = 'stunden_2_4',
  bool weg = false,
}) => {
  'name': null,
  'form': {
    'type': 'MultiPolygon',
    'coordinates': [
      [
        [...ring, ring.first],
        for (final l in loecher) [...l! as List, (l as List).first],
      ],
    ],
  },
  'grenzen': [
    for (final o in [
      Grenzen.um([for (final p in ring) Ort(p[0], p[1])]),
    ]) ...[o.west, o.sued, o.ost, o.nord],
  ],
  'flaeche_m2': flaeche,
  'passt': passt,
  'teile_weggelassen': weg,
  'zone': {'standard': 400, 'hoechstens': 1196},
  'groesse': 'klein',
  'regeln': vorlagen(),
};

/// The sets of rules of the server for 9 km².
Map<String, Object?> vorlagen() =>
    jsonDecode(File('test/spiel/vorlagen.json').readAsStringSync())
        as Map<String, Object?>;

/// Test files run at the same time: none shares its files with another.
Directory _eigenerOrdner() {
  final ordner = Directory.systemTemp.createTempSync('geraet');
  addTearDown(() => ordner.deleteSync(recursive: true));
  return ordner;
}

class KartenUmgebung {
  new() {
    umgebung.server.weiteres = _antworten;
  }

  final Umgebung umgebung = fertigeUmgebung();
  final geraet = FalschesGeraet(_eigenerOrdner());
  final karte = FalscheKarte();
  final speicher = FalscherKartenspeicher();

  /// Everything sent to `/v1/gebiet`.
  final List<Map<String, Object?>> geprueft = [];
  final List<String> gesucht = [];

  /// Thrown instead of the next answers.
  Exception? fehler;

  Object? _antworten(String methode, String pfad, Map<String, Object?>? i) {
    if (pfad == '/v1/karte') {
      return <String, Object?>{
        'stile': <String, Object?>{
          'hell': '/karte/stil/hell_1.json',
          'dunkel': '/karte/stil/dunkel_1.json',
        },
        'nennung': '© OpenStreetMap, OpenMapTiles',
        'offline': <String, Object?>{
          'kacheln': 3000,
          'megabyte': 50,
          'gleichzeitig': 4,
        },
      };
    }
    if (fehler case final f?) throw f;
    if (pfad.startsWith('/v1/orte')) {
      gesucht.add(Uri.parse(pfad).queryParameters['q']!);
      return gesucht.last == 'nichts'
          ? <String, Object?>{'orte': <Object?>[]}
          : treffer;
    }
    if (pfad != '/v1/gebiet') return null;
    geprueft.add(i!);
    final ring = switch (i['art']) {
      'ort' => const [
        [9.0, 47.0],
        [9.08, 47.01],
        [9.1, 47.06],
        [9.05, 47.1],
        [9.01, 47.07],
      ],
      'umkreis' => [
        for (final o in kreis(
          Ort.vonJson(i['mitte']! as List),
          (i['radius_m']! as int).toDouble(),
        ))
          o.alsJson,
      ],
      _ => (i['punkte']! as List).cast<List<double>>(),
    };
    return gebietAntwort(ring, loecher: (i['ohne'] as List?) ?? const []);
  }

  List<Override> get ersatz => [
    ...umgebung.ersatz,
    kartenFlaecheProvider.overrideWithValue(karte.bauen),
    kartenspeicherProvider.overrideWithValue(speicher),
    geraetProvider.overrideWithValue(geraet),
  ];
}

class FalscherKartenspeicher implements Kartenspeicher {
  final List<GespeicherteKarte> karten = [];
  final List<int> stufen = [];

  /// Largest zoom level that still fits.
  int passtBis = 14;
  bool kaputt = false;

  @override
  Future<List<GespeicherteKarte>> liste() async => [...karten];

  @override
  Future<void> laden({
    required String name,
    required String stil,
    required bool dunkel,
    required Grenzen grenzen,
    required int stufe,
    required int bytesMax,
    required int gleichzeitig,
    required ValueChanged<double> fortschritt,
  }) async {
    stufen.add(stufe);
    fortschritt(0.5);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (kaputt) throw const LadenFehlgeschlagen();
    if (stufe > passtBis) throw const ZuGross();
    karten.add(
      GespeicherteKarte(
        id: stufen.length,
        name: name,
        stil: stil,
        dunkel: dunkel,
        fertig: true,
      ),
    );
  }

  @override
  Future<void> loeschen(int id) async => karten.removeWhere((k) => k.id == id);
}
