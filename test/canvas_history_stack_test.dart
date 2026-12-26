import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/services/canvas_history_stack.dart';
import 'package:snipsnap/utils/constants.dart';

import 'support/library_source.dart';

Annotation _ann(String id) => Annotation(
  id: id,
  tool: CanvasTool.line,
  color: const Color(0xFF000000),
  startPoint: const Offset(0, 0),
  endPoint: const Offset(10, 10),
);

void main() {
  group('CanvasHistoryStack', () {
    test('exposes expected default limits', () {
      expect(CanvasHistoryStack.defaultMaxEntries, 80);
      expect(CanvasHistoryStack.defaultMaxBitmapBytes, 256 * 1024 * 1024);
    });

    test('evicts oldest entries when exceeding maxEntries', () {
      final stack = [
        for (var i = 0; i < 5; i++) CanvasSnapshot(annotations: [_ann('a$i')]),
      ];

      CanvasHistoryStack.trimStack(stack, maxEntries: 3);

      expect(stack, hasLength(3));
      expect(stack.map((s) => s.annotations.single.id), ['a2', 'a3', 'a4']);
    });

    test('prunes oldest bitmap bytes first while keeping annotations', () {
      final stack = [
        CanvasSnapshot(imageBytes: Uint8List(60), annotations: [_ann('a0')]),
        CanvasSnapshot(imageBytes: Uint8List(60), annotations: [_ann('a1')]),
        CanvasSnapshot(imageBytes: Uint8List(60), annotations: [_ann('a2')]),
      ];

      CanvasHistoryStack.trimStack(stack, maxBitmapBytes: 120);

      expect(stack, hasLength(3));
      expect(stack[0].imageBytes, isNull);
      expect(stack[0].annotations.single.id, 'a0');
      expect(stack[1].imageBytes?.lengthInBytes, 60);
      expect(stack[2].imageBytes?.lengthInBytes, 60);
    });

    test('skips vector-only entries when pruning bitmap bytes', () {
      final stack = [
        CanvasSnapshot(annotations: [_ann('v0')]),
        CanvasSnapshot(imageBytes: Uint8List(80), annotations: [_ann('b1')]),
        CanvasSnapshot(annotations: [_ann('v2')]),
        CanvasSnapshot(imageBytes: Uint8List(80), annotations: [_ann('b3')]),
      ];

      CanvasHistoryStack.trimStack(stack, maxBitmapBytes: 100);

      expect(stack[0].imageBytes, isNull);
      expect(stack[0].annotations.single.id, 'v0');
      expect(stack[1].imageBytes, isNull);
      expect(stack[1].annotations.single.id, 'b1');
      expect(stack[2].imageBytes, isNull);
      expect(stack[2].annotations.single.id, 'v2');
      expect(stack[3].imageBytes?.lengthInBytes, 80);
    });

    test('leaves stack unchanged when within entry and byte budgets', () {
      final b0 = Uint8List(32);
      final b1 = Uint8List(48);
      final stack = [
        CanvasSnapshot(imageBytes: b0, annotations: [_ann('a0')]),
        CanvasSnapshot(imageBytes: b1, annotations: [_ann('a1')]),
      ];

      CanvasHistoryStack.trimStack(stack, maxEntries: 5, maxBitmapBytes: 100);

      expect(stack, hasLength(2));
      expect(stack[0].imageBytes, same(b0));
      expect(stack[1].imageBytes, same(b1));
    });
  });

  group('readLibrarySource', () {
    test('collects part files and deduplicates extraPaths', () {
      final dir = Directory.systemTemp.createTempSync('snipsnap_lib_src_');
      addTearDown(() => dir.deleteSync(recursive: true));

      final entry = File('${dir.path}/entry.dart')
        ..writeAsStringSync("part 'part_a.dart';\npart \"sub/part_b.dart\";\n");
      final partA = File('${dir.path}/part_a.dart')
        ..writeAsStringSync('// marker_part_a');
      Directory('${dir.path}/sub').createSync();
      File('${dir.path}/sub/part_b.dart').writeAsStringSync('// marker_part_b');
      final extra = File('${dir.path}/extra.dart')
        ..writeAsStringSync('// marker_extra');

      final combined = readLibrarySource(
        entry.path,
        extraPaths: [partA.path, extra.path, extra.path],
      );

      expect('marker_part_a'.allMatches(combined), hasLength(1));
      expect('marker_part_b'.allMatches(combined), hasLength(1));
      expect('marker_extra'.allMatches(combined), hasLength(1));
    });
  });
}
