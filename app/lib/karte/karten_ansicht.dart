import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/blatt.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/kartenblatt.dart';
import 'package:schnapp/gestaltung/bausteine/zustand.dart';
import 'package:schnapp/gestaltung/bewegung.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/karte/karten_dienst.dart';
import 'package:schnapp/karte/karten_flaeche.dart';
import 'package:schnapp/karte/karten_inhalt.dart';
import 'package:schnapp/karte/ort.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/prototyp/berechtigung.dart';

/// The map of the app: style for light and dark, origin of the data, buttons, own location, lines and stops.
class KartenAnsicht extends ConsumerStatefulWidget {
  const new({
    required this.steuerung,
    required this.start,
    this.inhalt = const KartenInhalt(),
    this.ganz,
    this.netz,
    this.mitNetz = false,
    this.gespeicherterStil,
    this.hinweis,
    this.beschreibung,
    this.knoepfe = const [],
    this.onTippen,
    this.onPunkt,
    this.onZiehen,
    this.onAngenommen,
    this.figur,
    super.key,
  });

  final Kartensteuerung steuerung;

  /// Where the map opens.
  final Grenzen start;
  final KartenInhalt inhalt;

  /// For the button that shows the whole area.
  final Grenzen? ganz;

  /// Lines and stops can be switched on; [netz] null: not loaded yet.
  final bool mitNetz;
  final Kartendaten? netz;

  /// Address of the style of a saved map; without it the current one.
  final String? Function({required bool dunkel})? gespeicherterStil;
  final String? hinweis;

  /// What the map shows, for the screen reader; without it the map speaks for itself.
  final String? beschreibung;

  /// More buttons, below the others.
  final List<Widget> knoepfe;
  final ValueChanged<Ort>? onTippen;
  final ValueChanged<String>? onPunkt;
  final void Function(String id, Ort ort, {required bool ende})? onZiehen;

  /// Only to measure, see [KartenAuftrag.onAngenommen].
  final ValueChanged<Duration>? onAngenommen;

  /// In a test game the person is this figure, not where the phone is.
  final Ort? figur;

  @override
  ConsumerState<KartenAnsicht> createState() => _KartenAnsichtState();
}

class _KartenAnsichtState extends ConsumerState<KartenAnsicht> {
  bool _netzAn = false;

  Future<void> _zuMir() async {
    if (widget.figur case final ort?) return widget.steuerung.gehe(ort);
    final t = Texte.of(context);
    final bote = ScaffoldMessenger.of(context);
    final steuerung = ref.read(erlaubnisProvider.notifier);
    var erlaubnis = await ref.read(erlaubnisProvider.future);
    if (erlaubnis == Erlaubnis.offen || erlaubnis == Erlaubnis.abgelehnt) {
      await steuerung.fragen();
      erlaubnis = await ref.read(erlaubnisProvider.future);
    }
    if (!mounted) return;
    if (_reicht(erlaubnis)) {
      widget.steuerung.zuMir();
    } else {
      bote.showSnackBar(SnackBar(content: Text(t.kartenZuMirNicht)));
    }
  }

  /// A rough location is enough to find oneself on the map.
  static bool _reicht(Erlaubnis? e) =>
      e != null && (e.genuegt || e == Erlaubnis.ungenau);

  Future<void> _ebenen() => zeigeBlatt<void>(
    context,
    titel: Texte.of(context).kartenEbenenTitel,
    inhalt: (context) => StatefulBuilder(
      builder: (context, neu) => SchalterZeile(
        Texte.of(context).kartenNetz,
        untertitel: _umfang(Texte.of(context)),
        an: _netzAn,
        onChanged: widget.netz == null || !_netzDa
            ? null
            : (an) {
                setState(() => _netzAn = an);
                neu(() {});
              },
      ),
    ),
  );

  bool get _netzDa =>
      !const {'keine', 'fehlt'}.contains(widget.netz?.umfangHalte) ||
      !const {'keine', 'fehlt'}.contains(widget.netz?.umfangLinien);

  String _umfang(Texte t) => switch (widget.netz) {
    null => t.kartenNetzLaedt,
    Kartendaten(umfangHalte: 'keine', umfangLinien: 'keine') =>
      t.kartenNetzKeine,
    Kartendaten(umfangHalte: 'fehlt') ||
    Kartendaten(umfangLinien: 'fehlt') => t.kartenNetzFehlt,
    Kartendaten(umfangHalte: 'keine') => t.kartenNetzOhneHalte,
    Kartendaten(umfangHalte: 'fern', umfangLinien: 'keine') =>
      t.kartenNetzNurBahnhoefe,
    Kartendaten(umfangHalte: 'fern') => t.kartenNetzWenig,
    Kartendaten(umfangLinien: 'keine') => t.kartenNetzOhneLinien,
    Kartendaten(umfangHalte: 'alle', umfangLinien: 'alle') => t.kartenNetzAlle,
    _ => t.kartenNetzOhneBus,
  };

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    final dunkel = Theme.of(context).brightness == Brightness.dark;
    final einstellungen = ref.watch(kartenEinstellungenProvider);
    final stil =
        widget.gespeicherterStil?.call(dunkel: dunkel) ??
        einstellungen.value?.stil(dunkel: dunkel);
    if (stil == null) {
      void nochmal() => ref.invalidate(kartenEinstellungenProvider);
      return einstellungen.hasError
          ? Zustand.offline(text: t.kartenOffline, onWeg: nochmal)
          : Zustand.laden(onWeg: nochmal);
    }
    final i = widget.inhalt;
    final flaeche = ref.watch(kartenFlaecheProvider)(
      KartenAuftrag(
        stil: stil,
        inhalt: _netzAn ? i.mitNetz(widget.netz) : i,
        steuerung: widget.steuerung,
        start: widget.start,
        ich:
            widget.figur == null && _reicht(ref.watch(erlaubnisProvider).value),
        ruhig: bewegungReduziert(context),
        onTippen: widget.onTippen,
        onPunkt: widget.onPunkt,
        onZiehen: widget.onZiehen,
        onAngenommen: widget.onAngenommen,
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        // The same shape of the tree with and without words, or the map would start anew
        Semantics(
          label: widget.beschreibung,
          excludeSemantics: widget.beschreibung != null,
          child: flaeche,
        ),
        Positioned(
          left: Abstand.s,
          bottom: Abstand.s,
          // Never below the buttons on the right
          right: Mass.tippen + 2 * Abstand.m,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: KartenHinweis(
              einstellungen.value?.nennung ?? t.kartenNennung,
              klein: true,
              onTap: () => unawaited(
                zeigeBlatt<void>(
                  context,
                  titel: t.kartenNennungTitel,
                  inhalt: (_) => Text(t.kartenNennungText),
                ),
              ),
            ),
          ),
        ),
        if (widget.hinweis case final hinweis?)
          Positioned(
            left: Abstand.m,
            top: Abstand.m,
            right: Mass.tippen + 2 * Abstand.m,
            child: Align(
              alignment: Alignment.topLeft,
              child: IgnorePointer(child: KartenHinweis(hinweis)),
            ),
          ),
        Positioned(
          right: Abstand.m,
          bottom: Abstand.m,
          top: Abstand.m,
          // Scrolls where the map gets low, for example above the keyboard
          child: Align(
            alignment: Alignment.bottomRight,
            child: SingleChildScrollView(
              reverse: true,
              child: Column(
                spacing: Abstand.s,
                children: [
                  if (widget.mitNetz)
                    KartenKnopf(
                      Icons.layers_outlined,
                      t.kartenEbenen,
                      onPressed: () => unawaited(_ebenen()),
                    ),
                  if (widget.ganz case final ganz?)
                    KartenKnopf(
                      Icons.fit_screen_outlined,
                      t.kartenGanz,
                      onPressed: () => widget.steuerung.zeige(ganz),
                    ),
                  KartenKnopf(
                    Icons.my_location,
                    t.kartenZuMir,
                    onPressed: () => unawaited(_zuMir()),
                  ),
                  // With one hand nobody can spread two fingers
                  KartenKnopf(
                    Icons.add,
                    t.kartenNaeher,
                    onPressed: () => widget.steuerung.naeher(1),
                  ),
                  KartenKnopf(
                    Icons.remove,
                    t.kartenWeiter,
                    onPressed: () => widget.steuerung.naeher(-1),
                  ),
                  ...widget.knoepfe,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
