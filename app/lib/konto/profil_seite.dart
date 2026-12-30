import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:schnapp/gestaltung/bausteine/eingabe.dart';
import 'package:schnapp/gestaltung/bausteine/knopf.dart';
import 'package:schnapp/gestaltung/bausteine/seite.dart';
import 'package:schnapp/gestaltung/farben.dart';
import 'package:schnapp/gestaltung/masse.dart';
import 'package:schnapp/konto/konto_leitung.dart';
import 'package:schnapp/konto/profil_symbole.dart';
import 'package:schnapp/konto/vorgang.dart';
import 'package:schnapp/l10n/texte.dart';

/// Name and symbol, no photo. [aendern]: opened from the settings.
class ProfilSeite extends ConsumerStatefulWidget {
  const new({this.aendern = false, super.key});

  final bool aendern;

  @override
  ConsumerState<ProfilSeite> createState() => _ProfilSeiteState();
}

class _ProfilSeiteState extends ConsumerState<ProfilSeite> with Vorgang {
  late final TextEditingController _name;
  late String _symbol;
  bool _fehlt = false;

  @override
  void initState() {
    super.initState();
    final konto = ref.read(kontoProvider).konto;
    _name = TextEditingController(text: konto?.name);
    _symbol = konto?.symbol ?? profilSymbole.keys.first;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _speichern() async {
    final name = _name.text.trim();
    setState(() => _fehlt = name.isEmpty);
    if (_fehlt) return;
    final gut = await tun(
      'speichern',
      () => ref.read(kontoProvider.notifier).profilSetzen(name, _symbol),
    );
    if (gut && widget.aendern && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Texte.of(context);
    return Seite(
      titel: widget.aendern ? '' : null,
      kinder: [
        Ueberschrift(widget.aendern ? t.profilAendern : t.profilTitel),
        const SizedBox(height: Abstand.s),
        Text(t.profilText),
        const SizedBox(height: Abstand.xl),
        Eingabe(
          name: t.profilName,
          steuerung: _name,
          fehler: _fehlt ? t.profilNameFehlt : null,
          maxZeichen: 24,
        ),
        Abschnitt(t.profilSymbol),
        Wrap(
          spacing: Abstand.m,
          runSpacing: Abstand.m,
          children: [
            for (final MapEntry(:key, value: (icon, name))
                in profilSymbole.entries)
              ProfilSymbolWahl(
                icon: icon,
                name: name,
                gewaehlt: key == _symbol,
                onTap: () => setState(() => _symbol = key),
              ),
          ],
        ),
        Meldung(fehler),
      ],
      unten: [
        Knopf(
          widget.aendern ? t.speichern : t.weiter,
          laedt: laeuft != null,
          onPressed: _speichern,
        ),
      ],
    );
  }
}

/// Chosen = filled, with outline and tick.
class ProfilSymbolWahl extends StatelessWidget {
  const new({
    required this.icon,
    required this.name,
    required this.gewaehlt,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String name;
  final bool gewaehlt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final farben = Farben.of(context);
    return Semantics(
      label: name,
      button: true,
      inMutuallyExclusiveGroup: true,
      checked: gewaehlt,
      child: InkWell(
        onTap: onTap,
        borderRadius: rund(Rundung.flaeche),
        child: Ink(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: gewaehlt ? farben.akzent : farben.flaeche,
            borderRadius: rund(Rundung.flaeche),
            border: Border.all(
              color: gewaehlt ? farben.akzent : farben.gedaempft,
              width: Mass.linie,
            ),
          ),
          child: Stack(
            children: [
              Center(
                child: Icon(
                  icon,
                  size: 32,
                  color: gewaehlt ? farben.aufAkzent : farben.tinte,
                ),
              ),
              if (gewaehlt)
                Positioned(
                  right: 2,
                  top: 2,
                  child: Icon(
                    Icons.check_circle,
                    size: 16,
                    color: farben.aufAkzent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
