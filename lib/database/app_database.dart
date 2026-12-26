import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
// Gene - Dec, 26, 2026: import foundation for visibleForTesting and CaptureTags for tag normalization
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../utils/capture_tags.dart';

part 'app_database.g.dart';

class Captures extends Table {
  TextColumn get id => text()();
  TextColumn get filePath => text()();
  TextColumn get title => text()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get width => integer().withDefault(const Constant(0))();
  IntColumn get height => integer().withDefault(const Constant(0))();
  TextColumn get tags => text().nullable()();

  // Gene - Oct, 27, 2026: Added video recording fields for Phase 1 of screen recording (v6 migration).
  TextColumn get mediaType => text().withDefault(const Constant('image'))();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  BoolColumn get hasAudio => boolean().withDefault(const Constant(false))();
  TextColumn get thumbnailPath => text().nullable()();

  // Gene - Dec, 26, 2026: store optional CanvasFraming JSON on each capture
  TextColumn get framingJson => text().nullable()();

  // Gene - Dec, 26, 2026: store favorite flag and cached OCR text for v9 search
  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();
  TextColumn get ocrText => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('DbAnnotation')
class Annotations extends Table {
  TextColumn get id => text()();
  TextColumn get captureId => text()();
  TextColumn get tool => text()();
  IntColumn get color => integer()();
  RealColumn get strokeWidth => real()();
  RealColumn get fontSize => real()();
  BoolColumn get isFilled => boolean().withDefault(const Constant(false))();
  TextColumn get textContent => text().nullable()();
  TextColumn get pointsJson => text().nullable()();
  TextColumn get rectJson => text().nullable()();
  IntColumn get stepNumber => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
  RealColumn get startX => real().nullable()();
  RealColumn get startY => real().nullable()();
  RealColumn get endX => real().nullable()();
  RealColumn get endY => real().nullable()();
  RealColumn get opacity => real().nullable()();

  /// Every tool property without a dedicated column (corner radius, line style,
  /// blur mode & strength, shadow, arrowheads, colours, rotation). Stored as one
  /// JSON blob so adding a tool property never needs another migration.
  TextColumn get propsJson => text().nullable()();

  /// Preserves layer order (back to front) independently of insert time.
  IntColumn get zIndex => integer().withDefault(const Constant(0))();

  /// Which coordinate system [startX]/[startY]/[endX]/[endY]/[pointsJson] and
  /// the scalar dimensions are expressed in. Pre-v4 rows are 'viewport'.
  TextColumn get coordSpace => text().withDefault(const Constant('viewport'))();

  /// PNG bytes for a `CanvasTool.imagePatch` row — a region cut out of the
  /// capture with the Select tool and dropped as a movable object. Null for
  /// every other tool, which is all of them before v5.
  ///
  /// A column of its own rather than [propsJson]: that blob is for small
  /// scalar properties, and base64-ing a full-resolution PNG into it would
  /// inflate the payload by a third and drag the whole row into memory on
  /// every annotation read.
  BlobColumn get patchBytes => blob().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class Shortcuts extends Table {
  TextColumn get action => text()();
  IntColumn get keyId => integer()();
  TextColumn get keyLabel => text()();
  BoolColumn get meta => boolean().withDefault(const Constant(false))();
  BoolColumn get ctrl => boolean().withDefault(const Constant(false))();
  BoolColumn get shift => boolean().withDefault(const Constant(false))();
  BoolColumn get alt => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {action};
}

class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

@DriftDatabase(tables: [Captures, Annotations, Shortcuts, AppSettings])
class AppDatabase extends _$AppDatabase {
  /// [executor] exists for tests, which pass `NativeDatabase.memory()` so a
  /// migration can be exercised without touching the user's real library file.
  /// Production always omits it and gets the on-disk connection.
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  // Gene - Oct, 27, 2026: Bumped schemaVersion to 6 for video recording fields on Captures table.
  // @override
  // int get schemaVersion => 5;
  // Gene - Dec, 20, 2026: bump schemaVersion to 7 for capture and annotation indexes
  // @override
  // int get schemaVersion => 6;
  // Gene - Dec, 26, 2026: bump schemaVersion to 8 for capture framing_json column
  // @override
  // int get schemaVersion => 7;
  // Gene - Dec, 26, 2026: bump schemaVersion to 9 for favorites, OCR text, and FTS5 search
  // @override
  // int get schemaVersion => 8;
  @override
  int get schemaVersion => 9;

  // Gene - Dec, 26, 2026: track FTS5 availability with test override for LIKE fallback
  bool _ftsAvailable = false;
  bool get isFtsAvailable => _ftsAvailable;

  @visibleForTesting
  bool debugForceLikeFallback = false;

  // Gene - Nov, 09, 2026: Made schema migrations idempotent by checking PRAGMA table_info before calling m.addColumn, preventing "duplicate column name" crashes when a column already exists prior to user_version bump.
  // Old implementation:
  // @override
  // MigrationStrategy get migration {
  //   return MigrationStrategy(
  //     onUpgrade: (m, from, to) async {
  //       if (from < 2) {
  //         await m.addColumn(annotations, annotations.startX);
  //         await m.addColumn(annotations, annotations.startY);
  //         await m.addColumn(annotations, annotations.endX);
  //         await m.addColumn(annotations, annotations.endY);
  //         await m.addColumn(annotations, annotations.opacity);
  //       }
  //       if (from < 3) {
  //         await m.addColumn(annotations, annotations.propsJson);
  //         await m.addColumn(annotations, annotations.zIndex);
  //       }
  //       if (from < 4) {
  //         await m.addColumn(annotations, annotations.coordSpace);
  //       }
  //       if (from < 5) {
  //         await m.addColumn(annotations, annotations.patchBytes);
  //       }
  //       // Gene - Oct, 27, 2026: Added migration for v6 schema adding mediaType, durationMs, hasAudio, and thumbnailPath to captures.
  //       if (from < 6) {
  //         await m.addColumn(captures, captures.mediaType);
  //         await m.addColumn(captures, captures.durationMs);
  //         await m.addColumn(captures, captures.hasAudio);
  //         await m.addColumn(captures, captures.thumbnailPath);
  //       }
  //     },
  //   );
  // }
  Future<void> _addColumnIfNotExists(
    Migrator m,
    TableInfo<Table, Object?> table,
    GeneratedColumn<Object> column,
  ) async {
    final rows = await customSelect(
      'PRAGMA table_info("${table.actualTableName}");',
    ).get();
    final exists = rows.any((row) => row.read<String>('name') == column.name);
    if (!exists) {
      await m.addColumn(table, column);
    }
  }

  // Gene - Dec, 20, 2026: add indexes for date-ordered tray queries and per-capture annotation loads
  // Future<void> _ensureIndexes() async {
  //   await customStatement(
  //     'CREATE INDEX IF NOT EXISTS idx_captures_created_at '
  //     'ON captures (created_at DESC);',
  //   );
  //   await customStatement(
  //     'CREATE INDEX IF NOT EXISTS idx_annotations_capture_id_order '
  //     'ON annotations (capture_id, z_index, created_at);',
  //   );
  // }
  // Gene - Dec, 26, 2026: split base v7 indexes from v9 favorite/FTS indexes so v6->v9 upgrades add columns first
  Future<void> _ensureBaseIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_captures_created_at '
      'ON captures (created_at DESC);',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_annotations_capture_id_order '
      'ON annotations (capture_id, z_index, created_at);',
    );
  }

  // Gene - Dec, 26, 2026: add favorite+created index and FTS5 virtual table with safe fallback
  Future<void> _ensureIndexes() async {
    await _ensureBaseIndexes();
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_captures_favorite_created '
      'ON captures (is_favorite, created_at DESC);',
    );
    try {
      await customStatement(
        'CREATE VIRTUAL TABLE IF NOT EXISTS captures_fts USING fts5('
        'capture_id UNINDEXED, '
        'title, '
        'tags, '
        'ocr_text, '
        "tokenize = 'unicode61 remove_diacritics 2'"
        ');',
      );
      _ftsAvailable = true;
    } catch (_) {
      _ftsAvailable = false;
    }
  }

  // Gene - Dec, 26, 2026: populate captures_fts from existing rows if the index is empty
  Future<void> backfillFtsIfNeeded() async {
    if (!_ftsAvailable) return;
    final capturesRow = await customSelect(
      'SELECT COUNT(*) AS cnt FROM captures;',
    ).getSingle();
    final ftsRow = await customSelect(
      'SELECT COUNT(*) AS cnt FROM captures_fts;',
    ).getSingle();
    final captureCount = capturesRow.read<int>('cnt');
    final ftsCount = ftsRow.read<int>('cnt');
    if (captureCount > 0 && ftsCount == 0) {
      await customStatement(
        'INSERT INTO captures_fts (capture_id, title, tags, ocr_text) '
        "SELECT id, title, COALESCE(tags, ''), COALESCE(ocr_text, '') "
        'FROM captures;',
      );
    }
  }

  // Gene - Dec, 26, 2026: keep captures_fts rows synced on capture writes and deletes
  Future<void> upsertFtsRow({
    required String id,
    required String title,
    String? tags,
    String? ocrText,
  }) async {
    if (!_ftsAvailable) return;
    await customUpdate(
      'DELETE FROM captures_fts WHERE capture_id = ?;',
      variables: [Variable.withString(id)],
    );
    await customInsert(
      'INSERT INTO captures_fts (capture_id, title, tags, ocr_text) '
      'VALUES (?, ?, ?, ?);',
      variables: [
        Variable.withString(id),
        Variable.withString(title),
        Variable.withString(tags ?? ''),
        Variable.withString(ocrText ?? ''),
      ],
    );
  }

  Future<void> deleteFtsRow(String id) async {
    if (!_ftsAvailable) return;
    await customUpdate(
      'DELETE FROM captures_fts WHERE capture_id = ?;',
      variables: [Variable.withString(id)],
    );
  }

  // Gene - Dec, 20, 2026: create indexes on fresh installs and when upgrading to v7
  // @override
  // MigrationStrategy get migration {
  //   return MigrationStrategy(
  //     onUpgrade: (m, from, to) async {
  //       if (from < 2) {
  //         await _addColumnIfNotExists(m, annotations, annotations.startX);
  //         await _addColumnIfNotExists(m, annotations, annotations.startY);
  //         await _addColumnIfNotExists(m, annotations, annotations.endX);
  //         await _addColumnIfNotExists(m, annotations, annotations.endY);
  //         await _addColumnIfNotExists(m, annotations, annotations.opacity);
  //       }
  //       if (from < 3) {
  //         await _addColumnIfNotExists(m, annotations, annotations.propsJson);
  //         await _addColumnIfNotExists(m, annotations, annotations.zIndex);
  //       }
  //       if (from < 4) {
  //         await _addColumnIfNotExists(m, annotations, annotations.coordSpace);
  //       }
  //       if (from < 5) {
  //         await _addColumnIfNotExists(m, annotations, annotations.patchBytes);
  //       }
  //       // Gene - Oct, 27, 2026: Added migration for v6 schema adding mediaType, durationMs, hasAudio, and thumbnailPath to captures.
  //       if (from < 6) {
  //         await _addColumnIfNotExists(m, captures, captures.mediaType);
  //         await _addColumnIfNotExists(m, captures, captures.durationMs);
  //         await _addColumnIfNotExists(m, captures, captures.hasAudio);
  //         await _addColumnIfNotExists(m, captures, captures.thumbnailPath);
  //       }
  //     },
  //   );
  // }
  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (m) async {
        await m.createAll();
        await _ensureIndexes();
      },
      onUpgrade: (m, from, to) async {
        if (from < 2) {
          await _addColumnIfNotExists(m, annotations, annotations.startX);
          await _addColumnIfNotExists(m, annotations, annotations.startY);
          await _addColumnIfNotExists(m, annotations, annotations.endX);
          await _addColumnIfNotExists(m, annotations, annotations.endY);
          await _addColumnIfNotExists(m, annotations, annotations.opacity);
        }
        if (from < 3) {
          await _addColumnIfNotExists(m, annotations, annotations.propsJson);
          await _addColumnIfNotExists(m, annotations, annotations.zIndex);
        }
        if (from < 4) {
          await _addColumnIfNotExists(m, annotations, annotations.coordSpace);
        }
        if (from < 5) {
          await _addColumnIfNotExists(m, annotations, annotations.patchBytes);
        }
        // Gene - Oct, 27, 2026: Added migration for v6 schema adding mediaType, durationMs, hasAudio, and thumbnailPath to captures.
        if (from < 6) {
          await _addColumnIfNotExists(m, captures, captures.mediaType);
          await _addColumnIfNotExists(m, captures, captures.durationMs);
          await _addColumnIfNotExists(m, captures, captures.hasAudio);
          await _addColumnIfNotExists(m, captures, captures.thumbnailPath);
        }
        if (from < 7) {
          await _ensureBaseIndexes();
        }
        // Gene - Dec, 26, 2026: add framing_json column when upgrading from v7 or earlier
        if (from < 8) {
          await _addColumnIfNotExists(m, captures, captures.framingJson);
        }
        // Gene - Dec, 26, 2026: add v9 columns, indexes, and FTS5 backfill on upgrade
        if (from < 9) {
          await _addColumnIfNotExists(m, captures, captures.isFavorite);
          await _addColumnIfNotExists(m, captures, captures.ocrText);
          await _ensureIndexes();
          await backfillFtsIfNeeded();
        }
      },
      // Gene - Dec, 26, 2026: init FTS availability and backfill on every open
      beforeOpen: (details) async {
        await _ensureIndexes();
        await backfillFtsIfNeeded();
      },
    );
  }

  // Captures CRUD
  Future<List<Capture>> getAllCaptures() =>
      (select(captures)..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
          .get();

  // Gene - Nov, 17, 2026: Added getCapturesPage and getAllAnnotations to support paginated history loading and eliminate N+1 startup annotation queries.
  Future<List<Capture>> getCapturesPage({required int limit, int offset = 0}) =>
      (select(captures)
            ..orderBy([
              (t) => OrderingTerm(
                expression: t.createdAt,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(limit, offset: offset))
          .get();

  // Gene - Nov, 25, 2026: Added date-scoped capture queries (getCapturesSince, getCapturesBefore, countCapturesBefore) for 7-day tray loading and date-grouped archive browsing.
  Future<List<Capture>> getCapturesSince(
    DateTime since, {
    int? limit,
    int offset = 0,
  }) {
    final query = select(captures)
      ..where((t) => t.createdAt.isBiggerOrEqualValue(since))
      ..orderBy([
        (t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
      ]);
    if (limit != null) {
      query.limit(limit, offset: offset);
    }
    return query.get();
  }

  Future<List<Capture>> getCapturesBefore(
    DateTime before, {
    int? limit,
    int offset = 0,
  }) {
    final query = select(captures)
      ..where((t) => t.createdAt.isSmallerThanValue(before))
      ..orderBy([
        (t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
      ]);
    if (limit != null) {
      query.limit(limit, offset: offset);
    }
    return query.get();
  }

  Future<int> countCapturesBefore(DateTime before) async {
    final countExp = captures.id.count();
    final query = selectOnly(captures)
      ..addColumns([countExp])
      ..where(captures.createdAt.isSmallerThanValue(before));
    final row = await query.getSingle();
    return row.read(countExp) ?? 0;
  }

  // Gene - Nov, 20, 2026: Added getCaptureById so startup can fetch a saved active_capture_id outside page 1, and getAllCapturePathsAndThumbnails to avoid fetching annotation BLOBs during background orphan scan.
  Future<Capture?> getCaptureById(String id) =>
      (select(captures)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<List<({String filePath, String? thumbnailPath})>>
  getAllCapturePathsAndThumbnails() async {
    final query = selectOnly(captures)
      ..addColumns([captures.filePath, captures.thumbnailPath]);
    final rows = await query.get();
    return [
      for (final row in rows)
        (
          filePath: row.read(captures.filePath)!,
          thumbnailPath: row.read(captures.thumbnailPath),
        ),
    ];
  }

  // Gene - Dec, 26, 2026: wrap capture upsert and FTS index sync in one transaction
  // Future<void> insertOrUpdateCapture(CapturesCompanion capture) =>
  //     into(captures).insertOnConflictUpdate(capture);
  Future<void> insertOrUpdateCapture(CapturesCompanion capture) async {
    await transaction(() async {
      await into(captures).insertOnConflictUpdate(capture);
      final id = capture.id.present ? capture.id.value : null;
      if (id != null) {
        final row = await getCaptureById(id);
        if (row != null) {
          await upsertFtsRow(
            id: row.id,
            title: row.title,
            tags: row.tags,
            ocrText: row.ocrText,
          );
        }
      }
    });
  }

  // Gene - Dec, 26, 2026: delete matching captures_fts row alongside capture and annotations
  // Future<void> deleteCaptureItem(String id) async {
  //   await transaction(() async {
  //     await (delete(annotations)..where((t) => t.captureId.equals(id))).go();
  //     await (delete(captures)..where((t) => t.id.equals(id))).go();
  //   });
  // }
  Future<void> deleteCaptureItem(String id) async {
    await transaction(() async {
      await (delete(annotations)..where((t) => t.captureId.equals(id))).go();
      await (delete(captures)..where((t) => t.id.equals(id))).go();
      await deleteFtsRow(id);
    });
  }

  // Gene - Dec, 26, 2026: update favorite/tags without touching annotations or patchBytes
  Future<void> updateCaptureMetadataRow({
    required String id,
    bool? isFavorite,
    String? tags,
    bool updateTags = false,
  }) async {
    if (isFavorite == null && !updateTags) return;
    await transaction(() async {
      await (update(captures)..where((t) => t.id.equals(id))).write(
        CapturesCompanion(
          isFavorite: isFavorite != null
              ? Value(isFavorite)
              : const Value.absent(),
          tags: updateTags ? Value(tags) : const Value.absent(),
        ),
      );
      final row = await getCaptureById(id);
      if (row != null) {
        await upsertFtsRow(
          id: row.id,
          title: row.title,
          tags: row.tags,
          ocrText: row.ocrText,
        );
      }
    });
  }

  // Gene - Dec, 26, 2026: update cached OCR text without touching annotations
  Future<void> updateCaptureOcrTextRow(String id, String? ocrText) async {
    await transaction(() async {
      await (update(captures)..where((t) => t.id.equals(id))).write(
        CapturesCompanion(ocrText: Value(ocrText)),
      );
      final row = await getCaptureById(id);
      if (row != null) {
        await upsertFtsRow(
          id: row.id,
          title: row.title,
          tags: row.tags,
          ocrText: row.ocrText,
        );
      }
    });
  }

  // Gene - Dec, 26, 2026: queries for background OCR indexing, tag aggregation, and search
  Future<List<Capture>> getUnindexedImageCaptureRows({int limit = 200}) =>
      (select(captures)
            ..where((t) => t.mediaType.equals('image') & t.ocrText.isNull())
            ..orderBy([
              (t) => OrderingTerm(
                expression: t.createdAt,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(limit))
          .get();

  Future<int> countUnindexedImageCaptureRows() async {
    final countExp = captures.id.count();
    final query = selectOnly(captures)
      ..addColumns([countExp])
      ..where(captures.mediaType.equals('image') & captures.ocrText.isNull());
    final row = await query.getSingle();
    return row.read(countExp) ?? 0;
  }

  Future<List<String?>> getAllRawTagStrings() async {
    final query = selectOnly(captures)
      ..addColumns([captures.tags])
      ..where(captures.tags.isNotNull() & captures.tags.isNotValue(''));
    final rows = await query.get();
    return [for (final row in rows) row.read(captures.tags)];
  }

  static String _escapeLike(String value) {
    return value
        .toLowerCase()
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }

  Future<List<Capture>> searchCaptureRows({
    String ftsMatchQuery = '',
    String likeQuery = '',
    bool favoritesOnly = false,
    String? tag,
    String? mediaType,
    DateTime? before,
    required int limit,
    int offset = 0,
  }) async {
    final safeLimit = limit < 1 ? 1 : limit;
    final safeOffset = offset < 0 ? 0 : offset;
    final trimmedFts = ftsMatchQuery.trim();
    final trimmedLike = likeQuery.trim();
    final useFts =
        _ftsAvailable && !debugForceLikeFallback && trimmedFts.isNotEmpty;

    final whereClauses = <String>[];
    final variables = <Variable<Object>>[];
    final buffer = StringBuffer('SELECT c.* FROM captures c');

    if (useFts) {
      buffer.write(
        ' INNER JOIN captures_fts ON captures_fts.capture_id = c.id',
      );
      whereClauses.add('captures_fts MATCH ?');
      variables.add(Variable.withString(trimmedFts));
    } else if (trimmedLike.isNotEmpty || trimmedFts.isNotEmpty) {
      final rawTerm = trimmedLike.isNotEmpty ? trimmedLike : trimmedFts;
      // Gene - Dec, 26, 2026: split LIKE fallback queries into AND-joined token clauses for parity with FTS5
      // Old implementation:
      // final pattern = '%${_escapeLike(rawTerm)}%';
      // whereClauses.add(
      //   "(LOWER(c.title) LIKE ? ESCAPE '\\' "
      //   "OR LOWER(COALESCE(c.tags, '')) LIKE ? ESCAPE '\\' "
      //   "OR LOWER(COALESCE(c.ocr_text, '')) LIKE ? ESCAPE '\\')",
      // );
      // variables.add(Variable.withString(pattern));
      // variables.add(Variable.withString(pattern));
      // variables.add(Variable.withString(pattern));
      final tokenMatches = RegExp(
        r'[\p{L}\p{N}_%]+',
        unicode: true,
      ).allMatches(rawTerm);
      final tokens = [for (final match in tokenMatches) match.group(0)!];
      final effectiveTokens = tokens.isNotEmpty ? tokens : <String>[rawTerm];
      for (final token in effectiveTokens) {
        final pattern = '%${_escapeLike(token)}%';
        whereClauses.add(
          "(LOWER(c.title) LIKE ? ESCAPE '\\' "
          "OR LOWER(COALESCE(c.tags, '')) LIKE ? ESCAPE '\\' "
          "OR LOWER(COALESCE(c.ocr_text, '')) LIKE ? ESCAPE '\\')",
        );
        variables.add(Variable.withString(pattern));
        variables.add(Variable.withString(pattern));
        variables.add(Variable.withString(pattern));
      }
    }

    if (favoritesOnly) {
      whereClauses.add('c.is_favorite = 1');
    }
    if (mediaType != null && mediaType.isNotEmpty) {
      whereClauses.add('c.media_type = ?');
      variables.add(Variable.withString(mediaType));
    }
    if (before != null) {
      whereClauses.add('c.created_at < ?');
      variables.add(Variable.withDateTime(before));
    }
    if (tag != null && tag.trim().isNotEmpty) {
      final normalizedTag = CaptureTags.normalizeOne(tag);
      if (normalizedTag != null) {
        whereClauses.add(
          "(',' || LOWER(COALESCE(c.tags, '')) || ',') LIKE ? ESCAPE '\\'",
        );
        variables.add(Variable.withString('%,${_escapeLike(normalizedTag)},%'));
      }
    }

    if (whereClauses.isNotEmpty) {
      buffer.write(' WHERE ');
      buffer.write(whereClauses.join(' AND '));
    }

    buffer.write(' ORDER BY c.created_at DESC LIMIT ? OFFSET ?');
    variables.add(Variable.withInt(safeLimit + 1));
    variables.add(Variable.withInt(safeOffset));

    final rows = await customSelect(
      buffer.toString(),
      variables: variables,
      readsFrom: {captures},
    ).get();

    return [for (final row in rows) await captures.mapFromRow(row)];
  }

  // Annotations CRUD
  Future<List<DbAnnotation>> getAnnotationsForCapture(String captureId) =>
      (select(annotations)
            ..where((t) => t.captureId.equals(captureId))
            ..orderBy([
              (t) => OrderingTerm(expression: t.zIndex),
              (t) => OrderingTerm(expression: t.createdAt),
            ]))
          .get();

  // Gene - Nov, 20, 2026: Added scoped getAnnotationsForCaptureIds so paginated history loads only fetch annotations belonging to the requested captures (and avoid pulling unrelated patchBytes BLOBs).
  Future<List<DbAnnotation>> getAnnotationsForCaptureIds(
    List<String> captureIds,
  ) {
    if (captureIds.isEmpty) return Future.value(const <DbAnnotation>[]);
    return (select(annotations)
          ..where((t) => t.captureId.isIn(captureIds))
          ..orderBy([
            (t) => OrderingTerm(expression: t.zIndex),
            (t) => OrderingTerm(expression: t.createdAt),
          ]))
        .get();
  }

  // Gene - Nov, 17, 2026: Batch query returning all annotation rows sorted by zIndex and createdAt for single-trip startup loading.
  Future<List<DbAnnotation>> getAllAnnotations() =>
      (select(annotations)..orderBy([
            (t) => OrderingTerm(expression: t.zIndex),
            (t) => OrderingTerm(expression: t.createdAt),
          ]))
          .get();

  // Gene - Nov, 20, 2026: Replaced sequential row-by-row inserts with a Drift batch insertAll inside the transaction.
  // Old implementation:
  // Future<void> saveAnnotationsForCapture(
  //   String captureId,
  //   List<AnnotationsCompanion> annotationList,
  // ) async {
  //   await transaction(() async {
  //     await (delete(
  //       annotations,
  //     )..where((t) => t.captureId.equals(captureId))).go();
  //     for (final companion in annotationList) {
  //       await into(annotations).insert(companion);
  //     }
  //   });
  // }
  Future<void> saveAnnotationsForCapture(
    String captureId,
    List<AnnotationsCompanion> annotationList,
  ) async {
    await transaction(() async {
      await (delete(
        annotations,
      )..where((t) => t.captureId.equals(captureId))).go();
      if (annotationList.isNotEmpty) {
        await batch((b) => b.insertAll(annotations, annotationList));
      }
    });
  }

  // Shortcuts CRUD
  Future<List<Shortcut>> getAllShortcuts() => select(shortcuts).get();

  Future<void> saveShortcut(ShortcutsCompanion shortcut) =>
      into(shortcuts).insertOnConflictUpdate(shortcut);

  Future<void> saveAllShortcuts(List<ShortcutsCompanion> shortcutList) async {
    await transaction(() async {
      for (final companion in shortcutList) {
        await into(shortcuts).insertOnConflictUpdate(companion);
      }
    });
  }

  // Settings CRUD
  Future<String?> getSetting(String key) async {
    final row = await (select(
      appSettings,
    )..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> setSetting(String key, String value) =>
      into(appSettings).insertOnConflictUpdate(
        AppSettingsCompanion(key: Value(key), value: Value(value)),
      );
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(
      p.join(dbFolder.path, 'SnipSnap', 'snipsnap_local.sqlite'),
    );
    return NativeDatabase.createInBackground(file);
  });
}
