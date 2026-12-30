import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';

ThemeData themaHell() => _thema(Farben.hell, Brightness.light);
ThemeData themaDunkel() => _thema(Farben.dunkel, Brightness.dark);

ThemeData _thema(Farben f, Brightness helligkeit) {
  final schema =
      (helligkeit == Brightness.light
              ? const ColorScheme.light()
              : const ColorScheme.dark())
          .copyWith(
            primary: f.akzent,
            onPrimary: f.aufAkzent,
            secondary: f.akzent,
            onSecondary: f.aufAkzent,
            surface: f.grund,
            onSurface: f.tinte,
            onSurfaceVariant: f.gedaempft,
            surfaceContainerLow: f.flaeche,
            surfaceContainer: f.flaeche2,
            surfaceContainerHigh: f.flaeche,
            surfaceContainerHighest: f.flaeche2,
            outline: f.gedaempft,
            outlineVariant: f.rand,
            error: f.gefahr,
            onError: f.aufTeam,
            inverseSurface: f.tafel,
            onInverseSurface: f.aufTafel,
            surfaceTint: Colors.transparent,
          );
  final knopfform = RoundedRectangleBorder(borderRadius: rund(Rundung.knopf));
  const knopfmass = Size(Mass.tippen, Mass.knopf);
  const knopfrand = EdgeInsets.symmetric(
    horizontal: Abstand.l,
    vertical: Abstand.m,
  );

  OutlineInputBorder rahmen(Color farbe) => OutlineInputBorder(
    borderRadius: rund(Rundung.knopf),
    borderSide: BorderSide(color: farbe, width: Mass.linie),
  );

  return ThemeData(
    colorScheme: schema,
    extensions: [f],
    fontFamily: schriftart,
    scaffoldBackgroundColor: f.grund,
    // Flat look: pressing shows by the shrinking of [Knopf], not by a wave
    splashFactory: InkSparkle.splashFactory,
    textTheme: TextTheme(
      displaySmall: Schrift.gross,
      headlineMedium: Schrift.titel,
      titleLarge: Schrift.abschnitt,
      titleMedium: Schrift.zeile,
      bodyLarge: Schrift.text,
      bodyMedium: Schrift.text,
      bodySmall: Schrift.klein.copyWith(color: f.gedaempft),
      labelLarge: Schrift.zeile,
      labelMedium: Schrift.klein,
      labelSmall: Schrift.winzig,
    ).apply(bodyColor: f.tinte, displayColor: f.tinte),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: SeitenWechsel(),
        TargetPlatform.iOS: SeitenWechsel(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: f.grund,
      foregroundColor: f.tinte,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: Schrift.abschnitt.copyWith(color: f.tinte),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: knopfmass,
        padding: knopfrand,
        shape: knopfform,
        textStyle: Schrift.zeile,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: knopfmass,
        padding: knopfrand,
        shape: knopfform,
        foregroundColor: f.tinte,
        textStyle: Schrift.zeile,
        side: BorderSide(color: f.gedaempft, width: Mass.linie),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(Mass.tippen, Mass.tippen),
        shape: knopfform,
        textStyle: Schrift.zeile,
      ),
    ),
    dividerTheme: DividerThemeData(color: f.rand, thickness: 1, space: 1),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: f.flaeche,
      dragHandleColor: f.gedaempft,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(Rundung.blatt),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: f.flaeche,
      shape: RoundedRectangleBorder(borderRadius: rund(Rundung.blatt)),
      titleTextStyle: Schrift.abschnitt.copyWith(color: f.tinte),
      contentTextStyle: Schrift.text.copyWith(color: f.tinte),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: Abstand.seite),
      minTileHeight: 52,
      iconColor: f.tinte,
      titleTextStyle: Schrift.zeile.copyWith(color: f.tinte),
      subtitleTextStyle: Schrift.klein.copyWith(color: f.gedaempft),
      leadingAndTrailingTextStyle: Schrift.text.copyWith(color: f.gedaempft),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: f.flaeche2,
      selectedColor: f.akzent,
      checkmarkColor: f.aufAkzent,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: Schrift.klein.copyWith(
        color: WidgetStateColor.resolveWith(
          (z) => z.contains(WidgetState.selected) ? f.aufAkzent : f.tinte,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: f.flaeche,
      contentPadding: const EdgeInsets.all(Abstand.l),
      labelStyle: Schrift.text.copyWith(color: f.gedaempft),
      hintStyle: Schrift.text.copyWith(color: f.gedaempft),
      helperStyle: Schrift.klein.copyWith(color: f.gedaempft),
      errorStyle: Schrift.klein.copyWith(color: f.gefahr),
      helperMaxLines: 4,
      errorMaxLines: 4,
      enabledBorder: rahmen(f.gedaempft),
      disabledBorder: rahmen(f.rand),
      focusedBorder: rahmen(f.akzent),
      errorBorder: rahmen(f.gefahr),
      focusedErrorBorder: rahmen(f.gefahr),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 6,
      activeTrackColor: f.akzent,
      inactiveTrackColor: f.rand,
      thumbColor: f.akzent,
      overlayColor: f.akzent.withValues(alpha: 0.16),
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 12,
        elevation: 0,
        pressedElevation: 0,
      ),
      valueIndicatorColor: f.tafel,
      valueIndicatorTextStyle: Schrift.klein.copyWith(color: f.aufTafel),
    ),
    switchTheme: SwitchThemeData(
      // The tick tells the state without colour
      thumbIcon: WidgetStateProperty.resolveWith(
        (z) => Icon(
          z.contains(WidgetState.selected) ? Icons.check : Icons.close,
          color: z.contains(WidgetState.selected) ? f.akzent : f.flaeche2,
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: f.tafel,
      contentTextStyle: Schrift.text.copyWith(color: f.aufTafel),
      shape: RoundedRectangleBorder(borderRadius: rund(Rundung.flaeche)),
    ),
  );
}
