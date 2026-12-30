import 'package:flutter/material.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';

/// Sheet from below: grows with its content, scrolls when it gets too high.
Future<T?> zeigeBlatt<T>(
  BuildContext context, {
  required String titel,
  required WidgetBuilder inhalt,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  sheetAnimationStyle: bewegungReduziert(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Dauer.ruhig,
          reverseDuration: Dauer.normal,
          curve: Kurve.kommen,
        ),
  builder: (context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        Abstand.seite,
        0,
        Abstand.seite,
        Abstand.l + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(titel, style: Theme.of(context).textTheme.titleLarge),
          ),
          const SizedBox(height: Abstand.l),
          inhalt(context),
        ],
      ),
    ),
  ),
);

/// Question before something that cannot be undone. True only for [ja].
Future<bool> frageNach(
  BuildContext context, {
  required String titel,
  required String text,
  required String ja,
  String? nein,
  bool gefahr = false,
}) async =>
    await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: Texte.of(context).schliessen,
      transitionDuration: Dauer.normal,
      transitionBuilder: (_, lauf, _, kind) =>
          Einblendung(animation: lauf, child: kind),
      pageBuilder: (context, _, _) => AlertDialog(
        scrollable: true,
        title: Text(titel),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text),
            const SizedBox(height: Abstand.xl),
            Knopf(
              ja,
              art: gefahr ? KnopfArt.gefahr : KnopfArt.haupt,
              onPressed: () => Navigator.pop(context, true),
            ),
            const SizedBox(height: Abstand.s),
            Knopf(
              nein ?? Texte.of(context).abbrechen,
              art: KnopfArt.neben,
              onPressed: () => Navigator.pop(context, false),
            ),
          ],
        ),
      ),
    ) ??
    false;
