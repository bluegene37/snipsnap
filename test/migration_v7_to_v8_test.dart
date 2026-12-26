// Gene - Dec, 26, 2026: verify v8 schema framing_json column, v7 upgrade, idempotency, and framing persistence

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/database_service.dart';

const _v7Captures = '''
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
  PRIMARY KEY (id)
);
''';

const _v7Annotations = '''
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

const _v7Shortcuts = '''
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

const _v7AppSettings = '''
CREATE TABLE app_settings (
  key TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY (key)
);
''';

const _v7Indexes = <String>[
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'fresh database has schemaVersion 8 and captures.framing_json column',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      // Gene - Dec, 26, 2026: allow schema versions above 8 after v9 migration
      // expect(db.schemaVersion, 8);
      expect(db.schemaVersion, greaterThanOrEqualTo(8));
      expect(await _columnNames(db, 'captures'), contains('framing_json'));
    },
  );

  test(
    'v7 to v8 migration preserves rows and indexes with null framing_json',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(_v7Captures);
            raw.execute(_v7Annotations);
            raw.execute(_v7Shortcuts);
            raw.execute(_v7AppSettings);
            for (final idx in _v7Indexes) {
              raw.execute(idx);
            }
            raw.execute('''
INSERT INTO captures (id, file_path, title, created_at, width, height)
VALUES ('c1', '/tmp/c1.png', 'Cap 1', 1700000000, 1280, 720);
''');
            raw.execute('''
INSERT INTO annotations (id, capture_id, tool, color, stroke_width, font_size, created_at, z_index)
VALUES ('a1', 'c1', 'arrow', 4294901760, 4.0, 18.0, 1700000001, 2);
''');
            raw.execute('PRAGMA user_version = 7;');
          },
        ),
      );
      addTearDown(db.close);
      DatabaseService.db = db;

      expect(await _columnNames(db, 'captures'), contains('framing_json'));
      expect(
        await _indexNames(db, 'captures'),
        contains('idx_captures_created_at'),
      );
      expect(
        await _indexNames(db, 'annotations'),
        contains('idx_annotations_capture_id_order'),
      );

      final captures = await db.getAllCaptures();
      expect(captures.map((c) => c.id), ['c1']);
      expect(captures.single.framingJson, isNull);

      final annotations = await db.getAnnotationsForCapture('c1');
      expect(annotations.map((a) => a.id), ['a1']);

      final item = await DatabaseService.loadCaptureByIdFromDb('c1');
      expect(item, isNotNull);
      expect(item!.framing, isNull);
    },
  );

  test(
    'v7 to v8 migration is idempotent when framing_json already exists',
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
  PRIMARY KEY (id)
);
''');
            raw.execute(_v7Annotations);
            raw.execute(_v7Shortcuts);
            raw.execute(_v7AppSettings);
            for (final idx in _v7Indexes) {
              raw.execute(idx);
            }
            raw.execute('''
INSERT INTO captures (id, file_path, title, created_at, width, height, framing_json)
VALUES ('c_pre', '/tmp/c_pre.png', 'Pre', 1700000000, 800, 600, NULL);
''');
            raw.execute('PRAGMA user_version = 7;');
          },
        ),
      );
      addTearDown(db.close);

      final captures = await db.getAllCaptures();
      expect(captures.map((c) => c.id), ['c_pre']);
      expect(await _columnNames(db, 'captures'), contains('framing_json'));
    },
  );

  test(
    'saveCaptureToDb and loadCaptureByIdFromDb round-trip CanvasFraming and clearing to null',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      DatabaseService.db = db;

      final framing = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio16x9,
        padding: 64,
        inset: 12,
        windowTitle: 'Demo',
      );
      final item = CaptureItem(
        id: 'framed_1',
        filePath: '/tmp/framed_1.png',
        title: 'Framed Capture',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000),
        width: 1440,
        height: 900,
        framing: framing,
      );

      await DatabaseService.saveCaptureToDb(item);
      final loaded = await DatabaseService.loadCaptureByIdFromDb('framed_1');
      expect(loaded, isNotNull);
      expect(loaded!.framing, framing);
      expect(loaded.framing!.enabled, isTrue);
      expect(loaded.framing!.windowChrome, FramingWindowChrome.macOsDark);
      expect(loaded.framing!.aspectRatio, FramingAspectRatio.ratio16x9);
      expect(loaded.framing!.padding, 64);
      expect(loaded.framing!.inset, 12);
      expect(loaded.framing!.windowTitle, 'Demo');

      final cleared = loaded.copyWith(framing: null);
      expect(cleared.framing, isNull);
      await DatabaseService.saveCaptureToDb(cleared);

      final reloadedCleared = await DatabaseService.loadCaptureByIdFromDb(
        'framed_1',
      );
      expect(reloadedCleared, isNotNull);
      expect(reloadedCleared!.framing, isNull);
    },
  );

  test(
    'corrupt framing_json in SQLite falls back to null framing without failing load',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(_v7Captures);
            raw.execute(_v7Annotations);
            raw.execute(_v7Shortcuts);
            raw.execute(_v7AppSettings);
            for (final idx in _v7Indexes) {
              raw.execute(idx);
            }
            raw.execute(
              'ALTER TABLE captures ADD COLUMN framing_json TEXT NULL;',
            );
            raw.execute('''
INSERT INTO captures (id, file_path, title, created_at, width, height, framing_json)
VALUES ('c_bad', '/tmp/c_bad.png', 'Bad Framing', 1700000000, 1000, 800, '{not valid json');
''');
            raw.execute('PRAGMA user_version = 8;');
          },
        ),
      );
      addTearDown(db.close);
      DatabaseService.db = db;

      final loaded = await DatabaseService.loadCaptureByIdFromDb('c_bad');
      expect(loaded, isNotNull);
      expect(loaded!.id, 'c_bad');
      expect(loaded.framing, isNull);
    },
  );
}
