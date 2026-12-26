import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

class _ColorBucket {
  int count = 0;
  int sumR = 0;
  int sumG = 0;
  int sumB = 0;

  void add(int r, int g, int b) {
    count++;
    sumR += r;
    sumG += g;
    sumB += b;
  }
}

class FramingEdgeSampler {
  const FramingEdgeSampler._();

  static const Color _fallbackColor = Color(0xFFFFFFFF);
  static const int _bandPixels = 2;
  static const int _maxSamplesPerEdge = 512;

  static Color sampleFromRgba(Uint8List rgbaBytes, int width, int height) {
    if (width <= 0 || height <= 0) return _fallbackColor;
    final requiredBytes = width * height * 4;
    if (rgbaBytes.isEmpty || rgbaBytes.length < requiredBytes) {
      return _fallbackColor;
    }

    final stepX = width > _maxSamplesPerEdge
        ? (width + _maxSamplesPerEdge - 1) ~/ _maxSamplesPerEdge
        : 1;
    final stepY = height > _maxSamplesPerEdge
        ? (height + _maxSamplesPerEdge - 1) ~/ _maxSamplesPerEdge
        : 1;

    final buckets = <int, _ColorBucket>{};

    void recordPixel(int x, int y) {
      final idx = (y * width + x) * 4;
      final a = rgbaBytes[idx + 3];
      if (a < 128) return;
      final r = rgbaBytes[idx];
      final g = rgbaBytes[idx + 1];
      final b = rgbaBytes[idx + 2];
      final key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3);
      final bucket = buckets.putIfAbsent(key, _ColorBucket.new);
      bucket.add(r, g, b);
    }

    final topRows = math.min(_bandPixels, height);
    final bottomStart = math.max(topRows, height - _bandPixels);
    final leftCols = math.min(_bandPixels, width);
    final rightStart = math.max(leftCols, width - _bandPixels);

    for (var y = 0; y < topRows; y++) {
      for (var x = 0; x < width; x += stepX) {
        recordPixel(x, y);
      }
    }

    for (var y = bottomStart; y < height; y++) {
      for (var x = 0; x < width; x += stepX) {
        recordPixel(x, y);
      }
    }

    for (var y = topRows; y < bottomStart; y += stepY) {
      for (var x = 0; x < leftCols; x++) {
        recordPixel(x, y);
      }
      for (var x = rightStart; x < width; x++) {
        recordPixel(x, y);
      }
    }

    if (buckets.isEmpty) return _fallbackColor;

    _ColorBucket? best;
    for (final bucket in buckets.values) {
      if (best == null || bucket.count > best.count) {
        best = bucket;
      }
    }

    if (best == null || best.count == 0) return _fallbackColor;
    final avgR = (best.sumR / best.count).round().clamp(0, 255);
    final avgG = (best.sumG / best.count).round().clamp(0, 255);
    final avgB = (best.sumB / best.count).round().clamp(0, 255);
    return Color.fromARGB(255, avgR, avgG, avgB);
  }

  static Future<Color?> sampleFromUiImage(ui.Image image) async {
    try {
      final width = image.width;
      final height = image.height;
      if (width <= 0 || height <= 0) return null;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) return null;
      final bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return sampleFromRgba(bytes, width, height);
    } catch (_) {
      return null;
    }
  }
}
