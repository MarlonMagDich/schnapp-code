import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:schnapp/gestaltung/signal.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:timezone/timezone.dart' as tz;

/// Somebody tapped a notification or its button; `text`: what they wrote there.
typedef Getippt = ({
  String spiel,
  MitteilungsAktion aktion,
  int? thema,
  int? frage,
  String? text,
});

/// Shows notifications on the phone. Replaced in tests.
abstract interface class MitteilungsAusgabe {
  /// Channels and buttons. [getippt] is missing in the background, where nobody can tap.
  Future<void> einrichten(
    Texte t,
    SignalEinstellung e, {
    void Function(Getippt)? getippt,
  });

  /// The channels once the settings of sound and vibration have changed.
  Future<void> kanaele(Texte t, SignalEinstellung e);
  Future<void> zeigen(Texte t, Mitteilung m, SignalEinstellung e);
  Future<void> planen(
    Texte t,
    Mitteilung m,
    DateTime wann,
    SignalEinstellung e,
  );

  /// Removes shown and planned ones; [Thema.zeitFrage] means the reminders of all questions.
  Future<void> entfernen(Iterable<int> themen);

  /// Data of the push messages an iPhone is showing by itself. Android: none, there the app shows them.
  Future<List<Map<String, dynamic>>> gezeigtePushs();

  /// Whether planned ones come to the second. Android delays them without a special permission.
  Future<bool> genau();

  /// Opens the page of the settings where that is allowed.
  Future<void> genauErlauben();
}

class GeraeteAusgabe implements MitteilungsAusgabe {
  final _dienst = FlutterLocalNotificationsPlugin();
  bool _bereit = false;

  /// On iPhones the text written in the notification of a push message, see `AppDelegate.swift`.
  static const _antworten = MethodChannel('schnapp/antwort');

  AndroidFlutterLocalNotificationsPlugin? get _android => _dienst
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<void> einrichten(
    Texte t,
    SignalEinstellung e, {
    void Function(Getippt)? getippt,
  }) async {
    if (_bereit) return;
    void melden(NotificationResponse antwort) {
      final wert = lesen(antwort.payload, antwort.id, antwort.input);
      if (wert != null) getippt?.call(wert);
    }

    await _dienst.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_launcher_monochrome'),
        iOS: DarwinInitializationSettings(
          // Asked for elsewhere, with an explanation
          requestAlertPermission: false,
          requestSoundPermission: false,
          requestBadgePermission: false,
          notificationCategories: kategorien(t),
        ),
      ),
      onDidReceiveNotificationResponse: getippt == null ? null : melden,
    );
    _bereit = true;
    await kanaele(t, e);
    if (getippt == null) return;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await _toeneAblegen();
      _antworten.setMethodCallHandler((ruf) async {
        if (ruf.arguments case {
          'daten': final Map<Object?, Object?> daten,
          'text': final String x,
        }) {
          _iosAntwort(daten, x, getippt);
        }
      });
      // Written before the app was running
      if (await _antworten.invokeMapMethod<Object?, Object?>('abholen') case {
        'daten': final Map<Object?, Object?> daten,
        'text': final String x,
      }) {
        _iosAntwort(daten, x, getippt);
      }
    }
    final start = await _dienst.getNotificationAppLaunchDetails();
    if (start != null && start.didNotificationLaunchApp) {
      if (start.notificationResponse case final antwort?) melden(antwort);
    }
  }

  static void _iosAntwort(
    Map<Object?, Object?> daten,
    String text,
    void Function(Getippt) an,
  ) => an((
    spiel: '${daten['spiel']}',
    aktion: MitteilungsAktion.chat,
    thema: int.tryParse('${daten['nr']}'),
    frage: null,
    text: text,
  ));

  static String _merken(Mitteilung m) => jsonEncode({
    'spiel': m.spiel,
    'aktion': m.aktion.name,
    'frage': ?m.frage,
  });

  static Getippt? lesen(String? gemerkt, int? thema, String? text) {
    try {
      final werte = jsonDecode(gemerkt ?? '') as Map<String, dynamic>;
      return (
        spiel: werte['spiel'] as String,
        aktion: MitteilungsAktion.values.byName(werte['aktion'] as String),
        thema: thema,
        frage: werte['frage'] as int?,
        text: text,
      );
    } on Object {
      return null; // of an older version of the app
    }
  }

  @override
  Future<void> kanaele(Texte t, SignalEinstellung e) async {
    final android = _android;
    if (!_bereit || android == null) return;
    for (final (id, name) in [
      ('mit_ton', t.kanalMitTon),
      ('ohne_ton', t.kanalOhneTon),
    ]) {
      await android.createNotificationChannelGroup(
        AndroidNotificationChannelGroup(id, name),
      );
    }
    final soll = Kanal.alle(e);
    final ids = {for (final k in soll) k.id};
    for (final alt
        in await android.getNotificationChannels() ??
            const <AndroidNotificationChannel>[]) {
      if (alt.id.startsWith(Kanal.vorsatz) && !ids.contains(alt.id)) {
        await android.deleteNotificationChannel(channelId: alt.id);
      }
    }
    for (final k in soll) {
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          k.id,
          t.mitteilungArt(k.schalter.name),
          groupId: k.ton ? 'mit_ton' : 'ohne_ton',
          importance: k.schalter.stufe.wichtig,
          playSound: k.ton,
          sound: k.ton ? RawResourceAndroidNotificationSound(k.klang) : null,
          enableVibration: k.vibration,
          vibrationPattern: k.vibration ? k.muster : null,
        ),
      );
    }
  }

  @override
  Future<void> zeigen(Texte t, Mitteilung m, SignalEinstellung e) =>
      _dienst.show(
        id: m.thema,
        title: m.titel,
        body: m.text,
        notificationDetails: aussehen(t, m, e),
        payload: _merken(m),
      );

  @override
  Future<void> planen(
    Texte t,
    Mitteilung m,
    DateTime wann,
    SignalEinstellung e,
  ) async => await _dienst.zonedSchedule(
    id: m.thema,
    title: m.titel,
    body: m.text,
    scheduledDate: tz.TZDateTime.from(wann, tz.UTC),
    notificationDetails: aussehen(t, m, e),
    androidScheduleMode: await genau()
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle,
    payload: _merken(m),
  );

  @override
  Future<bool> genau() async {
    final android = _android;
    return android == null ||
        (await android.canScheduleExactNotifications() ?? false);
  }

  @override
  Future<void> genauErlauben() async =>
      await _android?.requestExactAlarmsPermission();

  @override
  Future<void> entfernen(Iterable<int> themen) async {
    final ids = themen.toSet();
    if (ids.contains(Thema.zeitFrage)) {
      for (final id in [
        for (final n in await _dienst.pendingNotificationRequests()) n.id,
        for (final n in await _dienst.getActiveNotifications()) ?n.id,
      ]) {
        if (Thema.meint(Thema.zeitFrage, id)) ids.add(id);
      }
    }
    for (final id in ids) {
      await _dienst.cancel(id: id);
    }
  }

  @override
  Future<List<Map<String, dynamic>>> gezeigtePushs() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return const [];
    final liste = await _antworten.invokeListMethod<Map<Object?, Object?>>(
      'gezeigt',
    );
    return [
      for (final daten in liste ?? const <Map<Object?, Object?>>[])
        daten.cast<String, dynamic>(),
    ];
  }

  static NotificationDetails aussehen(
    Texte t,
    Mitteilung m,
    SignalEinstellung e,
  ) {
    final k = Kanal.von(m.schalter, e, leise: m.leise, alarm: m.alarm);
    final knopf = t.mitteilungKnopf(m.aktion.name);
    return NotificationDetails(
      android: AndroidNotificationDetails(
        k.id,
        t.mitteilungArt(k.schalter.name),
        importance: m.schalter.stufe.wichtig,
        priority: m.schalter.stufe.vorrang,
        // The same text for everybody who looks at the locked phone: it gives nothing away
        visibility: NotificationVisibility.public,
        playSound: k.ton,
        enableVibration: k.vibration,
        onlyAlertOnce: m.schalter == Schalter.zeit,
        actions: [
          if (m.aktion != MitteilungsAktion.oeffnen)
            AndroidNotificationAction(
              m.aktion.name,
              knopf,
              showsUserInterface: true,
              inputs: [
                if (m.aktion == MitteilungsAktion.chat)
                  AndroidNotificationActionInput(label: t.mitteilungEingabe),
              ],
            ),
        ],
      ),
      iOS: DarwinNotificationDetails(
        presentSound: k.ton || k.vibration,
        // Without any sound an iPhone does not vibrate either
        sound: k.ton
            ? k.schalter.signal.datei
            : k.vibration
            ? stille
            : null,
        threadIdentifier: m.spiel,
        categoryIdentifier: m.aktion.name,
        interruptionLevel: m.schalter.stufe.unterbrechung,
      ),
    );
  }

  static const stille = 'stille.wav';

  /// One category per action; the server names it in its message.
  static List<DarwinNotificationCategory> kategorien(Texte t) => [
    for (final a in MitteilungsAktion.values)
      DarwinNotificationCategory(
        a.name,
        actions: [
          if (a == MitteilungsAktion.chat)
            DarwinNotificationAction.text(
              a.name,
              t.mitteilungKnopf(a.name),
              buttonTitle: t.chatSenden,
              placeholder: t.mitteilungEingabe,
              options: {DarwinNotificationActionOption.foreground},
            )
          else if (a != MitteilungsAktion.oeffnen)
            DarwinNotificationAction.plain(
              a.name,
              t.mitteilungKnopf(a.name),
              options: {DarwinNotificationActionOption.foreground},
            ),
        ],
      ),
  ];

  /// iOS looks for the sounds of notifications in this folder of the app, not among the assets of Flutter.
  static Future<void> _toeneAblegen() async {
    final ordner = Directory('${(await getLibraryDirectory()).path}/Sounds');
    await ordner.create(recursive: true);
    for (final name in {
      stille,
      for (final s in Schalter.values) s.signal.datei,
    }) {
      final daten = await rootBundle.load('toene/$name');
      final datei = File('${ordner.path}/$name');
      if (datei.existsSync() && datei.lengthSync() == daten.lengthInBytes) {
        continue;
      }
      await datei.writeAsBytes(
        daten.buffer.asUint8List(daten.offsetInBytes, daten.lengthInBytes),
      );
    }
  }
}
