import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/spiel/spiel_dienst.dart';

/// What can be reported; the names are those of the server.
enum MeldeArt { nachricht, foto, person }

enum MeldeGrund { beleidigung, belaestigung, sexuell, gefahr, sonstiges }

/// Somebody else in the game.
typedef Person = ({String spiel, String id, String name});

/// „Melden“ and „Blockieren“ for the sheet of a person or message; closes it and opens the next one.
class PersonKnoepfe extends ConsumerWidget {
  const new(this.person, {this.nachricht, super.key});

  final Person person;

  /// Id of the message, if the sheet belongs to one.
  final String? nachricht;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final blockiert =
        ref
            .watch(spielDatenProvider(person.spiel))
            .value
            ?.blockiert
            .contains(person.id) ??
        false;
    void weiter(void Function(BuildContext) oeffnen) {
      final unten = Navigator.of(context)..pop();
      oeffnen(unten.context);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Abstand.s,
      children: [
        if (nachricht != null)
          Knopf(
            t.meldenArt(MeldeArt.nachricht.name),
            icon: Icons.flag_outlined,
            art: KnopfArt.neben,
            onPressed: () => weiter(
              (c) => zeigeMelden(
                c,
                person,
                art: MeldeArt.nachricht,
                id: nachricht,
              ),
            ),
          )
        else
          Knopf(
            t.meldenArt(MeldeArt.person.name),
            icon: Icons.flag_outlined,
            art: KnopfArt.neben,
            onPressed: () => weiter((c) => zeigeMelden(c, person)),
          ),
        Knopf(
          blockiert ? t.blockierungAufheben : t.blockieren,
          icon: Icons.block,
          art: KnopfArt.neben,
          onPressed: () =>
              weiter((c) => zeigeBlockieren(c, person, auf: blockiert)),
        ),
      ],
    );
  }
}

/// Report to the admin. Without [art] it is about the person.
void zeigeMelden(
  BuildContext context,
  Person? person, {
  MeldeArt art = MeldeArt.person,
  String? id,
  String? spiel,
}) => unawaited(
  zeigeBlatt<void>(
    context,
    titel: Texte.of(context).meldenArt(art.name),
    inhalt: (_) => _Meldebogen(
      spiel: spiel ?? person!.spiel,
      art: art,
      id: id ?? person!.id,
      person: person,
    ),
  ),
);

void zeigeBlockieren(
  BuildContext context,
  Person person, {
  required bool auf,
}) => unawaited(
  zeigeBlatt<void>(
    context,
    titel: auf
        ? Texte.of(context).blockierungAufheben
        : Texte.of(context).blockierenTitel(person.name),
    inhalt: (_) => _Blockieren(person, auf: auf),
  ),
);

class _Meldebogen extends ConsumerStatefulWidget {
  const new({
    required this.spiel,
    required this.art,
    required this.id,
    required this.person,
  });

  final String spiel;
  final MeldeArt art;
  final String id;
  final Person? person;

  @override
  ConsumerState<_Meldebogen> createState() => _MeldebogenState();
}

class _MeldebogenState extends ConsumerState<_Meldebogen> with Vorgang {
  final _text = TextEditingController();
  MeldeGrund? _grund;
  bool _fertig = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _senden() async {
    final gut = await tun(
      'melden',
      () => ref
          .read(spielDienstProvider)
          .melden(
            widget.spiel,
            art: widget.art.name,
            id: widget.id,
            grund: _grund!.name,
            text: _text.text.trim(),
          ),
    );
    if (gut && mounted) setState(() => _fertig = true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final person = widget.person;
    if (_fertig) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Abstand.s,
        children: [
          Semantics(liveRegion: true, child: Text(t.meldenDanke)),
          const SizedBox(height: Abstand.s),
          if (person != null)
            Knopf(
              t.blockierenTitel(person.name),
              icon: Icons.block,
              art: KnopfArt.neben,
              onPressed: () {
                final unten = Navigator.of(context)..pop();
                zeigeBlockieren(unten.context, person, auf: false);
              },
            ),
          Knopf(t.fertig, onPressed: () => Navigator.pop(context)),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.meldenText),
        const SizedBox(height: Abstand.m),
        ZeilenGruppe(
          zeilen: [
            for (final g in MeldeGrund.values)
              Semantics(
                inMutuallyExclusiveGroup: true,
                checked: g == _grund,
                child: Zeile(
                  t.meldenGrund(g.name),
                  hinten: Icon(
                    g == _grund
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  onTap: () => setState(() => _grund = g),
                ),
              ),
          ],
        ),
        const SizedBox(height: Abstand.l),
        Eingabe(name: t.meldenNotiz, steuerung: _text, maxZeichen: 500),
        Meldung(fehler),
        Knopf(
          t.meldenSenden,
          laedt: laeuft != null,
          onPressed: _grund == null ? null : () => unawaited(_senden()),
        ),
      ],
    );
  }
}

class _Blockieren extends ConsumerStatefulWidget {
  const new(this.person, {required this.auf});

  final Person person;

  /// Lift the block instead.
  final bool auf;

  @override
  ConsumerState<_Blockieren> createState() => _BlockierenState();
}

class _BlockierenState extends ConsumerState<_Blockieren> with Vorgang {
  Future<void> _tun() async {
    final (:spiel, :id, name: _) = widget.person;
    final gut = await tun(
      'blockieren',
      () => ref
          .read(spielDienstProvider)
          .blockieren(id, spiel: spiel, an: !widget.auf),
    );
    if (gut && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final name = widget.person.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Abstand.s,
      children: [
        Text(widget.auf ? t.blockierungText(name) : t.blockierenText),
        Meldung(fehler),
        Knopf(
          widget.auf ? t.blockierungAufheben : t.blockieren,
          art: widget.auf ? KnopfArt.haupt : KnopfArt.gefahr,
          laedt: laeuft != null,
          onPressed: () => unawaited(_tun()),
        ),
        Knopf(
          t.abbrechen,
          art: KnopfArt.neben,
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }
}
