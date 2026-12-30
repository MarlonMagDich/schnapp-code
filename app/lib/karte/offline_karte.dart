import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/offline_plan.dart';
import 'package:schnapp/karte/ort.dart';

/// A saved map; [stil] is the address it was saved with, the only one it can be shown with offline.
class const GespeicherteKarte({
  required final int id,
  required final String name,
  required final String stil,
  required final bool dunkel,
  required final bool fertig,
});

class const ZuGross() implements Exception;

class const LadenFehlgeschlagen() implements Exception;

/// Maps on the phone. Beside `karten_flaeche.dart` the only code that knows the map package.
abstract interface class Kartenspeicher {
  Future<List<GespeicherteKarte>> liste();

  /// [fortschritt] from 0 to 1. Throws [ZuGross] past [bytesMax], otherwise [LadenFehlgeschlagen]; nothing
  /// half finished stays behind.
  Future<void> laden({
    required String name,
    required String stil,
    required bool dunkel,
    required Grenzen grenzen,
    required int stufe,
    required int bytesMax,
    required int gleichzeitig,
    required ValueChanged<double> fortschritt,
  });

  Future<void> loeschen(int id);
}

class MapLibreSpeicher implements Kartenspeicher {
  @override
  Future<List<GespeicherteKarte>> liste() async => [
    for (final r in await getListOfRegions())
      GespeicherteKarte(
        id: r.id,
        name: '${r.metadata['name']}',
        stil: r.definition.mapStyleUrl,
        dunkel: r.metadata['dunkel'] == true,
        fertig: (await getOfflineRegionStatus(r.id)).isComplete,
      ),
  ];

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
    final ende = Completer<void>();
    // Read by nobody if starting the download already fails
    ende.future.ignore();
    void scheitern(Exception grund) {
      if (!ende.isCompleted) ende.completeError(grund);
    }

    Timer? waechter;
    void lebt() {
      waechter?.cancel();
      waechter = Timer(
        Dauer.funkstille,
        () => scheitern(const LadenFehlgeschlagen()),
      );
    }

    int? id;
    try {
      await setOfflineMaxConcurrentRequests(
        maxRequests: gleichzeitig,
        maxRequestsPerHost: gleichzeitig,
      );
      lebt();
      final region = await downloadOfflineRegion(
        OfflineRegionDefinition(
          bounds: LatLngBounds(
            southwest: LatLng(grenzen.sued, grenzen.west),
            northeast: LatLng(grenzen.nord, grenzen.ost),
          ),
          mapStyleUrl: stil,
          minZoom: 0,
          maxZoom: stufe.toDouble(),
        ),
        metadata: {'name': name, 'dunkel': dunkel},
        onEvent: (ereignis) {
          switch (ereignis) {
            case Success():
              if (!ende.isCompleted) ende.complete();
            case InProgress(:final progress, :final completedResourceSize):
              lebt();
              if (completedResourceSize > bytesMax) {
                scheitern(const ZuGross());
              } else {
                fortschritt((progress / 100).clamp(0, 1));
              }
            case Error():
              scheitern(const LadenFehlgeschlagen());
          }
        },
      );
      id = region.id;
      await ende.future;
    } on Exception catch (fehler) {
      if (id != null) await loeschen(id);
      if (fehler is ZuGross) rethrow;
      throw const LadenFehlgeschlagen();
    } finally {
      waechter?.cancel();
    }
  }

  @override
  Future<void> loeschen(int id) async {
    try {
      await deleteOfflineRegion(id);
    } on PlatformException catch (fehler) {
      debugPrint('Karte löschen: ${fehler.code}');
    }
  }
}

final kartenspeicherProvider = Provider<Kartenspeicher>(
  (_) => MapLibreSpeicher(),
);

/// Saved map of one area, named by its game. [anteil] is set while loading.
class const OfflineStand({
  final List<GespeicherteKarte> karten = const [],
  final double? anteil,
  final bool fehlgeschlagen = false,

  /// Less detail than planned, because the tiles were larger than expected.
  final OfflinePlan? plan,
}) {
  bool get da => karten.any((k) => k.fertig);

  /// Address of the saved style, if there is one for this appearance.
  String? stil({required bool dunkel}) => karten
      .where((k) => k.fertig && k.dunkel == dunkel)
      .map((k) => k.stil)
      .firstOrNull;
}

class OfflineLeitung(final String _name) extends AsyncNotifier<OfflineStand> {
  Kartenspeicher get _speicher => ref.read(kartenspeicherProvider);

  @override
  Future<OfflineStand> build() async => OfflineStand(karten: await _meine());

  Future<List<GespeicherteKarte>> _meine() async => [
    for (final k in await _speicher.liste())
      if (k.name == _name) k,
  ];

  /// Both appearances: the second one shares every tile with the first and adds only its style.
  Future<void> laden(
    Grenzen grenzen,
    KartenEinstellungen e, {
    required bool dunkel,
  }) async {
    if (state.value?.anteil != null) return;
    var plan = OfflinePlan.fuer(grenzen, e);
    state = AsyncData(OfflineStand(anteil: 0, plan: plan));
    var gescheitert = false;
    try {
      for (final k in await _meine()) {
        await _speicher.loeschen(k.id);
      }
      for (final (i, modus) in [dunkel, !dunkel].indexed) {
        var fertig = false;
        while (!fertig) {
          try {
            await _speicher.laden(
              name: _name,
              stil: e.stil(dunkel: modus),
              dunkel: modus,
              grenzen: grenzen,
              stufe: plan.stufe,
              bytesMax: e.megabyteMax * 1000 * 1000,
              gleichzeitig: e.gleichzeitig,
              fortschritt: (f) {
                if (!ref.mounted) return;
                state = AsyncData(
                  OfflineStand(
                    anteil: i == 0 ? f * 0.9 : 0.9 + f * 0.1,
                    plan: plan,
                  ),
                );
              },
            );
            fertig = true;
          } on ZuGross {
            if (plan.stufe <= 0) throw const LadenFehlgeschlagen();
            plan = plan.groeber(grenzen);
          }
        }
      }
    } on LadenFehlgeschlagen {
      gescheitert = true;
    }
    if (!ref.mounted) return;
    state = AsyncData(
      OfflineStand(
        karten: await _meine(),
        plan: plan,
        fehlgeschlagen: gescheitert,
      ),
    );
  }

  Future<void> loeschen() async {
    for (final k in await _meine()) {
      await _speicher.loeschen(k.id);
    }
    if (ref.mounted) state = const AsyncData(OfflineStand());
  }
}

// The type of a family has no public name worth writing here
// ignore: specify_nonobvious_property_types
final offlineProvider =
    AsyncNotifierProvider.family<OfflineLeitung, OfflineStand, String>(
      OfflineLeitung.new,
    );
