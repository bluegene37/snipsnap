import 'dart:typed_data';

import '../models/annotation.dart';

class CanvasSnapshot {
  final Uint8List? imageBytes;
  final List<Annotation> annotations;

  CanvasSnapshot({this.imageBytes, required this.annotations});
}

/// Keeps undo/redo snapshot lists within both entry-count and bitmap-byte caps.
class CanvasHistoryStack {
  static const int defaultMaxEntries = 80;
  static const int defaultMaxBitmapBytes = 256 * 1024 * 1024;

  static void trimStack(
    List<CanvasSnapshot> stack, {
    int maxEntries = defaultMaxEntries,
    int maxBitmapBytes = defaultMaxBitmapBytes,
  }) {
    while (stack.length > maxEntries && stack.isNotEmpty) {
      stack.removeAt(0);
    }

    var bytes = 0;
    for (final snapshot in stack) {
      bytes += snapshot.imageBytes?.lengthInBytes ?? 0;
    }
    if (bytes <= maxBitmapBytes) return;

    // Drop oldest bitmap payloads first so vector history stays intact.
    for (var i = 0; i < stack.length && bytes > maxBitmapBytes; i++) {
      final size = stack[i].imageBytes?.lengthInBytes ?? 0;
      if (size == 0) continue;
      stack[i] = CanvasSnapshot(annotations: stack[i].annotations);
      bytes -= size;
    }
  }
}
