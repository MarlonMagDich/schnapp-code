import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/schnittstelle.g.dart';
import 'package:schnapp/mitteilung/ausgabe.dart';
import 'package:schnapp/mitteilung/mitteilung.dart';
import 'package:schnapp/mitteilung/mitteilungen.dart';

/// Somebody tapped „Foto aufnehmen“ in a notification: the button of the open question opens the camera by
/// itself, once. The state is its number ([Thema.nummer]). Forgotten if that question does not turn up soon.
class FotoWunsch extends Notifier<int?> {
  static const _geduld = Duration(seconds: 20);
  Timer? _ende;

  @override
  int? build() {
    ref.onDispose(() => _ende?.cancel());
    return null;
  }

  void wuenschen(int frage) {
    state = frage;
    _ende?.cancel();
    _ende = Timer(_geduld, erledigt);
  }

  void erledigt() {
    _ende?.cancel();
    state = null;
  }
}

final fotoWunschProvider = NotifierProvider<FotoWunsch, int?>(FotoWunsch.new);

/// Carries out what was tapped in a notification, as soon as the person is ready to play.
class Antippen extends ConsumerStatefulWidget {
  const new({required this.gehen, required this.child, super.key});

  /// Opens a page of the app.
  final void Function(String pfad) gehen;
  final Widget child;

  @override
  ConsumerState<Antippen> createState() => _AntippenState();
}

class _AntippenState extends ConsumerState<Antippen> {
  late final StreamSubscription<Getippt> _abo;
  Getippt? _wartet;

  @override
  void initState() {
    super.initState();
    final mitteilungen = ref.read(mitteilungenProvider);
    _abo = mitteilungen.beimTippen((g) {
      _wartet = g;
      _tun();
    });
    unawaited(mitteilungen.starten());
  }

  @override
  void dispose() {
    unawaited(_abo.cancel());
    super.dispose();
  }

  static String pfad(Getippt g) => switch (g.aktion) {
    MitteilungsAktion.antwort => '/spiel/${g.spiel}/antworten',
    MitteilungsAktion.karten => '/spiel/${g.spiel}/karten',
    MitteilungsAktion.chat => '/spiel/${g.spiel}/chat',
    _ => '/spiel/${g.spiel}',
  };

  void _tun() {
    final g = _wartet;
    if (g == null || ref.read(kontoProvider).schritt != Schritt.bereit) return;
    _wartet = null;
    // From a message: only an id may become part of a path
    if (!RegExp(r'^[\w-]+$').hasMatch(g.spiel)) return;
    if ((g.aktion, g.frage) case (MitteilungsAktion.foto, final frage?)) {
      ref.read(fotoWunschProvider.notifier).wuenschen(frage);
    }
    final text = g.text?.trim() ?? '';
    if (g.aktion == MitteilungsAktion.chat && text.isNotEmpty) {
      unawaited(_schreiben(g.spiel, text, anTeam: g.thema == Thema.chatTeam));
    }
    widget.gehen(pfad(g));
  }

  /// Waits on the phone for network like every message; the chat shows it.
  Future<void> _schreiben(
    String spiel,
    String text, {
    required bool anTeam,
  }) async {
    final live = ref.listenManual(liveProvider(spiel), (_, _) {});
    try {
      await live.read().tun(
        AktionArt.chatSenden,
        daten: {'an': anTeam ? 'team' : 'alle', 'text': text},
      );
    } finally {
      live.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(kontoProvider.select((k) => k.schritt), (_, _) {
      // The way to the start page comes first
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tun();
      });
    });
    return widget.child;
  }
}
