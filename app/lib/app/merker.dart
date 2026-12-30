import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Small values that stay on this phone: settings, the last known account. Never anything secret.
abstract interface class Merker {
  String? lesen(String name);
  void merken(String name, String? wert);
}

/// For tests, and if the storage of the phone fails: forgotten when the app ends.
class FluechtigerMerker implements Merker {
  new([Map<String, String>? werte]) : werte = {...?werte};

  final Map<String, String> werte;

  @override
  String? lesen(String name) => werte[name];

  @override
  void merken(String name, String? wert) =>
      wert == null ? werte.remove(name) : werte[name] = wert;
}

class GeraeteMerker(final SharedPreferencesWithCache _ablage)
    implements Merker {
  /// Read completely before the first frame, so that the app starts in the chosen appearance.
  static Future<Merker> oeffnen() async => GeraeteMerker(
    await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    ),
  );

  @override
  String? lesen(String name) => _ablage.getString(name);

  @override
  void merken(String name, String? wert) =>
      (wert == null ? _ablage.remove(name) : _ablage.setString(name, wert))
          .ignore();
}

/// Replaced in `main` by the storage of the phone.
final merkerProvider = Provider<Merker>((_) => FluechtigerMerker());
