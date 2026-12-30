import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Apps of the Firebase project `schnapp-1`. These values are identifiers that ship in every app,
/// not secrets. Analytics is not part of the app: never add `firebase_analytics`.
FirebaseOptions firebaseOptionen() => switch (defaultTargetPlatform) {
  TargetPlatform.android => _android,
  TargetPlatform.iOS => _ios,
  final andere => throw UnsupportedError('No Firebase app for $andere'),
};

const _android = FirebaseOptions(
  apiKey: 'AIzaSyD9Cme7ESDykxxl1_tiJbVJGHlkztG3w4U',
  appId: '1:1030680540182:android:ad486c7628e3f09b277137',
  messagingSenderId: '1030680540182',
  projectId: 'schnapp-1',
  storageBucket: 'schnapp-1.firebasestorage.app',
);

const _ios = FirebaseOptions(
  apiKey: 'AIzaSyCJNGgghEdcea10Rif5Q0tqPF0VU6ci_Gs',
  appId: '1:1030680540182:ios:3c070d81d0b9d967277137',
  messagingSenderId: '1030680540182',
  projectId: 'schnapp-1',
  storageBucket: 'schnapp-1.firebasestorage.app',
  iosBundleId: 'com.mmd.schnapp',
  iosClientId: '1030680540182-6cg82tdkq9386sm6mldlgnao84ljrmdt.apps.googleusercontent.com',
);

/// The project's OAuth client for the server: with it Google issues sign-ins that Firebase accepts.
const googleServerId =
    '1030680540182-dkbd5pmr0msecspgn6ecec3837b4d7i5.apps.googleusercontent.com';
