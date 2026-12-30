import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/thema.dart';
import 'package:schnapp/l10n/texte.dart';

/// One part in the look of the app. [text] is the text size, [ruhig] „Bewegung reduzieren“.
Widget rahmen(
  Widget kind, {
  bool dunkel = false,
  bool ruhig = false,
  double text = 1,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: dunkel ? themaDunkel() : themaHell(),
  locale: const Locale('de'),
  supportedLocales: Texte.supportedLocales,
  localizationsDelegates: Texte.localizationsDelegates,
  builder: (context, seite) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)),
    child: Bewegungsrahmen(weniger: ruhig, child: seite!),
  ),
  home: Scaffold(body: kind),
);

/// A phone of 390 × 844 points like the drafts.
void telefon(WidgetTester tester, {double breite = 390, double hoehe = 844}) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(breite, hoehe);
  addTearDown(tester.view.reset);
}

/// Loads the fonts of the app; without this, tests draw boxes instead of letters.
Future<void> schriftenLaden() async {
  final liste =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final familie in liste.cast<Map<String, dynamic>>()) {
    final lader = FontLoader(familie['family'] as String);
    for (final schrift
        in (familie['fonts'] as List).cast<Map<String, dynamic>>()) {
      lader.addFont(rootBundle.load(schrift['asset'] as String));
    }
    await lader.load();
  }
}
