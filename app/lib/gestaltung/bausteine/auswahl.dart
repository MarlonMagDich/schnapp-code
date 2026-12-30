import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';

/// Two to four choices in a grey track; below each other when the text is large.
class Umschalter<T> extends StatelessWidget {
  const new({
    required this.werte,
    required this.wert,
    required this.onChanged,
    super.key,
  });

  final Map<T, String> werte;
  final T wert;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final gross = grosseSchrift(context);
    final teile = [
      for (final MapEntry(key: eintrag, value: text) in werte.entries)
        Semantics(
          inMutuallyExclusiveGroup: true,
          checked: eintrag == wert,
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onChanged == null ? null : () => onChanged!(eintrag),
            child: AnimatedContainer(
              duration: Dauer.schnell,
              constraints: const BoxConstraints(minHeight: Mass.tippen),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(
                horizontal: Abstand.s,
                vertical: Abstand.xs,
              ),
              decoration: BoxDecoration(
                color: eintrag == wert ? farben.tinte : null,
                borderRadius: rund(Rundung.knopf),
              ),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: Schrift.klein.copyWith(
                  fontSize: 15,
                  fontWeight: eintrag == wert
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: eintrag == wert ? farben.grund : farben.tinte,
                ),
              ),
            ),
          ),
        ),
    ];
    return Container(
      padding: const EdgeInsets.all(Abstand.xs),
      decoration: BoxDecoration(
        color: farben.flaeche2,
        borderRadius: rund(Rundung.flaeche),
      ),
      child: gross
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: teile,
            )
          : Row(children: [for (final teil in teile) Expanded(child: teil)]),
    );
  }
}

/// Small word on a ground: „1× pro Runde“, „Geändert“.
class Plakette extends StatelessWidget {
  const new(this.text, {this.betont = false, this.icon, super.key});

  final String text;
  final bool betont;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final farbe = betont ? farben.aufAkzent : farben.tinte;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: betont ? farben.akzent : farben.flaeche2,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Abstand.m,
          vertical: Abstand.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: farbe),
              const SizedBox(width: Abstand.xs),
            ],
            Flexible(
              child: Text(text, style: Schrift.winzig.copyWith(color: farbe)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Chip that can be switched on and off; on = tick plus colour.
class WahlChip extends StatelessWidget {
  const new(
    this.text, {
    required this.gewaehlt,
    required this.onChanged,
    super.key,
  });

  final String text;
  final bool gewaehlt;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) =>
      FilterChip(label: Text(text), selected: gewaehlt, onSelected: onChanged);
}

class Reiter {
  const new(this.text, this.icon, this.iconAktiv, {this.neu = 0});

  final String text;
  final IconData icon;

  /// Filled version: the open tab is told by shape and weight, not only by colour.
  final IconData iconAktiv;
  final int neu;
}

/// Tabs at the bottom.
class Reiterleiste extends StatelessWidget {
  const new({
    required this.reiter,
    required this.offen,
    required this.onChanged,
    super.key,
  });

  final List<Reiter> reiter;
  final int offen;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: farben.flaeche,
        border: Border(top: BorderSide(color: farben.rand)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: 64,
          backgroundColor: Colors.transparent,
          indicatorColor: Colors.transparent,
          iconTheme: WidgetStateProperty.resolveWith(
            (z) => IconThemeData(
              size: 26,
              color: z.contains(WidgetState.selected)
                  ? farben.akzent
                  : farben.gedaempft,
            ),
          ),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (z) => z.contains(WidgetState.selected)
                ? Schrift.winzig.copyWith(
                    color: farben.akzent,
                    fontWeight: FontWeight.w800,
                  )
                : Schrift.winzig.copyWith(color: farben.gedaempft),
          ),
        ),
        child: NavigationBar(
          selectedIndex: offen,
          onDestinationSelected: onChanged,
          destinations: [
            for (final r in reiter)
              NavigationDestination(
                label: r.text,
                icon: _mitZahl(r, r.icon, farben),
                selectedIcon: _mitZahl(r, r.iconAktiv, farben),
              ),
          ],
        ),
      ),
    );
  }

  Widget _mitZahl(Reiter r, IconData icon, Farben farben) => Badge(
    isLabelVisible: r.neu > 0,
    backgroundColor: farben.gefahr,
    textColor: farben.aufTeam,
    textStyle: Schrift.winzig,
    label: Text(r.neu > 99 ? '99+' : '${r.neu}'),
    child: Icon(icon),
  );
}

/// Two or three choices with a symbol, side by side; below each other when the text is large.
class SymbolWahl<T> extends StatelessWidget {
  const new({
    required this.werte,
    required this.wert,
    required this.onChanged,
    super.key,
  });

  final Map<T, (String, IconData)> werte;
  final T wert;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final gross = grosseSchrift(context);
    final teile = [
      for (final MapEntry(key: eintrag, value: (text, icon)) in werte.entries)
        Semantics(
          inMutuallyExclusiveGroup: true,
          checked: eintrag == wert,
          button: true,
          child: Material(
            color: eintrag == wert ? farben.flaeche2 : farben.flaeche,
            shape: RoundedRectangleBorder(
              borderRadius: rund(Rundung.flaeche),
              side: BorderSide(
                color: eintrag == wert ? farben.akzent : farben.gedaempft,
                width: eintrag == wert ? Mass.linie : 1,
              ),
            ),
            child: InkWell(
              borderRadius: rund(Rundung.flaeche),
              onTap: onChanged == null ? null : () => onChanged!(eintrag),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: Mass.tippen),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Abstand.xs,
                    vertical: Abstand.s,
                  ),
                  child: Flex(
                    direction: gross ? Axis.horizontal : Axis.vertical,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        size: 24,
                        color: eintrag == wert ? farben.akzent : farben.tinte,
                      ),
                      const SizedBox.square(dimension: Abstand.xs),
                      Flexible(
                        flex: gross ? 1 : 0,
                        child: Text(
                          text,
                          textAlign: TextAlign.center,
                          style: Schrift.klein.copyWith(
                            fontWeight: eintrag == wert
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: farben.tinte,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
    if (gross) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Abstand.s,
        children: teile,
      );
    }
    return Row(
      spacing: Abstand.s,
      children: [for (final teil in teile) Expanded(child: teil)],
    );
  }
}
