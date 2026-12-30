import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/live/leitung.dart';
import 'package:schnapp/live/live_anbieter.dart';
import 'package:schnapp/live/live_verbindung.dart';
import 'package:schnapp/live/speicher.dart';
import 'package:schnapp/live/verbindungs_anzeige.dart';

import '../gestaltung/hilfe.dart';

/// Records everything the server sends to this phone.
class _Mithoerer(final Leitung _leitung, final List<Object?> _liste)
    implements Leitung {
  @override
  Stream<String> get empfang => _leitung.empfang.map((text) {
    _liste.add(jsonDecode(text));
    return text;
  });

  @override
  void senden(String text) => _leitung.senden(text);

  @override
  Future<void> schliessen() => _leitung.schliessen();
}

/// The seeker's side of `code/server/tests/sucherhandy.py`, which starts it.
void main() {
  final u = Platform.environment;

  testWidgets('a seeker reads along', (tester) async {
    HttpOverrides.global = null; // a real connection
    final spiel = u['SUCHER_SPIEL']!;
    final mitschrift = File(u['SUCHER_MITSCHRIFT']!);
    final empfangen = <Object?>[];
    final angezeigt = <String>{};
    final speicher = Speicher(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        speicherProvider.overrideWithValue(speicher),
        tokenProvider.overrideWithValue(
          ({erneuern = false}) async => u['SUCHER_TOKEN']!,
        ),
        leitungProvider.overrideWithValue(
          () async => _Mithoerer(
            await leitungOeffnen(Uri.parse(u['SUCHER_SERVER']!)),
            empfangen,
          ),
        ),
      ],
    );

    // Created here, so that the connection runs in real time
    final live = (await tester.runAsync(() async {
      container.listen(nachzueglerProvider(spiel), (_, _) {});
      return container.listen(liveProvider(spiel), (_, _) {}).read();
    }))!;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: rahmen(SpielVerbindung(spiel)),
      ),
    );

    Future<void> bis(bool Function() bedingung) async {
      for (var i = 0; !bedingung(); i++) {
        if (i > 600) fail('waited too long: $empfangen');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        angezeigt.addAll(
          tester
              .widgetList<RichText>(find.byType(RichText))
              .map((t) => t.text.toPlainText()),
        );
      }
    }

    await bis(() => live.stand.value.netz == Netz.verbunden);
    final vorher = empfangen.length;
    File(mitschrift.path.replaceFirst('.json', '.bereit'))
        .writeAsStringSync('');
    await bis(() => jsonEncode(empfangen).contains('pause_begonnen'));
    // Anything that comes late
    var runden = 0;
    await bis(() => runden++ > 20);

    await tester.runAsync(() async {
      final meldungen = await speicher.select(speicher.meldungen).get();
      final stand = await speicher.stand(spiel);
      mitschrift.writeAsStringSync(
        jsonEncode({
          'vorher': vorher,
          'empfangen': empfangen,
          'gespeichert': [for (final m in meldungen) m.inhalt],
          'sicht': jsonDecode(stand!.sicht!),
          'angezeigt': angezeigt.toList(),
        }),
      );
    });
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      container.dispose();
      await pumpEventQueue();
      await speicher.close();
    });
  }, skip: !u.containsKey('SUCHER_SERVER'));
}
