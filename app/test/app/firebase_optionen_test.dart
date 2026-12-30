import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/app/firebase_optionen.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('each platform gets its own app of the same project', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final android = firebaseOptionen();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final ios = firebaseOptionen();

    expect(android.appId, contains(':android:'));
    expect(ios.appId, contains(':ios:'));
    expect(ios.iosBundleId, 'com.mmd.schnapp');
    expect(android.projectId, ios.projectId);
  });

  test('the values for the closed Android app are the same', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final o = firebaseOptionen();
    final xml = File('android/app/src/main/res/values/firebase.xml')
        .readAsStringSync();
    for (final MapEntry(key: name, value: wert) in {
      'google_app_id': o.appId,
      'gcm_defaultSenderId': o.messagingSenderId,
      'google_api_key': o.apiKey,
      'project_id': o.projectId,
      'google_storage_bucket': o.storageBucket,
    }.entries) {
      expect(xml, contains('<string name="$name" translatable="false">$wert<'));
    }
  });
}
