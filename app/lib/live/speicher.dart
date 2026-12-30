import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

part 'speicher.g.dart';

/// Actions waiting for the server, in the order in which they happened.
@DataClassName('Wartend')
class Ausgang extends Table {
  IntColumn get lfd => integer().autoIncrement()();
  TextColumn get spiel => text()();
  TextColumn get id => text().unique()();
  TextColumn get was => text()();

  /// Clock of the phone in milliseconds, right or wrong.
  IntColumn get zeitMs => integer()();
  TextColumn get daten => text()();
  TextColumn get ort => text().nullable()();
  IntColumn get versuche => integer().withDefault(const Constant(0))();

  /// Why the server refused it; stays until the person has seen it.
  TextColumn get abgelehnt => text().nullable()();
}

/// Messages of the server without gaps, per game.
@DataClassName('Gemeldet')
class Meldungen extends Table {
  TextColumn get spiel => text()();
  IntColumn get nr => integer()();
  TextColumn get inhalt => text()();

  @override
  Set<Column<Object>> get primaryKey => {spiel, nr};
}

/// The last view of a game, so that it is there without network.
@DataClassName('Stand')
class Staende extends Table {
  TextColumn get spiel => text()();
  TextColumn get strom => text()();
  TextColumn get konto => text()();
  TextColumn get sicht => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {spiel};
}

/// Messages of the team chat ([team] set) and the common chat, as far as the server lets this person read them.
@DataClassName('Nachricht')
class Nachrichten extends Table {
  TextColumn get spiel => text()();
  TextColumn get id => text()();
  TextColumn get team => text().nullable()();
  TextColumn get spieler => text()();

  /// Order in its chat, and the last change the server has told us about.
  IntColumn get nr => integer()();
  IntColumn get stand => integer()();

  /// Empty: removed.
  TextColumn get inhalt => text().nullable()();
  TextColumn get zeit => text()();
  BoolColumn get gelesen => boolean()();

  @override
  Set<Column<Object>> get primaryKey => {spiel, id};
}

/// Local storage. Losing it is harmless except for waiting actions: everything else comes from the server again.
@DriftDatabase(tables: [Ausgang, Meldungen, Staende, Nachrichten])
class Speicher extends _$Speicher {
  new([QueryExecutor? datei]) : super(datei ?? _datei());

  static QueryExecutor _datei() => driftDatabase(
    name: 'schnapp',
    native: const DriftNativeOptions(
      databaseDirectory: getApplicationSupportDirectory,
    ),
  );

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, von, _) async {
      if (von < 2) await m.createTable(nachrichten);
    },
  );

  // --- outbox ---

  /// A new location replaces one still waiting: after a dead zone only the newest matters.
  Future<void> einreihen(AusgangCompanion aktion, {String? ausser}) =>
      transaction(() async {
        if (nurOrt.contains(aktion.was.value)) {
          await standorteVergessen(aktion.spiel.value, ausser: ausser);
        }
        await into(ausgang).insert(aktion);
      });

  /// Actions that only bring a place.
  static const nurOrt = ['standort', 'notfall_standort'];
  static const notfall = 'notfall_ausloesen';
  static const chat = 'chat_senden';

  /// Places not sent yet, except the one on its way.
  Future<void> standorteVergessen(String spiel, {String? ausser}) =>
      (delete(ausgang)..where(
            (a) =>
                a.spiel.equals(spiel) &
                a.was.isIn(nurOrt) &
                a.id.equals(ausser ?? '').not(),
          ))
          .go();

  /// A call for help overtakes everything; no chat holds up the game.
  Future<Wartend?> naechste(String spiel) =>
      (select(ausgang)
            ..where((a) => a.spiel.equals(spiel) & a.abgelehnt.isNull())
            ..orderBy([
              (a) => OrderingTerm.desc(a.was.equals(notfall)),
              (a) => OrderingTerm(expression: a.was.equals(chat)),
              (a) => OrderingTerm(expression: a.lfd),
            ])
            ..limit(1))
          .getSingleOrNull();

  /// Waiting and refused actions; locations are nobody's concern.
  Stream<List<Wartend>> nachzuegler(String spiel) =>
      (select(ausgang)
            ..where((a) => a.spiel.equals(spiel) & a.was.isNotIn(nurOrt))
            ..orderBy([(a) => OrderingTerm(expression: a.lfd)]))
          .watch();

  Future<void> erledigt(String id) =>
      (delete(ausgang)..where((a) => a.id.equals(id))).go();

  Future<void> ablehnen(String id, String grund) =>
      (update(ausgang)..where((a) => a.id.equals(id))).write(
        AusgangCompanion(abgelehnt: Value(grund)),
      );

  Future<void> versucht(String id, int versuche) =>
      (update(ausgang)..where((a) => a.id.equals(id))).write(
        AusgangCompanion(versuche: Value(versuche)),
      );

  // --- messages and view ---

  Future<Stand?> stand(String spiel) =>
      (select(staende)..where((s) => s.spiel.equals(spiel))).getSingleOrNull();

  Future<int> letzteNr(String spiel) async {
    final hoechste = meldungen.nr.max();
    final zeile =
        await (selectOnly(meldungen)
              ..addColumns([hoechste])
              ..where(meldungen.spiel.equals(spiel)))
            .getSingle();
    final nr = zeile.read(hoechste);
    return nr ?? 0;
  }

  Future<void> begruesst(
    String spiel,
    String strom,
    String konto, {
    required bool vonVorn,
  }) => transaction(() async {
    if (vonVorn) {
      await (delete(meldungen)..where((m) => m.spiel.equals(spiel))).go();
    }
    await into(staende).insert(
      StaendeCompanion.insert(spiel: spiel, strom: strom, konto: konto),
      onConflict: DoUpdate(
        (_) => StaendeCompanion(strom: Value(strom), konto: Value(konto)),
      ),
    );
  });

  Future<void> merken(String spiel, List<Map<String, dynamic>> liste) =>
      transaction(() async {
        for (final m in liste) {
          await into(meldungen).insert(
            MeldungenCompanion.insert(
              spiel: spiel,
              nr: m['nr'] as int,
              inhalt: jsonEncode(m),
            ),
          );
        }
      });

  Future<void> sichtMerken(String spiel, Map<String, dynamic> sicht) =>
      (update(staende)..where((s) => s.spiel.equals(spiel))).write(
        StaendeCompanion(sicht: Value(jsonEncode(sicht))),
      );

  Stream<List<Map<String, dynamic>>> verlauf(String spiel) =>
      (select(meldungen)
            ..where((m) => m.spiel.equals(spiel))
            ..orderBy([(m) => OrderingTerm(expression: m.nr)]))
          .map((m) => jsonDecode(m.inhalt) as Map<String, dynamic>)
          .watch();

  // --- chat ---

  /// Last change known of each chat: `alle` or the id of a team.
  Future<Map<String, int>> chatStaende(String spiel) async {
    final hoechster = nachrichten.stand.max();
    final zeilen =
        await (selectOnly(nachrichten)
              ..addColumns([nachrichten.team, hoechster])
              ..where(nachrichten.spiel.equals(spiel))
              ..groupBy([nachrichten.team]))
            .get();
    return {
      for (final z in zeilen)
        z.read(nachrichten.team) ?? 'alle': z.read(hoechster) ?? 0,
    };
  }

  /// A message known already is replaced, for example when its text was removed; it stays read.
  Future<void> chatMerken(
    String spiel,
    List<Map<String, dynamic>> liste, {
    required String? konto,
  }) => transaction(() async {
    for (final n in liste) {
      await into(nachrichten).insert(
        NachrichtenCompanion.insert(
          spiel: spiel,
          id: n['id'] as String,
          team: Value(n['team'] as String?),
          spieler: n['spieler'] as String,
          nr: n['nr'] as int,
          stand: n['stand'] as int,
          inhalt: Value(n['text'] as String?),
          zeit: n['zeit'] as String,
          gelesen: n['spieler'] == konto || n['text'] == null,
        ),
        onConflict: DoUpdate(
          (_) => NachrichtenCompanion(
            stand: Value(n['stand'] as int),
            inhalt: Value(n['text'] as String?),
            gelesen: n['text'] == null
                ? const Value(true)
                : const Value.absent(),
          ),
        ),
      );
    }
  });

  Stream<List<Nachricht>> chatVerlauf(String spiel) =>
      (select(nachrichten)
            ..where((n) => n.spiel.equals(spiel))
            ..orderBy([(n) => OrderingTerm(expression: n.nr)]))
          .watch();

  Future<void> chatGelesen(String spiel, String? team) =>
      (update(nachrichten)..where(
            (n) =>
                n.spiel.equals(spiel) &
                n.team.equalsNullable(team) &
                n.gelesen.equals(false),
          ))
          .write(const NachrichtenCompanion(gelesen: Value(true)));

  /// Everything of the account: after signing out or deleting it.
  Future<void> leeren() => transaction(() async {
    for (final tabelle in allTables) {
      await delete(tabelle).go();
    }
  });

  /// Everything about a game, also places.
  Future<void> vergessen(String spiel) => transaction(() async {
    await (delete(ausgang)..where((a) => a.spiel.equals(spiel))).go();
    await (delete(meldungen)..where((m) => m.spiel.equals(spiel))).go();
    await (delete(staende)..where((s) => s.spiel.equals(spiel))).go();
    await (delete(nachrichten)..where((n) => n.spiel.equals(spiel))).go();
  });
}
