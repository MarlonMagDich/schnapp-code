import 'package:flutter/widgets.dart';

/// Distances, in steps of 4.
abstract final class Abstand {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Left and right of every page.
  static const double seite = 18;
}

abstract final class Rundung {
  static const double ziffer = 4;
  static const double knopf = 8;
  static const double flaeche = 12;
  static const double blatt = 20;
}

abstract final class Mass {
  /// Smallest area to tap (Android 48, iOS 44).
  static const double tippen = 48;
  static const double knopf = 54;

  /// Outline of controls and of the selected state.
  static const double linie = 2;
}

BorderRadius rund(double radius) => BorderRadius.all(Radius.circular(radius));
