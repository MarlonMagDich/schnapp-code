import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:schnapp/app/testfassung.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/start/start_teile.dart';

class StartSeite extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final texte = Texte.of(context);
    final thema = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xff0b4fc4),
                    borderRadius: BorderRadius.circular(32),
                  ),
                  child: Image.asset(
                    'marke/start.png',
                    width: 144,
                    height: 144,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(height: 24),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    texte.appName,
                    style: thema.textTheme.displaySmall,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  texte.startUntertitel,
                  textAlign: TextAlign.center,
                  style: thema.textTheme.titleMedium,
                ),
                const SizedBox(height: 24),
                Text(
                  texte.startTestfassung,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: thema.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 32),
                const StartSpiele(),
                const SizedBox(height: 32),
                OutlinedButton(
                  onPressed: () => context.push('/statistik'),
                  child: Text(texte.statTitel),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => context.push('/nachschlagen'),
                  child: Text(texte.nachTitel),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => context.push('/ortung'),
                  child: Text(texte.startOrtungTesten),
                ),
                const SizedBox(height: 12),
                if (testfassung) ...[
                  OutlinedButton(
                    onPressed: () => context.push('/karte'),
                    child: Text(texte.startKarteTesten),
                  ),
                  const SizedBox(height: 12),
                ],
                OutlinedButton(
                  onPressed: () => context.push('/einstellungen'),
                  child: Text(texte.einstellungenTitel),
                ),
                if (testfassung) ...[
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => context.push('/galerie'),
                    child: Text(texte.startGalerie),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
