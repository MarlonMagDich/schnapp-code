import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/konto/anmeldung.dart';
import 'package:schnapp/konto/server.dart';
import 'package:schnapp/l10n/texte.dart';

/// German text for everything that can go wrong with an account; null: say nothing.
String? fehlerText(Texte t, Object fehler) => switch (fehler) {
  ServerFehler(:final meldung) => meldung,
  KeinNetz() => t.fehlerKeinNetz,
  AnmeldeAusnahme(:final fehler) => switch (fehler) {
    AnmeldeFehler.abgebrochen => null,
    AnmeldeFehler.falsch => t.fehlerFalsch,
    AnmeldeFehler.emailUngueltig => t.fehlerEmailUngueltig,
    AnmeldeFehler.emailVergeben => t.fehlerEmailVergeben,
    AnmeldeFehler.passwortSchwach => t.fehlerPasswortSchwach,
    AnmeldeFehler.gesperrt => t.fehlerGesperrt,
    AnmeldeFehler.zuOft => t.fehlerZuOft,
    AnmeldeFehler.keinNetz => t.fehlerKeinNetz,
    AnmeldeFehler.anderesKonto => t.fehlerAnderesKonto,
    AnmeldeFehler.unbekannt => t.fehlerUnbekannt,
  },
  _ => t.fehlerUnbekannt,
};

/// One action at a time in a page: progress on its button, the error in words.
mixin Vorgang<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// Which action is running.
  String? laeuft;
  String? fehler;

  /// Returns whether it worked.
  Future<bool> tun(String was, Future<void> Function() aktion) async {
    if (laeuft != null) return false;
    setState(() {
      laeuft = was;
      fehler = null;
    });
    String? text;
    var gut = false;
    try {
      await aktion();
      gut = true;
    } on Object catch (e) {
      if (mounted) text = fehlerText(Texte.of(context), e);
      if (e is! ServerFehler && e is! KeinNetz && e is! AnmeldeAusnahme) {
        debugPrint('Account: ${e.runtimeType}');
      }
    }
    if (mounted) {
      setState(() {
        laeuft = null;
        fehler = text;
      });
    }
    return gut;
  }
}
