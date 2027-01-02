import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';

Mitteilung mitteilung(
  Schalter schalter, {
  MitteilungsAktion aktion = MitteilungsAktion.oeffnen,
  bool leise = false,
}) => Mitteilung(
  spiel: 's1',
  thema: 1,
  titel: 'T',
  text: 'X',
  schalter: schalter,
  aktion: aktion,
  leise: leise,
);

void main() {
  final t = lookupTexte(const Locale('de'));
  const normal = SignalEinstellung();

  test('every channel has its sound among the resources of Android', () {
    const ordner = 'android/app/src/main/res/raw';
    final klaenge = {for (final k in Kanal.alle(normal)) '${k.klang}.wav'};
    final da = {
      for (final d in Directory(ordner).listSync()) d.uri.pathSegments.last,
    }..remove('keep.xml');
    expect(da, klaenge);
    for (final s in Schalter.values) {
      final klang = Kanal.von(s, normal, leise: false).klang;
      expect(
        File('$ordner/$klang.wav').readAsBytesSync(),
        File('toene/${s.signal.datei}').readAsBytesSync(),
        reason: s.name,
      );
    }
    expect(File('toene/${GeraeteAusgabe.stille}').existsSync(), isTrue);
  });

  test('the hiding place is silent, except in an emergency', () {
    for (final s in Schalter.values) {
      final k = Kanal.von(s, normal, leise: true);
      expect(k.ton, isFalse, reason: s.name);
      expect(k.vibration, isTrue);
      expect(Kanal.von(s, normal, leise: false).ton, isTrue);
    }
    // That setting is for the app in front only
    final laut = normal.copyWith(tonImVersteck: true);
    expect(Kanal.von(Schalter.frage, laut, leise: true).ton, isFalse);
    // The call for help sounds whatever is set; its end is an ordinary one
    final aus = normal.copyWith(ton: false, vibration: false);
    for (final leise in const [false, true]) {
      Kanal notfall({required bool alarm}) =>
          Kanal.von(Schalter.notfall, aus, leise: leise, alarm: alarm);
      expect(notfall(alarm: true).ton, isTrue);
      expect(notfall(alarm: false).ton, isFalse);
      expect(Kanal.alle(aus), contains(notfall(alarm: true)));
    }
    final ruf = Mitteilung.von(const {
      'nr': '13',
      'schalter': 'notfall',
      'leise': '1',
      'alarm': '1',
    })!;
    final details = GeraeteAusgabe.aussehen(t, ruf, aus);
    expect(details.android!.playSound, isTrue);
    expect(details.iOS!.sound, Signal.notfall.datei);
  });

  test('a channel for every combination the settings need, no more', () {
    expect(Kanal.alle(normal), hasLength(Schalter.values.length * 2));
    expect(
      Kanal.alle(normal.copyWith(ton: false)),
      hasLength(Schalter.values.length + 1),
    );
    final ids = {
      for (final ton in const [true, false])
        for (final vibration in const [true, false])
          for (final k in Kanal.alle(
            normal.copyWith(ton: ton, vibration: vibration),
          ))
            k.id,
    };
    expect(ids, hasLength(Schalter.values.length * 4));
  });

  test('how urgent it is on both systems, and the button', () {
    final details = GeraeteAusgabe.aussehen(
      t,
      mitteilung(Schalter.chat, aktion: MitteilungsAktion.chat),
      normal,
    );
    expect(details.android!.importance, Importance.defaultImportance);
    expect(details.android!.actions!.single.title, 'Antworten');
    expect(details.android!.actions!.single.inputs, hasLength(1));
    expect(details.iOS!.interruptionLevel, InterruptionLevel.active);
    final leise = GeraeteAusgabe.aussehen(
      t,
      mitteilung(Schalter.frage, leise: true),
      normal,
    );
    expect(leise.android!.importance, Importance.high);
    expect(leise.android!.playSound, isFalse);
    expect(leise.android!.actions, isEmpty);
    expect(leise.iOS!.interruptionLevel, InterruptionLevel.timeSensitive);
    expect(leise.iOS!.sound, GeraeteAusgabe.stille);
    expect(
      {for (final k in GeraeteAusgabe.kategorien(t)) k.identifier},
      {for (final a in MitteilungsAktion.values) a.name},
    );
  });

  test('reads what the server sends and survives what it does not know', () {
    final m = Mitteilung.von(const {
      'spiel': 's1',
      'art': 'frage_foto',
      'nr': '1',
      'schalter': 'frage',
      'aktion': 'foto',
      'titel': 'Foto gefragt',
      'text': 'X',
      'leise': '1',
    })!;
    expect(
      (m.thema, m.schalter, m.aktion, m.leise),
      (1, Schalter.frage, MitteilungsAktion.foto, true),
    );
    expect(Mitteilung.von(const {'spiel': 's1', 'weg': '1,20'}), isNull);
    expect(Mitteilung.ueberholt(const {'weg': '1,20,x'}), {1, 20});
    expect(Mitteilung.ueberholt(const {}), isEmpty);
    expect(
      Mitteilung.von(const {'nr': '1', 'schalter': 'neu', 'aktion': 'x'}),
      isNull,
    );
    expect(GeraeteAusgabe.lesen('kein json', 1, null), isNull);
  });
}
