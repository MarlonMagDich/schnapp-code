import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';

enum KnopfArt { haupt, neben, gefahr }

/// Full-width button; one [KnopfArt.haupt] per screen.
class Knopf extends StatelessWidget {
  const new(
    this.text, {
    required this.onPressed,
    this.art = KnopfArt.haupt,
    this.icon,
    this.laedt = false,
    super.key,
  });

  final String text;
  final VoidCallback? onPressed;
  final KnopfArt art;
  final IconData? icon;

  /// Shows progress and takes no further taps; the text stays readable.
  final bool laedt;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    final tippen = laedt ? null : onPressed;
    final inhalt = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (laedt)
          Padding(
            padding: const EdgeInsets.only(right: Abstand.m),
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: farben.gedaempft,
                semanticsLabel: Texte.of(context).laedt,
              ),
            ),
          )
        else if (icon != null)
          Padding(
            padding: const EdgeInsets.only(right: Abstand.s),
            child: Icon(icon, size: 22),
          ),
        Flexible(child: Text(text, textAlign: TextAlign.center)),
      ],
    );
    final aus = laedt
        ? ButtonStyle(foregroundColor: WidgetStatePropertyAll(farben.gedaempft))
        : const ButtonStyle();
    return Druck(
      aktiv: tippen != null,
      child: switch (art) {
        KnopfArt.haupt => FilledButton(
          onPressed: tippen,
          style: aus,
          child: inhalt,
        ),
        KnopfArt.neben => OutlinedButton(
          onPressed: tippen,
          style: aus,
          child: inhalt,
        ),
        KnopfArt.gefahr => FilledButton(
          onPressed: tippen,
          style: aus.merge(
            FilledButton.styleFrom(
              backgroundColor: farben.gefahr,
              foregroundColor: farben.aufTeam,
            ),
          ),
          child: inhalt,
        ),
      },
    );
  }
}

/// Shrinks a little under the finger; takes no touches itself.
class Druck extends StatefulWidget {
  const new({required this.child, this.aktiv = true, super.key});

  final Widget child;
  final bool aktiv;

  @override
  State<Druck> createState() => _DruckState();
}

class _DruckState extends State<Druck> {
  bool _unten = false;

  void _setzen(bool unten) {
    if (_unten != unten) setState(() => _unten = unten);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _setzen(widget.aktiv),
    onPointerUp: (_) => _setzen(false),
    onPointerCancel: (_) => _setzen(false),
    child: AnimatedScale(
      scale: _unten && !bewegungReduziert(context) ? 0.97 : 1,
      duration: Dauer.druck,
      curve: Kurve.kommen,
      child: widget.child,
    ),
  );
}
