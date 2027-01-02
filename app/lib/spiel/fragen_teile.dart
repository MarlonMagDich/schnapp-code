import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/flaeche.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/mitteilung/antippen.dart';
import 'package:schnapp/spiel/foto.dart';
import 'package:schnapp/spiel/fragen.dart';
import 'package:schnapp/spiel/melden.dart';

/// Panel with the symbol of a question, a bold line and what belongs to it.
class FragenKarte extends StatelessWidget {
  const new({
    required this.frage,
    required this.oben,
    required this.titel,
    this.kinder = const [],
    super.key,
  });

  final Frage frage;

  /// Small line above the title.
  final String oben;
  final String titel;
  final List<Widget> kinder;

  @override
  Widget build(BuildContext context) {
    final schrift = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Abstand.m),
      child: Flaeche(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!grosseSchrift(context)) ...[
                    frage.art.kachel(context),
                    const SizedBox(width: Abstand.m),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          oben,
                          style: schrift.bodyMedium?.copyWith(
                            color: Farben.of(context).gedaempft,
                          ),
                        ),
                        Text(titel, style: schrift.titleMedium),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (final kind in kinder) ...[
              const SizedBox(height: Abstand.s),
              kind,
            ],
          ],
        ),
      ),
    );
  }
}

/// The open question of a seeking team, for the seekers. [team]: name of another team, null for the own one.
class OffeneFrage extends StatelessWidget {
  const new({required this.frage, required this.uhr, this.team, super.key});

  final Frage frage;
  final Widget uhr;
  final String? team;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return FragenKarte(
      frage: frage,
      oben: team == null ? t.offenTitel : t.offenAnderes(team!),
      titel: frage.satz(t),
      kinder: [
        Text('${frage.foto ? t.offenFoto : t.offenVonSelbst} ${t.offenBis}'),
        uhr,
      ],
    );
  }
}

/// A question the hiders have to know of: with the answer that leaves, or with the camera.
class EingehendeFrage extends ConsumerStatefulWidget {
  const new({
    required this.frage,
    required this.adresse,
    required this.team,
    required this.uhr,
    required this.live,
    required this.gesperrt,
    super.key,
  });

  final Frage frage;
  final FotoFrage adresse;
  final String team;
  final Widget uhr;
  final LiveVerbindung live;

  /// The clock of the game stands: nothing can be sent.
  final bool gesperrt;

  @override
  ConsumerState<EingehendeFrage> createState() => _EingehendeFrageState();
}

class _EingehendeFrageState extends ConsumerState<EingehendeFrage> {
  bool _gesendet = false;

  Future<void> _senden() async {
    setState(() => _gesendet = true);
    await widget.live.tun(
      AktionArt.antwortSenden,
      daten: {'fuer': widget.adresse.fuer},
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return FragenKarte(
      frage: widget.frage,
      oben: t.eingangTitel(widget.team),
      titel: widget.frage.satz(t),
      kinder: widget.frage.foto
          ? [
              Text(t.eingangFotoBis),
              widget.uhr,
              FotoKnopf(
                adresse: widget.adresse,
                live: widget.live,
                gesperrt: widget.gesperrt,
              ),
            ]
          : [
              Text(
                t.eingangAntwort(widget.frage.wort(t)),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(t.eingangVonSelbst),
              widget.uhr,
              Knopf(
                t.eingangSenden,
                laedt: _gesendet,
                onPressed: widget.gesperrt ? null : () => unawaited(_senden()),
              ),
            ],
    );
  }
}

/// Opens the camera, shows the photo before it leaves, and says when it is on its way. Also finds the photo
/// taken just before Android ended the app.
class FotoKnopf extends ConsumerStatefulWidget {
  const new({
    required this.adresse,
    required this.live,
    required this.gesperrt,
    super.key,
  });

  final FotoFrage adresse;
  final LiveVerbindung live;
  final bool gesperrt;

  @override
  ConsumerState<FotoKnopf> createState() => _FotoKnopfState();
}

class _FotoKnopfState extends ConsumerState<FotoKnopf> {
  bool _kamera = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    unawaited(_nachNeustart().then((_) => _gewuenscht()));
  }

  /// „Foto aufnehmen“ was tapped in a notification. A curse that wants a photo is no question.
  void _gewuenscht() {
    if (!mounted || widget.gesperrt || _kamera || widget.adresse.fluch) return;
    if (ref.read(fotoWunschProvider) != widget.adresse.nummer) return;
    ref.read(fotoWunschProvider.notifier).erledigt();
    final schon = ref
        .read(fotoAusgangProvider)
        .any((f) => f.abgelehnt == null && f.frage.gleich(widget.adresse));
    if (!schon) unawaited(_aufnehmen());
  }

  Future<void> _nachNeustart() async {
    final ausgang = ref.read(fotoAusgangProvider.notifier);
    final File? foto;
    try {
      foto = await ausgang.verlorenes(widget.adresse);
    } on Exception catch (e) {
      debugPrint('Camera: ${e.runtimeType}');
      if (mounted) {
        setState(() => _fehler = Texte.of(context).fotoKameraFehler);
      }
      return;
    }
    if (foto == null) return;
    await (mounted ? _pruefen(foto) : ausgang.verwerfen(foto));
  }

  Future<void> _aufnehmen() async {
    final t = Texte.of(context);
    final ausgang = ref.read(fotoAusgangProvider.notifier);
    setState(() {
      _kamera = true;
      _fehler = null;
    });
    File? foto;
    String? fehler;
    try {
      foto = await ausgang.aufnehmen(widget.adresse);
    } on PlatformException catch (e) {
      debugPrint('Camera: ${e.code}');
      fehler = e.code == 'camera_access_denied'
          ? t.fotoKameraVerboten
          : t.fotoKameraFehler;
    } on FileSystemException {
      fehler = t.fotoKameraFehler;
    }
    if (!mounted) {
      if (foto != null) await ausgang.verwerfen(foto);
      return;
    }
    setState(() {
      _kamera = false;
      _fehler = fehler;
    });
    if (foto != null) await _pruefen(foto);
  }

  /// Nothing leaves before the person has seen the photo.
  Future<void> _pruefen(File foto) async {
    final ausgang = ref.read(fotoAusgangProvider.notifier);
    final wahl = await Navigator.of(context).push<FotoWahl>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            FotoPruefen(foto: foto, live: widget.live, adresse: widget.adresse),
      ),
    );
    if (mounted && wahl == FotoWahl.senden) {
      await ausgang.senden(widget.adresse, foto);
      return;
    }
    await ausgang.verwerfen(foto);
    if (mounted && wahl == FotoWahl.nochmal) await _aufnehmen();
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    ref.listen(fotoWunschProvider, (_, _) => _gewuenscht());
    final unterwegs = ref
        .watch(fotoAusgangProvider)
        .any((f) => f.abgelehnt == null && f.frage.gleich(widget.adresse));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Meldung(_fehler),
        if (unterwegs)
          Meldung(t.fotoUnterwegs, fehler: false)
        else
          Knopf(
            t.fotoAufnehmen,
            icon: Icons.photo_camera,
            laedt: _kamera,
            onPressed: widget.gesperrt ? null : () => unawaited(_aufnehmen()),
          ),
      ],
    );
  }
}

enum FotoWahl { senden, nochmal }

/// The photo before it is sent.
class FotoPruefen extends StatelessWidget {
  const new({
    required this.foto,
    required this.live,
    required this.adresse,
    super.key,
  });

  final File foto;
  final LiveVerbindung live;
  final FotoFrage adresse;

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return ValueListenableBuilder(
      valueListenable: live.stand,
      builder: (context, stand, _) {
        final offen = adresse.offen(stand.sicht?.runde);
        return Seite(
          titel: t.fotoTitel,
          unten: [
            if (offen) ...[
              Knopf(
                t.fotoSenden,
                icon: Icons.send,
                onPressed: () => Navigator.pop(context, FotoWahl.senden),
              ),
              Knopf(
                t.fotoNochmal,
                art: KnopfArt.neben,
                onPressed: () => Navigator.pop(context, FotoWahl.nochmal),
              ),
            ],
          ],
          kinder: [
            if (!offen) Meldung(adresse.fluch ? t.fluchVorbei : t.fotoVorbei),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.55,
              ),
              child: ClipRRect(
                borderRadius: rund(Rundung.flaeche),
                child: Image.file(
                  foto,
                  fit: BoxFit.contain,
                  semanticLabel: t.frageArt('foto'),
                ),
              ),
            ),
            const SizedBox(height: Abstand.m),
            Text(t.fotoHinweis),
          ],
        );
      },
    );
  }
}

/// Photos that did not arrive, with the reason.
class FotoAbsagen extends ConsumerWidget {
  const new(this.spiel, {super.key});

  final String spiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in ref.watch(fotoAusgangProvider))
          if (f.abgelehnt case final grund? when f.frage.spiel == spiel) ...[
            const SizedBox(height: Abstand.m),
            Meldung(t.fotoAbgelehnt(grund)),
            Knopf(
              t.verstanden,
              art: KnopfArt.neben,
              onPressed: () =>
                  ref.read(fotoAusgangProvider.notifier).gelesen(f.id),
            ),
          ],
      ],
    );
  }
}

/// A photo that came as an answer; a tap shows it large.
class FotoAntwort extends ConsumerWidget {
  const new({
    required this.spiel,
    required this.foto,
    required this.name,
    super.key,
  });

  final String spiel;

  /// Id of the photo.
  final String foto;

  /// What it shows, for the screen reader.
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Texte.of(context);
    final wo = (spiel: spiel, foto: this.foto);
    final foto = ref.watch(fotoProvider(wo));
    final bytes = foto.value;
    if (bytes == null) {
      return foto.hasError && !foto.isLoading
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(t.fotoLaden),
                const SizedBox(height: Abstand.s),
                Knopf(
                  t.fotoAnsehen,
                  art: KnopfArt.neben,
                  onPressed: () => ref.invalidate(fotoProvider(wo)),
                ),
              ],
            )
          : const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            );
    }
    Widget bild(BoxFit fit) => Image.memory(
      bytes,
      fit: fit,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => Center(child: Text(t.fotoLaden)),
    );
    void gross() => Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: Text(t.frageArt('foto')),
            actions: [
              // The app does not know who of the other team has taken it
              Builder(
                builder: (context) => IconButton(
                  tooltip: t.meldenArt(MeldeArt.foto.name),
                  icon: const Icon(Icons.flag_outlined),
                  onPressed: () => zeigeMelden(
                    context,
                    null,
                    art: MeldeArt.foto,
                    id: wo.foto,
                    spiel: spiel,
                  ),
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: Semantics(
              image: true,
              label: name,
              child: InteractiveViewer(
                maxScale: 5,
                child: SizedBox.expand(child: bild(BoxFit.contain)),
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: '$name. ${t.fotoAnsehen}',
      onTap: gross,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: rund(Rundung.flaeche),
        child: SizedBox(
          height: 180,
          child: Stack(
            fit: StackFit.expand,
            children: [
              bild(BoxFit.cover),
              Material(
                type: MaterialType.transparency,
                child: InkWell(onTap: gross),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
