// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $CapturesTable extends Captures with TableInfo<$CapturesTable, Capture> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CapturesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _filePathMeta = const VerificationMeta(
    'filePath',
  );
  @override
  late final GeneratedColumn<String> filePath = GeneratedColumn<String>(
    'file_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _widthMeta = const VerificationMeta('width');
  @override
  late final GeneratedColumn<int> width = GeneratedColumn<int>(
    'width',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _heightMeta = const VerificationMeta('height');
  @override
  late final GeneratedColumn<int> height = GeneratedColumn<int>(
    'height',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _tagsMeta = const VerificationMeta('tags');
  @override
  late final GeneratedColumn<String> tags = GeneratedColumn<String>(
    'tags',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _mediaTypeMeta = const VerificationMeta(
    'mediaType',
  );
  @override
  late final GeneratedColumn<String> mediaType = GeneratedColumn<String>(
    'media_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('image'),
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _hasAudioMeta = const VerificationMeta(
    'hasAudio',
  );
  @override
  late final GeneratedColumn<bool> hasAudio = GeneratedColumn<bool>(
    'has_audio',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("has_audio" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _thumbnailPathMeta = const VerificationMeta(
    'thumbnailPath',
  );
  @override
  late final GeneratedColumn<String> thumbnailPath = GeneratedColumn<String>(
    'thumbnail_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _framingJsonMeta = const VerificationMeta(
    'framingJson',
  );
  @override
  late final GeneratedColumn<String> framingJson = GeneratedColumn<String>(
    'framing_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _isFavoriteMeta = const VerificationMeta(
    'isFavorite',
  );
  @override
  late final GeneratedColumn<bool> isFavorite = GeneratedColumn<bool>(
    'is_favorite',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_favorite" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _ocrTextMeta = const VerificationMeta(
    'ocrText',
  );
  @override
  late final GeneratedColumn<String> ocrText = GeneratedColumn<String>(
    'ocr_text',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    filePath,
    title,
    createdAt,
    width,
    height,
    tags,
    mediaType,
    durationMs,
    hasAudio,
    thumbnailPath,
    framingJson,
    isFavorite,
    ocrText,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'captures';
  @override
  VerificationContext validateIntegrity(
    Insertable<Capture> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('file_path')) {
      context.handle(
        _filePathMeta,
        filePath.isAcceptableOrUnknown(data['file_path']!, _filePathMeta),
      );
    } else if (isInserting) {
      context.missing(_filePathMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('width')) {
      context.handle(
        _widthMeta,
        width.isAcceptableOrUnknown(data['width']!, _widthMeta),
      );
    }
    if (data.containsKey('height')) {
      context.handle(
        _heightMeta,
        height.isAcceptableOrUnknown(data['height']!, _heightMeta),
      );
    }
    if (data.containsKey('tags')) {
      context.handle(
        _tagsMeta,
        tags.isAcceptableOrUnknown(data['tags']!, _tagsMeta),
      );
    }
    if (data.containsKey('media_type')) {
      context.handle(
        _mediaTypeMeta,
        mediaType.isAcceptableOrUnknown(data['media_type']!, _mediaTypeMeta),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('has_audio')) {
      context.handle(
        _hasAudioMeta,
        hasAudio.isAcceptableOrUnknown(data['has_audio']!, _hasAudioMeta),
      );
    }
    if (data.containsKey('thumbnail_path')) {
      context.handle(
        _thumbnailPathMeta,
        thumbnailPath.isAcceptableOrUnknown(
          data['thumbnail_path']!,
          _thumbnailPathMeta,
        ),
      );
    }
    if (data.containsKey('framing_json')) {
      context.handle(
        _framingJsonMeta,
        framingJson.isAcceptableOrUnknown(
          data['framing_json']!,
          _framingJsonMeta,
        ),
      );
    }
    if (data.containsKey('is_favorite')) {
      context.handle(
        _isFavoriteMeta,
        isFavorite.isAcceptableOrUnknown(data['is_favorite']!, _isFavoriteMeta),
      );
    }
    if (data.containsKey('ocr_text')) {
      context.handle(
        _ocrTextMeta,
        ocrText.isAcceptableOrUnknown(data['ocr_text']!, _ocrTextMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Capture map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Capture(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      filePath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_path'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      width: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}width'],
      )!,
      height: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}height'],
      )!,
      tags: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tags'],
      ),
      mediaType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}media_type'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      hasAudio: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}has_audio'],
      )!,
      thumbnailPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}thumbnail_path'],
      ),
      framingJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}framing_json'],
      ),
      isFavorite: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_favorite'],
      )!,
      ocrText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ocr_text'],
      ),
    );
  }

  @override
  $CapturesTable createAlias(String alias) {
    return $CapturesTable(attachedDatabase, alias);
  }
}

class Capture extends DataClass implements Insertable<Capture> {
  final String id;
  final String filePath;
  final String title;
  final DateTime createdAt;
  final int width;
  final int height;
  final String? tags;
  final String mediaType;
  final int durationMs;
  final bool hasAudio;
  final String? thumbnailPath;
  final String? framingJson;
  final bool isFavorite;
  final String? ocrText;
  const Capture({
    required this.id,
    required this.filePath,
    required this.title,
    required this.createdAt,
    required this.width,
    required this.height,
    this.tags,
    required this.mediaType,
    required this.durationMs,
    required this.hasAudio,
    this.thumbnailPath,
    this.framingJson,
    required this.isFavorite,
    this.ocrText,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['file_path'] = Variable<String>(filePath);
    map['title'] = Variable<String>(title);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['width'] = Variable<int>(width);
    map['height'] = Variable<int>(height);
    if (!nullToAbsent || tags != null) {
      map['tags'] = Variable<String>(tags);
    }
    map['media_type'] = Variable<String>(mediaType);
    map['duration_ms'] = Variable<int>(durationMs);
    map['has_audio'] = Variable<bool>(hasAudio);
    if (!nullToAbsent || thumbnailPath != null) {
      map['thumbnail_path'] = Variable<String>(thumbnailPath);
    }
    if (!nullToAbsent || framingJson != null) {
      map['framing_json'] = Variable<String>(framingJson);
    }
    map['is_favorite'] = Variable<bool>(isFavorite);
    if (!nullToAbsent || ocrText != null) {
      map['ocr_text'] = Variable<String>(ocrText);
    }
    return map;
  }

  CapturesCompanion toCompanion(bool nullToAbsent) {
    return CapturesCompanion(
      id: Value(id),
      filePath: Value(filePath),
      title: Value(title),
      createdAt: Value(createdAt),
      width: Value(width),
      height: Value(height),
      tags: tags == null && nullToAbsent ? const Value.absent() : Value(tags),
      mediaType: Value(mediaType),
      durationMs: Value(durationMs),
      hasAudio: Value(hasAudio),
      thumbnailPath: thumbnailPath == null && nullToAbsent
          ? const Value.absent()
          : Value(thumbnailPath),
      framingJson: framingJson == null && nullToAbsent
          ? const Value.absent()
          : Value(framingJson),
      isFavorite: Value(isFavorite),
      ocrText: ocrText == null && nullToAbsent
          ? const Value.absent()
          : Value(ocrText),
    );
  }

  factory Capture.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Capture(
      id: serializer.fromJson<String>(json['id']),
      filePath: serializer.fromJson<String>(json['filePath']),
      title: serializer.fromJson<String>(json['title']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      width: serializer.fromJson<int>(json['width']),
      height: serializer.fromJson<int>(json['height']),
      tags: serializer.fromJson<String?>(json['tags']),
      mediaType: serializer.fromJson<String>(json['mediaType']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      hasAudio: serializer.fromJson<bool>(json['hasAudio']),
      thumbnailPath: serializer.fromJson<String?>(json['thumbnailPath']),
      framingJson: serializer.fromJson<String?>(json['framingJson']),
      isFavorite: serializer.fromJson<bool>(json['isFavorite']),
      ocrText: serializer.fromJson<String?>(json['ocrText']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'filePath': serializer.toJson<String>(filePath),
      'title': serializer.toJson<String>(title),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'width': serializer.toJson<int>(width),
      'height': serializer.toJson<int>(height),
      'tags': serializer.toJson<String?>(tags),
      'mediaType': serializer.toJson<String>(mediaType),
      'durationMs': serializer.toJson<int>(durationMs),
      'hasAudio': serializer.toJson<bool>(hasAudio),
      'thumbnailPath': serializer.toJson<String?>(thumbnailPath),
      'framingJson': serializer.toJson<String?>(framingJson),
      'isFavorite': serializer.toJson<bool>(isFavorite),
      'ocrText': serializer.toJson<String?>(ocrText),
    };
  }

  Capture copyWith({
    String? id,
    String? filePath,
    String? title,
    DateTime? createdAt,
    int? width,
    int? height,
    Value<String?> tags = const Value.absent(),
    String? mediaType,
    int? durationMs,
    bool? hasAudio,
    Value<String?> thumbnailPath = const Value.absent(),
    Value<String?> framingJson = const Value.absent(),
    bool? isFavorite,
    Value<String?> ocrText = const Value.absent(),
  }) => Capture(
    id: id ?? this.id,
    filePath: filePath ?? this.filePath,
    title: title ?? this.title,
    createdAt: createdAt ?? this.createdAt,
    width: width ?? this.width,
    height: height ?? this.height,
    tags: tags.present ? tags.value : this.tags,
    mediaType: mediaType ?? this.mediaType,
    durationMs: durationMs ?? this.durationMs,
    hasAudio: hasAudio ?? this.hasAudio,
    thumbnailPath: thumbnailPath.present
        ? thumbnailPath.value
        : this.thumbnailPath,
    framingJson: framingJson.present ? framingJson.value : this.framingJson,
    isFavorite: isFavorite ?? this.isFavorite,
    ocrText: ocrText.present ? ocrText.value : this.ocrText,
  );
  Capture copyWithCompanion(CapturesCompanion data) {
    return Capture(
      id: data.id.present ? data.id.value : this.id,
      filePath: data.filePath.present ? data.filePath.value : this.filePath,
      title: data.title.present ? data.title.value : this.title,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      width: data.width.present ? data.width.value : this.width,
      height: data.height.present ? data.height.value : this.height,
      tags: data.tags.present ? data.tags.value : this.tags,
      mediaType: data.mediaType.present ? data.mediaType.value : this.mediaType,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      hasAudio: data.hasAudio.present ? data.hasAudio.value : this.hasAudio,
      thumbnailPath: data.thumbnailPath.present
          ? data.thumbnailPath.value
          : this.thumbnailPath,
      framingJson: data.framingJson.present
          ? data.framingJson.value
          : this.framingJson,
      isFavorite: data.isFavorite.present
          ? data.isFavorite.value
          : this.isFavorite,
      ocrText: data.ocrText.present ? data.ocrText.value : this.ocrText,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Capture(')
          ..write('id: $id, ')
          ..write('filePath: $filePath, ')
          ..write('title: $title, ')
          ..write('createdAt: $createdAt, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('tags: $tags, ')
          ..write('mediaType: $mediaType, ')
          ..write('durationMs: $durationMs, ')
          ..write('hasAudio: $hasAudio, ')
          ..write('thumbnailPath: $thumbnailPath, ')
          ..write('framingJson: $framingJson, ')
          ..write('isFavorite: $isFavorite, ')
          ..write('ocrText: $ocrText')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    filePath,
    title,
    createdAt,
    width,
    height,
    tags,
    mediaType,
    durationMs,
    hasAudio,
    thumbnailPath,
    framingJson,
    isFavorite,
    ocrText,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Capture &&
          other.id == this.id &&
          other.filePath == this.filePath &&
          other.title == this.title &&
          other.createdAt == this.createdAt &&
          other.width == this.width &&
          other.height == this.height &&
          other.tags == this.tags &&
          other.mediaType == this.mediaType &&
          other.durationMs == this.durationMs &&
          other.hasAudio == this.hasAudio &&
          other.thumbnailPath == this.thumbnailPath &&
          other.framingJson == this.framingJson &&
          other.isFavorite == this.isFavorite &&
          other.ocrText == this.ocrText);
}

class CapturesCompanion extends UpdateCompanion<Capture> {
  final Value<String> id;
  final Value<String> filePath;
  final Value<String> title;
  final Value<DateTime> createdAt;
  final Value<int> width;
  final Value<int> height;
  final Value<String?> tags;
  final Value<String> mediaType;
  final Value<int> durationMs;
  final Value<bool> hasAudio;
  final Value<String?> thumbnailPath;
  final Value<String?> framingJson;
  final Value<bool> isFavorite;
  final Value<String?> ocrText;
  final Value<int> rowid;
  const CapturesCompanion({
    this.id = const Value.absent(),
    this.filePath = const Value.absent(),
    this.title = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.tags = const Value.absent(),
    this.mediaType = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.hasAudio = const Value.absent(),
    this.thumbnailPath = const Value.absent(),
    this.framingJson = const Value.absent(),
    this.isFavorite = const Value.absent(),
    this.ocrText = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CapturesCompanion.insert({
    required String id,
    required String filePath,
    required String title,
    required DateTime createdAt,
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.tags = const Value.absent(),
    this.mediaType = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.hasAudio = const Value.absent(),
    this.thumbnailPath = const Value.absent(),
    this.framingJson = const Value.absent(),
    this.isFavorite = const Value.absent(),
    this.ocrText = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       filePath = Value(filePath),
       title = Value(title),
       createdAt = Value(createdAt);
  static Insertable<Capture> custom({
    Expression<String>? id,
    Expression<String>? filePath,
    Expression<String>? title,
    Expression<DateTime>? createdAt,
    Expression<int>? width,
    Expression<int>? height,
    Expression<String>? tags,
    Expression<String>? mediaType,
    Expression<int>? durationMs,
    Expression<bool>? hasAudio,
    Expression<String>? thumbnailPath,
    Expression<String>? framingJson,
    Expression<bool>? isFavorite,
    Expression<String>? ocrText,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (filePath != null) 'file_path': filePath,
      if (title != null) 'title': title,
      if (createdAt != null) 'created_at': createdAt,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (tags != null) 'tags': tags,
      if (mediaType != null) 'media_type': mediaType,
      if (durationMs != null) 'duration_ms': durationMs,
      if (hasAudio != null) 'has_audio': hasAudio,
      if (thumbnailPath != null) 'thumbnail_path': thumbnailPath,
      if (framingJson != null) 'framing_json': framingJson,
      if (isFavorite != null) 'is_favorite': isFavorite,
      if (ocrText != null) 'ocr_text': ocrText,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CapturesCompanion copyWith({
    Value<String>? id,
    Value<String>? filePath,
    Value<String>? title,
    Value<DateTime>? createdAt,
    Value<int>? width,
    Value<int>? height,
    Value<String?>? tags,
    Value<String>? mediaType,
    Value<int>? durationMs,
    Value<bool>? hasAudio,
    Value<String?>? thumbnailPath,
    Value<String?>? framingJson,
    Value<bool>? isFavorite,
    Value<String?>? ocrText,
    Value<int>? rowid,
  }) {
    return CapturesCompanion(
      id: id ?? this.id,
      filePath: filePath ?? this.filePath,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      width: width ?? this.width,
      height: height ?? this.height,
      tags: tags ?? this.tags,
      mediaType: mediaType ?? this.mediaType,
      durationMs: durationMs ?? this.durationMs,
      hasAudio: hasAudio ?? this.hasAudio,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      framingJson: framingJson ?? this.framingJson,
      isFavorite: isFavorite ?? this.isFavorite,
      ocrText: ocrText ?? this.ocrText,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (filePath.present) {
      map['file_path'] = Variable<String>(filePath.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (width.present) {
      map['width'] = Variable<int>(width.value);
    }
    if (height.present) {
      map['height'] = Variable<int>(height.value);
    }
    if (tags.present) {
      map['tags'] = Variable<String>(tags.value);
    }
    if (mediaType.present) {
      map['media_type'] = Variable<String>(mediaType.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (hasAudio.present) {
      map['has_audio'] = Variable<bool>(hasAudio.value);
    }
    if (thumbnailPath.present) {
      map['thumbnail_path'] = Variable<String>(thumbnailPath.value);
    }
    if (framingJson.present) {
      map['framing_json'] = Variable<String>(framingJson.value);
    }
    if (isFavorite.present) {
      map['is_favorite'] = Variable<bool>(isFavorite.value);
    }
    if (ocrText.present) {
      map['ocr_text'] = Variable<String>(ocrText.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CapturesCompanion(')
          ..write('id: $id, ')
          ..write('filePath: $filePath, ')
          ..write('title: $title, ')
          ..write('createdAt: $createdAt, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('tags: $tags, ')
          ..write('mediaType: $mediaType, ')
          ..write('durationMs: $durationMs, ')
          ..write('hasAudio: $hasAudio, ')
          ..write('thumbnailPath: $thumbnailPath, ')
          ..write('framingJson: $framingJson, ')
          ..write('isFavorite: $isFavorite, ')
          ..write('ocrText: $ocrText, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AnnotationsTable extends Annotations
    with TableInfo<$AnnotationsTable, DbAnnotation> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AnnotationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _captureIdMeta = const VerificationMeta(
    'captureId',
  );
  @override
  late final GeneratedColumn<String> captureId = GeneratedColumn<String>(
    'capture_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _toolMeta = const VerificationMeta('tool');
  @override
  late final GeneratedColumn<String> tool = GeneratedColumn<String>(
    'tool',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _colorMeta = const VerificationMeta('color');
  @override
  late final GeneratedColumn<int> color = GeneratedColumn<int>(
    'color',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _strokeWidthMeta = const VerificationMeta(
    'strokeWidth',
  );
  @override
  late final GeneratedColumn<double> strokeWidth = GeneratedColumn<double>(
    'stroke_width',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fontSizeMeta = const VerificationMeta(
    'fontSize',
  );
  @override
  late final GeneratedColumn<double> fontSize = GeneratedColumn<double>(
    'font_size',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isFilledMeta = const VerificationMeta(
    'isFilled',
  );
  @override
  late final GeneratedColumn<bool> isFilled = GeneratedColumn<bool>(
    'is_filled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_filled" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _textContentMeta = const VerificationMeta(
    'textContent',
  );
  @override
  late final GeneratedColumn<String> textContent = GeneratedColumn<String>(
    'text_content',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _pointsJsonMeta = const VerificationMeta(
    'pointsJson',
  );
  @override
  late final GeneratedColumn<String> pointsJson = GeneratedColumn<String>(
    'points_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _rectJsonMeta = const VerificationMeta(
    'rectJson',
  );
  @override
  late final GeneratedColumn<String> rectJson = GeneratedColumn<String>(
    'rect_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _stepNumberMeta = const VerificationMeta(
    'stepNumber',
  );
  @override
  late final GeneratedColumn<int> stepNumber = GeneratedColumn<int>(
    'step_number',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startXMeta = const VerificationMeta('startX');
  @override
  late final GeneratedColumn<double> startX = GeneratedColumn<double>(
    'start_x',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _startYMeta = const VerificationMeta('startY');
  @override
  late final GeneratedColumn<double> startY = GeneratedColumn<double>(
    'start_y',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endXMeta = const VerificationMeta('endX');
  @override
  late final GeneratedColumn<double> endX = GeneratedColumn<double>(
    'end_x',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endYMeta = const VerificationMeta('endY');
  @override
  late final GeneratedColumn<double> endY = GeneratedColumn<double>(
    'end_y',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _opacityMeta = const VerificationMeta(
    'opacity',
  );
  @override
  late final GeneratedColumn<double> opacity = GeneratedColumn<double>(
    'opacity',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _propsJsonMeta = const VerificationMeta(
    'propsJson',
  );
  @override
  late final GeneratedColumn<String> propsJson = GeneratedColumn<String>(
    'props_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _zIndexMeta = const VerificationMeta('zIndex');
  @override
  late final GeneratedColumn<int> zIndex = GeneratedColumn<int>(
    'z_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _coordSpaceMeta = const VerificationMeta(
    'coordSpace',
  );
  @override
  late final GeneratedColumn<String> coordSpace = GeneratedColumn<String>(
    'coord_space',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('viewport'),
  );
  static const VerificationMeta _patchBytesMeta = const VerificationMeta(
    'patchBytes',
  );
  @override
  late final GeneratedColumn<Uint8List> patchBytes = GeneratedColumn<Uint8List>(
    'patch_bytes',
    aliasedName,
    true,
    type: DriftSqlType.blob,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    captureId,
    tool,
    color,
    strokeWidth,
    fontSize,
    isFilled,
    textContent,
    pointsJson,
    rectJson,
    stepNumber,
    createdAt,
    startX,
    startY,
    endX,
    endY,
    opacity,
    propsJson,
    zIndex,
    coordSpace,
    patchBytes,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'annotations';
  @override
  VerificationContext validateIntegrity(
    Insertable<DbAnnotation> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('capture_id')) {
      context.handle(
        _captureIdMeta,
        captureId.isAcceptableOrUnknown(data['capture_id']!, _captureIdMeta),
      );
    } else if (isInserting) {
      context.missing(_captureIdMeta);
    }
    if (data.containsKey('tool')) {
      context.handle(
        _toolMeta,
        tool.isAcceptableOrUnknown(data['tool']!, _toolMeta),
      );
    } else if (isInserting) {
      context.missing(_toolMeta);
    }
    if (data.containsKey('color')) {
      context.handle(
        _colorMeta,
        color.isAcceptableOrUnknown(data['color']!, _colorMeta),
      );
    } else if (isInserting) {
      context.missing(_colorMeta);
    }
    if (data.containsKey('stroke_width')) {
      context.handle(
        _strokeWidthMeta,
        strokeWidth.isAcceptableOrUnknown(
          data['stroke_width']!,
          _strokeWidthMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_strokeWidthMeta);
    }
    if (data.containsKey('font_size')) {
      context.handle(
        _fontSizeMeta,
        fontSize.isAcceptableOrUnknown(data['font_size']!, _fontSizeMeta),
      );
    } else if (isInserting) {
      context.missing(_fontSizeMeta);
    }
    if (data.containsKey('is_filled')) {
      context.handle(
        _isFilledMeta,
        isFilled.isAcceptableOrUnknown(data['is_filled']!, _isFilledMeta),
      );
    }
    if (data.containsKey('text_content')) {
      context.handle(
        _textContentMeta,
        textContent.isAcceptableOrUnknown(
          data['text_content']!,
          _textContentMeta,
        ),
      );
    }
    if (data.containsKey('points_json')) {
      context.handle(
        _pointsJsonMeta,
        pointsJson.isAcceptableOrUnknown(data['points_json']!, _pointsJsonMeta),
      );
    }
    if (data.containsKey('rect_json')) {
      context.handle(
        _rectJsonMeta,
        rectJson.isAcceptableOrUnknown(data['rect_json']!, _rectJsonMeta),
      );
    }
    if (data.containsKey('step_number')) {
      context.handle(
        _stepNumberMeta,
        stepNumber.isAcceptableOrUnknown(data['step_number']!, _stepNumberMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('start_x')) {
      context.handle(
        _startXMeta,
        startX.isAcceptableOrUnknown(data['start_x']!, _startXMeta),
      );
    }
    if (data.containsKey('start_y')) {
      context.handle(
        _startYMeta,
        startY.isAcceptableOrUnknown(data['start_y']!, _startYMeta),
      );
    }
    if (data.containsKey('end_x')) {
      context.handle(
        _endXMeta,
        endX.isAcceptableOrUnknown(data['end_x']!, _endXMeta),
      );
    }
    if (data.containsKey('end_y')) {
      context.handle(
        _endYMeta,
        endY.isAcceptableOrUnknown(data['end_y']!, _endYMeta),
      );
    }
    if (data.containsKey('opacity')) {
      context.handle(
        _opacityMeta,
        opacity.isAcceptableOrUnknown(data['opacity']!, _opacityMeta),
      );
    }
    if (data.containsKey('props_json')) {
      context.handle(
        _propsJsonMeta,
        propsJson.isAcceptableOrUnknown(data['props_json']!, _propsJsonMeta),
      );
    }
    if (data.containsKey('z_index')) {
      context.handle(
        _zIndexMeta,
        zIndex.isAcceptableOrUnknown(data['z_index']!, _zIndexMeta),
      );
    }
    if (data.containsKey('coord_space')) {
      context.handle(
        _coordSpaceMeta,
        coordSpace.isAcceptableOrUnknown(data['coord_space']!, _coordSpaceMeta),
      );
    }
    if (data.containsKey('patch_bytes')) {
      context.handle(
        _patchBytesMeta,
        patchBytes.isAcceptableOrUnknown(data['patch_bytes']!, _patchBytesMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DbAnnotation map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DbAnnotation(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      captureId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}capture_id'],
      )!,
      tool: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tool'],
      )!,
      color: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}color'],
      )!,
      strokeWidth: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}stroke_width'],
      )!,
      fontSize: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}font_size'],
      )!,
      isFilled: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_filled'],
      )!,
      textContent: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}text_content'],
      ),
      pointsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}points_json'],
      ),
      rectJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}rect_json'],
      ),
      stepNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}step_number'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
      startX: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}start_x'],
      ),
      startY: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}start_y'],
      ),
      endX: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}end_x'],
      ),
      endY: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}end_y'],
      ),
      opacity: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}opacity'],
      ),
      propsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}props_json'],
      ),
      zIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}z_index'],
      )!,
      coordSpace: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}coord_space'],
      )!,
      patchBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.blob,
        data['${effectivePrefix}patch_bytes'],
      ),
    );
  }

  @override
  $AnnotationsTable createAlias(String alias) {
    return $AnnotationsTable(attachedDatabase, alias);
  }
}

class DbAnnotation extends DataClass implements Insertable<DbAnnotation> {
  final String id;
  final String captureId;
  final String tool;
  final int color;
  final double strokeWidth;
  final double fontSize;
  final bool isFilled;
  final String? textContent;
  final String? pointsJson;
  final String? rectJson;
  final int stepNumber;
  final DateTime createdAt;
  final double? startX;
  final double? startY;
  final double? endX;
  final double? endY;
  final double? opacity;

  /// Every tool property without a dedicated column (corner radius, line style,
  /// blur mode & strength, shadow, arrowheads, colours, rotation). Stored as one
  /// JSON blob so adding a tool property never needs another migration.
  final String? propsJson;

  /// Preserves layer order (back to front) independently of insert time.
  final int zIndex;

  /// Which coordinate system [startX]/[startY]/[endX]/[endY]/[pointsJson] and
  /// the scalar dimensions are expressed in. Pre-v4 rows are 'viewport'.
  final String coordSpace;

  /// PNG bytes for a `CanvasTool.imagePatch` row — a region cut out of the
  /// capture with the Select tool and dropped as a movable object. Null for
  /// every other tool, which is all of them before v5.
  ///
  /// A column of its own rather than [propsJson]: that blob is for small
  /// scalar properties, and base64-ing a full-resolution PNG into it would
  /// inflate the payload by a third and drag the whole row into memory on
  /// every annotation read.
  final Uint8List? patchBytes;
  const DbAnnotation({
    required this.id,
    required this.captureId,
    required this.tool,
    required this.color,
    required this.strokeWidth,
    required this.fontSize,
    required this.isFilled,
    this.textContent,
    this.pointsJson,
    this.rectJson,
    required this.stepNumber,
    required this.createdAt,
    this.startX,
    this.startY,
    this.endX,
    this.endY,
    this.opacity,
    this.propsJson,
    required this.zIndex,
    required this.coordSpace,
    this.patchBytes,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['capture_id'] = Variable<String>(captureId);
    map['tool'] = Variable<String>(tool);
    map['color'] = Variable<int>(color);
    map['stroke_width'] = Variable<double>(strokeWidth);
    map['font_size'] = Variable<double>(fontSize);
    map['is_filled'] = Variable<bool>(isFilled);
    if (!nullToAbsent || textContent != null) {
      map['text_content'] = Variable<String>(textContent);
    }
    if (!nullToAbsent || pointsJson != null) {
      map['points_json'] = Variable<String>(pointsJson);
    }
    if (!nullToAbsent || rectJson != null) {
      map['rect_json'] = Variable<String>(rectJson);
    }
    map['step_number'] = Variable<int>(stepNumber);
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || startX != null) {
      map['start_x'] = Variable<double>(startX);
    }
    if (!nullToAbsent || startY != null) {
      map['start_y'] = Variable<double>(startY);
    }
    if (!nullToAbsent || endX != null) {
      map['end_x'] = Variable<double>(endX);
    }
    if (!nullToAbsent || endY != null) {
      map['end_y'] = Variable<double>(endY);
    }
    if (!nullToAbsent || opacity != null) {
      map['opacity'] = Variable<double>(opacity);
    }
    if (!nullToAbsent || propsJson != null) {
      map['props_json'] = Variable<String>(propsJson);
    }
    map['z_index'] = Variable<int>(zIndex);
    map['coord_space'] = Variable<String>(coordSpace);
    if (!nullToAbsent || patchBytes != null) {
      map['patch_bytes'] = Variable<Uint8List>(patchBytes);
    }
    return map;
  }

  AnnotationsCompanion toCompanion(bool nullToAbsent) {
    return AnnotationsCompanion(
      id: Value(id),
      captureId: Value(captureId),
      tool: Value(tool),
      color: Value(color),
      strokeWidth: Value(strokeWidth),
      fontSize: Value(fontSize),
      isFilled: Value(isFilled),
      textContent: textContent == null && nullToAbsent
          ? const Value.absent()
          : Value(textContent),
      pointsJson: pointsJson == null && nullToAbsent
          ? const Value.absent()
          : Value(pointsJson),
      rectJson: rectJson == null && nullToAbsent
          ? const Value.absent()
          : Value(rectJson),
      stepNumber: Value(stepNumber),
      createdAt: Value(createdAt),
      startX: startX == null && nullToAbsent
          ? const Value.absent()
          : Value(startX),
      startY: startY == null && nullToAbsent
          ? const Value.absent()
          : Value(startY),
      endX: endX == null && nullToAbsent ? const Value.absent() : Value(endX),
      endY: endY == null && nullToAbsent ? const Value.absent() : Value(endY),
      opacity: opacity == null && nullToAbsent
          ? const Value.absent()
          : Value(opacity),
      propsJson: propsJson == null && nullToAbsent
          ? const Value.absent()
          : Value(propsJson),
      zIndex: Value(zIndex),
      coordSpace: Value(coordSpace),
      patchBytes: patchBytes == null && nullToAbsent
          ? const Value.absent()
          : Value(patchBytes),
    );
  }

  factory DbAnnotation.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DbAnnotation(
      id: serializer.fromJson<String>(json['id']),
      captureId: serializer.fromJson<String>(json['captureId']),
      tool: serializer.fromJson<String>(json['tool']),
      color: serializer.fromJson<int>(json['color']),
      strokeWidth: serializer.fromJson<double>(json['strokeWidth']),
      fontSize: serializer.fromJson<double>(json['fontSize']),
      isFilled: serializer.fromJson<bool>(json['isFilled']),
      textContent: serializer.fromJson<String?>(json['textContent']),
      pointsJson: serializer.fromJson<String?>(json['pointsJson']),
      rectJson: serializer.fromJson<String?>(json['rectJson']),
      stepNumber: serializer.fromJson<int>(json['stepNumber']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      startX: serializer.fromJson<double?>(json['startX']),
      startY: serializer.fromJson<double?>(json['startY']),
      endX: serializer.fromJson<double?>(json['endX']),
      endY: serializer.fromJson<double?>(json['endY']),
      opacity: serializer.fromJson<double?>(json['opacity']),
      propsJson: serializer.fromJson<String?>(json['propsJson']),
      zIndex: serializer.fromJson<int>(json['zIndex']),
      coordSpace: serializer.fromJson<String>(json['coordSpace']),
      patchBytes: serializer.fromJson<Uint8List?>(json['patchBytes']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'captureId': serializer.toJson<String>(captureId),
      'tool': serializer.toJson<String>(tool),
      'color': serializer.toJson<int>(color),
      'strokeWidth': serializer.toJson<double>(strokeWidth),
      'fontSize': serializer.toJson<double>(fontSize),
      'isFilled': serializer.toJson<bool>(isFilled),
      'textContent': serializer.toJson<String?>(textContent),
      'pointsJson': serializer.toJson<String?>(pointsJson),
      'rectJson': serializer.toJson<String?>(rectJson),
      'stepNumber': serializer.toJson<int>(stepNumber),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'startX': serializer.toJson<double?>(startX),
      'startY': serializer.toJson<double?>(startY),
      'endX': serializer.toJson<double?>(endX),
      'endY': serializer.toJson<double?>(endY),
      'opacity': serializer.toJson<double?>(opacity),
      'propsJson': serializer.toJson<String?>(propsJson),
      'zIndex': serializer.toJson<int>(zIndex),
      'coordSpace': serializer.toJson<String>(coordSpace),
      'patchBytes': serializer.toJson<Uint8List?>(patchBytes),
    };
  }

  DbAnnotation copyWith({
    String? id,
    String? captureId,
    String? tool,
    int? color,
    double? strokeWidth,
    double? fontSize,
    bool? isFilled,
    Value<String?> textContent = const Value.absent(),
    Value<String?> pointsJson = const Value.absent(),
    Value<String?> rectJson = const Value.absent(),
    int? stepNumber,
    DateTime? createdAt,
    Value<double?> startX = const Value.absent(),
    Value<double?> startY = const Value.absent(),
    Value<double?> endX = const Value.absent(),
    Value<double?> endY = const Value.absent(),
    Value<double?> opacity = const Value.absent(),
    Value<String?> propsJson = const Value.absent(),
    int? zIndex,
    String? coordSpace,
    Value<Uint8List?> patchBytes = const Value.absent(),
  }) => DbAnnotation(
    id: id ?? this.id,
    captureId: captureId ?? this.captureId,
    tool: tool ?? this.tool,
    color: color ?? this.color,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    fontSize: fontSize ?? this.fontSize,
    isFilled: isFilled ?? this.isFilled,
    textContent: textContent.present ? textContent.value : this.textContent,
    pointsJson: pointsJson.present ? pointsJson.value : this.pointsJson,
    rectJson: rectJson.present ? rectJson.value : this.rectJson,
    stepNumber: stepNumber ?? this.stepNumber,
    createdAt: createdAt ?? this.createdAt,
    startX: startX.present ? startX.value : this.startX,
    startY: startY.present ? startY.value : this.startY,
    endX: endX.present ? endX.value : this.endX,
    endY: endY.present ? endY.value : this.endY,
    opacity: opacity.present ? opacity.value : this.opacity,
    propsJson: propsJson.present ? propsJson.value : this.propsJson,
    zIndex: zIndex ?? this.zIndex,
    coordSpace: coordSpace ?? this.coordSpace,
    patchBytes: patchBytes.present ? patchBytes.value : this.patchBytes,
  );
  DbAnnotation copyWithCompanion(AnnotationsCompanion data) {
    return DbAnnotation(
      id: data.id.present ? data.id.value : this.id,
      captureId: data.captureId.present ? data.captureId.value : this.captureId,
      tool: data.tool.present ? data.tool.value : this.tool,
      color: data.color.present ? data.color.value : this.color,
      strokeWidth: data.strokeWidth.present
          ? data.strokeWidth.value
          : this.strokeWidth,
      fontSize: data.fontSize.present ? data.fontSize.value : this.fontSize,
      isFilled: data.isFilled.present ? data.isFilled.value : this.isFilled,
      textContent: data.textContent.present
          ? data.textContent.value
          : this.textContent,
      pointsJson: data.pointsJson.present
          ? data.pointsJson.value
          : this.pointsJson,
      rectJson: data.rectJson.present ? data.rectJson.value : this.rectJson,
      stepNumber: data.stepNumber.present
          ? data.stepNumber.value
          : this.stepNumber,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      startX: data.startX.present ? data.startX.value : this.startX,
      startY: data.startY.present ? data.startY.value : this.startY,
      endX: data.endX.present ? data.endX.value : this.endX,
      endY: data.endY.present ? data.endY.value : this.endY,
      opacity: data.opacity.present ? data.opacity.value : this.opacity,
      propsJson: data.propsJson.present ? data.propsJson.value : this.propsJson,
      zIndex: data.zIndex.present ? data.zIndex.value : this.zIndex,
      coordSpace: data.coordSpace.present
          ? data.coordSpace.value
          : this.coordSpace,
      patchBytes: data.patchBytes.present
          ? data.patchBytes.value
          : this.patchBytes,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DbAnnotation(')
          ..write('id: $id, ')
          ..write('captureId: $captureId, ')
          ..write('tool: $tool, ')
          ..write('color: $color, ')
          ..write('strokeWidth: $strokeWidth, ')
          ..write('fontSize: $fontSize, ')
          ..write('isFilled: $isFilled, ')
          ..write('textContent: $textContent, ')
          ..write('pointsJson: $pointsJson, ')
          ..write('rectJson: $rectJson, ')
          ..write('stepNumber: $stepNumber, ')
          ..write('createdAt: $createdAt, ')
          ..write('startX: $startX, ')
          ..write('startY: $startY, ')
          ..write('endX: $endX, ')
          ..write('endY: $endY, ')
          ..write('opacity: $opacity, ')
          ..write('propsJson: $propsJson, ')
          ..write('zIndex: $zIndex, ')
          ..write('coordSpace: $coordSpace, ')
          ..write('patchBytes: $patchBytes')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    captureId,
    tool,
    color,
    strokeWidth,
    fontSize,
    isFilled,
    textContent,
    pointsJson,
    rectJson,
    stepNumber,
    createdAt,
    startX,
    startY,
    endX,
    endY,
    opacity,
    propsJson,
    zIndex,
    coordSpace,
    $driftBlobEquality.hash(patchBytes),
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DbAnnotation &&
          other.id == this.id &&
          other.captureId == this.captureId &&
          other.tool == this.tool &&
          other.color == this.color &&
          other.strokeWidth == this.strokeWidth &&
          other.fontSize == this.fontSize &&
          other.isFilled == this.isFilled &&
          other.textContent == this.textContent &&
          other.pointsJson == this.pointsJson &&
          other.rectJson == this.rectJson &&
          other.stepNumber == this.stepNumber &&
          other.createdAt == this.createdAt &&
          other.startX == this.startX &&
          other.startY == this.startY &&
          other.endX == this.endX &&
          other.endY == this.endY &&
          other.opacity == this.opacity &&
          other.propsJson == this.propsJson &&
          other.zIndex == this.zIndex &&
          other.coordSpace == this.coordSpace &&
          $driftBlobEquality.equals(other.patchBytes, this.patchBytes));
}

class AnnotationsCompanion extends UpdateCompanion<DbAnnotation> {
  final Value<String> id;
  final Value<String> captureId;
  final Value<String> tool;
  final Value<int> color;
  final Value<double> strokeWidth;
  final Value<double> fontSize;
  final Value<bool> isFilled;
  final Value<String?> textContent;
  final Value<String?> pointsJson;
  final Value<String?> rectJson;
  final Value<int> stepNumber;
  final Value<DateTime> createdAt;
  final Value<double?> startX;
  final Value<double?> startY;
  final Value<double?> endX;
  final Value<double?> endY;
  final Value<double?> opacity;
  final Value<String?> propsJson;
  final Value<int> zIndex;
  final Value<String> coordSpace;
  final Value<Uint8List?> patchBytes;
  final Value<int> rowid;
  const AnnotationsCompanion({
    this.id = const Value.absent(),
    this.captureId = const Value.absent(),
    this.tool = const Value.absent(),
    this.color = const Value.absent(),
    this.strokeWidth = const Value.absent(),
    this.fontSize = const Value.absent(),
    this.isFilled = const Value.absent(),
    this.textContent = const Value.absent(),
    this.pointsJson = const Value.absent(),
    this.rectJson = const Value.absent(),
    this.stepNumber = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.startX = const Value.absent(),
    this.startY = const Value.absent(),
    this.endX = const Value.absent(),
    this.endY = const Value.absent(),
    this.opacity = const Value.absent(),
    this.propsJson = const Value.absent(),
    this.zIndex = const Value.absent(),
    this.coordSpace = const Value.absent(),
    this.patchBytes = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AnnotationsCompanion.insert({
    required String id,
    required String captureId,
    required String tool,
    required int color,
    required double strokeWidth,
    required double fontSize,
    this.isFilled = const Value.absent(),
    this.textContent = const Value.absent(),
    this.pointsJson = const Value.absent(),
    this.rectJson = const Value.absent(),
    this.stepNumber = const Value.absent(),
    required DateTime createdAt,
    this.startX = const Value.absent(),
    this.startY = const Value.absent(),
    this.endX = const Value.absent(),
    this.endY = const Value.absent(),
    this.opacity = const Value.absent(),
    this.propsJson = const Value.absent(),
    this.zIndex = const Value.absent(),
    this.coordSpace = const Value.absent(),
    this.patchBytes = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       captureId = Value(captureId),
       tool = Value(tool),
       color = Value(color),
       strokeWidth = Value(strokeWidth),
       fontSize = Value(fontSize),
       createdAt = Value(createdAt);
  static Insertable<DbAnnotation> custom({
    Expression<String>? id,
    Expression<String>? captureId,
    Expression<String>? tool,
    Expression<int>? color,
    Expression<double>? strokeWidth,
    Expression<double>? fontSize,
    Expression<bool>? isFilled,
    Expression<String>? textContent,
    Expression<String>? pointsJson,
    Expression<String>? rectJson,
    Expression<int>? stepNumber,
    Expression<DateTime>? createdAt,
    Expression<double>? startX,
    Expression<double>? startY,
    Expression<double>? endX,
    Expression<double>? endY,
    Expression<double>? opacity,
    Expression<String>? propsJson,
    Expression<int>? zIndex,
    Expression<String>? coordSpace,
    Expression<Uint8List>? patchBytes,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (captureId != null) 'capture_id': captureId,
      if (tool != null) 'tool': tool,
      if (color != null) 'color': color,
      if (strokeWidth != null) 'stroke_width': strokeWidth,
      if (fontSize != null) 'font_size': fontSize,
      if (isFilled != null) 'is_filled': isFilled,
      if (textContent != null) 'text_content': textContent,
      if (pointsJson != null) 'points_json': pointsJson,
      if (rectJson != null) 'rect_json': rectJson,
      if (stepNumber != null) 'step_number': stepNumber,
      if (createdAt != null) 'created_at': createdAt,
      if (startX != null) 'start_x': startX,
      if (startY != null) 'start_y': startY,
      if (endX != null) 'end_x': endX,
      if (endY != null) 'end_y': endY,
      if (opacity != null) 'opacity': opacity,
      if (propsJson != null) 'props_json': propsJson,
      if (zIndex != null) 'z_index': zIndex,
      if (coordSpace != null) 'coord_space': coordSpace,
      if (patchBytes != null) 'patch_bytes': patchBytes,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AnnotationsCompanion copyWith({
    Value<String>? id,
    Value<String>? captureId,
    Value<String>? tool,
    Value<int>? color,
    Value<double>? strokeWidth,
    Value<double>? fontSize,
    Value<bool>? isFilled,
    Value<String?>? textContent,
    Value<String?>? pointsJson,
    Value<String?>? rectJson,
    Value<int>? stepNumber,
    Value<DateTime>? createdAt,
    Value<double?>? startX,
    Value<double?>? startY,
    Value<double?>? endX,
    Value<double?>? endY,
    Value<double?>? opacity,
    Value<String?>? propsJson,
    Value<int>? zIndex,
    Value<String>? coordSpace,
    Value<Uint8List?>? patchBytes,
    Value<int>? rowid,
  }) {
    return AnnotationsCompanion(
      id: id ?? this.id,
      captureId: captureId ?? this.captureId,
      tool: tool ?? this.tool,
      color: color ?? this.color,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      fontSize: fontSize ?? this.fontSize,
      isFilled: isFilled ?? this.isFilled,
      textContent: textContent ?? this.textContent,
      pointsJson: pointsJson ?? this.pointsJson,
      rectJson: rectJson ?? this.rectJson,
      stepNumber: stepNumber ?? this.stepNumber,
      createdAt: createdAt ?? this.createdAt,
      startX: startX ?? this.startX,
      startY: startY ?? this.startY,
      endX: endX ?? this.endX,
      endY: endY ?? this.endY,
      opacity: opacity ?? this.opacity,
      propsJson: propsJson ?? this.propsJson,
      zIndex: zIndex ?? this.zIndex,
      coordSpace: coordSpace ?? this.coordSpace,
      patchBytes: patchBytes ?? this.patchBytes,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (captureId.present) {
      map['capture_id'] = Variable<String>(captureId.value);
    }
    if (tool.present) {
      map['tool'] = Variable<String>(tool.value);
    }
    if (color.present) {
      map['color'] = Variable<int>(color.value);
    }
    if (strokeWidth.present) {
      map['stroke_width'] = Variable<double>(strokeWidth.value);
    }
    if (fontSize.present) {
      map['font_size'] = Variable<double>(fontSize.value);
    }
    if (isFilled.present) {
      map['is_filled'] = Variable<bool>(isFilled.value);
    }
    if (textContent.present) {
      map['text_content'] = Variable<String>(textContent.value);
    }
    if (pointsJson.present) {
      map['points_json'] = Variable<String>(pointsJson.value);
    }
    if (rectJson.present) {
      map['rect_json'] = Variable<String>(rectJson.value);
    }
    if (stepNumber.present) {
      map['step_number'] = Variable<int>(stepNumber.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (startX.present) {
      map['start_x'] = Variable<double>(startX.value);
    }
    if (startY.present) {
      map['start_y'] = Variable<double>(startY.value);
    }
    if (endX.present) {
      map['end_x'] = Variable<double>(endX.value);
    }
    if (endY.present) {
      map['end_y'] = Variable<double>(endY.value);
    }
    if (opacity.present) {
      map['opacity'] = Variable<double>(opacity.value);
    }
    if (propsJson.present) {
      map['props_json'] = Variable<String>(propsJson.value);
    }
    if (zIndex.present) {
      map['z_index'] = Variable<int>(zIndex.value);
    }
    if (coordSpace.present) {
      map['coord_space'] = Variable<String>(coordSpace.value);
    }
    if (patchBytes.present) {
      map['patch_bytes'] = Variable<Uint8List>(patchBytes.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AnnotationsCompanion(')
          ..write('id: $id, ')
          ..write('captureId: $captureId, ')
          ..write('tool: $tool, ')
          ..write('color: $color, ')
          ..write('strokeWidth: $strokeWidth, ')
          ..write('fontSize: $fontSize, ')
          ..write('isFilled: $isFilled, ')
          ..write('textContent: $textContent, ')
          ..write('pointsJson: $pointsJson, ')
          ..write('rectJson: $rectJson, ')
          ..write('stepNumber: $stepNumber, ')
          ..write('createdAt: $createdAt, ')
          ..write('startX: $startX, ')
          ..write('startY: $startY, ')
          ..write('endX: $endX, ')
          ..write('endY: $endY, ')
          ..write('opacity: $opacity, ')
          ..write('propsJson: $propsJson, ')
          ..write('zIndex: $zIndex, ')
          ..write('coordSpace: $coordSpace, ')
          ..write('patchBytes: $patchBytes, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ShortcutsTable extends Shortcuts
    with TableInfo<$ShortcutsTable, Shortcut> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ShortcutsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _actionMeta = const VerificationMeta('action');
  @override
  late final GeneratedColumn<String> action = GeneratedColumn<String>(
    'action',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyIdMeta = const VerificationMeta('keyId');
  @override
  late final GeneratedColumn<int> keyId = GeneratedColumn<int>(
    'key_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _keyLabelMeta = const VerificationMeta(
    'keyLabel',
  );
  @override
  late final GeneratedColumn<String> keyLabel = GeneratedColumn<String>(
    'key_label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _metaMeta = const VerificationMeta('meta');
  @override
  late final GeneratedColumn<bool> meta = GeneratedColumn<bool>(
    'meta',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("meta" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _ctrlMeta = const VerificationMeta('ctrl');
  @override
  late final GeneratedColumn<bool> ctrl = GeneratedColumn<bool>(
    'ctrl',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("ctrl" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _shiftMeta = const VerificationMeta('shift');
  @override
  late final GeneratedColumn<bool> shift = GeneratedColumn<bool>(
    'shift',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("shift" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _altMeta = const VerificationMeta('alt');
  @override
  late final GeneratedColumn<bool> alt = GeneratedColumn<bool>(
    'alt',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("alt" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    action,
    keyId,
    keyLabel,
    meta,
    ctrl,
    shift,
    alt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'shortcuts';
  @override
  VerificationContext validateIntegrity(
    Insertable<Shortcut> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('action')) {
      context.handle(
        _actionMeta,
        action.isAcceptableOrUnknown(data['action']!, _actionMeta),
      );
    } else if (isInserting) {
      context.missing(_actionMeta);
    }
    if (data.containsKey('key_id')) {
      context.handle(
        _keyIdMeta,
        keyId.isAcceptableOrUnknown(data['key_id']!, _keyIdMeta),
      );
    } else if (isInserting) {
      context.missing(_keyIdMeta);
    }
    if (data.containsKey('key_label')) {
      context.handle(
        _keyLabelMeta,
        keyLabel.isAcceptableOrUnknown(data['key_label']!, _keyLabelMeta),
      );
    } else if (isInserting) {
      context.missing(_keyLabelMeta);
    }
    if (data.containsKey('meta')) {
      context.handle(
        _metaMeta,
        meta.isAcceptableOrUnknown(data['meta']!, _metaMeta),
      );
    }
    if (data.containsKey('ctrl')) {
      context.handle(
        _ctrlMeta,
        ctrl.isAcceptableOrUnknown(data['ctrl']!, _ctrlMeta),
      );
    }
    if (data.containsKey('shift')) {
      context.handle(
        _shiftMeta,
        shift.isAcceptableOrUnknown(data['shift']!, _shiftMeta),
      );
    }
    if (data.containsKey('alt')) {
      context.handle(
        _altMeta,
        alt.isAcceptableOrUnknown(data['alt']!, _altMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {action};
  @override
  Shortcut map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Shortcut(
      action: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}action'],
      )!,
      keyId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}key_id'],
      )!,
      keyLabel: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key_label'],
      )!,
      meta: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}meta'],
      )!,
      ctrl: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}ctrl'],
      )!,
      shift: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}shift'],
      )!,
      alt: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}alt'],
      )!,
    );
  }

  @override
  $ShortcutsTable createAlias(String alias) {
    return $ShortcutsTable(attachedDatabase, alias);
  }
}

class Shortcut extends DataClass implements Insertable<Shortcut> {
  final String action;
  final int keyId;
  final String keyLabel;
  final bool meta;
  final bool ctrl;
  final bool shift;
  final bool alt;
  const Shortcut({
    required this.action,
    required this.keyId,
    required this.keyLabel,
    required this.meta,
    required this.ctrl,
    required this.shift,
    required this.alt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['action'] = Variable<String>(action);
    map['key_id'] = Variable<int>(keyId);
    map['key_label'] = Variable<String>(keyLabel);
    map['meta'] = Variable<bool>(meta);
    map['ctrl'] = Variable<bool>(ctrl);
    map['shift'] = Variable<bool>(shift);
    map['alt'] = Variable<bool>(alt);
    return map;
  }

  ShortcutsCompanion toCompanion(bool nullToAbsent) {
    return ShortcutsCompanion(
      action: Value(action),
      keyId: Value(keyId),
      keyLabel: Value(keyLabel),
      meta: Value(meta),
      ctrl: Value(ctrl),
      shift: Value(shift),
      alt: Value(alt),
    );
  }

  factory Shortcut.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Shortcut(
      action: serializer.fromJson<String>(json['action']),
      keyId: serializer.fromJson<int>(json['keyId']),
      keyLabel: serializer.fromJson<String>(json['keyLabel']),
      meta: serializer.fromJson<bool>(json['meta']),
      ctrl: serializer.fromJson<bool>(json['ctrl']),
      shift: serializer.fromJson<bool>(json['shift']),
      alt: serializer.fromJson<bool>(json['alt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'action': serializer.toJson<String>(action),
      'keyId': serializer.toJson<int>(keyId),
      'keyLabel': serializer.toJson<String>(keyLabel),
      'meta': serializer.toJson<bool>(meta),
      'ctrl': serializer.toJson<bool>(ctrl),
      'shift': serializer.toJson<bool>(shift),
      'alt': serializer.toJson<bool>(alt),
    };
  }

  Shortcut copyWith({
    String? action,
    int? keyId,
    String? keyLabel,
    bool? meta,
    bool? ctrl,
    bool? shift,
    bool? alt,
  }) => Shortcut(
    action: action ?? this.action,
    keyId: keyId ?? this.keyId,
    keyLabel: keyLabel ?? this.keyLabel,
    meta: meta ?? this.meta,
    ctrl: ctrl ?? this.ctrl,
    shift: shift ?? this.shift,
    alt: alt ?? this.alt,
  );
  Shortcut copyWithCompanion(ShortcutsCompanion data) {
    return Shortcut(
      action: data.action.present ? data.action.value : this.action,
      keyId: data.keyId.present ? data.keyId.value : this.keyId,
      keyLabel: data.keyLabel.present ? data.keyLabel.value : this.keyLabel,
      meta: data.meta.present ? data.meta.value : this.meta,
      ctrl: data.ctrl.present ? data.ctrl.value : this.ctrl,
      shift: data.shift.present ? data.shift.value : this.shift,
      alt: data.alt.present ? data.alt.value : this.alt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Shortcut(')
          ..write('action: $action, ')
          ..write('keyId: $keyId, ')
          ..write('keyLabel: $keyLabel, ')
          ..write('meta: $meta, ')
          ..write('ctrl: $ctrl, ')
          ..write('shift: $shift, ')
          ..write('alt: $alt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(action, keyId, keyLabel, meta, ctrl, shift, alt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Shortcut &&
          other.action == this.action &&
          other.keyId == this.keyId &&
          other.keyLabel == this.keyLabel &&
          other.meta == this.meta &&
          other.ctrl == this.ctrl &&
          other.shift == this.shift &&
          other.alt == this.alt);
}

class ShortcutsCompanion extends UpdateCompanion<Shortcut> {
  final Value<String> action;
  final Value<int> keyId;
  final Value<String> keyLabel;
  final Value<bool> meta;
  final Value<bool> ctrl;
  final Value<bool> shift;
  final Value<bool> alt;
  final Value<int> rowid;
  const ShortcutsCompanion({
    this.action = const Value.absent(),
    this.keyId = const Value.absent(),
    this.keyLabel = const Value.absent(),
    this.meta = const Value.absent(),
    this.ctrl = const Value.absent(),
    this.shift = const Value.absent(),
    this.alt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ShortcutsCompanion.insert({
    required String action,
    required int keyId,
    required String keyLabel,
    this.meta = const Value.absent(),
    this.ctrl = const Value.absent(),
    this.shift = const Value.absent(),
    this.alt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : action = Value(action),
       keyId = Value(keyId),
       keyLabel = Value(keyLabel);
  static Insertable<Shortcut> custom({
    Expression<String>? action,
    Expression<int>? keyId,
    Expression<String>? keyLabel,
    Expression<bool>? meta,
    Expression<bool>? ctrl,
    Expression<bool>? shift,
    Expression<bool>? alt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (action != null) 'action': action,
      if (keyId != null) 'key_id': keyId,
      if (keyLabel != null) 'key_label': keyLabel,
      if (meta != null) 'meta': meta,
      if (ctrl != null) 'ctrl': ctrl,
      if (shift != null) 'shift': shift,
      if (alt != null) 'alt': alt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ShortcutsCompanion copyWith({
    Value<String>? action,
    Value<int>? keyId,
    Value<String>? keyLabel,
    Value<bool>? meta,
    Value<bool>? ctrl,
    Value<bool>? shift,
    Value<bool>? alt,
    Value<int>? rowid,
  }) {
    return ShortcutsCompanion(
      action: action ?? this.action,
      keyId: keyId ?? this.keyId,
      keyLabel: keyLabel ?? this.keyLabel,
      meta: meta ?? this.meta,
      ctrl: ctrl ?? this.ctrl,
      shift: shift ?? this.shift,
      alt: alt ?? this.alt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (action.present) {
      map['action'] = Variable<String>(action.value);
    }
    if (keyId.present) {
      map['key_id'] = Variable<int>(keyId.value);
    }
    if (keyLabel.present) {
      map['key_label'] = Variable<String>(keyLabel.value);
    }
    if (meta.present) {
      map['meta'] = Variable<bool>(meta.value);
    }
    if (ctrl.present) {
      map['ctrl'] = Variable<bool>(ctrl.value);
    }
    if (shift.present) {
      map['shift'] = Variable<bool>(shift.value);
    }
    if (alt.present) {
      map['alt'] = Variable<bool>(alt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ShortcutsCompanion(')
          ..write('action: $action, ')
          ..write('keyId: $keyId, ')
          ..write('keyLabel: $keyLabel, ')
          ..write('meta: $meta, ')
          ..write('ctrl: $ctrl, ')
          ..write('shift: $shift, ')
          ..write('alt: $alt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AppSettingsTable extends AppSettings
    with TableInfo<$AppSettingsTable, AppSetting> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppSettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'app_settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<AppSetting> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  AppSetting map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AppSetting(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $AppSettingsTable createAlias(String alias) {
    return $AppSettingsTable(attachedDatabase, alias);
  }
}

class AppSetting extends DataClass implements Insertable<AppSetting> {
  final String key;
  final String value;
  const AppSetting({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  AppSettingsCompanion toCompanion(bool nullToAbsent) {
    return AppSettingsCompanion(key: Value(key), value: Value(value));
  }

  factory AppSetting.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AppSetting(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  AppSetting copyWith({String? key, String? value}) =>
      AppSetting(key: key ?? this.key, value: value ?? this.value);
  AppSetting copyWithCompanion(AppSettingsCompanion data) {
    return AppSetting(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppSetting(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppSetting &&
          other.key == this.key &&
          other.value == this.value);
}

class AppSettingsCompanion extends UpdateCompanion<AppSetting> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const AppSettingsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AppSettingsCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<AppSetting> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AppSettingsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return AppSettingsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AppSettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $CapturesTable captures = $CapturesTable(this);
  late final $AnnotationsTable annotations = $AnnotationsTable(this);
  late final $ShortcutsTable shortcuts = $ShortcutsTable(this);
  late final $AppSettingsTable appSettings = $AppSettingsTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    captures,
    annotations,
    shortcuts,
    appSettings,
  ];
}

typedef $$CapturesTableCreateCompanionBuilder =
    CapturesCompanion Function({
      required String id,
      required String filePath,
      required String title,
      required DateTime createdAt,
      Value<int> width,
      Value<int> height,
      Value<String?> tags,
      Value<String> mediaType,
      Value<int> durationMs,
      Value<bool> hasAudio,
      Value<String?> thumbnailPath,
      Value<String?> framingJson,
      Value<bool> isFavorite,
      Value<String?> ocrText,
      Value<int> rowid,
    });
typedef $$CapturesTableUpdateCompanionBuilder =
    CapturesCompanion Function({
      Value<String> id,
      Value<String> filePath,
      Value<String> title,
      Value<DateTime> createdAt,
      Value<int> width,
      Value<int> height,
      Value<String?> tags,
      Value<String> mediaType,
      Value<int> durationMs,
      Value<bool> hasAudio,
      Value<String?> thumbnailPath,
      Value<String?> framingJson,
      Value<bool> isFavorite,
      Value<String?> ocrText,
      Value<int> rowid,
    });

class $$CapturesTableFilterComposer
    extends Composer<_$AppDatabase, $CapturesTable> {
  $$CapturesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get filePath => $composableBuilder(
    column: $table.filePath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get width => $composableBuilder(
    column: $table.width,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get height => $composableBuilder(
    column: $table.height,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mediaType => $composableBuilder(
    column: $table.mediaType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get hasAudio => $composableBuilder(
    column: $table.hasAudio,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get thumbnailPath => $composableBuilder(
    column: $table.thumbnailPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get framingJson => $composableBuilder(
    column: $table.framingJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isFavorite => $composableBuilder(
    column: $table.isFavorite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ocrText => $composableBuilder(
    column: $table.ocrText,
    builder: (column) => ColumnFilters(column),
  );
}

class $$CapturesTableOrderingComposer
    extends Composer<_$AppDatabase, $CapturesTable> {
  $$CapturesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get filePath => $composableBuilder(
    column: $table.filePath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get width => $composableBuilder(
    column: $table.width,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get height => $composableBuilder(
    column: $table.height,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tags => $composableBuilder(
    column: $table.tags,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mediaType => $composableBuilder(
    column: $table.mediaType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get hasAudio => $composableBuilder(
    column: $table.hasAudio,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get thumbnailPath => $composableBuilder(
    column: $table.thumbnailPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get framingJson => $composableBuilder(
    column: $table.framingJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isFavorite => $composableBuilder(
    column: $table.isFavorite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ocrText => $composableBuilder(
    column: $table.ocrText,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$CapturesTableAnnotationComposer
    extends Composer<_$AppDatabase, $CapturesTable> {
  $$CapturesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get filePath =>
      $composableBuilder(column: $table.filePath, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get width =>
      $composableBuilder(column: $table.width, builder: (column) => column);

  GeneratedColumn<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => column);

  GeneratedColumn<String> get tags =>
      $composableBuilder(column: $table.tags, builder: (column) => column);

  GeneratedColumn<String> get mediaType =>
      $composableBuilder(column: $table.mediaType, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get hasAudio =>
      $composableBuilder(column: $table.hasAudio, builder: (column) => column);

  GeneratedColumn<String> get thumbnailPath => $composableBuilder(
    column: $table.thumbnailPath,
    builder: (column) => column,
  );

  GeneratedColumn<String> get framingJson => $composableBuilder(
    column: $table.framingJson,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get isFavorite => $composableBuilder(
    column: $table.isFavorite,
    builder: (column) => column,
  );

  GeneratedColumn<String> get ocrText =>
      $composableBuilder(column: $table.ocrText, builder: (column) => column);
}

class $$CapturesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $CapturesTable,
          Capture,
          $$CapturesTableFilterComposer,
          $$CapturesTableOrderingComposer,
          $$CapturesTableAnnotationComposer,
          $$CapturesTableCreateCompanionBuilder,
          $$CapturesTableUpdateCompanionBuilder,
          (Capture, BaseReferences<_$AppDatabase, $CapturesTable, Capture>),
          Capture,
          PrefetchHooks Function()
        > {
  $$CapturesTableTableManager(_$AppDatabase db, $CapturesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$CapturesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$CapturesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$CapturesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> filePath = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> width = const Value.absent(),
                Value<int> height = const Value.absent(),
                Value<String?> tags = const Value.absent(),
                Value<String> mediaType = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<bool> hasAudio = const Value.absent(),
                Value<String?> thumbnailPath = const Value.absent(),
                Value<String?> framingJson = const Value.absent(),
                Value<bool> isFavorite = const Value.absent(),
                Value<String?> ocrText = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CapturesCompanion(
                id: id,
                filePath: filePath,
                title: title,
                createdAt: createdAt,
                width: width,
                height: height,
                tags: tags,
                mediaType: mediaType,
                durationMs: durationMs,
                hasAudio: hasAudio,
                thumbnailPath: thumbnailPath,
                framingJson: framingJson,
                isFavorite: isFavorite,
                ocrText: ocrText,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String filePath,
                required String title,
                required DateTime createdAt,
                Value<int> width = const Value.absent(),
                Value<int> height = const Value.absent(),
                Value<String?> tags = const Value.absent(),
                Value<String> mediaType = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<bool> hasAudio = const Value.absent(),
                Value<String?> thumbnailPath = const Value.absent(),
                Value<String?> framingJson = const Value.absent(),
                Value<bool> isFavorite = const Value.absent(),
                Value<String?> ocrText = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CapturesCompanion.insert(
                id: id,
                filePath: filePath,
                title: title,
                createdAt: createdAt,
                width: width,
                height: height,
                tags: tags,
                mediaType: mediaType,
                durationMs: durationMs,
                hasAudio: hasAudio,
                thumbnailPath: thumbnailPath,
                framingJson: framingJson,
                isFavorite: isFavorite,
                ocrText: ocrText,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$CapturesTable, Capture>(table),
                  BaseReferences<_$AppDatabase, $CapturesTable, Capture>(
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

typedef $$CapturesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $CapturesTable,
      Capture,
      $$CapturesTableFilterComposer,
      $$CapturesTableOrderingComposer,
      $$CapturesTableAnnotationComposer,
      $$CapturesTableCreateCompanionBuilder,
      $$CapturesTableUpdateCompanionBuilder,
      (Capture, BaseReferences<_$AppDatabase, $CapturesTable, Capture>),
      Capture,
      PrefetchHooks Function()
    >;
typedef $$AnnotationsTableCreateCompanionBuilder =
    AnnotationsCompanion Function({
      required String id,
      required String captureId,
      required String tool,
      required int color,
      required double strokeWidth,
      required double fontSize,
      Value<bool> isFilled,
      Value<String?> textContent,
      Value<String?> pointsJson,
      Value<String?> rectJson,
      Value<int> stepNumber,
      required DateTime createdAt,
      Value<double?> startX,
      Value<double?> startY,
      Value<double?> endX,
      Value<double?> endY,
      Value<double?> opacity,
      Value<String?> propsJson,
      Value<int> zIndex,
      Value<String> coordSpace,
      Value<Uint8List?> patchBytes,
      Value<int> rowid,
    });
typedef $$AnnotationsTableUpdateCompanionBuilder =
    AnnotationsCompanion Function({
      Value<String> id,
      Value<String> captureId,
      Value<String> tool,
      Value<int> color,
      Value<double> strokeWidth,
      Value<double> fontSize,
      Value<bool> isFilled,
      Value<String?> textContent,
      Value<String?> pointsJson,
      Value<String?> rectJson,
      Value<int> stepNumber,
      Value<DateTime> createdAt,
      Value<double?> startX,
      Value<double?> startY,
      Value<double?> endX,
      Value<double?> endY,
      Value<double?> opacity,
      Value<String?> propsJson,
      Value<int> zIndex,
      Value<String> coordSpace,
      Value<Uint8List?> patchBytes,
      Value<int> rowid,
    });

class $$AnnotationsTableFilterComposer
    extends Composer<_$AppDatabase, $AnnotationsTable> {
  $$AnnotationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get captureId => $composableBuilder(
    column: $table.captureId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get tool => $composableBuilder(
    column: $table.tool,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get color => $composableBuilder(
    column: $table.color,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get strokeWidth => $composableBuilder(
    column: $table.strokeWidth,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get fontSize => $composableBuilder(
    column: $table.fontSize,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isFilled => $composableBuilder(
    column: $table.isFilled,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get textContent => $composableBuilder(
    column: $table.textContent,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get pointsJson => $composableBuilder(
    column: $table.pointsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rectJson => $composableBuilder(
    column: $table.rectJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get stepNumber => $composableBuilder(
    column: $table.stepNumber,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get startX => $composableBuilder(
    column: $table.startX,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get startY => $composableBuilder(
    column: $table.startY,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get endX => $composableBuilder(
    column: $table.endX,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get endY => $composableBuilder(
    column: $table.endY,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get opacity => $composableBuilder(
    column: $table.opacity,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get propsJson => $composableBuilder(
    column: $table.propsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get zIndex => $composableBuilder(
    column: $table.zIndex,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get coordSpace => $composableBuilder(
    column: $table.coordSpace,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<Uint8List> get patchBytes => $composableBuilder(
    column: $table.patchBytes,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AnnotationsTableOrderingComposer
    extends Composer<_$AppDatabase, $AnnotationsTable> {
  $$AnnotationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get captureId => $composableBuilder(
    column: $table.captureId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get tool => $composableBuilder(
    column: $table.tool,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get color => $composableBuilder(
    column: $table.color,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get strokeWidth => $composableBuilder(
    column: $table.strokeWidth,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get fontSize => $composableBuilder(
    column: $table.fontSize,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isFilled => $composableBuilder(
    column: $table.isFilled,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get textContent => $composableBuilder(
    column: $table.textContent,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get pointsJson => $composableBuilder(
    column: $table.pointsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rectJson => $composableBuilder(
    column: $table.rectJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get stepNumber => $composableBuilder(
    column: $table.stepNumber,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get startX => $composableBuilder(
    column: $table.startX,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get startY => $composableBuilder(
    column: $table.startY,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get endX => $composableBuilder(
    column: $table.endX,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get endY => $composableBuilder(
    column: $table.endY,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get opacity => $composableBuilder(
    column: $table.opacity,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get propsJson => $composableBuilder(
    column: $table.propsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get zIndex => $composableBuilder(
    column: $table.zIndex,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get coordSpace => $composableBuilder(
    column: $table.coordSpace,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<Uint8List> get patchBytes => $composableBuilder(
    column: $table.patchBytes,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AnnotationsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AnnotationsTable> {
  $$AnnotationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get captureId =>
      $composableBuilder(column: $table.captureId, builder: (column) => column);

  GeneratedColumn<String> get tool =>
      $composableBuilder(column: $table.tool, builder: (column) => column);

  GeneratedColumn<int> get color =>
      $composableBuilder(column: $table.color, builder: (column) => column);

  GeneratedColumn<double> get strokeWidth => $composableBuilder(
    column: $table.strokeWidth,
    builder: (column) => column,
  );

  GeneratedColumn<double> get fontSize =>
      $composableBuilder(column: $table.fontSize, builder: (column) => column);

  GeneratedColumn<bool> get isFilled =>
      $composableBuilder(column: $table.isFilled, builder: (column) => column);

  GeneratedColumn<String> get textContent => $composableBuilder(
    column: $table.textContent,
    builder: (column) => column,
  );

  GeneratedColumn<String> get pointsJson => $composableBuilder(
    column: $table.pointsJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get rectJson =>
      $composableBuilder(column: $table.rectJson, builder: (column) => column);

  GeneratedColumn<int> get stepNumber => $composableBuilder(
    column: $table.stepNumber,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<double> get startX =>
      $composableBuilder(column: $table.startX, builder: (column) => column);

  GeneratedColumn<double> get startY =>
      $composableBuilder(column: $table.startY, builder: (column) => column);

  GeneratedColumn<double> get endX =>
      $composableBuilder(column: $table.endX, builder: (column) => column);

  GeneratedColumn<double> get endY =>
      $composableBuilder(column: $table.endY, builder: (column) => column);

  GeneratedColumn<double> get opacity =>
      $composableBuilder(column: $table.opacity, builder: (column) => column);

  GeneratedColumn<String> get propsJson =>
      $composableBuilder(column: $table.propsJson, builder: (column) => column);

  GeneratedColumn<int> get zIndex =>
      $composableBuilder(column: $table.zIndex, builder: (column) => column);

  GeneratedColumn<String> get coordSpace => $composableBuilder(
    column: $table.coordSpace,
    builder: (column) => column,
  );

  GeneratedColumn<Uint8List> get patchBytes => $composableBuilder(
    column: $table.patchBytes,
    builder: (column) => column,
  );
}

class $$AnnotationsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AnnotationsTable,
          DbAnnotation,
          $$AnnotationsTableFilterComposer,
          $$AnnotationsTableOrderingComposer,
          $$AnnotationsTableAnnotationComposer,
          $$AnnotationsTableCreateCompanionBuilder,
          $$AnnotationsTableUpdateCompanionBuilder,
          (
            DbAnnotation,
            BaseReferences<_$AppDatabase, $AnnotationsTable, DbAnnotation>,
          ),
          DbAnnotation,
          PrefetchHooks Function()
        > {
  $$AnnotationsTableTableManager(_$AppDatabase db, $AnnotationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AnnotationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AnnotationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AnnotationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> captureId = const Value.absent(),
                Value<String> tool = const Value.absent(),
                Value<int> color = const Value.absent(),
                Value<double> strokeWidth = const Value.absent(),
                Value<double> fontSize = const Value.absent(),
                Value<bool> isFilled = const Value.absent(),
                Value<String?> textContent = const Value.absent(),
                Value<String?> pointsJson = const Value.absent(),
                Value<String?> rectJson = const Value.absent(),
                Value<int> stepNumber = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<double?> startX = const Value.absent(),
                Value<double?> startY = const Value.absent(),
                Value<double?> endX = const Value.absent(),
                Value<double?> endY = const Value.absent(),
                Value<double?> opacity = const Value.absent(),
                Value<String?> propsJson = const Value.absent(),
                Value<int> zIndex = const Value.absent(),
                Value<String> coordSpace = const Value.absent(),
                Value<Uint8List?> patchBytes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AnnotationsCompanion(
                id: id,
                captureId: captureId,
                tool: tool,
                color: color,
                strokeWidth: strokeWidth,
                fontSize: fontSize,
                isFilled: isFilled,
                textContent: textContent,
                pointsJson: pointsJson,
                rectJson: rectJson,
                stepNumber: stepNumber,
                createdAt: createdAt,
                startX: startX,
                startY: startY,
                endX: endX,
                endY: endY,
                opacity: opacity,
                propsJson: propsJson,
                zIndex: zIndex,
                coordSpace: coordSpace,
                patchBytes: patchBytes,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String captureId,
                required String tool,
                required int color,
                required double strokeWidth,
                required double fontSize,
                Value<bool> isFilled = const Value.absent(),
                Value<String?> textContent = const Value.absent(),
                Value<String?> pointsJson = const Value.absent(),
                Value<String?> rectJson = const Value.absent(),
                Value<int> stepNumber = const Value.absent(),
                required DateTime createdAt,
                Value<double?> startX = const Value.absent(),
                Value<double?> startY = const Value.absent(),
                Value<double?> endX = const Value.absent(),
                Value<double?> endY = const Value.absent(),
                Value<double?> opacity = const Value.absent(),
                Value<String?> propsJson = const Value.absent(),
                Value<int> zIndex = const Value.absent(),
                Value<String> coordSpace = const Value.absent(),
                Value<Uint8List?> patchBytes = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AnnotationsCompanion.insert(
                id: id,
                captureId: captureId,
                tool: tool,
                color: color,
                strokeWidth: strokeWidth,
                fontSize: fontSize,
                isFilled: isFilled,
                textContent: textContent,
                pointsJson: pointsJson,
                rectJson: rectJson,
                stepNumber: stepNumber,
                createdAt: createdAt,
                startX: startX,
                startY: startY,
                endX: endX,
                endY: endY,
                opacity: opacity,
                propsJson: propsJson,
                zIndex: zIndex,
                coordSpace: coordSpace,
                patchBytes: patchBytes,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AnnotationsTable, DbAnnotation>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $AnnotationsTable,
                    DbAnnotation
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$AnnotationsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AnnotationsTable,
      DbAnnotation,
      $$AnnotationsTableFilterComposer,
      $$AnnotationsTableOrderingComposer,
      $$AnnotationsTableAnnotationComposer,
      $$AnnotationsTableCreateCompanionBuilder,
      $$AnnotationsTableUpdateCompanionBuilder,
      (
        DbAnnotation,
        BaseReferences<_$AppDatabase, $AnnotationsTable, DbAnnotation>,
      ),
      DbAnnotation,
      PrefetchHooks Function()
    >;
typedef $$ShortcutsTableCreateCompanionBuilder =
    ShortcutsCompanion Function({
      required String action,
      required int keyId,
      required String keyLabel,
      Value<bool> meta,
      Value<bool> ctrl,
      Value<bool> shift,
      Value<bool> alt,
      Value<int> rowid,
    });
typedef $$ShortcutsTableUpdateCompanionBuilder =
    ShortcutsCompanion Function({
      Value<String> action,
      Value<int> keyId,
      Value<String> keyLabel,
      Value<bool> meta,
      Value<bool> ctrl,
      Value<bool> shift,
      Value<bool> alt,
      Value<int> rowid,
    });

class $$ShortcutsTableFilterComposer
    extends Composer<_$AppDatabase, $ShortcutsTable> {
  $$ShortcutsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get action => $composableBuilder(
    column: $table.action,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get keyId => $composableBuilder(
    column: $table.keyId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get keyLabel => $composableBuilder(
    column: $table.keyLabel,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get meta => $composableBuilder(
    column: $table.meta,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get ctrl => $composableBuilder(
    column: $table.ctrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get shift => $composableBuilder(
    column: $table.shift,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get alt => $composableBuilder(
    column: $table.alt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ShortcutsTableOrderingComposer
    extends Composer<_$AppDatabase, $ShortcutsTable> {
  $$ShortcutsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get action => $composableBuilder(
    column: $table.action,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get keyId => $composableBuilder(
    column: $table.keyId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get keyLabel => $composableBuilder(
    column: $table.keyLabel,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get meta => $composableBuilder(
    column: $table.meta,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get ctrl => $composableBuilder(
    column: $table.ctrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get shift => $composableBuilder(
    column: $table.shift,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get alt => $composableBuilder(
    column: $table.alt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ShortcutsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ShortcutsTable> {
  $$ShortcutsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get action =>
      $composableBuilder(column: $table.action, builder: (column) => column);

  GeneratedColumn<int> get keyId =>
      $composableBuilder(column: $table.keyId, builder: (column) => column);

  GeneratedColumn<String> get keyLabel =>
      $composableBuilder(column: $table.keyLabel, builder: (column) => column);

  GeneratedColumn<bool> get meta =>
      $composableBuilder(column: $table.meta, builder: (column) => column);

  GeneratedColumn<bool> get ctrl =>
      $composableBuilder(column: $table.ctrl, builder: (column) => column);

  GeneratedColumn<bool> get shift =>
      $composableBuilder(column: $table.shift, builder: (column) => column);

  GeneratedColumn<bool> get alt =>
      $composableBuilder(column: $table.alt, builder: (column) => column);
}

class $$ShortcutsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ShortcutsTable,
          Shortcut,
          $$ShortcutsTableFilterComposer,
          $$ShortcutsTableOrderingComposer,
          $$ShortcutsTableAnnotationComposer,
          $$ShortcutsTableCreateCompanionBuilder,
          $$ShortcutsTableUpdateCompanionBuilder,
          (Shortcut, BaseReferences<_$AppDatabase, $ShortcutsTable, Shortcut>),
          Shortcut,
          PrefetchHooks Function()
        > {
  $$ShortcutsTableTableManager(_$AppDatabase db, $ShortcutsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ShortcutsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ShortcutsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ShortcutsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> action = const Value.absent(),
                Value<int> keyId = const Value.absent(),
                Value<String> keyLabel = const Value.absent(),
                Value<bool> meta = const Value.absent(),
                Value<bool> ctrl = const Value.absent(),
                Value<bool> shift = const Value.absent(),
                Value<bool> alt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ShortcutsCompanion(
                action: action,
                keyId: keyId,
                keyLabel: keyLabel,
                meta: meta,
                ctrl: ctrl,
                shift: shift,
                alt: alt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String action,
                required int keyId,
                required String keyLabel,
                Value<bool> meta = const Value.absent(),
                Value<bool> ctrl = const Value.absent(),
                Value<bool> shift = const Value.absent(),
                Value<bool> alt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ShortcutsCompanion.insert(
                action: action,
                keyId: keyId,
                keyLabel: keyLabel,
                meta: meta,
                ctrl: ctrl,
                shift: shift,
                alt: alt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ShortcutsTable, Shortcut>(table),
                  BaseReferences<_$AppDatabase, $ShortcutsTable, Shortcut>(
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

typedef $$ShortcutsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ShortcutsTable,
      Shortcut,
      $$ShortcutsTableFilterComposer,
      $$ShortcutsTableOrderingComposer,
      $$ShortcutsTableAnnotationComposer,
      $$ShortcutsTableCreateCompanionBuilder,
      $$ShortcutsTableUpdateCompanionBuilder,
      (Shortcut, BaseReferences<_$AppDatabase, $ShortcutsTable, Shortcut>),
      Shortcut,
      PrefetchHooks Function()
    >;
typedef $$AppSettingsTableCreateCompanionBuilder =
    AppSettingsCompanion Function({
      required String key,
      required String value,
      Value<int> rowid,
    });
typedef $$AppSettingsTableUpdateCompanionBuilder =
    AppSettingsCompanion Function({
      Value<String> key,
      Value<String> value,
      Value<int> rowid,
    });

class $$AppSettingsTableFilterComposer
    extends Composer<_$AppDatabase, $AppSettingsTable> {
  $$AppSettingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$AppSettingsTableOrderingComposer
    extends Composer<_$AppDatabase, $AppSettingsTable> {
  $$AppSettingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$AppSettingsTableAnnotationComposer
    extends Composer<_$AppDatabase, $AppSettingsTable> {
  $$AppSettingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$AppSettingsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AppSettingsTable,
          AppSetting,
          $$AppSettingsTableFilterComposer,
          $$AppSettingsTableOrderingComposer,
          $$AppSettingsTableAnnotationComposer,
          $$AppSettingsTableCreateCompanionBuilder,
          $$AppSettingsTableUpdateCompanionBuilder,
          (
            AppSetting,
            BaseReferences<_$AppDatabase, $AppSettingsTable, AppSetting>,
          ),
          AppSetting,
          PrefetchHooks Function()
        > {
  $$AppSettingsTableTableManager(_$AppDatabase db, $AppSettingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$AppSettingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$AppSettingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$AppSettingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> key = const Value.absent(),
                Value<String> value = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AppSettingsCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback:
              ({
                required String key,
                required String value,
                Value<int> rowid = const Value.absent(),
              }) => AppSettingsCompanion.insert(
                key: key,
                value: value,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$AppSettingsTable, AppSetting>(table),
                  BaseReferences<_$AppDatabase, $AppSettingsTable, AppSetting>(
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

typedef $$AppSettingsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AppSettingsTable,
      AppSetting,
      $$AppSettingsTableFilterComposer,
      $$AppSettingsTableOrderingComposer,
      $$AppSettingsTableAnnotationComposer,
      $$AppSettingsTableCreateCompanionBuilder,
      $$AppSettingsTableUpdateCompanionBuilder,
      (
        AppSetting,
        BaseReferences<_$AppDatabase, $AppSettingsTable, AppSetting>,
      ),
      AppSetting,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$CapturesTableTableManager get captures =>
      $$CapturesTableTableManager(_db, _db.captures);
  $$AnnotationsTableTableManager get annotations =>
      $$AnnotationsTableTableManager(_db, _db.annotations);
  $$ShortcutsTableTableManager get shortcuts =>
      $$ShortcutsTableTableManager(_db, _db.shortcuts);
  $$AppSettingsTableTableManager get appSettings =>
      $$AppSettingsTableTableManager(_db, _db.appSettings);
}
