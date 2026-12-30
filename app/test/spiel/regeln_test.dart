import 'package:flutter_test/flutter_test.dart';
import 'package:schnapp/l10n/texte.dart';
import 'package:schnapp/l10n/texte_de.dart';
import 'package:schnapp/spiel/regeln.dart';

import '../karte/hilfe.dart';
import 'hilfe.dart';

void main() {
  final Texte t = TexteDe();
  final alle = Vorlagen(vorlagen());
  final standard = alle.regeln('klein', Vorlage.standard);

  test('origin: the nearer set, duration and zone do not count', () {
    expect(standard.herkunft(alle), paar(Vorlage.standard, isEmpty));
    final kurz = alle.regeln('klein', Vorlage.kurz).mit({'zonenradius_m': 200});
    expect(kurz.mitStunden(3).herkunft(alle), paar(Vorlage.kurz, isEmpty));
    expect(
      standard.mit({'handkarten': 7}).herkunft(alle),
      paar(Vorlage.standard, ['handkarten']),
    );
  });

  test('another length keeps own changes and takes the rest of its size', () {
    final r = standard.mit({'versteckort': 'draussen'});
    final lang = r.mitDauerart(alle, Dauerart.tage);
    expect(lang.groesse, 'gross');
    expect(lang['versteckort'], 'draussen');
    expect(lang['dauer_stunden'], isNull);
    expect(lang.zahl('dauer_tage'), greaterThan(1));
    expect(lang.nachtruhe, ('22:00', '08:00'));
    expect(lang.herkunft(alle).$2, ['versteckort']);
    expect(lang.mitDauerart(alle, Dauerart.stunden), r);
  });

  test('the hiding time always fits the duration', () {
    final lang = standard.mit({'versteckzeit_min': 180});
    expect(lang.mitStunden(2).zahl('versteckzeit_min'), 60);
    expect(lang.mitStunden(4).zahl('versteckzeit_min'), 180);
    expect(standard.mitTagen(3).versteckzeitHoechstens, 360);
  });

  test('another set keeps duration and zone', () {
    final r = standard
        .mitStunden(9)
        .mit({'mitte': 'bahnhof'})
        .ausVorlage(alle, Vorlage.kurz);
    expect(r.zahl('dauer_stunden'), 9);
    expect(r['mitte'], 'bahnhof');
    expect(r.herkunft(alle), paar(Vorlage.kurz, isEmpty));
  });

  test('every rule of the server is shown somewhere', () {
    final gezeigt = {...Regeln.namen, 'dauer_stunden', 'dauer_tage', 'groesse'}
      ..remove('dauer');
    expect(standard.werte.keys.toSet(), gezeigt);
    for (final n in Regeln.namen) {
      expect(regelName(t, n), isNot('Regel'), reason: n);
      expect(regelWert(t, standard, n), isNot(contains('null')), reason: n);
    }
  });

  test('transport and times in words', () {
    expect(verkehrsmittelText(t, []), 'Nur zu Fuß');
    expect(
      verkehrsmittelText(t, deutschlandticket.toList()),
      'Deutschlandticket',
    );
    expect(
      verkehrsmittelText(t, [...deutschlandticket, 'rad']),
      'Deutschlandticket, Fahrrad',
    );
    expect(verkehrsmittelText(t, ['tram', 'bus']), 'Bus, Tram');
    expect(minutenText(t, 90), '1 Std. 30 Min.');
    expect(uhrzeitText('08:00'), '8');
    expect(uhrzeitText('22:30'), '22:30');
  });
}
