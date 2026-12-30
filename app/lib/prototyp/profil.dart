import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// How often and how precisely the phone is located.
enum OrtungsProfil {
  normal(Duration(seconds: 5)),
  sparsam(Duration(seconds: 30));

  new(this.intervall);

  /// Android asks for this interval; iOS has none and thins out on recording.
  final Duration intervall;

  /// No distance filter: standing still must not look like a gap.
  LocationSettings einstellungen({
    required String titel,
    required String text,

    /// Another interval than the one of the profile (`ortung_plan.dart`).
    Duration? alle,
  }) => switch (defaultTargetPlatform) {
    TargetPlatform.android => AndroidSettings(
      intervalDuration: alle ?? intervall,
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: titel,
        notificationText: text,
        notificationChannelName: 'Ortung',
        notificationIcon: const AndroidResource(name: 'ortung'),
        setOngoing: true,
        // Saving relies on the wake-ups of the location service alone
        enableWakeLock: this == normal,
      ),
    ),
    // `best` keeps GPS on, `high` allows 10 m and lets iOS save
    TargetPlatform.iOS => AppleSettings(
      accuracy: this == normal ? LocationAccuracy.best : LocationAccuracy.high,
      activityType: ActivityType.fitness,
      showBackgroundLocationIndicator: true,
    ),
    _ => const LocationSettings(),
  };
}
