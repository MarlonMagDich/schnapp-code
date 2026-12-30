import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/prototyp/messung.dart';
import 'package:schnapp/spiel/notfall.dart';
import 'package:schnapp/spiel/spiel_leiste.dart';

/// Bars above every page: of the running game, and of a measurement with the way to stop it.
class OrtungsLeiste extends ConsumerWidget {
  const new({required this.child, required this.zumSpiel, super.key});

  final Widget child;
  final ValueChanged<String> zumSpiel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final misst = ref.watch(messungProvider.select((m) => m != null));
    final live = ref.watch(laufendesSpielProvider);
    final texte = Texte.of(context);
    final farben = Theme.of(context).colorScheme;
    return Column(
      children: [
        if (live != null)
          SpielLeiste(live, key: ValueKey(live.spiel), zumSpiel: zumSpiel),
        if (misst)
          MediaQuery.removePadding(
            context: context,
            removeTop: live != null,
            child: Material(
              color: farben.error,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, right: 8),
                  child: Row(
                    children: [
                      Icon(Icons.my_location, size: 20, color: farben.onError),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          texte.leisteLaeuft,
                          style: TextStyle(
                            color: farben.onError,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: farben.onError,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: ref.read(messungProvider.notifier).stoppen,
                        child: Text(texte.stoppen),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: misst || live != null,
            // Own container: the page blocks what lies before it for screen readers, even the bar
            child: Semantics(container: true, child: child),
          ),
        ),
      ],
    );
  }
}
