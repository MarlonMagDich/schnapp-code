import 'dart:ui';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
import 'package:schnapp/mitteilung/buch.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';

/// A push message while the app is not in front, in an isolate of its own, also with the app closed.
@pragma('vm:entry-point')
Future<void> pushImHintergrund(RemoteMessage nachricht) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  // Opened anew for every message: the app may have changed the settings meanwhile
  await verarbeiten(
    nachricht.data,
    GeraeteAusgabe(),
    await GeraeteMerker.oeffnen(),
    MitteilungsBuch(GeraeteBuchAblage()),
  );
}

/// Takes away what is out of date and, on Android, shows the new one; an iPhone has done that itself. Messages
/// may arrive in the wrong order and at the same time as the app opens: for every subject only what is newer than
/// the last one counts, and nobody else comes between looking that up and the notification.
@visibleForTesting
Future<void> verarbeiten(
  Map<String, dynamic> daten,
  MitteilungsAusgabe ausgabe,
  Merker merker,
  MitteilungsBuch buch,
) async {
  final t = lookupTexte(const Locale('de'));
  final klang = SignalEinstellungen.lesen(merker);
  final spiel = '${daten['spiel']}';
  final folge = Mitteilung.folge(daten);
  await ausgabe.einrichten(t, klang);
  await buch.allein(() async {
    final weg = await buch.offen(spiel, Mitteilung.ueberholt(daten), folge);
    await ausgabe.entfernen(weg);
    await buch.angewandt(spiel, weg, folge);
    final m = Mitteilung.von(daten);
    if (m == null) return;
    final ereignisse = MitteilungsBuch.ereignisse(daten);
    if (defaultTargetPlatform == TargetPlatform.android) {
      if ((await buch.offen(spiel, [m.thema], folge)).isEmpty) return;
      await buch.angewandt(spiel, [m.thema], folge);
      if (AusgeschalteteMitteilungen.lesen(merker).contains(m.schalter)) return;
      // The app has told it itself, and the message comes late
      var neu = ereignisse.isEmpty;
      for (final e in ereignisse) {
        neu = neu || !await buch.kennt(e);
      }
      if (!neu) return;
      await ausgabe.zeigen(t, m, klang);
    } else {
      await buch.angewandt(spiel, [m.thema], folge);
    }
    for (final e in ereignisse) {
      await buch.gesagt(e);
    }
  });
}
