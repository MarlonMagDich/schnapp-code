import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';

/// Page with a map above and a sheet with controls below, everything within reach of the thumb. The sheet
/// always takes [anteil] of the height and scrolls: if it grew with its content, the map would move under the
/// finger that is drawing on it; [unten] always stays visible.
class KartenSeitenrahmen extends StatelessWidget {
  const new({
    required this.titel,
    required this.karte,
    required this.kinder,
    this.unten = const [],
    this.anteil = 0.5,
    this.schritt,
    this.aktionen,
    super.key,
  });

  final String titel;
  final Widget karte;
  final List<Widget> kinder;
  final List<Widget> unten;
  final double anteil;

  /// A new value starts the sheet at its top again.
  final Object? schritt;

  /// Buttons in the bar on top.
  final List<Widget>? aktionen;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(titel), actions: aktionen),
      body: LayoutBuilder(
        builder: (context, platz) => Column(
          children: [
            Expanded(child: karte),
            SizedBox(
              height: platz.maxHeight * anteil,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: farben.flaeche,
                  boxShadow: [
                    BoxShadow(color: farben.schatten, blurRadius: 12),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          key: ValueKey(schritt),
                          padding: const EdgeInsets.fromLTRB(
                            Abstand.seite,
                            Abstand.l,
                            Abstand.seite,
                            Abstand.s,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: kinder,
                          ),
                        ),
                      ),
                      if (unten.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            Abstand.seite,
                            Abstand.s,
                            Abstand.seite,
                            Abstand.m,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: Abstand.s,
                            children: unten,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Square button that floats on a map.
class KartenKnopf extends StatelessWidget {
  const new(this.icon, this.name, {required this.onPressed, super.key});

  final IconData icon;

  /// For the screen reader and a long press.
  final String name;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return IconButton(
      icon: Icon(icon, size: 24),
      tooltip: name,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(Mass.tippen),
        backgroundColor: farben.flaeche,
        disabledBackgroundColor: farben.flaeche,
        foregroundColor: farben.tinte,
        disabledForegroundColor: farben.gedaempft.withValues(alpha: 0.5),
        elevation: 3,
        shadowColor: farben.schatten,
        shape: RoundedRectangleBorder(borderRadius: rund(Rundung.knopf)),
      ),
    );
  }
}

/// Short text on a map, for example what to do or where the data come from.
class KartenHinweis extends StatelessWidget {
  const new(this.text, {this.onTap, this.klein = false, super.key});

  final String text;
  final VoidCallback? onTap;
  final bool klein;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final schild = DecoratedBox(
      decoration: BoxDecoration(
        color: farben.flaeche.withValues(alpha: klein ? 0.85 : 1),
        borderRadius: rund(Rundung.knopf),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: klein ? 6 : Abstand.m,
          vertical: klein ? 2 : Abstand.s,
        ),
        child: Text(
          text,
          // The map below has to stay visible with large text, too
          textScaler: MediaQuery.textScalerOf(context)
              .clamp(maxScaleFactor: klein ? 1.2 : 1.4),
          style: (klein ? Schrift.winzig : Schrift.klein).copyWith(
            color: farben.tinte,
            fontWeight: klein ? FontWeight.w500 : FontWeight.w700,
          ),
        ),
      ),
    );
    if (onTap == null) return schild;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Mass.tippen),
          child: Align(
            alignment: Alignment.bottomLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: schild,
          ),
        ),
      ),
    );
  }
}
