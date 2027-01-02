import 'dart:ui';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/gestaltung/signalgeber.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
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
  );
}

/// Takes away what is out of date and, on Android, shows the new one; an iPhone has done that itself.
@visibleForTesting
Future<void> verarbeiten(
  Map<String, dynamic> daten,
  MitteilungsAusgabe ausgabe,
  Merker merker,
) async {
  final t = lookupTexte(const Locale('de'));
  final klang = SignalEinstellungen.lesen(merker);
  await ausgabe.einrichten(t, klang);
  await ausgabe.entfernen(Mitteilung.ueberholt(daten));
  if (defaultTargetPlatform != TargetPlatform.android) return;
  final m = Mitteilung.von(daten);
  if (m == null) return;
  if (AusgeschalteteMitteilungen.lesen(merker).contains(m.schalter)) return;
  await ausgabe.zeigen(t, m, klang);
}
