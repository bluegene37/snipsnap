import 'dart:convert';
import 'package:drift/drift.dart';
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import '../database/app_database.dart';
import '../models/annotation.dart';
import '../models/app_shortcut.dart';
import '../models/canvas_framing.dart';
import '../models/capture_item.dart';
import '../utils/canvas_projection.dart';
// Gene - Dec, 26, 2026: import CaptureTags for tag parsing, normalization, and aggregation
import '../utils/capture_tags.dart';
import '../utils/constants.dart';

// Gene - Dec, 26, 2026: search result pairing a capture with an optional OCR match excerpt
@immutable
class CaptureSearchHit {
  final CaptureItem item;
  final String? ocrSnippet;

  const CaptureSearchHit({required this.item, this.ocrSnippet});
}

class DatabaseService {
  static AppDatabase _db = AppDatabase();

  // Gene - Nov, 13, 2026: Track capture IDs deleted while a bulk saveAllCapturesToDb pass is in flight so an older snapshot never resurrects a deleted capture.
  static int _activeBulkSaves = 0;
  static final Set<String> _deletedDuringBulkSave = <String>{};

  static AppDatabase get db => _db;

  /// Swaps in an in-memory database for tests. Assigning here never reads
  /// [_db], so the lazy on-disk initialiser above is not triggered and no real
  /// library file is opened.
  // Gene - Nov, 13, 2026: Reset in-flight bulk-save tombstones when swapping test databases.
  // @visibleForTesting
  // static set db(AppDatabase value) => _db = value;
  @visibleForTesting
  static set db(AppDatabase value) {
    _db = value;
    _activeBulkSaves = 0;
    _deletedDuringBulkSave.clear();
  }

  /// Load captures from Drift SQLite local DB (optionally paged via [limit]/[offset]).
  // Gene - Nov, 17, 2026: Added optional limit/offset pagination and batched annotation loading into a single SQLite query to eliminate N+1 startup round-trips.
  // Old implementation:
  // static Future<List<CaptureItem>> loadCapturesFromDb() async {
  //   final rows = await db.getAllCaptures();
  //   final items = <CaptureItem>[];
  //
  //   for (final row in rows) {
  //     final annRows = await db.getAnnotationsForCapture(row.id);
  //     final parsed = _annotationsFor(annRows);
  //
  //     // Gene - Oct, 27, 2026: Updated CaptureItem loading to include video recording metadata from v6 schema.
  //     // Old implementation:
  //     // items.add(
  //     //   CaptureItem(
  //     //     id: row.id,
  //     //     filePath: row.filePath,
  //     //     title: row.title,
  //     //     createdAt: row.createdAt,
  //     //     width: row.width,
  //     //     height: row.height,
  //     //     annotations: parsed.annotations,
  //     //     annotationsNeedConversion: parsed.needsConversion,
  //     //   ),
  //     // );
  //     items.add(
  //       CaptureItem(
  //         id: row.id,
  //         filePath: row.filePath,
  //         title: row.title,
  //         createdAt: row.createdAt,
  //         width: row.width,
  //         height: row.height,
  //         annotations: parsed.annotations,
  //         annotationsNeedConversion: parsed.needsConversion,
  //         mediaType: CaptureMediaType.fromString(row.mediaType),
  //         durationMs: row.durationMs,
  //         hasAudio: row.hasAudio,
  //         thumbnailPath: row.thumbnailPath,
  //       ),
  //     );
  //   }
  //   return items;
  // }
  // Gene - Nov, 20, 2026: Fetch only annotations belonging to the loaded page when limit is provided, and add loadCaptureByIdFromDb.
  // Old implementation:
  // static Future<List<CaptureItem>> loadCapturesFromDb({
  //   int? limit,
  //   int offset = 0,
  // }) async {
  //   final rows = limit != null
  //       ? await db.getCapturesPage(limit: limit, offset: offset)
  //       : await db.getAllCaptures();
  //   if (rows.isEmpty) return <CaptureItem>[];
  //
  //   final allAnnRows = await db.getAllAnnotations();
  //   final annsByCaptureId = <String, List<DbAnnotation>>{};
  //   for (final ann in allAnnRows) {
  //     annsByCaptureId
  //         .putIfAbsent(ann.captureId, () => <DbAnnotation>[])
  //         .add(ann);
  //   }
  //
  //   final items = <CaptureItem>[];
  //   for (final row in rows) {
  //     final annRows = annsByCaptureId[row.id] ?? const <DbAnnotation>[];
  //     final parsed = _annotationsFor(annRows);
  //
  //     items.add(
  //       CaptureItem(
  //         id: row.id,
  //         filePath: row.filePath,
  //         title: row.title,
  //         createdAt: row.createdAt,
  //         width: row.width,
  //         height: row.height,
  //         annotations: parsed.annotations,
  //         annotationsNeedConversion: parsed.needsConversion,
  //         mediaType: CaptureMediaType.fromString(row.mediaType),
  //         durationMs: row.durationMs,
  //         hasAudio: row.hasAudio,
  //         thumbnailPath: row.thumbnailPath,
  //       ),
  //     );
  //   }
  //   return items;
  // }
  static Future<List<CaptureItem>> loadCapturesFromDb({
    int? limit,
    int offset = 0,
  }) async {
    final rows = limit != null
        ? await db.getCapturesPage(limit: limit, offset: offset)
        : await db.getAllCaptures();
    if (rows.isEmpty) return <CaptureItem>[];

    final allAnnRows = limit != null
        ? await db.getAnnotationsForCaptureIds(rows.map((r) => r.id).toList())
        : await db.getAllAnnotations();
    final annsByCaptureId = <String, List<DbAnnotation>>{};
    for (final ann in allAnnRows) {
      annsByCaptureId
          .putIfAbsent(ann.captureId, () => <DbAnnotation>[])
          .add(ann);
    }

    return [for (final row in rows) _captureItemFromRow(row, annsByCaptureId)];
  }

  static Future<CaptureItem?> loadCaptureByIdFromDb(String id) async {
    final row = await db.getCaptureById(id);
    if (row == null) return null;
    final annRows = await db.getAnnotationsForCapture(row.id);
    return _captureItemFromRow(row, {row.id: annRows});
  }

  // Gene - Nov, 25, 2026: Added date-scoped capture queries (loadCapturesSinceFromDb, loadCapturesBeforeFromDb, countCapturesBeforeFromDb) for 7-day tray loading and archive browsing.
  static Future<List<CaptureItem>> _loadCaptureItemsForRows(
    List<Capture> rows,
  ) async {
    if (rows.isEmpty) return <CaptureItem>[];
    final allAnnRows = await db.getAnnotationsForCaptureIds(
      rows.map((r) => r.id).toList(),
    );
    final annsByCaptureId = <String, List<DbAnnotation>>{};
    for (final ann in allAnnRows) {
      annsByCaptureId
          .putIfAbsent(ann.captureId, () => <DbAnnotation>[])
          .add(ann);
    }
    return [for (final row in rows) _captureItemFromRow(row, annsByCaptureId)];
  }

  static Future<List<CaptureItem>> loadCapturesSinceFromDb(
    DateTime since, {
    int? limit,
    int offset = 0,
  }) async {
    final rows = await db.getCapturesSince(since, limit: limit, offset: offset);
    return _loadCaptureItemsForRows(rows);
  }

  static Future<List<CaptureItem>> loadCapturesBeforeFromDb(
    DateTime before, {
    int? limit,
    int offset = 0,
  }) async {
    final rows = await db.getCapturesBefore(
      before,
      limit: limit,
      offset: offset,
    );
    return _loadCaptureItemsForRows(rows);
  }

  static Future<int> countCapturesBeforeFromDb(DateTime before) =>
      db.countCapturesBefore(before);

  // Gene - Nov, 20, 2026: Lightweight filePath/thumbnailPath query so background orphan file adoption never reads annotation rows or patchBytes BLOBs.
  static Future<({Set<String> filePaths, Set<String> thumbnailPaths})>
  loadKnownCapturePaths() async {
    final rows = await db.getAllCapturePathsAndThumbnails();
    final filePaths = <String>{};
    final thumbnailPaths = <String>{};
    for (final r in rows) {
      filePaths.add(r.filePath);
      final thumb = r.thumbnailPath;
      if (thumb != null && thumb.isNotEmpty) {
        thumbnailPaths.add(thumb);
      }
    }
    return (filePaths: filePaths, thumbnailPaths: thumbnailPaths);
  }

  // Gene - Dec, 26, 2026: hydrate CanvasFraming from row.framingJson
  // static CaptureItem _captureItemFromRow(
  //   Capture row,
  //   Map<String, List<DbAnnotation>> annsByCaptureId,
  // ) {
  //   final annRows = annsByCaptureId[row.id] ?? const <DbAnnotation>[];
  //   final parsed = _annotationsFor(annRows);
  //   return CaptureItem(
  //     id: row.id,
  //     filePath: row.filePath,
  //     title: row.title,
  //     createdAt: row.createdAt,
  //     width: row.width,
  //     height: row.height,
  //     annotations: parsed.annotations,
  //     annotationsNeedConversion: parsed.needsConversion,
  //     mediaType: CaptureMediaType.fromString(row.mediaType),
  //     durationMs: row.durationMs,
  //     hasAudio: row.hasAudio,
  //     thumbnailPath: row.thumbnailPath,
  //   );
  // }
  // Gene - Dec, 26, 2026: hydrate tags, favorite flag, and cached OCR text from v9 rows
  // static CaptureItem _captureItemFromRow(
  //   Capture row,
  //   Map<String, List<DbAnnotation>> annsByCaptureId,
  // ) {
  //   final annRows = annsByCaptureId[row.id] ?? const <DbAnnotation>[];
  //   final parsed = _annotationsFor(annRows);
  //   return CaptureItem(
  //     id: row.id,
  //     filePath: row.filePath,
  //     title: row.title,
  //     createdAt: row.createdAt,
  //     width: row.width,
  //     height: row.height,
  //     annotations: parsed.annotations,
  //     annotationsNeedConversion: parsed.needsConversion,
  //     mediaType: CaptureMediaType.fromString(row.mediaType),
  //     durationMs: row.durationMs,
  //     hasAudio: row.hasAudio,
  //     thumbnailPath: row.thumbnailPath,
  //     framing: CanvasFraming.tryFromJsonString(row.framingJson),
  //   );
  // }
  static CaptureItem _captureItemFromRow(
    Capture row,
    Map<String, List<DbAnnotation>> annsByCaptureId,
  ) {
    final annRows = annsByCaptureId[row.id] ?? const <DbAnnotation>[];
    final parsed = _annotationsFor(annRows);
    return CaptureItem(
      id: row.id,
      filePath: row.filePath,
      title: row.title,
      createdAt: row.createdAt,
      width: row.width,
      height: row.height,
      annotations: parsed.annotations,
      annotationsNeedConversion: parsed.needsConversion,
      mediaType: CaptureMediaType.fromString(row.mediaType),
      durationMs: row.durationMs,
      hasAudio: row.hasAudio,
      thumbnailPath: row.thumbnailPath,
      framing: CanvasFraming.tryFromJsonString(row.framingJson),
      tags: CaptureTags.parse(row.tags),
      isFavorite: row.isFavorite,
      ocrText: row.ocrText,
    );
  }

  /// Annotations for one capture, paired with whether any of them still hold
  /// pre-v4 viewport coordinates and need converting.
  static ({List<Annotation> annotations, bool needsConversion}) _annotationsFor(
    List<DbAnnotation> rows,
  ) {
    final converted = rows.map(convertAnnotationFromDb).toList();
    return (
      annotations: converted.map((r) => r.annotation).toList(),
      needsConversion: converted.any((r) => r.space == CoordSpace.viewport),
    );
  }

  /// Whether [item]'s annotation rows may be rewritten right now.
  ///
  /// This is the coordinate-space invariant, enforced at the only place every
  /// annotation write passes through rather than at each call site.
  ///
  /// [_convertAnnotationToCompanion] unconditionally stamps
  /// `coordSpace = imagePixels` on every row it writes. That stamp is the sole
  /// discriminator telling a pre-v4 row (still holding viewport coordinates)
  /// from a converted one. A capture whose [CaptureItem.annotationsNeedConversion]
  /// is true is still carrying viewport numbers, so writing it would stamp
  /// `imagePixels` over data that is not in image pixels — destroying the only
  /// evidence that a conversion is still owed. On the next launch the rows read
  /// back as already-converted and are never fixed: markup renders, exports and
  /// flattens at the wrong scale permanently.
  ///
  /// Refusing costs nothing. An unconverted capture's rows are already correct
  /// on disk, and every path that could have modified them is itself gated on
  /// the same flag, so there is never an unsaved edit to lose. The conversion
  /// (`_convertActiveCaptureAnnotations` in main_screen) clears the flag before
  /// it persists, so the rewrite that *does* need to happen is not blocked.
  static bool canPersistAnnotations(CaptureItem item) =>
      !item.annotationsNeedConversion;

  /// Save single capture item (and its annotations) to Drift SQLite DB.
  ///
  /// Every annotation write in the app funnels through here — the singular
  /// `saveCaptureItem` path and the plural `saveHistory` /
  /// [saveAllCapturesToDb] path alike — so this is where the coordinate-space
  /// guard lives. Placing it here rather than at the call sites means no
  /// present or future caller can bypass it.
  // Gene - Oct, 27, 2026: Updated saveCaptureToDb to persist video recording metadata (mediaType, durationMs, hasAudio, thumbnailPath).
  // Old implementation:
  // static Future<void> saveCaptureToDb(CaptureItem item) async {
  //   await db.insertOrUpdateCapture(
  //     CapturesCompanion(
  //       id: Value(item.id),
  //       filePath: Value(item.filePath),
  //       title: Value(item.title),
  //       createdAt: Value(item.createdAt),
  //       width: Value(item.width),
  //       height: Value(item.height),
  //     ),
  //   );
  // }
  static Future<void> saveCaptureToDb(CaptureItem item) async {
    // Gene - Nov, 13, 2026: Snapshot annotations synchronously before awaiting DB writes so concurrent canvas edits cannot mutate the list during iteration.
    final annotationsSnapshot = List<Annotation>.of(item.annotations);
    // Gene - Dec, 26, 2026: persist framingJson on capture save
    // await db.insertOrUpdateCapture(
    //   CapturesCompanion(
    //     id: Value(item.id),
    //     filePath: Value(item.filePath),
    //     title: Value(item.title),
    //     createdAt: Value(item.createdAt),
    //     width: Value(item.width),
    //     height: Value(item.height),
    //     mediaType: Value(item.mediaType.name),
    //     durationMs: Value(item.durationMs),
    //     hasAudio: Value(item.hasAudio),
    //     thumbnailPath: Value(item.thumbnailPath),
    //   ),
    // );
    // Gene - Dec, 26, 2026: persist tags, isFavorite, and ocrText alongside capture fields
    // await db.insertOrUpdateCapture(
    //   CapturesCompanion(
    //     id: Value(item.id),
    //     filePath: Value(item.filePath),
    //     title: Value(item.title),
    //     createdAt: Value(item.createdAt),
    //     width: Value(item.width),
    //     height: Value(item.height),
    //     mediaType: Value(item.mediaType.name),
    //     durationMs: Value(item.durationMs),
    //     hasAudio: Value(item.hasAudio),
    //     thumbnailPath: Value(item.thumbnailPath),
    //     framingJson: Value(item.framing?.toJsonString()),
    //   ),
    // );
    await db.insertOrUpdateCapture(
      CapturesCompanion(
        id: Value(item.id),
        filePath: Value(item.filePath),
        title: Value(item.title),
        createdAt: Value(item.createdAt),
        width: Value(item.width),
        height: Value(item.height),
        tags: Value(CaptureTags.serialize(item.tags)),
        mediaType: Value(item.mediaType.name),
        durationMs: Value(item.durationMs),
        hasAudio: Value(item.hasAudio),
        thumbnailPath: Value(item.thumbnailPath),
        framingJson: Value(item.framing?.toJsonString()),
        isFavorite: Value(item.isFavorite),
        ocrText: Value(item.ocrText),
      ),
    );

    // The capture row above is coordinate-space-free metadata (path, title,
    // recovered pixel dimensions) and is always safe to refresh — recovered
    // dimensions in particular are what a later conversion needs. Only the
    // annotation rows carry the stamp, so only they are withheld.
    if (!canPersistAnnotations(item)) return;

    // The list order *is* the layer order, so persist the index alongside.
    // final companions = [
    //   for (var i = 0; i < item.annotations.length; i++)
    //     _convertAnnotationToCompanion(item.id, item.annotations[i], i),
    // ];
    final companions = [
      for (var i = 0; i < annotationsSnapshot.length; i++)
        _convertAnnotationToCompanion(item.id, annotationsSnapshot[i], i),
    ];
    await db.saveAnnotationsForCapture(item.id, companions);
  }

  /// Save list of captures to Drift SQLite DB.
  ///
  /// This is the path that rewrites the *whole* library, and only the active
  /// capture is ever converted — so on a real upgrade nearly every item here
  /// still needs conversion. Each one is filtered individually by
  /// [saveCaptureToDb]'s guard; nothing extra is needed at this level, but the
  /// per-item filtering is the load-bearing part of this call, not an
  /// incidental detail.
  // Gene - Nov, 13, 2026: Snapshot items synchronously before awaiting to prevent ConcurrentModificationError when _captures mutates mid-save, and skip any capture deleted while the bulk save is in flight.
  // static Future<void> saveAllCapturesToDb(List<CaptureItem> items) async {
  //   for (final item in items) {
  //     await saveCaptureToDb(item);
  //   }
  // }
  static Future<void> saveAllCapturesToDb(List<CaptureItem> items) async {
    final snapshot = List<CaptureItem>.of(items);
    _activeBulkSaves++;
    try {
      for (final item in snapshot) {
        if (_deletedDuringBulkSave.contains(item.id)) continue;
        await saveCaptureToDb(item);
      }
    } finally {
      _activeBulkSaves--;
      if (_activeBulkSaves == 0) {
        _deletedDuringBulkSave.clear();
      }
    }
  }

  /// Delete capture from Drift SQLite DB
  // Gene - Nov, 13, 2026: Record tombstones during active bulk saves so an in-flight saveAllCapturesToDb cannot re-insert a deleted capture.
  // static Future<void> deleteCaptureFromDb(String id) async {
  //   await db.deleteCaptureItem(id);
  // }
  static Future<void> deleteCaptureFromDb(String id) async {
    if (_activeBulkSaves > 0) {
      _deletedDuringBulkSave.add(id);
    }
    await db.deleteCaptureItem(id);
  }

  // Gene - Dec, 26, 2026: smart search, metadata updates, tag aggregation, and OCR index helpers
  static final RegExp _searchTokenPattern = RegExp(
    r'[\p{L}\p{N}_]+',
    unicode: true,
  );
  static final RegExp _whitespaceRun = RegExp(r'\s+');

  static String buildFtsMatchQuery(String raw) {
    final tokens = [
      for (final match in _searchTokenPattern.allMatches(raw))
        '"${match.group(0)!}"*',
    ];
    return tokens.join(' ');
  }

  // Gene - Dec, 26, 2026: fold common Latin diacritics 1-to-1 and clamp maxLength <= 0 in extractOcrSnippet
  static String _foldLatinDiacriticsLower(String input) {
    final out = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      final code = input.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        out.writeCharCode(code + 32);
        continue;
      }
      if (code >= 97 && code <= 122) {
        out.write(ch);
        continue;
      }
      switch (ch) {
        case 'à':
        case 'á':
        case 'â':
        case 'ã':
        case 'ä':
        case 'å':
        case 'ā':
        case 'ă':
        case 'ą':
        case 'À':
        case 'Á':
        case 'Â':
        case 'Ã':
        case 'Ä':
        case 'Å':
        case 'Ā':
        case 'Ă':
        case 'Ą':
          out.write('a');
        case 'ç':
        case 'ć':
        case 'ĉ':
        case 'ċ':
        case 'č':
        case 'Ç':
        case 'Ć':
        case 'Ĉ':
        case 'Ċ':
        case 'Č':
          out.write('c');
        case 'ď':
        case 'đ':
        case 'Ď':
        case 'Đ':
          out.write('d');
        case 'è':
        case 'é':
        case 'ê':
        case 'ë':
        case 'ē':
        case 'ĕ':
        case 'ė':
        case 'ę':
        case 'ě':
        case 'È':
        case 'É':
        case 'Ê':
        case 'Ë':
        case 'Ē':
        case 'Ĕ':
        case 'Ė':
        case 'Ę':
        case 'Ě':
          out.write('e');
        case 'ĝ':
        case 'ğ':
        case 'ġ':
        case 'ģ':
        case 'Ĝ':
        case 'Ğ':
        case 'Ġ':
        case 'Ģ':
          out.write('g');
        case 'ĥ':
        case 'ħ':
        case 'Ĥ':
        case 'Ħ':
          out.write('h');
        case 'ì':
        case 'í':
        case 'î':
        case 'ï':
        case 'ĩ':
        case 'ī':
        case 'ĭ':
        case 'į':
        case 'ı':
        case 'Ì':
        case 'Í':
        case 'Î':
        case 'Ï':
        case 'Ĩ':
        case 'Ī':
        case 'Ĭ':
        case 'Į':
        case 'İ':
          out.write('i');
        case 'ĵ':
        case 'Ĵ':
          out.write('j');
        case 'ķ':
        case 'Ķ':
          out.write('k');
        case 'ĺ':
        case 'ļ':
        case 'ľ':
        case 'ŀ':
        case 'ł':
        case 'Ĺ':
        case 'Ļ':
        case 'Ľ':
        case 'Ŀ':
        case 'Ł':
          out.write('l');
        case 'ñ':
        case 'ń':
        case 'ņ':
        case 'ň':
        case 'Ñ':
        case 'Ń':
        case 'Ņ':
        case 'Ň':
          out.write('n');
        case 'ò':
        case 'ó':
        case 'ô':
        case 'õ':
        case 'ö':
        case 'ø':
        case 'ō':
        case 'ŏ':
        case 'ő':
        case 'Ò':
        case 'Ó':
        case 'Ô':
        case 'Õ':
        case 'Ö':
        case 'Ø':
        case 'Ō':
        case 'Ŏ':
        case 'Ő':
          out.write('o');
        case 'ŕ':
        case 'ŗ':
        case 'ř':
        case 'Ŕ':
        case 'Ŗ':
        case 'Ř':
          out.write('r');
        case 'ś':
        case 'ŝ':
        case 'ş':
        case 'š':
        case 'Ś':
        case 'Ŝ':
        case 'Ş':
        case 'Š':
          out.write('s');
        case 'ţ':
        case 'ť':
        case 'ŧ':
        case 'Ţ':
        case 'Ť':
        case 'Ŧ':
          out.write('t');
        case 'ù':
        case 'ú':
        case 'û':
        case 'ü':
        case 'ũ':
        case 'ū':
        case 'ŭ':
        case 'ů':
        case 'ű':
        case 'ų':
        case 'Ù':
        case 'Ú':
        case 'Û':
        case 'Ü':
        case 'Ũ':
        case 'Ū':
        case 'Ŭ':
        case 'Ů':
        case 'Ű':
        case 'Ų':
          out.write('u');
        case 'ŵ':
        case 'Ŵ':
          out.write('w');
        case 'ý':
        case 'ÿ':
        case 'ŷ':
        case 'Ý':
        case 'Ÿ':
        case 'Ŷ':
          out.write('y');
        case 'ź':
        case 'ż':
        case 'ž':
        case 'Ź':
        case 'Ż':
        case 'Ž':
          out.write('z');
        default:
          final lower = ch.toLowerCase();
          out.write(lower.length == 1 ? lower : ch);
      }
    }
    return out.toString();
  }

  static String? extractOcrSnippet(
    String? ocrText,
    String rawQuery, {
    int maxLength = 96,
  }) {
    if (maxLength <= 0) return '';
    if (ocrText == null) return null;
    final trimmedQuery = rawQuery.trim();
    if (trimmedQuery.isEmpty) return null;

    final normalizedText = ocrText.replaceAll(_whitespaceRun, ' ').trim();
    if (normalizedText.isEmpty) return null;

    // Old implementation:
    // final lowerText = normalizedText.toLowerCase();
    // final tokens = [
    //   for (final match in _searchTokenPattern.allMatches(trimmedQuery))
    //     match.group(0)!.toLowerCase(),
    // ];
    // final terms = tokens.isNotEmpty ? tokens : [trimmedQuery.toLowerCase()];
    final lowerText = _foldLatinDiacriticsLower(normalizedText);
    final tokens = [
      for (final match in _searchTokenPattern.allMatches(trimmedQuery))
        _foldLatinDiacriticsLower(match.group(0)!),
    ];
    final terms = tokens.isNotEmpty
        ? tokens
        : [_foldLatinDiacriticsLower(trimmedQuery)];

    var matchIndex = -1;
    var matchLength = 0;
    for (final term in terms) {
      final idx = lowerText.indexOf(term);
      if (idx != -1 && (matchIndex == -1 || idx < matchIndex)) {
        matchIndex = idx;
        matchLength = term.length;
      }
    }
    if (matchIndex == -1) return null;

    if (normalizedText.length <= maxLength) {
      return normalizedText;
    }
    if (maxLength <= 6) {
      final end = (matchIndex + maxLength).clamp(0, normalizedText.length);
      return normalizedText.substring(matchIndex, end);
    }

    final center = matchIndex + (matchLength ~/ 2);
    final halfWindow = maxLength ~/ 2;
    if (center <= halfWindow) {
      return '${normalizedText.substring(0, maxLength - 3)}...';
    }
    if (center + (maxLength - halfWindow) >= normalizedText.length) {
      final start = normalizedText.length - (maxLength - 3);
      return '...${normalizedText.substring(start)}';
    }

    final innerBudget = maxLength - 6;
    final start = center - (innerBudget ~/ 2);
    final end = start + innerBudget;
    if (start <= 0) {
      return '${normalizedText.substring(0, maxLength - 3)}...';
    }
    if (end >= normalizedText.length) {
      return '...${normalizedText.substring(normalizedText.length - (maxLength - 3))}';
    }
    return '...${normalizedText.substring(start, end)}...';
  }

  static Future<({List<CaptureSearchHit> hits, bool hasMore})> searchCaptures({
    String query = '',
    bool favoritesOnly = false,
    String? tag,
    String? mediaType,
    DateTime? before,
    int limit = 60,
    int offset = 0,
  }) async {
    final trimmedQuery = query.trim();
    final safeLimit = limit < 1 ? 1 : limit;
    final ftsMatchQuery = buildFtsMatchQuery(trimmedQuery);
    final rows = await db.searchCaptureRows(
      ftsMatchQuery: ftsMatchQuery,
      likeQuery: trimmedQuery,
      favoritesOnly: favoritesOnly,
      tag: tag,
      mediaType: mediaType,
      before: before,
      limit: safeLimit,
      offset: offset,
    );

    final hasMore = rows.length > safeLimit;
    final pageRows = hasMore ? rows.sublist(0, safeLimit) : rows;
    final items = await _loadCaptureItemsForRows(pageRows);
    final hits = [
      for (final item in items)
        CaptureSearchHit(
          item: item,
          ocrSnippet: extractOcrSnippet(item.ocrText, trimmedQuery),
        ),
    ];
    return (hits: hits, hasMore: hasMore);
  }

  static Future<void> updateCaptureMetadata({
    required String id,
    bool? isFavorite,
    List<String>? tags,
  }) async {
    await db.updateCaptureMetadataRow(
      id: id,
      isFavorite: isFavorite,
      tags: tags != null ? CaptureTags.serialize(tags) : null,
      updateTags: tags != null,
    );
  }

  static Future<void> updateCaptureOcrText(String id, String? ocrText) =>
      db.updateCaptureOcrTextRow(id, ocrText);

  static Future<void> batchUpdateCaptureMetadata({
    required List<String> ids,
    bool? isFavorite,
    List<String> addTags = const [],
    List<String> removeTags = const [],
  }) async {
    if (ids.isEmpty) return;
    final normalizedAdd = CaptureTags.normalizeAll(addTags);
    final normalizedRemove = CaptureTags.normalizeAll(removeTags).toSet();
    final hasTagChanges =
        normalizedAdd.isNotEmpty || normalizedRemove.isNotEmpty;
    if (isFavorite == null && !hasTagChanges) return;

    await db.transaction(() async {
      for (final id in ids) {
        if (!hasTagChanges) {
          await db.updateCaptureMetadataRow(
            id: id,
            isFavorite: isFavorite,
            updateTags: false,
          );
          continue;
        }
        final row = await db.getCaptureById(id);
        if (row == null) continue;
        final nextTags = [
          for (final existing in CaptureTags.parse(row.tags))
            if (!normalizedRemove.contains(existing)) existing,
        ];
        for (final tagToAdd in normalizedAdd) {
          if (!nextTags.contains(tagToAdd)) {
            nextTags.add(tagToAdd);
          }
        }
        await db.updateCaptureMetadataRow(
          id: id,
          isFavorite: isFavorite,
          tags: CaptureTags.serialize(nextTags),
          updateTags: true,
        );
      }
    });
  }

  static Future<List<({String tag, int count})>>
  listDistinctTagsWithCounts() async {
    final rawTags = await db.getAllRawTagStrings();
    final counts = <String, int>{};
    for (final raw in rawTags) {
      for (final tag in CaptureTags.parse(raw)) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    final result = [
      for (final entry in counts.entries) (tag: entry.key, count: entry.value),
    ];
    result.sort((a, b) {
      final countDiff = b.count.compareTo(a.count);
      if (countDiff != 0) return countDiff;
      return a.tag.compareTo(b.tag);
    });
    return result;
  }

  static Future<List<CaptureItem>> getUnindexedImageCaptures({
    int limit = 200,
  }) async {
    final rows = await db.getUnindexedImageCaptureRows(limit: limit);
    return _loadCaptureItemsForRows(rows);
  }

  static Future<int> countUnindexedImageCaptures() =>
      db.countUnindexedImageCaptureRows();

  /// Load custom shortcuts from Drift SQLite DB
  static Future<Map<AppShortcutAction, CustomShortcut>>
  loadShortcutsFromDb() async {
    final rows = await db.getAllShortcuts();
    final map = <AppShortcutAction, CustomShortcut>{};

    for (final row in rows) {
      final action = AppShortcutAction.values.firstWhere(
        (a) => a.name == row.action,
        orElse: () => AppShortcutAction.interactiveSnip,
      );
      map[action] = CustomShortcut(
        action: action,
        keyId: row.keyId,
        keyLabel: row.keyLabel,
        meta: row.meta,
        ctrl: row.ctrl,
        shift: row.shift,
        alt: row.alt,
      );
    }
    return map;
  }

  /// Save shortcuts to Drift SQLite DB
  static Future<void> saveShortcutsToDb(
    Map<AppShortcutAction, CustomShortcut> shortcuts,
  ) async {
    final companions = shortcuts.values
        .map(
          (s) => ShortcutsCompanion(
            action: Value(s.action.name),
            keyId: Value(s.keyId),
            keyLabel: Value(s.keyLabel),
            meta: Value(s.meta),
            ctrl: Value(s.ctrl),
            shift: Value(s.shift),
            alt: Value(s.alt),
          ),
        )
        .toList();
    await db.saveAllShortcuts(companions);
  }

  // Gene - Nov, 09, 2026: Guarded setSetting and getSetting with try/catch so fire-and-forget preference reads/writes never throw unhandled async exceptions.
  // Old implementation:
  // /// Save app setting to Drift SQLite DB
  // static Future<void> setSetting(String key, String value) async {
  //   await db.setSetting(key, value);
  // }
  //
  // /// Get app setting from Drift SQLite DB
  // static Future<String?> getSetting(String key) async {
  //   return await db.getSetting(key);
  // }
  /// Save app setting to Drift SQLite DB
  static Future<void> setSetting(String key, String value) async {
    try {
      await db.setSetting(key, value);
    } catch (e) {
      debugPrint('SnipSnap DB setSetting($key) error: $e');
    }
  }

  /// Get app setting from Drift SQLite DB
  static Future<String?> getSetting(String key) async {
    try {
      return await db.getSetting(key);
    } catch (e) {
      debugPrint('SnipSnap DB getSetting($key) error: $e');
      return null;
    }
  }

  /// Tool names written by older builds, before the separate rectangle and
  /// oval tools were merged into the multi-shape [CanvasTool.shape].
  static const Map<String, ShapeKind> _legacyShapeTools = {
    'rectangle': ShapeKind.rectangle,
    'oval': ShapeKind.ellipse,
  };

  // Annotation conversion helpers
  /// An annotation as stored, together with the coordinate space its numbers
  /// are in. Callers must convert [CoordSpace.viewport] rows before use.
  static ({Annotation annotation, CoordSpace space}) convertAnnotationFromDb(
    DbAnnotation a,
  ) {
    final legacyShape = _legacyShapeTools[a.tool];
    final tool = legacyShape != null
        ? CanvasTool.shape
        : CanvasTool.values.firstWhere(
            (t) => t.name == a.tool,
            orElse: () => CanvasTool.pen,
          );

    List<Offset> points = [];
    if (a.pointsJson != null && a.pointsJson!.isNotEmpty) {
      try {
        final list = jsonDecode(a.pointsJson!) as List<dynamic>;
        points = list
            .map(
              (p) => Offset(
                (p['x'] as num).toDouble(),
                (p['y'] as num).toDouble(),
              ),
            )
            .toList();
      } catch (e) {
        debugPrint('SnipSnap DB error: $e');
      }
    }

    var annotation = Annotation(
      id: a.id,
      tool: tool,
      color: Color(a.color),
      strokeWidth: a.strokeWidth,
      fontSize: a.fontSize,
      fill: a.isFilled,
      text: a.textContent,
      stepNumber: a.stepNumber != 0 ? a.stepNumber : null,
      points: points,
      startPoint: a.startX != null && a.startY != null
          ? Offset(a.startX!, a.startY!)
          : null,
      endPoint: a.endX != null && a.endY != null
          ? Offset(a.endX!, a.endY!)
          : null,
      opacity: a.opacity ?? 1.0,
      patchBytes: a.patchBytes,
    );

    // v3+ rows carry every extra property in one blob.
    if (a.propsJson != null && a.propsJson!.isNotEmpty) {
      try {
        annotation = annotation.withPropsJson(
          jsonDecode(a.propsJson!) as Map<String, dynamic>,
        );
      } catch (e) {
        debugPrint('SnipSnap DB error: $e');
      }
    } else if (a.rectJson != null && a.rectJson!.isNotEmpty) {
      // Legacy (schema <= 2) layout: rect, background colour and rotation were
      // packed into rectJson.
      try {
        final map = jsonDecode(a.rectJson!) as Map<String, dynamic>;
        annotation = annotation.copyWith(
          rect: map.containsKey('l')
              ? Rect.fromLTRB(
                  (map['l'] as num).toDouble(),
                  (map['t'] as num).toDouble(),
                  (map['r'] as num).toDouble(),
                  (map['b'] as num).toDouble(),
                )
              : null,
          backgroundColor: map.containsKey('bgColor')
              ? Color(map['bgColor'] as int)
              : null,
          rotation: (map['rot'] as num?)?.toDouble(),
        );
      } catch (e) {
        debugPrint('SnipSnap DB error: $e');
      }
    }

    // Applied last: the old tool name is the authoritative record of which
    // shape the user drew, and must win over any default in propsJson.
    if (legacyShape != null) {
      annotation = annotation.copyWith(shapeKind: legacyShape);
    }

    return (annotation: annotation, space: coordSpaceByName(a.coordSpace));
  }

  static AnnotationsCompanion _convertAnnotationToCompanion(
    String captureId,
    Annotation a,
    int zIndex,
  ) {
    return AnnotationsCompanion(
      id: Value(a.id),
      captureId: Value(captureId),
      tool: Value(a.tool.name),
      color: Value(a.color.toARGB32()),
      strokeWidth: Value(a.strokeWidth),
      fontSize: Value(a.fontSize),
      isFilled: Value(a.fill),
      textContent: Value(a.text),
      stepNumber: Value(a.stepNumber ?? 0),
      pointsJson: Value(
        a.points.isEmpty
            ? null
            : jsonEncode(a.points.map((p) => {'x': p.dx, 'y': p.dy}).toList()),
      ),
      propsJson: Value(jsonEncode(a.toPropsJson())),
      createdAt: Value(DateTime.now()),
      startX: Value(a.startPoint?.dx),
      startY: Value(a.startPoint?.dy),
      endX: Value(a.endPoint?.dx),
      endY: Value(a.endPoint?.dy),
      opacity: Value(a.opacity),
      zIndex: Value(zIndex),
      coordSpace: Value(CoordSpace.imagePixels.name),
      patchBytes: Value(a.patchBytes),
    );
  }
}
