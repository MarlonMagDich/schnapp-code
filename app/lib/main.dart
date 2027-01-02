import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/app/app.dart';
import 'package:schnapp/app/firebase_optionen.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/gestaltung/schrift.dart';
import 'package:schnapp/mitteilung/hintergrund.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  lizenzenAnmelden();
  await _firebaseStarten();
  final merker = await _merkerOeffnen();
  runApp(
    ProviderScope(
      overrides: [merkerProvider.overrideWithValue(merker)],
      child: const SchnappApp(),
    ),
  );
}

/// Settings that cannot be read must not keep the app from starting.
Future<Merker> _merkerOeffnen() async {
  try {
    return await GeraeteMerker.oeffnen();
  } on Object catch (fehler, stapel) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: fehler, stack: stapel, library: 'schnapp'),
    );
    return FluechtigerMerker();
  }
}

/// A failure is reported and the app starts anyway; then nobody can sign in.
Future<void> _firebaseStarten() async {
  try {
    await Firebase.initializeApp(options: firebaseOptionen());
    FirebaseMessaging.onBackgroundMessage(pushImHintergrund);
  } on Object catch (fehler, stapel) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: fehler, stack: stapel, library: 'schnapp'),
    );
  }
}
