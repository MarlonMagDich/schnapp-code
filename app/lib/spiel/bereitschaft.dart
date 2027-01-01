import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/prototyp/berechtigung.dart';
import 'package:schnapp/prototyp/geraet.dart';
import 'package:schnapp/spiel/testspiel.dart';

/// Null: this phone cannot tell.
class MitteilungsErlaubnis extends AsyncNotifier<bool?> {
  @override
  Future<bool?> build() => ref.read(geraetProvider).mitteilungenErlaubt();

  Future<void> neuLesen() async => state = await AsyncValue.guard(build);

  Future<void> fragen() async {
    await ref.read(geraetProvider).mitteilungenFragen();
    await neuLesen();
  }
}

final mitteilungsErlaubnisProvider =
    AsyncNotifierProvider<MitteilungsErlaubnis, bool?>(
      MitteilungsErlaubnis.new,
    );

/// What this phone still lacks for a game, with the names of the server. Null: not known yet.
final Provider<List<String>?> fehltProvider = Provider.autoDispose((ref) {
  final ortung = ref.watch(erlaubnisProvider);
  final mitteilungen = ref.watch(mitteilungsErlaubnisProvider);
  if (ortung.isLoading || mitteilungen.isLoading) return null;
  return [
    if (!ref.watch(imTestspielProvider))
      ...switch (ortung.value) {
        Erlaubnis.dienstAus => ['ortung_aus'],
        Erlaubnis.offen ||
        Erlaubnis.abgelehnt ||
        Erlaubnis.gesperrt => ['standort'],
        Erlaubnis.ungenau => ['genauer_standort'],
        Erlaubnis.nurBeimVerwenden || Erlaubnis.immer || null => [],
      },
    if (mitteilungen.value == false) 'mitteilungen',
  ];
});

/// Asks for what is missing, or opens the settings where the system does not ask any more.
Future<void> fehlendesErlauben(WidgetRef ref, String was) async {
  final ortung = ref.read(erlaubnisProvider.notifier);
  switch (was) {
    case 'ortung_aus':
      await ref.read(geraetProvider).ortungsEinstellungen();
    case 'standort':
      if (ref.read(erlaubnisProvider).value == Erlaubnis.gesperrt) {
        await ref.read(geraetProvider).appEinstellungen();
      } else {
        await ortung.fragen();
      }
    case 'genauer_standort':
      await ortung.genauFragen();
    case 'mitteilungen':
      await ref.read(mitteilungsErlaubnisProvider.notifier).fragen();
  }
}
