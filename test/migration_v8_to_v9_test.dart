// Gene - Dec, 26, 2026: tests for v9 schema migration, FTS5 search, LIKE fallback, and metadata APIs

import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/utils/constants.dart';

const _v8Captures = '''
CREATE TABLE captures (
  id TEXT NOT NULL,
  file_path TEXT NOT NULL,
  title TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  width INTEGER NOT NULL DEFAULT 0,
  height INTEGER NOT NULL DEFAULT 0,
  tags TEXT NULL,
  media_type TEXT NOT NULL DEFAULT 'image',
  duration_ms INTEGER NOT NULL DEFAULT 0,
  has_audio INTEGER NOT NULL DEFAULT 0 CHECK ("has_audio" IN (0, 1)),
  thumbnail_path TEXT NULL,
  framing_json TEXT NULL,
  PRIMARY KEY (id)
);
''';

const _v8Annotations = '''
CREATE TABLE annotations (
  id TEXT NOT NULL,
  capture_id TEXT NOT NULL,
  tool TEXT NOT NULL,
  color INTEGER NOT NULL,
  stroke_width REAL NOT NULL,
  font_size REAL NOT NULL,
  is_filled INTEGER NOT NULL DEFAULT 0 CHECK ("is_filled" IN (0, 1)),
  text_content TEXT NULL,
  points_json TEXT NULL,
  rect_json TEXT NULL,
  step_number INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  start_x REAL NULL,
  start_y REAL NULL,
  end_x REAL NULL,
  end_y REAL NULL,
  opacity REAL NULL,
  props_json TEXT NULL,
  z_index INTEGER NOT NULL DEFAULT 0,
  coord_space TEXT NOT NULL DEFAULT 'viewport',
  patch_bytes BLOB NULL,
  PRIMARY KEY (id)
);
''';

const _v8Shortcuts = '''
CREATE TABLE shortcuts (
  action TEXT NOT NULL,
  key_id INTEGER NOT NULL,
  key_label TEXT NOT NULL,
  meta INTEGER NOT NULL DEFAULT 0 CHECK ("meta" IN (0, 1)),
  ctrl INTEGER NOT NULL DEFAULT 0 CHECK ("ctrl" IN (0, 1)),
  shift INTEGER NOT NULL DEFAULT 0 CHECK ("shift" IN (0, 1)),
  alt INTEGER NOT NULL DEFAULT 0 CHECK ("alt" IN (0, 1)),
  PRIMARY KEY (action)
);
''';

const _v8AppSettings = '''
CREATE TABLE app_settings (
  key TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY (key)
);
''';

const _v8Indexes = <String>[
  'CREATE INDEX idx_captures_created_at ON captures (created_at DESC);',
  'CREATE INDEX idx_annotations_capture_id_order '
      'ON annotations (capture_id, z_index, created_at);',
];

Future<Set<String>> _columnNames(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA table_info("$table");').get();
  return rows.map((row) => row.read<String>('name')).toSet();
}

Future<Set<String>> _indexNames(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA index_list("$table");').get();
  return rows.map((row) => row.read<String>('name')).toSet();
}

Future<bool> _tableExists(AppDatabase db, String name) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = '$name';",
      )
      .get();
  return rows.isNotEmpty;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'fresh database has schemaVersion 9, new columns, index, and FTS5 table',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      expect(db.schemaVersion, 9);
      final columns = await _columnNames(db, 'captures');
      expect(columns, containsAll(['is_favorite', 'ocr_text', 'tags']));
      expect(
        await _indexNames(db, 'captures'),
        contains('idx_captures_favorite_created'),
      );
      expect(db.isFtsAvailable, isTrue);
      expect(await _tableExists(db, 'captures_fts'), isTrue);
    },
  );

  test(
    'v8 to v9 migration adds columns/indexes and backfills captures_fts',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(_v8Captures);
            raw.execute(_v8Annotations);
            raw.execute(_v8Shortcuts);
            raw.execute(_v8AppSettings);
            for (final idx in _v8Indexes) {
              raw.execute(idx);
            }
            raw.execute('''
INSERT INTO captures (id, file_path, title, created_at, width, height, tags)
VALUES ('c1', '/tmp/c1.png', 'Invoice October', 1700000000, 1280, 720, 'finance,receipt');
''');
            raw.execute('''
INSERT INTO annotations (id, capture_id, tool, color, stroke_width, font_size, created_at, z_index)
VALUES ('a1', 'c1', 'arrow', 4294901760, 4.0, 18.0, 1700000001, 0);
''');
            raw.execute('PRAGMA user_version = 8;');
          },
        ),
      );
      addTearDown(db.close);
      DatabaseService.db = db;

      expect(
        await _columnNames(db, 'captures'),
        containsAll(['is_favorite', 'ocr_text']),
      );
      expect(
        await _indexNames(db, 'captures'),
        contains('idx_captures_favorite_created'),
      );
      expect(db.isFtsAvailable, isTrue);

      final item = await DatabaseService.loadCaptureByIdFromDb('c1');
      expect(item, isNotNull);
      expect(item!.isFavorite, isFalse);
      expect(item.ocrText, isNull);
      expect(item.tags, ['finance', 'receipt']);
      expect(item.annotations.length, 1);

      final titleSearch = await DatabaseService.searchCaptures(
        query: 'invoice',
      );
      expect(titleSearch.hits.map((h) => h.item.id), ['c1']);

      final tagSearch = await DatabaseService.searchCaptures(query: 'receipt');
      expect(tagSearch.hits.map((h) => h.item.id), ['c1']);
    },
  );

  test(
    'v8 to v9 migration is idempotent when columns and FTS table already exist',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute('''
CREATE TABLE captures (
  id TEXT NOT NULL,
  file_path TEXT NOT NULL,
  title TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  width INTEGER NOT NULL DEFAULT 0,
  height INTEGER NOT NULL DEFAULT 0,
  tags TEXT NULL,
  media_type TEXT NOT NULL DEFAULT 'image',
  duration_ms INTEGER NOT NULL DEFAULT 0,
  has_audio INTEGER NOT NULL DEFAULT 0 CHECK ("has_audio" IN (0, 1)),
  thumbnail_path TEXT NULL,
  framing_json TEXT NULL,
  is_favorite INTEGER NOT NULL DEFAULT 0 CHECK ("is_favorite" IN (0, 1)),
  ocr_text TEXT NULL,
  PRIMARY KEY (id)
);
''');
            raw.execute(_v8Annotations);
            raw.execute(_v8Shortcuts);
            raw.execute(_v8AppSettings);
            for (final idx in _v8Indexes) {
              raw.execute(idx);
            }
            raw.execute(
              'CREATE INDEX idx_captures_favorite_created '
              'ON captures (is_favorite, created_at DESC);',
            );
            raw.execute('''
INSERT INTO captures (id, file_path, title, created_at, width, height, is_favorite, ocr_text)
VALUES ('c_pre', '/tmp/c_pre.png', 'Preexisting', 1700000000, 800, 600, 1, 'Hello OCR');
''');
            raw.execute('PRAGMA user_version = 8;');
          },
        ),
      );
      addTearDown(db.close);
      DatabaseService.db = db;

      final loaded = await DatabaseService.loadCaptureByIdFromDb('c_pre');
      expect(loaded, isNotNull);
      expect(loaded!.isFavorite, isTrue);
      expect(loaded.ocrText, 'Hello OCR');

      final hits = await DatabaseService.searchCaptures(query: 'hello');
      expect(hits.hits.map((h) => h.item.id), ['c_pre']);
    },
  );

  test(
    'saveCaptureToDb, metadata updates, OCR updates, and delete keep FTS synced without clobbering annotations',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      DatabaseService.db = db;

      final patch = Uint8List.fromList([1, 2, 3, 4]);
      final item = CaptureItem(
        id: 'cap1',
        filePath: '/tmp/cap1.png',
        title: 'Checkout Flow',
        createdAt: DateTime(2026, 12, 26, 10, 0),
        width: 1200,
        height: 800,
        tags: ['ui', 'bug'],
        isFavorite: false,
        ocrText: 'Subtotal 42.50',
        annotations: [
          Annotation(
            id: 'ann1',
            tool: CanvasTool.imagePatch,
            color: const Color(0xFFFF0000),
            patchBytes: patch,
          ),
        ],
      );

      await DatabaseService.saveCaptureToDb(item);

      final search = await DatabaseService.searchCaptures(query: 'subtotal');
      expect(search.hits.map((h) => h.item.id), ['cap1']);
      expect(search.hits.single.ocrSnippet, 'Subtotal 42.50');

      await DatabaseService.updateCaptureMetadata(
        id: 'cap1',
        isFavorite: true,
        tags: ['ui', 'billing'],
      );
      await DatabaseService.updateCaptureOcrText(
        'cap1',
        'Payment confirmed for order 9981',
      );

      final updated = await DatabaseService.loadCaptureByIdFromDb('cap1');
      expect(updated, isNotNull);
      expect(updated!.isFavorite, isTrue);
      expect(updated.tags, ['ui', 'billing']);
      expect(updated.ocrText, 'Payment confirmed for order 9981');
      expect(updated.annotations.length, 1);
      expect(updated.annotations.single.patchBytes, patch);

      // Old OCR text should no longer match after update.
      expect(
        (await DatabaseService.searchCaptures(query: 'subtotal')).hits,
        isEmpty,
      );
      expect(
        (await DatabaseService.searchCaptures(
          query: '9981',
        )).hits.map((h) => h.item.id),
        ['cap1'],
      );
      expect(
        (await DatabaseService.searchCaptures(
          query: 'billing',
        )).hits.map((h) => h.item.id),
        ['cap1'],
      );

      await DatabaseService.deleteCaptureFromDb('cap1');
      expect(
        (await DatabaseService.searchCaptures(query: '9981')).hits,
        isEmpty,
      );
    },
  );

  test(
    'searchCaptures supports FTS5 prefix/diacritics, LIKE fallback, filters, and pagination',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      DatabaseService.db = db;

      await DatabaseService.saveAllCapturesToDb([
        CaptureItem(
          id: 'c1',
          filePath: '/tmp/c1.png',
          title: 'Résumé Draft',
          createdAt: DateTime(2026, 12, 26, 12, 0),
          tags: ['bug', 'docs'],
          isFavorite: true,
          ocrText: 'Total revenue was 100% higher in Q4_final report.',
        ),
        CaptureItem(
          id: 'c2',
          filePath: '/tmp/c2.png',
          title: 'Debug Console',
          createdAt: DateTime(2026, 12, 26, 11, 0),
          tags: ['debug'],
          isFavorite: false,
          ocrText: 'Stack trace line 42',
        ),
        CaptureItem(
          id: 'c3',
          filePath: '/tmp/c3.mp4',
          title: 'Recording Bug Repro',
          createdAt: DateTime(2026, 12, 26, 10, 0),
          mediaType: CaptureMediaType.video,
          tags: ['bug'],
          isFavorite: true,
        ),
      ]);

      // Diacritic removal & prefix match via FTS5.
      final resumeHits = await DatabaseService.searchCaptures(query: 'resum');
      expect(resumeHits.hits.map((h) => h.item.id), ['c1']);

      // Exact comma-bounded tag filter: 'bug' must NOT match 'debug'.
      final bugHits = await DatabaseService.searchCaptures(tag: 'bug');
      expect(bugHits.hits.map((h) => h.item.id), ['c1', 'c3']);

      // Combined filters + pagination.
      final page1 = await DatabaseService.searchCaptures(
        favoritesOnly: true,
        limit: 1,
        offset: 0,
      );
      expect(page1.hits.map((h) => h.item.id), ['c1']);
      expect(page1.hasMore, isTrue);

      final page2 = await DatabaseService.searchCaptures(
        favoritesOnly: true,
        limit: 1,
        offset: 1,
      );
      expect(page2.hits.map((h) => h.item.id), ['c3']);
      expect(page2.hasMore, isFalse);

      // Media type filter and before cursor.
      final videoHits = await DatabaseService.searchCaptures(
        mediaType: 'video',
      );
      expect(videoHits.hits.map((h) => h.item.id), ['c3']);

      final beforeHits = await DatabaseService.searchCaptures(
        before: DateTime(2026, 12, 26, 11, 30),
      );
      expect(beforeHits.hits.map((h) => h.item.id), ['c2', 'c3']);

      // LIKE fallback mode including % and _ escaping.
      db.debugForceLikeFallback = true;
      final likeHits = await DatabaseService.searchCaptures(query: '100%');
      expect(likeHits.hits.map((h) => h.item.id), ['c1']);

      final underscoreHits = await DatabaseService.searchCaptures(
        query: 'Q4_final',
      );
      expect(underscoreHits.hits.map((h) => h.item.id), ['c1']);

      // Searching for literal '%' should not match captures without '%'.
      final percentOnly = await DatabaseService.searchCaptures(query: '%');
      expect(percentOnly.hits.map((h) => h.item.id), ['c1']);

      // Multi-word out-of-order AND matching in LIKE fallback mode.
      final multiWordOutOfOrder = await DatabaseService.searchCaptures(
        query: 'report revenue',
      );
      expect(multiWordOutOfOrder.hits.map((h) => h.item.id), ['c1']);

      // Multi-word query across fields (title + tag) in LIKE fallback mode.
      final crossField = await DatabaseService.searchCaptures(
        query: 'docs draft',
      );
      expect(crossField.hits.map((h) => h.item.id), ['c1']);

      // Missing second token must exclude the capture in LIKE fallback mode.
      final missingSecondWord = await DatabaseService.searchCaptures(
        query: 'revenue nonexistent',
      );
      expect(missingSecondWord.hits, isEmpty);
    },
  );

  test(
    'batchUpdateCaptureMetadata, listDistinctTagsWithCounts, and unindexed OCR helpers work',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      DatabaseService.db = db;

      await DatabaseService.saveAllCapturesToDb([
        CaptureItem(
          id: 'i1',
          filePath: '/tmp/i1.png',
          title: 'Image 1',
          createdAt: DateTime(2026, 12, 26, 9, 0),
          tags: ['alpha', 'beta'],
        ),
        CaptureItem(
          id: 'i2',
          filePath: '/tmp/i2.png',
          title: 'Image 2',
          createdAt: DateTime(2026, 12, 26, 10, 0),
          tags: ['beta'],
          ocrText: '',
        ),
        CaptureItem(
          id: 'v1',
          filePath: '/tmp/v1.mp4',
          title: 'Video 1',
          createdAt: DateTime(2026, 12, 26, 11, 0),
          mediaType: CaptureMediaType.video,
          tags: ['alpha'],
        ),
        CaptureItem(
          id: 'i3',
          filePath: '/tmp/i3.png',
          title: 'Image 3',
          createdAt: DateTime(2026, 12, 26, 12, 0),
        ),
      ]);

      // Unindexed images: i3 (newest) and i1 (older); i2 has '' (already checked), v1 is video.
      expect(await DatabaseService.countUnindexedImageCaptures(), 2);
      final unindexed = await DatabaseService.getUnindexedImageCaptures(
        limit: 1,
      );
      expect(unindexed.map((c) => c.id), ['i3']);

      // Batch update metadata: add 'gamma', remove 'alpha', set favorite true.
      await DatabaseService.batchUpdateCaptureMetadata(
        ids: ['i1', 'i2'],
        isFavorite: true,
        addTags: ['Gamma', 'beta'],
        removeTags: ['ALPHA'],
      );

      final i1 = await DatabaseService.loadCaptureByIdFromDb('i1');
      final i2 = await DatabaseService.loadCaptureByIdFromDb('i2');
      expect(i1!.isFavorite, isTrue);
      expect(i1.tags, ['beta', 'gamma']);
      expect(i2!.isFavorite, isTrue);
      expect(i2.tags, ['beta', 'gamma']);

      // Tag counts: beta=2 (i1, i2), gamma=2 (i1, i2), alpha=1 (v1).
      // Tie between beta and gamma breaks alphabetically.
      final counts = await DatabaseService.listDistinctTagsWithCounts();
      expect(counts, [
        (tag: 'beta', count: 2),
        (tag: 'gamma', count: 2),
        (tag: 'alpha', count: 1),
      ]);
    },
  );

  test(
    'buildFtsMatchQuery and extractOcrSnippet handle punctuation and clipping',
    () {
      expect(
        DatabaseService.buildFtsMatchQuery('  "invoice" OR #2026-Q4* '),
        '"invoice"* "OR"* "2026"* "Q4"*',
      );
      expect(DatabaseService.buildFtsMatchQuery('*** ---'), '');

      expect(DatabaseService.extractOcrSnippet(null, 'test'), isNull);
      expect(
        DatabaseService.extractOcrSnippet('hello world', 'missing'),
        isNull,
      );

      final longOcr =
          'Start padding words before the target keyword InvoiceNumber12345 '
          'appears in the middle of a very long OCR transcript that continues '
          'well past ninety six characters at the end.';
      final snippet = DatabaseService.extractOcrSnippet(
        longOcr,
        'invoicenumber12345',
        maxLength: 60,
      );
      expect(snippet, isNotNull);
      expect(snippet!.length, lessThanOrEqualTo(60));
      expect(snippet.toLowerCase(), contains('invoicenumber12345'));
      expect(snippet.startsWith('...'), isTrue);
      expect(snippet.endsWith('...'), isTrue);

      // maxLength <= 0 returns '' without throwing RangeError.
      expect(
        DatabaseService.extractOcrSnippet(
          'Invoice 42',
          'invoice',
          maxLength: 0,
        ),
        '',
      );
      expect(
        DatabaseService.extractOcrSnippet(
          'Invoice 42',
          'invoice',
          maxLength: -4,
        ),
        '',
      );

      // Diacritic folding matches FTS5 remove_diacritics behavior.
      expect(
        DatabaseService.extractOcrSnippet('Café receipt', 'cafe'),
        'Café receipt',
      );
      expect(
        DatabaseService.extractOcrSnippet('Café receipt', 'CAFE'),
        'Café receipt',
      );
      expect(
        DatabaseService.extractOcrSnippet('Résumé draft', 'resume'),
        'Résumé draft',
      );
    },
  );
}
