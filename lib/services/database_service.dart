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
import '../utils/constants.dart';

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
    await db.insertOrUpdateCapture(
      CapturesCompanion(
        id: Value(item.id),
        filePath: Value(item.filePath),
        title: Value(item.title),
        createdAt: Value(item.createdAt),
        width: Value(item.width),
        height: Value(item.height),
        mediaType: Value(item.mediaType.name),
        durationMs: Value(item.durationMs),
        hasAudio: Value(item.hasAudio),
        thumbnailPath: Value(item.thumbnailPath),
        framingJson: Value(item.framing?.toJsonString()),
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
