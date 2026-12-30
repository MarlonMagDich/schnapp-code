import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const schriftart = 'Overpass';

/// Digits of equal width: numbers that change must not jump.
const gleichBreit = [FontFeature.tabularFigures()];

/// Sizes from the drafts; the system's text size is applied on top.
abstract final class Schrift {
  static const gross = _S(44, FontWeight.w800, 1.05);
  static const titel = _S(30, FontWeight.w700, 1.15);
  static const abschnitt = _S(22, FontWeight.w700, 1.2);
  static const zeile = _S(17, FontWeight.w600, 1.3);
  static const text = _S(16, FontWeight.w400, 1.4);
  static const klein = _S(14, FontWeight.w500, 1.35);
  static const winzig = _S(12, FontWeight.w600, 1.3);
}

class _S extends TextStyle {
  const new(double groesse, FontWeight staerke, double hoehe)
    : super(
        fontFamily: schriftart,
        fontSize: groesse,
        fontWeight: staerke,
        height: hoehe,
        leadingDistribution: TextLeadingDistribution.even,
      );
}

/// Shows the font licence in the app's licence page (condition of the OFL).
void lizenzenAnmelden() => LicenseRegistry.addLicense(() async* {
  yield LicenseEntryWithLineBreaks(const [
    schriftart,
  ], await rootBundle.loadString('schrift/OFL.txt'));
});
