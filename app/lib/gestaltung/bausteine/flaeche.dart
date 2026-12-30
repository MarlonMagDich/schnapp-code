import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';

/// Grey panel, or an outlined tile when it can be tapped. [gewaehlt] shows the blue outline
/// and a tick, so the choice is not told by colour alone.
class Flaeche extends StatelessWidget {
  const new({
    required this.child,
    this.onTap,
    this.gewaehlt = false,
    this.polster = const EdgeInsets.all(Abstand.l),
    super.key,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool gewaehlt;
  final EdgeInsets polster;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final antippbar = onTap != null;
    return Semantics(
      button: antippbar ? true : null,
      selected: antippbar ? gewaehlt : null,
      child: AnimatedContainer(
        duration: Dauer.schnell,
        decoration: BoxDecoration(
          color: antippbar ? farben.flaeche : farben.flaeche2,
          borderRadius: rund(Rundung.flaeche),
          border: antippbar
              ? Border.all(
                  color: gewaehlt ? farben.akzent : farben.gedaempft,
                  width: Mass.linie,
                )
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: rund(Rundung.flaeche),
            child: Padding(
              padding: polster,
              child: gewaehlt
                  ? Row(
                      children: [
                        Expanded(child: child),
                        const SizedBox(width: Abstand.s),
                        Icon(Icons.check_circle, color: farben.akzent),
                      ],
                    )
                  : child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Coloured square with a symbol: question categories and card kinds.
class SymbolKachel extends StatelessWidget {
  const new(this.icon, {required this.farbe, this.groesse = 44, super.key});

  final IconData icon;
  final Color farbe;
  final double groesse;

  @override
  Widget build(BuildContext context) => Container(
    width: groesse,
    height: groesse,
    decoration: BoxDecoration(color: farbe, borderRadius: rund(Rundung.knopf)),
    child: Icon(icon, size: groesse / 2, color: Farben.of(context).aufTeam),
  );
}

/// One row of a list. The value moves below the title when the text is large.
class Zeile extends StatelessWidget {
  const new(
    this.titel, {
    this.untertitel,
    this.wert,
    this.vorne,
    this.hinten,
    this.onTap,
    super.key,
  });

  final String titel;
  final String? untertitel;
  final String? wert;
  final Widget? vorne;
  final Widget? hinten;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final gross = grosseSchrift(context);
    final unten = [?untertitel, if (gross) ?wert];
    return ListTile(
      // An icon or arrow only repeats the title; without them long German words fit in one line
      leading: gross && vorne is Icon ? null : vorne,
      title: Text(titel),
      subtitle: unten.isEmpty ? null : Text(unten.join('\n')),
      trailing:
          hinten ??
          (gross || wert == null && onTap == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (wert != null)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 150),
                        child: Text(wert!, textAlign: TextAlign.end),
                      ),
                    if (onTap != null) const Icon(Icons.chevron_right),
                  ],
                )),
      onTap: onTap,
    );
  }
}

/// From here on side-by-side parts stand below each other.
bool grosseSchrift(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) > 16 * 1.35;

/// Rows with lines between them, as one panel.
class ZeilenGruppe extends StatelessWidget {
  const new({required this.zeilen, super.key});

  final List<Widget> zeilen;

  @override
  Widget build(BuildContext context) => Material(
    color: Farben.of(context).flaeche2,
    borderRadius: rund(Rundung.flaeche),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, zeile) in zeilen.indexed) ...[
          if (i > 0)
            const Divider(indent: Abstand.seite, endIndent: Abstand.seite),
          zeile,
        ],
      ],
    ),
  );
}
