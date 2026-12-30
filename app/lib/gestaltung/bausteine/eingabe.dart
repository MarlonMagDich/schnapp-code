import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/gestaltung/schrift.dart';

/// Text field with the label always visible above it.
class Eingabe extends StatelessWidget {
  const new({
    required this.name,
    this.steuerung,
    this.hinweis,
    this.fehler,
    this.onChanged,
    this.tastatur,
    this.maxZeichen,
    this.geheim = false,
    this.ausfuellen,
    this.onFertig,
    super.key,
  });

  final String name;
  final TextEditingController? steuerung;
  final String? hinweis;
  final String? fehler;
  final ValueChanged<String>? onChanged;
  final TextInputType? tastatur;
  final int? maxZeichen;
  final bool geheim;

  /// What the phone may fill in ([AutofillHints]).
  final Iterable<String>? ausfuellen;

  /// Enter on the keyboard.
  final VoidCallback? onFertig;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(name, style: Theme.of(context).textTheme.labelMedium),
      ),
      const SizedBox(height: Abstand.xs),
      Semantics(
        label: name,
        child: TextField(
          controller: steuerung,
          onChanged: onChanged,
          keyboardType: tastatur,
          maxLength: maxZeichen,
          obscureText: geheim,
          autocorrect: !geheim && ausfuellen == null,
          enableSuggestions: !geheim && ausfuellen == null,
          autofillHints: ausfuellen,
          onSubmitted: onFertig == null ? null : (_) => onFertig!(),
          style: Schrift.text,
          decoration: InputDecoration(
            helperText: hinweis,
            error: fehler == null
                ? null
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 18,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: Abstand.xs),
                      Expanded(
                        child: Text(
                          fehler!,
                          style: Schrift.klein.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    ],
  );
}

/// Slider with name and current value in words; [text] is also what is read out.
class Regler extends StatelessWidget {
  const new({
    required this.name,
    required this.wert,
    required this.text,
    required this.onChanged,
    this.von = 0,
    this.bis = 1,
    this.stufen,
    super.key,
  });

  final String name;
  final double wert;
  final String Function(double wert) text;
  final ValueChanged<double>? onChanged;
  final double von;
  final double bis;
  final int? stufen;

  @override
  Widget build(BuildContext context) {
    final teile = [
      Text(name, style: Schrift.zeile),
      Text(
        text(wert),
        style: Schrift.zeile.copyWith(fontFeatures: gleichBreit),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: grosseSchrift(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: teile,
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(child: teile[0]),
                    teile[1],
                  ],
                ),
        ),
        Semantics(
          label: name,
          child: Slider(
            value: wert.clamp(von, bis),
            min: von,
            max: bis,
            divisions: stufen,
            padding: const EdgeInsets.symmetric(
              horizontal: Abstand.m,
              vertical: Abstand.l,
            ),
            semanticFormatterCallback: text,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// Setting that is on or off; the whole row can be tapped.
class SchalterZeile extends StatelessWidget {
  const new(
    this.titel, {
    required this.an,
    required this.onChanged,
    this.untertitel,
    super.key,
  });

  final String titel;
  final String? untertitel;
  final bool an;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: Text(titel),
    subtitle: untertitel == null ? null : Text(untertitel!),
    value: an,
    onChanged: onChanged,
  );
}
