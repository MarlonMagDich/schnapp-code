import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/masse.dart';

/// Frame of a page: content that scrolls, buttons at the bottom that stay in reach. When the text is so
/// large that both do not fit, the buttons scroll too.
class Seite extends StatelessWidget {
  const new({
    required this.kinder,
    this.titel,
    this.unten = const [],
    this.mittig = false,
    this.aktionen,
    super.key,
  });

  /// Title in the bar with the way back; without it there is no bar.
  final String? titel;
  final List<Widget> kinder;
  final List<Widget> unten;

  /// Content in the middle of the free height.
  final bool mittig;
  final List<Widget>? aktionen;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: titel == null && aktionen == null
        ? null
        : AppBar(title: titel == null ? null : Text(titel!), actions: aktionen),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, platz) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: Abstand.seite,
            vertical: Abstand.l,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (platz.maxHeight - 2 * Abstand.l).clamp(
                0,
                double.infinity,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (mittig) const SizedBox(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: kinder,
                ),
                if (unten.isEmpty)
                  const SizedBox()
                else
                  Padding(
                    padding: const EdgeInsets.only(top: Abstand.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, teil) in unten.indexed) ...[
                          if (i > 0) const SizedBox(height: Abstand.m),
                          teil,
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Large heading inside a page.
class Ueberschrift extends StatelessWidget {
  const new(this.text, {this.mittig = false, super.key});

  final String text;
  final bool mittig;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      textAlign: mittig ? TextAlign.center : null,
      // Already large: at 200 % long words would break on narrow phones
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
      style: Theme.of(context).textTheme.headlineMedium,
    ),
  );
}

/// Heading above a group of rows.
class Abschnitt extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Abstand.xl, bottom: Abstand.s),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

/// Result of an action in words; read out as soon as it appears.
class Meldung extends StatelessWidget {
  const new(this.text, {this.fehler = true, super.key});

  final String? text;
  final bool fehler;

  @override
  Widget build(BuildContext context) {
    final farben = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: text == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: Abstand.m),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    fehler ? Icons.error_outline : Icons.check_circle_outline,
                    color: fehler ? farben.error : farben.primary,
                  ),
                  const SizedBox(width: Abstand.s),
                  Expanded(child: Text(text!)),
                ],
              ),
            ),
    );
  }
}
