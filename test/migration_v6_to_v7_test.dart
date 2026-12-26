// Gene - Dec, 20, 2026: verify v7 SQLite indexes on fresh installs, v6 upgrades, idempotency, and query plans

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/database/app_database.dart';

const _v6Captures = '''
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

const _v6Annotations = '''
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

const _v6Shortcuts = '''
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

const _v6AppSettings = '''
CREATE TABLE app_settings (
  key TEXT NOT NULL,
  value TEXT NOT NULL,
  PRIMARY KEY (key)
);
''';

Future<Set<String>> _indexNames(AppDatabase db, String table) async {
  final rows = await db.customSelect('PRAGMA index_list("$table");').get();
  return rows.map((row) => row.read<String>('name')).toSet();
}

Future<String> _queryPlan(AppDatabase db, String sql) async {
  final rows = await db.customSelect('EXPLAIN QUERY PLAN $sql').get();
  return rows.map((row) => row.read<String>('detail')).join(' | ');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fresh database creates capture and annotation indexes', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    // Gene - Dec, 26, 2026: allow schema versions above 7 after v8 framing migration
    // expect(db.schemaVersion, 7);
    expect(db.schemaVersion, greaterThanOrEqualTo(7));
    expect(
      await _indexNames(db, 'captures'),
      contains('idx_captures_created_at'),
    );
    expect(
      await _indexNames(db, 'annotations'),
      contains('idx_annotations_capture_id_order'),
    );
  });

  test(
    'v6 to v7 migration adds indexes and keeps existing capture and annotation rows',
    () async {
      final db = AppDatabase(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(_v6Captures);
            raw.execute(_v6Annotations);
            raw.execute(_v6Shortcuts);
            raw.execute(_v6AppSettings);
            raw.execute('''
INSERT INTO captures (id, file_path, title, created_at, width, height)
VALUES ('c1', '/tmp/c1.png', 'Cap 1', 1700000000, 1280, 720);
''');
            raw.execute('''
INSERT INTO annotations (id, capture_id, tool, color, stroke_width, font_size, created_at, z_index)
VALUES ('a1', 'c1', 'arrow', 4294901760, 4.0, 18.0, 1700000001, 2);
''');
            raw.execute('PRAGMA user_version = 6;');
          },
        ),
      );
      addTearDown(db.close);

      final captures = await db.getAllCaptures();
      final annotations = await db.getAnnotationsForCapture('c1');

      expect(captures.map((c) => c.id), ['c1']);
      expect(annotations.map((a) => a.id), ['a1']);
      expect(
        await _indexNames(db, 'captures'),
        contains('idx_captures_created_at'),
      );
      expect(
        await _indexNames(db, 'annotations'),
        contains('idx_annotations_capture_id_order'),
      );
    },
  );

  test('v6 to v7 migration is idempotent when indexes already exist', () async {
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (raw) {
          raw.execute(_v6Captures);
          raw.execute(_v6Annotations);
          raw.execute(_v6Shortcuts);
          raw.execute(_v6AppSettings);
          raw.execute(
            'CREATE INDEX idx_captures_created_at ON captures (created_at DESC);',
          );
          raw.execute(
            'CREATE INDEX idx_annotations_capture_id_order '
            'ON annotations (capture_id, z_index, created_at);',
          );
          raw.execute('PRAGMA user_version = 6;');
        },
      ),
    );
    addTearDown(db.close);

    expect(await db.getAllCaptures(), isEmpty);
    expect(
      await _indexNames(db, 'captures'),
      contains('idx_captures_created_at'),
    );
    expect(
      await _indexNames(db, 'annotations'),
      contains('idx_annotations_capture_id_order'),
    );
  });

  test('EXPLAIN QUERY PLAN uses both indexes for main library queries', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final capturesPlan = await _queryPlan(
      db,
      'SELECT * FROM captures WHERE created_at >= 0 ORDER BY created_at DESC',
    );
    final annotationsPlan = await _queryPlan(
      db,
      "SELECT * FROM annotations WHERE capture_id = 'c1' ORDER BY z_index, created_at",
    );

    expect(capturesPlan, contains('idx_captures_created_at'));
    expect(annotationsPlan, contains('idx_annotations_capture_id_order'));
  });
}
