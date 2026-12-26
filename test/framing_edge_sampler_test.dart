import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/utils/framing_edge_sampler.dart';

Uint8List _makeSolidRgba(
  int width,
  int height, {
  required int r,
  required int g,
  required int b,
  int a = 255,
}) {
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = r;
    bytes[i + 1] = g;
    bytes[i + 2] = b;
    bytes[i + 3] = a;
  }
  return bytes;
}

void _setPixel(
  Uint8List bytes,
  int width,
  int x,
  int y, {
  required int r,
  required int g,
  required int b,
  int a = 255,
}) {
  final idx = (y * width + x) * 4;
  bytes[idx] = r;
  bytes[idx + 1] = g;
  bytes[idx + 2] = b;
  bytes[idx + 3] = a;
}

void main() {
  group('FramingEdgeSampler.sampleFromRgba', () {
    test(
      'returns opaque white when buffer is empty, undersized, or invalid',
      () {
        expect(
          FramingEdgeSampler.sampleFromRgba(Uint8List(0), 10, 10),
          const Color(0xFFFFFFFF),
        );
        expect(
          FramingEdgeSampler.sampleFromRgba(Uint8List(16), 10, 10),
          const Color(0xFFFFFFFF),
        );
        expect(
          FramingEdgeSampler.sampleFromRgba(Uint8List(40), 0, 10),
          const Color(0xFFFFFFFF),
        );
        expect(
          FramingEdgeSampler.sampleFromRgba(Uint8List(40), 10, 0),
          const Color(0xFFFFFFFF),
        );
      },
    );

    test(
      'ignores pixels with alpha < 128 and falls back to white when transparent',
      () {
        final transparent = _makeSolidRgba(
          10,
          10,
          r: 200,
          g: 50,
          b: 10,
          a: 127,
        );
        expect(
          FramingEdgeSampler.sampleFromRgba(transparent, 10, 10),
          const Color(0xFFFFFFFF),
        );

        // Transparent perimeter with opaque interior must still ignore interior.
        final transparentBorder = _makeSolidRgba(
          10,
          10,
          r: 255,
          g: 0,
          b: 0,
          a: 255,
        );
        for (var y = 0; y < 10; y++) {
          for (var x = 0; x < 10; x++) {
            if (y < 2 || y >= 8 || x < 2 || x >= 8) {
              _setPixel(transparentBorder, 10, x, y, r: 0, g: 0, b: 0, a: 0);
            }
          }
        }
        expect(
          FramingEdgeSampler.sampleFromRgba(transparentBorder, 10, 10),
          const Color(0xFFFFFFFF),
        );
      },
    );

    test('samples perimeter band and ignores interior color', () {
      final bytes = _makeSolidRgba(12, 12, r: 0xFF, g: 0x00, b: 0x00);
      for (var y = 0; y < 12; y++) {
        for (var x = 0; x < 12; x++) {
          if (y < 2 || y >= 10 || x < 2 || x >= 10) {
            _setPixel(bytes, 12, x, y, r: 0x1E, g: 0x29, b: 0x3B);
          }
        }
      }

      expect(
        FramingEdgeSampler.sampleFromRgba(bytes, 12, 12),
        const Color(0xFF1E293B),
      );
    });

    test('averages colors inside the most frequent 5-bit quantized bucket', () {
      // 6x6 image has 36 total pixels, 32 perimeter pixels.
      final bytes = _makeSolidRgba(6, 6, r: 16, g: 32, b: 48);
      // Put half of the top row at (20, 36, 52), same 5-bit bucket as (16, 32, 48).
      for (var x = 0; x < 6; x++) {
        _setPixel(bytes, 6, x, 0, r: 20, g: 36, b: 52);
      }
      // Put 3 outlier opaque red pixels and 2 low-alpha green pixels on bottom edge.
      _setPixel(bytes, 6, 0, 5, r: 240, g: 10, b: 10, a: 255);
      _setPixel(bytes, 6, 1, 5, r: 240, g: 10, b: 10, a: 255);
      _setPixel(bytes, 6, 2, 5, r: 240, g: 10, b: 10, a: 255);
      _setPixel(bytes, 6, 3, 5, r: 0, g: 255, b: 0, a: 100);
      _setPixel(bytes, 6, 4, 5, r: 0, g: 255, b: 0, a: 120);

      // Dominant bucket has 27 pixels: 6 at (20,36,52) and 21 at (16,32,48).
      final expectedR = ((6 * 20 + 21 * 16) / 27).round();
      final expectedG = ((6 * 36 + 21 * 32) / 27).round();
      final expectedB = ((6 * 52 + 21 * 48) / 27).round();

      expect(
        FramingEdgeSampler.sampleFromRgba(bytes, 6, 6),
        Color.fromARGB(255, expectedR, expectedG, expectedB),
      );
    });

    test('handles tiny images (1x1, 3x3) cleanly', () {
      final oneByOne = _makeSolidRgba(1, 1, r: 12, g: 34, b: 56);
      expect(
        FramingEdgeSampler.sampleFromRgba(oneByOne, 1, 1),
        const Color.fromARGB(255, 12, 34, 56),
      );

      final threeByThree = _makeSolidRgba(3, 3, r: 10, g: 20, b: 30);
      expect(
        FramingEdgeSampler.sampleFromRgba(threeByThree, 3, 3),
        const Color.fromARGB(255, 10, 20, 30),
      );
    });

    test('strides cleanly on 4K buffer', () {
      final uhd = _makeSolidRgba(3840, 2160, r: 40, g: 80, b: 120);
      final sampled = FramingEdgeSampler.sampleFromRgba(uhd, 3840, 2160);
      expect(sampled, const Color.fromARGB(255, 40, 80, 120));
    });
  });

  group('FramingEdgeSampler.sampleFromUiImage', () {
    test('extracts perimeter color without disposing caller image', () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 16, 16),
        ui.Paint()..color = const Color(0xFF336699),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      picture.dispose();
      addTearDown(image.dispose);

      final sampled = await FramingEdgeSampler.sampleFromUiImage(image);
      expect(sampled, const Color(0xFF336699));
      expect(image.debugDisposed, isFalse);
    });
  });
}
