import 'package:intl/intl.dart';
import 'package:schnapp/l10n/texte.dart';

/// „400 m“, „1,5 km“.
String entfernungText(Texte t, double meter) => meter < 1000
    ? t.entfernungMeter('${meter.round()}')
    : t.entfernungKilometer(
        NumberFormat(
          meter < 10000 ? '#,##0.#' : '#,##0',
          'de',
        ).format(meter / 1000),
      );

/// „0,35 km²“, „9 km²“, „1.200 km²“: as exact as it helps to compare.
String flaecheText(Texte t, double quadratmeter) {
  final km2 = quadratmeter / 1e6;
  return t.flaecheKilometer(
    NumberFormat(
      km2 < 1
          ? '0.##'
          : km2 < 10
          ? '0.#'
          : '#,##0',
      'de',
    ).format(km2),
  );
}
