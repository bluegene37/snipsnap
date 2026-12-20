import 'dart:io';

// Gene - Dec, 16, 2026: services.dart covers Uint8List, Size, Rect, Offset, and MethodChannel types
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:snipsnap/services/ocr/channel_ocr_engine.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/ocr_service.dart';

class FakeOcrEngine implements OcrEngine {
  int recognizeCalls = 0;
  Uint8List? lastBytes;
  // Gene - Dec, 16, 2026: allow simulating transient OCR errors in OcrService cache tests
  bool returnError = false;
  OcrAvailability availabilityResult = const OcrAvailability(
    available: true,
    languages: ['en-US'],
  );

  @override
  Future<OcrAvailability> availability() async => availabilityResult;

  @override
  Future<OcrResult> recognize(Uint8List pngBytes) async {
    recognizeCalls++;
    lastBytes = pngBytes;
    if (returnError) {
      return const OcrResult.error('Text extraction failed. Try again.');
    }
    final decoded = img.decodeImage(pngBytes)!;
    return OcrResult(
      imageSize: Size(decoded.width.toDouble(), decoded.height.toDouble()),
      lines: const [
        OcrLine(
          text: 'sample',
          boundsPx: Rect.fromLTWH(0, 0, 10, 10),
          confidence: 1.0,
          words: [
            OcrWord(
              text: 'sample',
              boundsPx: Rect.fromLTWH(1, 1, 4, 4),
              confidence: 0.9,
            ),
          ],
        ),
      ],
    );
  }
}

Future<String> _writePng(Directory dir, int w, int h) async {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  final path = '${dir.path}/src.png';
  await File(path).writeAsBytes(img.encodePng(image));
  return path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late FakeOcrEngine engine;
  late OcrService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_ocr_test');
    engine = FakeOcrEngine();
    service = OcrService(engine: engine);
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test('recognizes the whole image when no region is given', () async {
    final path = await _writePng(tempDir, 400, 200);
    final result = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
    );
    expect(result.imageSize, const Size(400, 200));
    expect(engine.recognizeCalls, 1);
  });

  test('crops to the region before calling the engine', () async {
    final path = await _writePng(tempDir, 400, 200);
    await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
      regionPx: const Rect.fromLTWH(100, 50, 120, 60),
    );
    final decoded = img.decodeImage(engine.lastBytes!)!;
    expect(decoded.width, 120);
    expect(decoded.height, 60);
  });

  test('offsets region results back into full-image coordinates', () async {
    final path = await _writePng(tempDir, 400, 200);
    final result = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
      regionPx: const Rect.fromLTWH(100, 50, 120, 60),
    );
    // The fake reports a line at (0,0) inside the crop; it must come back at
    // (100,50) in full-image space.
    expect(result.lines.single.boundsPx.left, 100);
    expect(result.lines.single.boundsPx.top, 50);
  });

  test('caches by key and re-runs after invalidation', () async {
    final path = await _writePng(tempDir, 400, 200);
    await service.recognizeCapture(imagePath: path, cacheKey: 'k');
    await service.recognizeCapture(imagePath: path, cacheKey: 'k');
    expect(engine.recognizeCalls, 1);

    service.invalidate('k');
    await service.recognizeCapture(imagePath: path, cacheKey: 'k');
    expect(engine.recognizeCalls, 2);
  });

  test('does not cache region results', () async {
    final path = await _writePng(tempDir, 400, 200);
    const region = Rect.fromLTWH(0, 0, 50, 50);
    await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
      regionPx: region,
    );
    await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
      regionPx: region,
    );
    expect(engine.recognizeCalls, 2);
  });

  test('returns empty for a region smaller than the minimum', () async {
    final path = await _writePng(tempDir, 400, 200);
    final result = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
      regionPx: const Rect.fromLTWH(0, 0, 4, 4),
    );
    expect(result.isEmpty, isTrue);
    expect(engine.recognizeCalls, 0);
  });

  test('returns empty when the engine is unavailable', () async {
    engine.availabilityResult = const OcrAvailability.unavailable('no engine');
    final path = await _writePng(tempDir, 400, 200);
    final result = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
    );
    expect(result.isEmpty, isTrue);
    expect(engine.recognizeCalls, 0);
  });

  test(
    'crops to only the true overlap when the region hangs off the left edge',
    () async {
      final path = await _writePng(tempDir, 400, 200);
      await service.recognizeCapture(
        imagePath: path,
        cacheKey: 'k',
        // True overlap with the 400x200 image is x:[0,70), width 70.
        regionPx: const Rect.fromLTWH(-50, 0, 120, 60),
      );
      final decoded = img.decodeImage(engine.lastBytes!)!;
      expect(decoded.width, 70);
      expect(decoded.height, 60);
    },
  );

  test('returns empty for a region with zero overlap with the image', () async {
    final path = await _writePng(tempDir, 400, 200);
    final result = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
      // Entirely to the left of x=0; no overlap with the image at all.
      regionPx: const Rect.fromLTWH(-200, 0, 50, 60),
    );
    expect(result.isEmpty, isTrue);
    expect(engine.recognizeCalls, 0);
  });

  test(
    'region result imageSize matches the full image, not the crop',
    () async {
      final path = await _writePng(tempDir, 400, 200);
      final result = await service.recognizeCapture(
        imagePath: path,
        cacheKey: 'k',
        regionPx: const Rect.fromLTWH(100, 50, 120, 60),
      );
      expect(result.imageSize, const Size(400, 200));
    },
  );

  test(
    'offsets word boxes nested in lines back into full-image coordinates',
    () async {
      final path = await _writePng(tempDir, 400, 200);
      final result = await service.recognizeCapture(
        imagePath: path,
        cacheKey: 'k',
        regionPx: const Rect.fromLTWH(100, 50, 120, 60),
      );
      // The fake reports a word at (1,1) inside the crop; it must come back at
      // (101,51) in full-image space.
      final word = result.lines.single.words.single;
      expect(word.boundsPx.left, 101);
      expect(word.boundsPx.top, 51);
    },
  );

  // Gene - Dec, 7, 2026: make sure a transient or initial unavailable result is not pinned for the whole session
  test('re-probes availability after an unavailable response', () async {
    engine.availabilityResult = const OcrAvailability.unavailable('no pack');
    expect((await service.availability()).available, isFalse);

    engine.availabilityResult = const OcrAvailability(
      available: true,
      languages: ['en-US'],
    );
    expect((await service.availability()).available, isTrue);
  });

  // Gene - Dec, 16, 2026: verify errored scans are not cached and native region crop bypasses Dart crop
  test('does not cache errored whole-image results', () async {
    final path = await _writePng(tempDir, 400, 200);
    engine.returnError = true;
    final first = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
    );
    expect(first.hasError, isTrue);
    expect(engine.recognizeCalls, 1);

    engine.returnError = false;
    final second = await service.recognizeCapture(
      imagePath: path,
      cacheKey: 'k',
    );
    expect(second.hasError, isFalse);
    expect(second.plainText, 'sample');
    expect(engine.recognizeCalls, 2);
  });

  test(
    'routes region OCR directly through ChannelOcrEngine when native crop is enabled',
    () async {
      const ocrChannel = MethodChannel('snipsnap/ocr');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ocrChannel, (MethodCall call) async {
            calls.add(call);
            if (call.method == 'availability') {
              return <Object?, Object?>{
                'available': true,
                'languages': <Object?>['en-US'],
              };
            }
            return <Object?, Object?>{
              'width': 400,
              'height': 200,
              'lines': <Object?>[
                <Object?, Object?>{
                  'text': 'Native crop line',
                  'x': 100.0,
                  'y': 50.0,
                  'w': 90.0,
                  'h': 20.0,
                  'confidence': 0.99,
                  'words': <Object?>[],
                },
              ],
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ocrChannel, null);
      });

      final path = await _writePng(tempDir, 400, 200);
      final rawBytes = await File(path).readAsBytes();
      final channelService = OcrService(engine: const ChannelOcrEngine())
        ..debugUseNativeRegionCropOverride = true;

      final result = await channelService.recognizeCapture(
        imagePath: path,
        cacheKey: 'k',
        regionPx: const Rect.fromLTWH(100, 50, 120, 60),
      );

      final recognizeCalls = calls
          .where((c) => c.method == 'recognize')
          .toList();
      expect(recognizeCalls, hasLength(1));
      final args = recognizeCalls.single.arguments as Map<Object?, Object?>;
      expect(args['png'], rawBytes);
      expect(args['region'], <String, double>{
        'x': 100.0,
        'y': 50.0,
        'w': 120.0,
        'h': 60.0,
      });
      expect(result.imageSize, const Size(400, 200));
      expect(result.plainText, 'Native crop line');
      expect(
        result.lines.single.boundsPx,
        const Rect.fromLTWH(100, 50, 90, 20),
      );
    },
  );

  // Gene - Dec, 20, 2026: verify Windows ChannelOcrEngine uses native region crop automatically
  test(
    'routes region OCR directly through ChannelOcrEngine on Windows by default',
    () async {
      OcrService.debugIsMacOSOverride = false;
      OcrService.debugIsWindowsOverride = true;
      addTearDown(() {
        OcrService.debugIsMacOSOverride = null;
        OcrService.debugIsWindowsOverride = null;
      });

      const ocrChannel = MethodChannel('snipsnap/ocr');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ocrChannel, (MethodCall call) async {
            calls.add(call);
            if (call.method == 'availability') {
              return <Object?, Object?>{
                'available': true,
                'languages': <Object?>['en-US'],
              };
            }
            return <Object?, Object?>{
              'width': 400,
              'height': 200,
              'lines': <Object?>[
                <Object?, Object?>{
                  'text': 'Windows crop line',
                  'x': 20.0,
                  'y': 30.0,
                  'w': 80.0,
                  'h': 18.0,
                  'confidence': 1.0,
                  'words': <Object?>[],
                },
              ],
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ocrChannel, null);
      });

      final path = await _writePng(tempDir, 400, 200);
      final rawBytes = await File(path).readAsBytes();
      final winService = OcrService(engine: const ChannelOcrEngine());

      final result = await winService.recognizeCapture(
        imagePath: path,
        cacheKey: 'k',
        regionPx: const Rect.fromLTWH(20, 30, 100, 50),
      );

      final recognizeCalls = calls
          .where((c) => c.method == 'recognize')
          .toList();
      expect(recognizeCalls, hasLength(1));
      final args = recognizeCalls.single.arguments as Map<Object?, Object?>;
      expect(args['png'], rawBytes);
      expect(args['region'], <String, double>{
        'x': 20.0,
        'y': 30.0,
        'w': 100.0,
        'h': 50.0,
      });
      expect(result.imageSize, const Size(400, 200));
      expect(result.plainText, 'Windows crop line');
    },
  );
}
