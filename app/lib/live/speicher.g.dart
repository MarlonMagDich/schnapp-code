// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'speicher.dart';

// ignore_for_file: type=lint
class $AusgangTable extends Ausgang with TableInfo<$AusgangTable, Wartend> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AusgangTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _lfdMeta = const VerificationMeta('lfd');
  @override
  late final GeneratedColumn<int> lfd = GeneratedColumn<int>(
    'lfd',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _spielMeta = const VerificationMeta('spiel');
  @override
  late final GeneratedColumn<String> spiel = GeneratedColumn<String>(
    'spiel',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _wasMeta = const VerificationMeta('was');
  @override
  late final GeneratedColumn<String> was = GeneratedColumn<String>(
    'was',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _zeitMsMeta = const VerificationMeta('zeitMs');
  @override
  late final GeneratedColumn<int> zeitMs = GeneratedColumn<int>(
    'zeit_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _datenMeta = const VerificationMeta('daten');
  @override
  late final GeneratedColumn<String> daten = GeneratedColumn<String>(
    'daten',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _ortMeta = const VerificationMeta('ort');
  @override
  late final GeneratedColumn<String> ort = GeneratedColumn<String>(
    'ort',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _versucheMeta = const VerificationMeta(
    'versuche',
  );
  @override
  late final GeneratedColumn<int> versuche = GeneratedColumn<int>(
    'versuche',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _abgelehntMeta = const VerificationMeta(
    'abgelehnt',
  );
  @override
  late final GeneratedColumn<String> abgelehnt = GeneratedColumn<String>(
    'abgelehnt',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    lfd,
    spiel,
    id,
    was,
    zeitMs,
    daten,
    ort,
    versuche,
    abgelehnt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'ausgang';
  @override
  VerificationContext validateIntegrity(
    Insertable<Wartend> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('lfd')) {
      context.handle(
        _lfdMeta,
        lfd.isAcceptableOrUnknown(data['lfd']!, _lfdMeta),
      );
    }
    if (data.containsKey('spiel')) {
      context.handle(
        _spielMeta,
        spiel.isAcceptableOrUnknown(data['spiel']!, _spielMeta),
      );
    } else if (isInserting) {
      context.missing(_spielMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('was')) {
      context.handle(
        _wasMeta,
        was.isAcceptableOrUnknown(data['was']!, _wasMeta),
      );
    } else if (isInserting) {
      context.missing(_wasMeta);
    }
    if (data.containsKey('zeit_ms')) {
      context.handle(
        _zeitMsMeta,
        zeitMs.isAcceptableOrUnknown(data['zeit_ms']!, _zeitMsMeta),
      );
    } else if (isInserting) {
      context.missing(_zeitMsMeta);
    }
    if (data.containsKey('daten')) {
      context.handle(
        _datenMeta,
        daten.isAcceptableOrUnknown(data['daten']!, _datenMeta),
      );
    } else if (isInserting) {
      context.missing(_datenMeta);
    }
    if (data.containsKey('ort')) {
      context.handle(
        _ortMeta,
        ort.isAcceptableOrUnknown(data['ort']!, _ortMeta),
      );
    }
    if (data.containsKey('versuche')) {
      context.handle(
        _versucheMeta,
        versuche.isAcceptableOrUnknown(data['versuche']!, _versucheMeta),
      );
    }
    if (data.containsKey('abgelehnt')) {
      context.handle(
        _abgelehntMeta,
        abgelehnt.isAcceptableOrUnknown(data['abgelehnt']!, _abgelehntMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {lfd};
  @override
  Wartend map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Wartend(
      lfd: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}lfd'],
      )!,
      spiel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}spiel'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      was: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}was'],
      )!,
      zeitMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}zeit_ms'],
      )!,
      daten: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}daten'],
      )!,
      ort: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ort'],
      ),
      versuche: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}versuche'],
      )!,
      abgelehnt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}abgelehnt'],
      ),
    );
  }

  @override
  $AusgangTable createAlias(String alias) {
    return $AusgangTable(attachedDatabase, alias);
  }
}

class Wartend extends DataClass implements Insertable<Wartend> {
  final int lfd;
  final String spiel;
  final String id;
  final String was;

  /// Clock of the phone in milliseconds, right or wrong.
  final int zeitMs;
  final String daten;
  final String? ort;
  final int versuche;

  /// Why the server refused it; stays until the person has seen it.
  final String? abgelehnt;
  const Wartend({
    required this.lfd,
    required this.spiel,
    required this.id,
    required this.was,
    required this.zeitMs,
    required this.daten,
    this.ort,
    required this.versuche,
    this.abgelehnt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['lfd'] = Variable<int>(lfd);
    map['spiel'] = Variable<String>(spiel);
    map['id'] = Variable<String>(id);
    map['was'] = Variable<String>(was);
    map['zeit_ms'] = Variable<int>(zeitMs);
    map['daten'] = Variable<String>(daten);
    if (!nullToAbsent || ort != null) {
      map['ort'] = Variable<String>(ort);
    }
    map['versuche'] = Variable<int>(versuche);
    if (!nullToAbsent || abgelehnt != null) {
      map['abgelehnt'] = Variable<String>(abgelehnt);
    }
    return map;
  }

  AusgangCompanion toCompanion(bool nullToAbsent) {
    return AusgangCompanion(
      lfd: Value(lfd),
      spiel: Value(spiel),
      id: Value(id),
      was: Value(was),
      zeitMs: Value(zeitMs),
      daten: Value(daten),
      ort: ort == null && nullToAbsent ? const Value.absent() : Value(ort),
      versuche: Value(versuche),
      abgelehnt: abgelehnt == null && nullToAbsent
          ? const Value.absent()
          : Value(abgelehnt),
    );
  }

  factory Wartend.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Wartend(
      lfd: serializer.fromJson<int>(json['lfd']),
      spiel: serializer.fromJson<String>(json['spiel']),
      id: serializer.fromJson<String>(json['id']),
      was: serializer.fromJson<String>(json['was']),
      zeitMs: serializer.fromJson<int>(json['zeitMs']),
      daten: serializer.fromJson<String>(json['daten']),
      ort: serializer.fromJson<String?>(json['ort']),
      versuche: serializer.fromJson<int>(json['versuche']),
      abgelehnt: serializer.fromJson<String?>(json['abgelehnt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'lfd': serializer.toJson<int>(lfd),
      'spiel': serializer.toJson<String>(spiel),
      'id': serializer.toJson<String>(id),
      'was': serializer.toJson<String>(was),
      'zeitMs': serializer.toJson<int>(zeitMs),
      'daten': serializer.toJson<String>(daten),
      'ort': serializer.toJson<String?>(ort),
      'versuche': serializer.toJson<int>(versuche),
      'abgelehnt': serializer.toJson<String?>(abgelehnt),
    };
  }

  Wartend copyWith({
    int? lfd,
    String? spiel,
    String? id,
    String? was,
    int? zeitMs,
    String? daten,
    Value<String?> ort = const Value.absent(),
    int? versuche,
    Value<String?> abgelehnt = const Value.absent(),
  }) => Wartend(
    lfd: lfd ?? this.lfd,
    spiel: spiel ?? this.spiel,
    id: id ?? this.id,
    was: was ?? this.was,
    zeitMs: zeitMs ?? this.zeitMs,
    daten: daten ?? this.daten,
    ort: ort.present ? ort.value : this.ort,
    versuche: versuche ?? this.versuche,
    abgelehnt: abgelehnt.present ? abgelehnt.value : this.abgelehnt,
  );
  Wartend copyWithCompanion(AusgangCompanion data) {
    return Wartend(
      lfd: data.lfd.present ? data.lfd.value : this.lfd,
      spiel: data.spiel.present ? data.spiel.value : this.spiel,
      id: data.id.present ? data.id.value : this.id,
      was: data.was.present ? data.was.value : this.was,
      zeitMs: data.zeitMs.present ? data.zeitMs.value : this.zeitMs,
      daten: data.daten.present ? data.daten.value : this.daten,
      ort: data.ort.present ? data.ort.value : this.ort,
      versuche: data.versuche.present ? data.versuche.value : this.versuche,
      abgelehnt: data.abgelehnt.present ? data.abgelehnt.value : this.abgelehnt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Wartend(')
          ..write('lfd: $lfd, ')
          ..write('spiel: $spiel, ')
          ..write('id: $id, ')
          ..write('was: $was, ')
          ..write('zeitMs: $zeitMs, ')
          ..write('daten: $daten, ')
          ..write('ort: $ort, ')
          ..write('versuche: $versuche, ')
          ..write('abgelehnt: $abgelehnt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(lfd, spiel, id, was, zeitMs, daten, ort, versuche, abgelehnt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Wartend &&
          other.lfd == this.lfd &&
          other.spiel == this.spiel &&
          other.id == this.id &&
          other.was == this.was &&
          other.zeitMs == this.zeitMs &&
          other.daten == this.daten &&
          other.ort == this.ort &&
          other.versuche == this.versuche &&
          other.abgelehnt == this.abgelehnt);
}

class AusgangCompanion extends UpdateCompanion<Wartend> {
  final Value<int> lfd;
  final Value<String> spiel;
  final Value<String> id;
  final Value<String> was;
  final Value<int> zeitMs;
  final Value<String> daten;
  final Value<String?> ort;
  final Value<int> versuche;
  final Value<String?> abgelehnt;
  const AusgangCompanion({
    this.lfd = const Value.absent(),
    this.spiel = const Value.absent(),
    this.id = const Value.absent(),
    this.was = const Value.absent(),
    this.zeitMs = const Value.absent(),
    this.daten = const Value.absent(),
    this.ort = const Value.absent(),
    this.versuche = const Value.absent(),
    this.abgelehnt = const Value.absent(),
  });
  AusgangCompanion.insert({
    this.lfd = const Value.absent(),
    required String spiel,
    required String id,
    required String was,
    required int zeitMs,
    required String daten,
    this.ort = const Value.absent(),
    this.versuche = const Value.absent(),
    this.abgelehnt = const Value.absent(),
  }) : spiel = Value(spiel),
       id = Value(id),
       was = Value(was),
       zeitMs = Value(zeitMs),
       daten = Value(daten);
  static Insertable<Wartend> custom({
    Expression<int>? lfd,
    Expression<String>? spiel,
    Expression<String>? id,
    Expression<String>? was,
    Expression<int>? zeitMs,
    Expression<String>? daten,
    Expression<String>? ort,
    Expression<int>? versuche,
    Expression<String>? abgelehnt,
  }) {
    return RawValuesInsertable({
      if (lfd != null) 'lfd': lfd,
      if (spiel != null) 'spiel': spiel,
      if (id != null) 'id': id,
      if (was != null) 'was': was,
      if (zeitMs != null) 'zeit_ms': zeitMs,
      if (daten != null) 'daten': daten,
      if (ort != null) 'ort': ort,
      if (versuche != null) 'versuche': versuche,
      if (abgelehnt != null) 'abgelehnt': abgelehnt,
    });
  }

  AusgangCompanion copyWith({
    Value<int>? lfd,
    Value<String>? spiel,
    Value<String>? id,
    Value<String>? was,
    Value<int>? zeitMs,
    Value<String>? daten,
    Value<String?>? ort,
    Value<int>? versuche,
    Value<String?>? abgelehnt,
  }) {
    return AusgangCompanion(
      lfd: lfd ?? this.lfd,
      spiel: spiel ?? this.spiel,
      id: id ?? this.id,
      was: was ?? this.was,
      zeitMs: zeitMs ?? this.zeitMs,
      daten: daten ?? this.daten,
      ort: ort ?? this.ort,
      versuche: versuche ?? this.versuche,
      abgelehnt: abgelehnt ?? this.abgelehnt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (lfd.present) {
      map['lfd'] = Variable<int>(lfd.value);
    }
    if (spiel.present) {
      map['spiel'] = Variable<String>(spiel.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (was.present) {
      map['was'] = Variable<String>(was.value);
    }
    if (zeitMs.present) {
      map['zeit_ms'] = Variable<int>(zeitMs.value);
    }
    if (daten.present) {
      map['daten'] = Variable<String>(daten.value);
    }
    if (ort.present) {
      map['ort'] = Variable<String>(ort.value);
    }
    if (versuche.present) {
      map['versuche'] = Variable<int>(versuche.value);
    }
    if (abgelehnt.present) {
      map['abgelehnt'] = Variable<String>(abgelehnt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AusgangCompanion(')
          ..write('lfd: $lfd, ')
          ..write('spiel: $spiel, ')
          ..write('id: $id, ')
          ..write('was: $was, ')
          ..write('zeitMs: $zeitMs, ')
          ..write('daten: $daten, ')
          ..write('ort: $ort, ')
          ..write('versuche: $versuche, ')
          ..write('abgelehnt: $abgelehnt')
          ..write(')'))
        .toString();
  }
}

class $MeldungenTable extends Meldungen
    with TableInfo<$MeldungenTable, Gemeldet> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MeldungenTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _spielMeta = const VerificationMeta('spiel');
  @override
  late final GeneratedColumn<String> spiel = GeneratedColumn<String>(
    'spiel',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nrMeta = const VerificationMeta('nr');
  @override
  late final GeneratedColumn<int> nr = GeneratedColumn<int>(
    'nr',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _inhaltMeta = const VerificationMeta('inhalt');
  @override
  late final GeneratedColumn<String> inhalt = GeneratedColumn<String>(
    'inhalt',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [spiel, nr, inhalt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'meldungen';
  @override
  VerificationContext validateIntegrity(
    Insertable<Gemeldet> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('spiel')) {
      context.handle(
        _spielMeta,
        spiel.isAcceptableOrUnknown(data['spiel']!, _spielMeta),
      );
    } else if (isInserting) {
      context.missing(_spielMeta);
    }
    if (data.containsKey('nr')) {
      context.handle(_nrMeta, nr.isAcceptableOrUnknown(data['nr']!, _nrMeta));
    } else if (isInserting) {
      context.missing(_nrMeta);
    }
    if (data.containsKey('inhalt')) {
      context.handle(
        _inhaltMeta,
        inhalt.isAcceptableOrUnknown(data['inhalt']!, _inhaltMeta),
      );
    } else if (isInserting) {
      context.missing(_inhaltMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {spiel, nr};
  @override
  Gemeldet map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Gemeldet(
      spiel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}spiel'],
      )!,
      nr: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}nr'],
      )!,
      inhalt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}inhalt'],
      )!,
    );
  }

  @override
  $MeldungenTable createAlias(String alias) {
    return $MeldungenTable(attachedDatabase, alias);
  }
}

class Gemeldet extends DataClass implements Insertable<Gemeldet> {
  final String spiel;
  final int nr;
  final String inhalt;
  const Gemeldet({required this.spiel, required this.nr, required this.inhalt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['spiel'] = Variable<String>(spiel);
    map['nr'] = Variable<int>(nr);
    map['inhalt'] = Variable<String>(inhalt);
    return map;
  }

  MeldungenCompanion toCompanion(bool nullToAbsent) {
    return MeldungenCompanion(
      spiel: Value(spiel),
      nr: Value(nr),
      inhalt: Value(inhalt),
    );
  }

  factory Gemeldet.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Gemeldet(
      spiel: serializer.fromJson<String>(json['spiel']),
      nr: serializer.fromJson<int>(json['nr']),
      inhalt: serializer.fromJson<String>(json['inhalt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'spiel': serializer.toJson<String>(spiel),
      'nr': serializer.toJson<int>(nr),
      'inhalt': serializer.toJson<String>(inhalt),
    };
  }

  Gemeldet copyWith({String? spiel, int? nr, String? inhalt}) => Gemeldet(
    spiel: spiel ?? this.spiel,
    nr: nr ?? this.nr,
    inhalt: inhalt ?? this.inhalt,
  );
  Gemeldet copyWithCompanion(MeldungenCompanion data) {
    return Gemeldet(
      spiel: data.spiel.present ? data.spiel.value : this.spiel,
      nr: data.nr.present ? data.nr.value : this.nr,
      inhalt: data.inhalt.present ? data.inhalt.value : this.inhalt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Gemeldet(')
          ..write('spiel: $spiel, ')
          ..write('nr: $nr, ')
          ..write('inhalt: $inhalt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(spiel, nr, inhalt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Gemeldet &&
          other.spiel == this.spiel &&
          other.nr == this.nr &&
          other.inhalt == this.inhalt);
}

class MeldungenCompanion extends UpdateCompanion<Gemeldet> {
  final Value<String> spiel;
  final Value<int> nr;
  final Value<String> inhalt;
  final Value<int> rowid;
  const MeldungenCompanion({
    this.spiel = const Value.absent(),
    this.nr = const Value.absent(),
    this.inhalt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MeldungenCompanion.insert({
    required String spiel,
    required int nr,
    required String inhalt,
    this.rowid = const Value.absent(),
  }) : spiel = Value(spiel),
       nr = Value(nr),
       inhalt = Value(inhalt);
  static Insertable<Gemeldet> custom({
    Expression<String>? spiel,
    Expression<int>? nr,
    Expression<String>? inhalt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (spiel != null) 'spiel': spiel,
      if (nr != null) 'nr': nr,
      if (inhalt != null) 'inhalt': inhalt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MeldungenCompanion copyWith({
    Value<String>? spiel,
    Value<int>? nr,
    Value<String>? inhalt,
    Value<int>? rowid,
  }) {
    return MeldungenCompanion(
      spiel: spiel ?? this.spiel,
      nr: nr ?? this.nr,
      inhalt: inhalt ?? this.inhalt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (spiel.present) {
      map['spiel'] = Variable<String>(spiel.value);
    }
    if (nr.present) {
      map['nr'] = Variable<int>(nr.value);
    }
    if (inhalt.present) {
      map['inhalt'] = Variable<String>(inhalt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MeldungenCompanion(')
          ..write('spiel: $spiel, ')
          ..write('nr: $nr, ')
          ..write('inhalt: $inhalt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StaendeTable extends Staende with TableInfo<$StaendeTable, Stand> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StaendeTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _spielMeta = const VerificationMeta('spiel');
  @override
  late final GeneratedColumn<String> spiel = GeneratedColumn<String>(
    'spiel',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stromMeta = const VerificationMeta('strom');
  @override
  late final GeneratedColumn<String> strom = GeneratedColumn<String>(
    'strom',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _kontoMeta = const VerificationMeta('konto');
  @override
  late final GeneratedColumn<String> konto = GeneratedColumn<String>(
    'konto',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sichtMeta = const VerificationMeta('sicht');
  @override
  late final GeneratedColumn<String> sicht = GeneratedColumn<String>(
    'sicht',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [spiel, strom, konto, sicht];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'staende';
  @override
  VerificationContext validateIntegrity(
    Insertable<Stand> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('spiel')) {
      context.handle(
        _spielMeta,
        spiel.isAcceptableOrUnknown(data['spiel']!, _spielMeta),
      );
    } else if (isInserting) {
      context.missing(_spielMeta);
    }
    if (data.containsKey('strom')) {
      context.handle(
        _stromMeta,
        strom.isAcceptableOrUnknown(data['strom']!, _stromMeta),
      );
    } else if (isInserting) {
      context.missing(_stromMeta);
    }
    if (data.containsKey('konto')) {
      context.handle(
        _kontoMeta,
        konto.isAcceptableOrUnknown(data['konto']!, _kontoMeta),
      );
    } else if (isInserting) {
      context.missing(_kontoMeta);
    }
    if (data.containsKey('sicht')) {
      context.handle(
        _sichtMeta,
        sicht.isAcceptableOrUnknown(data['sicht']!, _sichtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {spiel};
  @override
  Stand map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Stand(
      spiel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}spiel'],
      )!,
      strom: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}strom'],
      )!,
      konto: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}konto'],
      )!,
      sicht: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sicht'],
      ),
    );
  }

  @override
  $StaendeTable createAlias(String alias) {
    return $StaendeTable(attachedDatabase, alias);
  }
}

class Stand extends DataClass implements Insertable<Stand> {
  final String spiel;
  final String strom;
  final String konto;
  final String? sicht;
  const Stand({
    required this.spiel,
    required this.strom,
    required this.konto,
    this.sicht,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['spiel'] = Variable<String>(spiel);
    map['strom'] = Variable<String>(strom);
    map['konto'] = Variable<String>(konto);
    if (!nullToAbsent || sicht != null) {
      map['sicht'] = Variable<String>(sicht);
    }
    return map;
  }

  StaendeCompanion toCompanion(bool nullToAbsent) {
    return StaendeCompanion(
      spiel: Value(spiel),
      strom: Value(strom),
      konto: Value(konto),
      sicht: sicht == null && nullToAbsent
          ? const Value.absent()
          : Value(sicht),
    );
  }

  factory Stand.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Stand(
      spiel: serializer.fromJson<String>(json['spiel']),
      strom: serializer.fromJson<String>(json['strom']),
      konto: serializer.fromJson<String>(json['konto']),
      sicht: serializer.fromJson<String?>(json['sicht']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'spiel': serializer.toJson<String>(spiel),
      'strom': serializer.toJson<String>(strom),
      'konto': serializer.toJson<String>(konto),
      'sicht': serializer.toJson<String?>(sicht),
    };
  }

  Stand copyWith({
    String? spiel,
    String? strom,
    String? konto,
    Value<String?> sicht = const Value.absent(),
  }) => Stand(
    spiel: spiel ?? this.spiel,
    strom: strom ?? this.strom,
    konto: konto ?? this.konto,
    sicht: sicht.present ? sicht.value : this.sicht,
  );
  Stand copyWithCompanion(StaendeCompanion data) {
    return Stand(
      spiel: data.spiel.present ? data.spiel.value : this.spiel,
      strom: data.strom.present ? data.strom.value : this.strom,
      konto: data.konto.present ? data.konto.value : this.konto,
      sicht: data.sicht.present ? data.sicht.value : this.sicht,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Stand(')
          ..write('spiel: $spiel, ')
          ..write('strom: $strom, ')
          ..write('konto: $konto, ')
          ..write('sicht: $sicht')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(spiel, strom, konto, sicht);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Stand &&
          other.spiel == this.spiel &&
          other.strom == this.strom &&
          other.konto == this.konto &&
          other.sicht == this.sicht);
}

class StaendeCompanion extends UpdateCompanion<Stand> {
  final Value<String> spiel;
  final Value<String> strom;
  final Value<String> konto;
  final Value<String?> sicht;
  final Value<int> rowid;
  const StaendeCompanion({
    this.spiel = const Value.absent(),
    this.strom = const Value.absent(),
    this.konto = const Value.absent(),
    this.sicht = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  StaendeCompanion.insert({
    required String spiel,
    required String strom,
    required String konto,
    this.sicht = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : spiel = Value(spiel),
       strom = Value(strom),
       konto = Value(konto);
  static Insertable<Stand> custom({
    Expression<String>? spiel,
    Expression<String>? strom,
    Expression<String>? konto,
    Expression<String>? sicht,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (spiel != null) 'spiel': spiel,
      if (strom != null) 'strom': strom,
      if (konto != null) 'konto': konto,
      if (sicht != null) 'sicht': sicht,
      if (rowid != null) 'rowid': rowid,
    });
  }

  StaendeCompanion copyWith({
    Value<String>? spiel,
    Value<String>? strom,
    Value<String>? konto,
    Value<String?>? sicht,
    Value<int>? rowid,
  }) {
    return StaendeCompanion(
      spiel: spiel ?? this.spiel,
      strom: strom ?? this.strom,
      konto: konto ?? this.konto,
      sicht: sicht ?? this.sicht,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (spiel.present) {
      map['spiel'] = Variable<String>(spiel.value);
    }
    if (strom.present) {
      map['strom'] = Variable<String>(strom.value);
    }
    if (konto.present) {
      map['konto'] = Variable<String>(konto.value);
    }
    if (sicht.present) {
      map['sicht'] = Variable<String>(sicht.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StaendeCompanion(')
          ..write('spiel: $spiel, ')
          ..write('strom: $strom, ')
          ..write('konto: $konto, ')
          ..write('sicht: $sicht, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $NachrichtenTable extends Nachrichten
    with TableInfo<$NachrichtenTable, Nachricht> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $NachrichtenTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _spielMeta = const VerificationMeta('spiel');
  @override
  late final GeneratedColumn<String> spiel = GeneratedColumn<String>(
    'spiel',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _teamMeta = const VerificationMeta('team');
  @override
  late final GeneratedColumn<String> team = GeneratedColumn<String>(
    'team',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _spielerMeta = const VerificationMeta(
    'spieler',
  );
  @override
  late final GeneratedColumn<String> spieler = GeneratedColumn<String>(
    'spieler',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nrMeta = const VerificationMeta('nr');
  @override
  late final GeneratedColumn<int> nr = GeneratedColumn<int>(
    'nr',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _standMeta = const VerificationMeta('stand');
  @override
  late final GeneratedColumn<int> stand = GeneratedColumn<int>(
    'stand',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _inhaltMeta = const VerificationMeta('inhalt');
  @override
  late final GeneratedColumn<String> inhalt = GeneratedColumn<String>(
    'inhalt',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _zeitMeta = const VerificationMeta('zeit');
  @override
  late final GeneratedColumn<String> zeit = GeneratedColumn<String>(
    'zeit',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _gelesenMeta = const VerificationMeta(
    'gelesen',
  );
  @override
  late final GeneratedColumn<bool> gelesen = GeneratedColumn<bool>(
    'gelesen',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("gelesen" IN (0, 1))',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [
    spiel,
    id,
    team,
    spieler,
    nr,
    stand,
    inhalt,
    zeit,
    gelesen,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'nachrichten';
  @override
  VerificationContext validateIntegrity(
    Insertable<Nachricht> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('spiel')) {
      context.handle(
        _spielMeta,
        spiel.isAcceptableOrUnknown(data['spiel']!, _spielMeta),
      );
    } else if (isInserting) {
      context.missing(_spielMeta);
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('team')) {
      context.handle(
        _teamMeta,
        team.isAcceptableOrUnknown(data['team']!, _teamMeta),
      );
    }
    if (data.containsKey('spieler')) {
      context.handle(
        _spielerMeta,
        spieler.isAcceptableOrUnknown(data['spieler']!, _spielerMeta),
      );
    } else if (isInserting) {
      context.missing(_spielerMeta);
    }
    if (data.containsKey('nr')) {
      context.handle(_nrMeta, nr.isAcceptableOrUnknown(data['nr']!, _nrMeta));
    } else if (isInserting) {
      context.missing(_nrMeta);
    }
    if (data.containsKey('stand')) {
      context.handle(
        _standMeta,
        stand.isAcceptableOrUnknown(data['stand']!, _standMeta),
      );
    } else if (isInserting) {
      context.missing(_standMeta);
    }
    if (data.containsKey('inhalt')) {
      context.handle(
        _inhaltMeta,
        inhalt.isAcceptableOrUnknown(data['inhalt']!, _inhaltMeta),
      );
    }
    if (data.containsKey('zeit')) {
      context.handle(
        _zeitMeta,
        zeit.isAcceptableOrUnknown(data['zeit']!, _zeitMeta),
      );
    } else if (isInserting) {
      context.missing(_zeitMeta);
    }
    if (data.containsKey('gelesen')) {
      context.handle(
        _gelesenMeta,
        gelesen.isAcceptableOrUnknown(data['gelesen']!, _gelesenMeta),
      );
    } else if (isInserting) {
      context.missing(_gelesenMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {spiel, id};
  @override
  Nachricht map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Nachricht(
      spiel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}spiel'],
      )!,
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      team: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}team'],
      ),
      spieler: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}spieler'],
      )!,
      nr: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}nr'],
      )!,
      stand: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}stand'],
      )!,
      inhalt: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}inhalt'],
      ),
      zeit: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}zeit'],
      )!,
      gelesen: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}gelesen'],
      )!,
    );
  }

  @override
  $NachrichtenTable createAlias(String alias) {
    return $NachrichtenTable(attachedDatabase, alias);
  }
}

class Nachricht extends DataClass implements Insertable<Nachricht> {
  final String spiel;
  final String id;
  final String? team;
  final String spieler;

  /// Order in its chat, and the last change the server has told us about.
  final int nr;
  final int stand;

  /// Empty: removed.
  final String? inhalt;
  final String zeit;
  final bool gelesen;
  const Nachricht({
    required this.spiel,
    required this.id,
    this.team,
    required this.spieler,
    required this.nr,
    required this.stand,
    this.inhalt,
    required this.zeit,
    required this.gelesen,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['spiel'] = Variable<String>(spiel);
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || team != null) {
      map['team'] = Variable<String>(team);
    }
    map['spieler'] = Variable<String>(spieler);
    map['nr'] = Variable<int>(nr);
    map['stand'] = Variable<int>(stand);
    if (!nullToAbsent || inhalt != null) {
      map['inhalt'] = Variable<String>(inhalt);
    }
    map['zeit'] = Variable<String>(zeit);
    map['gelesen'] = Variable<bool>(gelesen);
    return map;
  }

  NachrichtenCompanion toCompanion(bool nullToAbsent) {
    return NachrichtenCompanion(
      spiel: Value(spiel),
      id: Value(id),
      team: team == null && nullToAbsent ? const Value.absent() : Value(team),
      spieler: Value(spieler),
      nr: Value(nr),
      stand: Value(stand),
      inhalt: inhalt == null && nullToAbsent
          ? const Value.absent()
          : Value(inhalt),
      zeit: Value(zeit),
      gelesen: Value(gelesen),
    );
  }

  factory Nachricht.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Nachricht(
      spiel: serializer.fromJson<String>(json['spiel']),
      id: serializer.fromJson<String>(json['id']),
      team: serializer.fromJson<String?>(json['team']),
      spieler: serializer.fromJson<String>(json['spieler']),
      nr: serializer.fromJson<int>(json['nr']),
      stand: serializer.fromJson<int>(json['stand']),
      inhalt: serializer.fromJson<String?>(json['inhalt']),
      zeit: serializer.fromJson<String>(json['zeit']),
      gelesen: serializer.fromJson<bool>(json['gelesen']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'spiel': serializer.toJson<String>(spiel),
      'id': serializer.toJson<String>(id),
      'team': serializer.toJson<String?>(team),
      'spieler': serializer.toJson<String>(spieler),
      'nr': serializer.toJson<int>(nr),
      'stand': serializer.toJson<int>(stand),
      'inhalt': serializer.toJson<String?>(inhalt),
      'zeit': serializer.toJson<String>(zeit),
      'gelesen': serializer.toJson<bool>(gelesen),
    };
  }

  Nachricht copyWith({
    String? spiel,
    String? id,
    Value<String?> team = const Value.absent(),
    String? spieler,
    int? nr,
    int? stand,
    Value<String?> inhalt = const Value.absent(),
    String? zeit,
    bool? gelesen,
  }) => Nachricht(
    spiel: spiel ?? this.spiel,
    id: id ?? this.id,
    team: team.present ? team.value : this.team,
    spieler: spieler ?? this.spieler,
    nr: nr ?? this.nr,
    stand: stand ?? this.stand,
    inhalt: inhalt.present ? inhalt.value : this.inhalt,
    zeit: zeit ?? this.zeit,
    gelesen: gelesen ?? this.gelesen,
  );
  Nachricht copyWithCompanion(NachrichtenCompanion data) {
    return Nachricht(
      spiel: data.spiel.present ? data.spiel.value : this.spiel,
      id: data.id.present ? data.id.value : this.id,
      team: data.team.present ? data.team.value : this.team,
      spieler: data.spieler.present ? data.spieler.value : this.spieler,
      nr: data.nr.present ? data.nr.value : this.nr,
      stand: data.stand.present ? data.stand.value : this.stand,
      inhalt: data.inhalt.present ? data.inhalt.value : this.inhalt,
      zeit: data.zeit.present ? data.zeit.value : this.zeit,
      gelesen: data.gelesen.present ? data.gelesen.value : this.gelesen,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Nachricht(')
          ..write('spiel: $spiel, ')
          ..write('id: $id, ')
          ..write('team: $team, ')
          ..write('spieler: $spieler, ')
          ..write('nr: $nr, ')
          ..write('stand: $stand, ')
          ..write('inhalt: $inhalt, ')
          ..write('zeit: $zeit, ')
          ..write('gelesen: $gelesen')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(spiel, id, team, spieler, nr, stand, inhalt, zeit, gelesen);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Nachricht &&
          other.spiel == this.spiel &&
          other.id == this.id &&
          other.team == this.team &&
          other.spieler == this.spieler &&
          other.nr == this.nr &&
          other.stand == this.stand &&
          other.inhalt == this.inhalt &&
          other.zeit == this.zeit &&
          other.gelesen == this.gelesen);
}

class NachrichtenCompanion extends UpdateCompanion<Nachricht> {
  final Value<String> spiel;
  final Value<String> id;
  final Value<String?> team;
  final Value<String> spieler;
  final Value<int> nr;
  final Value<int> stand;
  final Value<String?> inhalt;
  final Value<String> zeit;
  final Value<bool> gelesen;
  final Value<int> rowid;
  const NachrichtenCompanion({
    this.spiel = const Value.absent(),
    this.id = const Value.absent(),
    this.team = const Value.absent(),
    this.spieler = const Value.absent(),
    this.nr = const Value.absent(),
    this.stand = const Value.absent(),
    this.inhalt = const Value.absent(),
    this.zeit = const Value.absent(),
    this.gelesen = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  NachrichtenCompanion.insert({
    required String spiel,
    required String id,
    this.team = const Value.absent(),
    required String spieler,
    required int nr,
    required int stand,
    this.inhalt = const Value.absent(),
    required String zeit,
    required bool gelesen,
    this.rowid = const Value.absent(),
  }) : spiel = Value(spiel),
       id = Value(id),
       spieler = Value(spieler),
       nr = Value(nr),
       stand = Value(stand),
       zeit = Value(zeit),
       gelesen = Value(gelesen);
  static Insertable<Nachricht> custom({
    Expression<String>? spiel,
    Expression<String>? id,
    Expression<String>? team,
    Expression<String>? spieler,
    Expression<int>? nr,
    Expression<int>? stand,
    Expression<String>? inhalt,
    Expression<String>? zeit,
    Expression<bool>? gelesen,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (spiel != null) 'spiel': spiel,
      if (id != null) 'id': id,
      if (team != null) 'team': team,
      if (spieler != null) 'spieler': spieler,
      if (nr != null) 'nr': nr,
      if (stand != null) 'stand': stand,
      if (inhalt != null) 'inhalt': inhalt,
      if (zeit != null) 'zeit': zeit,
      if (gelesen != null) 'gelesen': gelesen,
      if (rowid != null) 'rowid': rowid,
    });
  }

  NachrichtenCompanion copyWith({
    Value<String>? spiel,
    Value<String>? id,
    Value<String?>? team,
    Value<String>? spieler,
    Value<int>? nr,
    Value<int>? stand,
    Value<String?>? inhalt,
    Value<String>? zeit,
    Value<bool>? gelesen,
    Value<int>? rowid,
  }) {
    return NachrichtenCompanion(
      spiel: spiel ?? this.spiel,
      id: id ?? this.id,
      team: team ?? this.team,
      spieler: spieler ?? this.spieler,
      nr: nr ?? this.nr,
      stand: stand ?? this.stand,
      inhalt: inhalt ?? this.inhalt,
      zeit: zeit ?? this.zeit,
      gelesen: gelesen ?? this.gelesen,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (spiel.present) {
      map['spiel'] = Variable<String>(spiel.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (team.present) {
      map['team'] = Variable<String>(team.value);
    }
    if (spieler.present) {
      map['spieler'] = Variable<String>(spieler.value);
    }
    if (nr.present) {
      map['nr'] = Variable<int>(nr.value);
    }
    if (stand.present) {
      map['stand'] = Variable<int>(stand.value);
    }
    if (inhalt.present) {
      map['inhalt'] = Variable<String>(inhalt.value);
    }
    if (zeit.present) {
      map['zeit'] = Variable<String>(zeit.value);
    }
    if (gelesen.present) {
      map['gelesen'] = Variable<bool>(gelesen.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('NachrichtenCompanion(')
          ..write('spiel: $spiel, ')
          ..write('id: $id, ')
          ..write('team: $team, ')
          ..write('spieler: $spieler, ')
          ..write('nr: $nr, ')
          ..write('stand: $stand, ')
          ..write('inhalt: $inhalt, ')
          ..write('zeit: $zeit, ')
          ..write('gelesen: $gelesen, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$Speicher extends GeneratedDatabase {
  _$Speicher(QueryExecutor e) : super(e);
  $SpeicherManager get managers => $SpeicherManager(this);
  late final $AusgangTable ausgang = $AusgangTable(this);
  late final $MeldungenTable meldungen = $MeldungenTable(this);
  late final $StaendeTable staende = $StaendeTable(this);
  late final $NachrichtenTable nachrichten = $NachrichtenTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    ausgang,
    meldungen,
    staende,
    nachrichten,
  ];
}

typedef $$AusgangTableCreateCompanionBuilder = AusgangCompanion Function({
  Value<int> lfd,
  required String spiel,
  required String id,
  required String was,
  required int zeitMs,
  required String daten,
  Value<String?> ort,
  Value<int> versuche,
  Value<String?> abgelehnt,
});
typedef $$AusgangTableUpdateCompanionBuilder = AusgangCompanion Function({
  Value<int> lfd,
  Value<String> spiel,
  Value<String> id,
  Value<String> was,
  Value<int> zeitMs,
  Value<String> daten,
  Value<String?> ort,
  Value<int> versuche,
  Value<String?> abgelehnt,
});

class $$AusgangTableFilterComposer extends Composer<_$Speicher, $AusgangTable> {
  $$AusgangTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get lfd => $composableBuilder(
    column: $table.lfd,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get was => $composableBuilder(
    column: $table.was,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get zeitMs => $composableBuilder(
    column: $table.zeitMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get daten => $composableBuilder(
    column: $table.daten,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ort => $composableBuilder(
    column: $table.ort,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get versuche => $composableBuilder(
    column: $table.versuche,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get abgelehnt => $composableBuilder(
    column: $table.abgelehnt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AusgangTableOrderingComposer
    extends Composer<_$Speicher, $AusgangTable> {
  $$AusgangTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get lfd => $composableBuilder(
    column: $table.lfd,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get was => $composableBuilder(
    column: $table.was,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get zeitMs => $composableBuilder(
    column: $table.zeitMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get daten => $composableBuilder(
    column: $table.daten,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ort => $composableBuilder(
    column: $table.ort,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get versuche => $composableBuilder(
    column: $table.versuche,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get abgelehnt => $composableBuilder(
    column: $table.abgelehnt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AusgangTableAnnotationComposer
    extends Composer<_$Speicher, $AusgangTable> {
  $$AusgangTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get lfd =>
      $composableBuilder(column: $table.lfd, builder: (column) => column);

  GeneratedColumn<String> get spiel =>
      $composableBuilder(column: $table.spiel, builder: (column) => column);

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get was =>
      $composableBuilder(column: $table.was, builder: (column) => column);

  GeneratedColumn<int> get zeitMs =>
      $composableBuilder(column: $table.zeitMs, builder: (column) => column);

  GeneratedColumn<String> get daten =>
      $composableBuilder(column: $table.daten, builder: (column) => column);

  GeneratedColumn<String> get ort =>
      $composableBuilder(column: $table.ort, builder: (column) => column);

  GeneratedColumn<int> get versuche =>
      $composableBuilder(column: $table.versuche, builder: (column) => column);

  GeneratedColumn<String> get abgelehnt =>
      $composableBuilder(column: $table.abgelehnt, builder: (column) => column);
}

class $$AusgangTableTableManager
    extends
        RootTableManager<
          _$Speicher,
          $AusgangTable,
          Wartend,
          $$AusgangTableFilterComposer,
          $$AusgangTableOrderingComposer,
          $$AusgangTableAnnotationComposer,
          $$AusgangTableCreateCompanionBuilder,
          $$AusgangTableUpdateCompanionBuilder,
          (Wartend, BaseReferences<_$Speicher, $AusgangTable, Wartend>),
          Wartend,
          PrefetchHooks Function()
        > {
  $$AusgangTableTableManager(_$Speicher db, $AusgangTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AusgangTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AusgangTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AusgangTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> lfd = const Value.absent(),
                Value<String> spiel = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<String> was = const Value.absent(),
                Value<int> zeitMs = const Value.absent(),
                Value<String> daten = const Value.absent(),
                Value<String?> ort = const Value.absent(),
                Value<int> versuche = const Value.absent(),
                Value<String?> abgelehnt = const Value.absent(),
              }) => AusgangCompanion(
                lfd: lfd,
                spiel: spiel,
                id: id,
                was: was,
                zeitMs: zeitMs,
                daten: daten,
                ort: ort,
                versuche: versuche,
                abgelehnt: abgelehnt,
              ),
          createCompanionCallback:
              ({
                Value<int> lfd = const Value.absent(),
                required String spiel,
                required String id,
                required String was,
                required int zeitMs,
                required String daten,
                Value<String?> ort = const Value.absent(),
                Value<int> versuche = const Value.absent(),
                Value<String?> abgelehnt = const Value.absent(),
              }) => AusgangCompanion.insert(
                lfd: lfd,
                spiel: spiel,
                id: id,
                was: was,
                zeitMs: zeitMs,
                daten: daten,
                ort: ort,
                versuche: versuche,
                abgelehnt: abgelehnt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AusgangTable, Wartend>(table),
                  BaseReferences<_$Speicher, $AusgangTable, Wartend>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AusgangTableProcessedTableManager =
    ProcessedTableManager<
      _$Speicher,
      $AusgangTable,
      Wartend,
      $$AusgangTableFilterComposer,
      $$AusgangTableOrderingComposer,
      $$AusgangTableAnnotationComposer,
      $$AusgangTableCreateCompanionBuilder,
      $$AusgangTableUpdateCompanionBuilder,
      (Wartend, BaseReferences<_$Speicher, $AusgangTable, Wartend>),
      Wartend,
      PrefetchHooks Function()
    >;
typedef $$MeldungenTableCreateCompanionBuilder = MeldungenCompanion Function({
  required String spiel,
  required int nr,
  required String inhalt,
  Value<int> rowid,
});
typedef $$MeldungenTableUpdateCompanionBuilder = MeldungenCompanion Function({
  Value<String> spiel,
  Value<int> nr,
  Value<String> inhalt,
  Value<int> rowid,
});

class $$MeldungenTableFilterComposer
    extends Composer<_$Speicher, $MeldungenTable> {
  $$MeldungenTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get nr => $composableBuilder(
    column: $table.nr,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get inhalt => $composableBuilder(
    column: $table.inhalt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MeldungenTableOrderingComposer
    extends Composer<_$Speicher, $MeldungenTable> {
  $$MeldungenTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get nr => $composableBuilder(
    column: $table.nr,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get inhalt => $composableBuilder(
    column: $table.inhalt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MeldungenTableAnnotationComposer
    extends Composer<_$Speicher, $MeldungenTable> {
  $$MeldungenTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get spiel =>
      $composableBuilder(column: $table.spiel, builder: (column) => column);

  GeneratedColumn<int> get nr =>
      $composableBuilder(column: $table.nr, builder: (column) => column);

  GeneratedColumn<String> get inhalt =>
      $composableBuilder(column: $table.inhalt, builder: (column) => column);
}

class $$MeldungenTableTableManager
    extends
        RootTableManager<
          _$Speicher,
          $MeldungenTable,
          Gemeldet,
          $$MeldungenTableFilterComposer,
          $$MeldungenTableOrderingComposer,
          $$MeldungenTableAnnotationComposer,
          $$MeldungenTableCreateCompanionBuilder,
          $$MeldungenTableUpdateCompanionBuilder,
          (Gemeldet, BaseReferences<_$Speicher, $MeldungenTable, Gemeldet>),
          Gemeldet,
          PrefetchHooks Function()
        > {
  $$MeldungenTableTableManager(_$Speicher db, $MeldungenTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MeldungenTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MeldungenTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MeldungenTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> spiel = const Value.absent(),
                Value<int> nr = const Value.absent(),
                Value<String> inhalt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MeldungenCompanion(
                spiel: spiel,
                nr: nr,
                inhalt: inhalt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String spiel,
                required int nr,
                required String inhalt,
                Value<int> rowid = const Value.absent(),
              }) => MeldungenCompanion.insert(
                spiel: spiel,
                nr: nr,
                inhalt: inhalt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$MeldungenTable, Gemeldet>(table),
                  BaseReferences<_$Speicher, $MeldungenTable, Gemeldet>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MeldungenTableProcessedTableManager =
    ProcessedTableManager<
      _$Speicher,
      $MeldungenTable,
      Gemeldet,
      $$MeldungenTableFilterComposer,
      $$MeldungenTableOrderingComposer,
      $$MeldungenTableAnnotationComposer,
      $$MeldungenTableCreateCompanionBuilder,
      $$MeldungenTableUpdateCompanionBuilder,
      (Gemeldet, BaseReferences<_$Speicher, $MeldungenTable, Gemeldet>),
      Gemeldet,
      PrefetchHooks Function()
    >;
typedef $$StaendeTableCreateCompanionBuilder = StaendeCompanion Function({
  required String spiel,
  required String strom,
  required String konto,
  Value<String?> sicht,
  Value<int> rowid,
});
typedef $$StaendeTableUpdateCompanionBuilder = StaendeCompanion Function({
  Value<String> spiel,
  Value<String> strom,
  Value<String> konto,
  Value<String?> sicht,
  Value<int> rowid,
});

class $$StaendeTableFilterComposer extends Composer<_$Speicher, $StaendeTable> {
  $$StaendeTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get strom => $composableBuilder(
    column: $table.strom,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get konto => $composableBuilder(
    column: $table.konto,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sicht => $composableBuilder(
    column: $table.sicht,
    builder: (column) => ColumnFilters(column),
  );
}

class $$StaendeTableOrderingComposer
    extends Composer<_$Speicher, $StaendeTable> {
  $$StaendeTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get strom => $composableBuilder(
    column: $table.strom,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get konto => $composableBuilder(
    column: $table.konto,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sicht => $composableBuilder(
    column: $table.sicht,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$StaendeTableAnnotationComposer
    extends Composer<_$Speicher, $StaendeTable> {
  $$StaendeTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get spiel =>
      $composableBuilder(column: $table.spiel, builder: (column) => column);

  GeneratedColumn<String> get strom =>
      $composableBuilder(column: $table.strom, builder: (column) => column);

  GeneratedColumn<String> get konto =>
      $composableBuilder(column: $table.konto, builder: (column) => column);

  GeneratedColumn<String> get sicht =>
      $composableBuilder(column: $table.sicht, builder: (column) => column);
}

class $$StaendeTableTableManager
    extends
        RootTableManager<
          _$Speicher,
          $StaendeTable,
          Stand,
          $$StaendeTableFilterComposer,
          $$StaendeTableOrderingComposer,
          $$StaendeTableAnnotationComposer,
          $$StaendeTableCreateCompanionBuilder,
          $$StaendeTableUpdateCompanionBuilder,
          (Stand, BaseReferences<_$Speicher, $StaendeTable, Stand>),
          Stand,
          PrefetchHooks Function()
        > {
  $$StaendeTableTableManager(_$Speicher db, $StaendeTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StaendeTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StaendeTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StaendeTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> spiel = const Value.absent(),
                Value<String> strom = const Value.absent(),
                Value<String> konto = const Value.absent(),
                Value<String?> sicht = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StaendeCompanion(
                spiel: spiel,
                strom: strom,
                konto: konto,
                sicht: sicht,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String spiel,
                required String strom,
                required String konto,
                Value<String?> sicht = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StaendeCompanion.insert(
                spiel: spiel,
                strom: strom,
                konto: konto,
                sicht: sicht,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$StaendeTable, Stand>(table),
                  BaseReferences<_$Speicher, $StaendeTable, Stand>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$StaendeTableProcessedTableManager =
    ProcessedTableManager<
      _$Speicher,
      $StaendeTable,
      Stand,
      $$StaendeTableFilterComposer,
      $$StaendeTableOrderingComposer,
      $$StaendeTableAnnotationComposer,
      $$StaendeTableCreateCompanionBuilder,
      $$StaendeTableUpdateCompanionBuilder,
      (Stand, BaseReferences<_$Speicher, $StaendeTable, Stand>),
      Stand,
      PrefetchHooks Function()
    >;
typedef $$NachrichtenTableCreateCompanionBuilder =
    NachrichtenCompanion Function({
      required String spiel,
      required String id,
      Value<String?> team,
      required String spieler,
      required int nr,
      required int stand,
      Value<String?> inhalt,
      required String zeit,
      required bool gelesen,
      Value<int> rowid,
    });
typedef $$NachrichtenTableUpdateCompanionBuilder =
    NachrichtenCompanion Function({
      Value<String> spiel,
      Value<String> id,
      Value<String?> team,
      Value<String> spieler,
      Value<int> nr,
      Value<int> stand,
      Value<String?> inhalt,
      Value<String> zeit,
      Value<bool> gelesen,
      Value<int> rowid,
    });

class $$NachrichtenTableFilterComposer
    extends Composer<_$Speicher, $NachrichtenTable> {
  $$NachrichtenTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get team => $composableBuilder(
    column: $table.team,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get spieler => $composableBuilder(
    column: $table.spieler,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get nr => $composableBuilder(
    column: $table.nr,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get stand => $composableBuilder(
    column: $table.stand,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get inhalt => $composableBuilder(
    column: $table.inhalt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get zeit => $composableBuilder(
    column: $table.zeit,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get gelesen => $composableBuilder(
    column: $table.gelesen,
    builder: (column) => ColumnFilters(column),
  );
}

class $$NachrichtenTableOrderingComposer
    extends Composer<_$Speicher, $NachrichtenTable> {
  $$NachrichtenTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get spiel => $composableBuilder(
    column: $table.spiel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get team => $composableBuilder(
    column: $table.team,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get spieler => $composableBuilder(
    column: $table.spieler,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get nr => $composableBuilder(
    column: $table.nr,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get stand => $composableBuilder(
    column: $table.stand,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get inhalt => $composableBuilder(
    column: $table.inhalt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get zeit => $composableBuilder(
    column: $table.zeit,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get gelesen => $composableBuilder(
    column: $table.gelesen,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$NachrichtenTableAnnotationComposer
    extends Composer<_$Speicher, $NachrichtenTable> {
  $$NachrichtenTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get spiel =>
      $composableBuilder(column: $table.spiel, builder: (column) => column);

  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get team =>
      $composableBuilder(column: $table.team, builder: (column) => column);

  GeneratedColumn<String> get spieler =>
      $composableBuilder(column: $table.spieler, builder: (column) => column);

  GeneratedColumn<int> get nr =>
      $composableBuilder(column: $table.nr, builder: (column) => column);

  GeneratedColumn<int> get stand =>
      $composableBuilder(column: $table.stand, builder: (column) => column);

  GeneratedColumn<String> get inhalt =>
      $composableBuilder(column: $table.inhalt, builder: (column) => column);

  GeneratedColumn<String> get zeit =>
      $composableBuilder(column: $table.zeit, builder: (column) => column);

  GeneratedColumn<bool> get gelesen =>
      $composableBuilder(column: $table.gelesen, builder: (column) => column);
}

class $$NachrichtenTableTableManager
    extends
        RootTableManager<
          _$Speicher,
          $NachrichtenTable,
          Nachricht,
          $$NachrichtenTableFilterComposer,
          $$NachrichtenTableOrderingComposer,
          $$NachrichtenTableAnnotationComposer,
          $$NachrichtenTableCreateCompanionBuilder,
          $$NachrichtenTableUpdateCompanionBuilder,
          (Nachricht, BaseReferences<_$Speicher, $NachrichtenTable, Nachricht>),
          Nachricht,
          PrefetchHooks Function()
        > {
  $$NachrichtenTableTableManager(_$Speicher db, $NachrichtenTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$NachrichtenTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$NachrichtenTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$NachrichtenTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> spiel = const Value.absent(),
                Value<String> id = const Value.absent(),
                Value<String?> team = const Value.absent(),
                Value<String> spieler = const Value.absent(),
                Value<int> nr = const Value.absent(),
                Value<int> stand = const Value.absent(),
                Value<String?> inhalt = const Value.absent(),
                Value<String> zeit = const Value.absent(),
                Value<bool> gelesen = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => NachrichtenCompanion(
                spiel: spiel,
                id: id,
                team: team,
                spieler: spieler,
                nr: nr,
                stand: stand,
                inhalt: inhalt,
                zeit: zeit,
                gelesen: gelesen,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String spiel,
                required String id,
                Value<String?> team = const Value.absent(),
                required String spieler,
                required int nr,
                required int stand,
                Value<String?> inhalt = const Value.absent(),
                required String zeit,
                required bool gelesen,
                Value<int> rowid = const Value.absent(),
              }) => NachrichtenCompanion.insert(
                spiel: spiel,
                id: id,
                team: team,
                spieler: spieler,
                nr: nr,
                stand: stand,
                inhalt: inhalt,
                zeit: zeit,
                gelesen: gelesen,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$NachrichtenTable, Nachricht>(table),
                  BaseReferences<_$Speicher, $NachrichtenTable, Nachricht>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$NachrichtenTableProcessedTableManager =
    ProcessedTableManager<
      _$Speicher,
      $NachrichtenTable,
      Nachricht,
      $$NachrichtenTableFilterComposer,
      $$NachrichtenTableOrderingComposer,
      $$NachrichtenTableAnnotationComposer,
      $$NachrichtenTableCreateCompanionBuilder,
      $$NachrichtenTableUpdateCompanionBuilder,
      (Nachricht, BaseReferences<_$Speicher, $NachrichtenTable, Nachricht>),
      Nachricht,
      PrefetchHooks Function()
    >;

class $SpeicherManager {
  final _$Speicher _db;
  $SpeicherManager(this._db);
  $$AusgangTableTableManager get ausgang =>
      $$AusgangTableTableManager(_db, _db.ausgang);
  $$MeldungenTableTableManager get meldungen =>
      $$MeldungenTableTableManager(_db, _db.meldungen);
  $$StaendeTableTableManager get staende =>
      $$StaendeTableTableManager(_db, _db.staende);
  $$NachrichtenTableTableManager get nachrichten =>
      $$NachrichtenTableTableManager(_db, _db.nachrichten);
}
