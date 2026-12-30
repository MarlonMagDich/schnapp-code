import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:schnapp/app/merker.dart';
import 'package:schnapp/karte/gebiet.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/server.dart';

/// Area of a game and, once the server has loaded them, its stops and lines.
class const SpielKarte(final Spielgebiet gebiet, final Kartendaten? netz);

/// Without network the area last seen, so that the zone stays visible after a restart in a dead zone.
final FutureProviderFamily<SpielKarte, String> spielKarteProvider =
    FutureProvider.autoDispose.family<SpielKarte, String>((ref, spiel) async {
      const name = 'spiel_gebiet';
      final merker = ref.read(merkerProvider);
      try {
        final json =
            (await ref
                    .read(kontoProvider.notifier)
                    .frage('GET', '/v1/spiele/$spiel/karte'))!
                as Map<String, Object?>;
        final gebiet = json['gebiet']! as Map<String, Object?>;
        merker.merken(name, jsonEncode([spiel, gebiet]));
        final daten = json['daten'] as Map<String, Object?>?;
        if (daten == null) {
          // The server is still loading them
          final spaeter = Timer(
            const Duration(seconds: 30),
            ref.invalidateSelf,
          );
          ref.onDispose(spaeter.cancel);
        }
        return SpielKarte(
          Spielgebiet.vonJson(gebiet),
          daten == null ? null : Kartendaten.vonJson(daten),
        );
      } on KeinNetz {
        final alt = merker.lesen(name);
        if (alt == null) rethrow;
        final [id, gebiet] = jsonDecode(alt) as List;
        if (id != spiel) rethrow;
        return SpielKarte(Spielgebiet.vonJson((gebiet as Map).cast()), null);
      }
    }, retry: (_, _) => null);
