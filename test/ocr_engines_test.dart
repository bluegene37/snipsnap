// Gene - Nov, 14, 2026: Added unit and MethodChannel tests for ChannelOcrEngine and UnavailableOcrEngine.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/services/crash_log_service.dart';
import 'package:snipsnap/services/ocr/channel_ocr_engine.dart';
import 'package:snipsnap/services/ocr/unavailable_ocr_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ocrChannel = MethodChannel('snipsnap/ocr');

  void setOcrMock(Future<Object?>? Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ocrChannel, handler);
  }

  late Directory tempLogsDir;

  setUp(() async {
    tempLogsDir = await Directory.systemTemp.createTemp('snipsnap_ocr_logs');
    await CrashLogService.resetForTesting();
    CrashLogService.debugIsWindowsOverride = false;
    CrashLogService.debugLogsDirectoryOverride = tempLogsDir;
  });

  tearDown(() async {
    setOcrMock(null);
    await CrashLogService.resetForTesting();
    if (tempLogsDir.existsSync()) {
      await tempLogsDir.delete(recursive: true);
    }
  });

  group('ChannelOcrEngine.availability', () {
    const engine = ChannelOcrEngine();

    test(
      'parses available status and language list from channel map',
      () async {
        final calls = <MethodCall>[];
        setOcrMock((MethodCall call) async {
          calls.add(call);
          return <Object?, Object?>{
            'available': true,
            'languages': <Object?>['en-US', 'zh-Hans'],
          };
        });

        final status = await engine.availability();

        expect(calls.map((c) => c.method), <String>['availability']);
        expect(status.available, isTrue);
        expect(status.reason, isNull);
        expect(status.languages, <String>['en-US', 'zh-Hans']);
      },
    );

    test(
      'parses unavailable status, reason, and defaults missing fields',
      () async {
        setOcrMock(
          (MethodCall call) async => <Object?, Object?>{
            'available': false,
            'reason': 'No language pack',
          },
        );

        final withReason = await engine.availability();
        expect(withReason.available, isFalse);
        expect(withReason.reason, 'No language pack');
        expect(withReason.languages, isEmpty);

        setOcrMock((MethodCall call) async => <Object?, Object?>{});

        final emptyMap = await engine.availability();
        expect(emptyMap.available, isFalse);
        expect(emptyMap.reason, isNull);
        expect(emptyMap.languages, isEmpty);
      },
    );

    test('returns unavailable when channel returns null', () async {
      setOcrMock((MethodCall call) async => null);

      final status = await engine.availability();

      expect(status.available, isFalse);
      expect(status.reason, 'No response from the OCR engine.');
      expect(status.languages, isEmpty);
    });

    test(
      'returns platform unavailable message on MissingPluginException',
      () async {
        setOcrMock(null);

        final status = await engine.availability();

        expect(status.available, isFalse);
        expect(
          status.reason,
          'Text extraction is not available on this platform.',
        );
      },
    );

    test(
      'returns descriptive error reason when channel throws PlatformException',
      () async {
        setOcrMock((MethodCall call) async {
          throw PlatformException(code: 'OCR_DOWN', message: 'vision failed');
        });

        final status = await engine.availability();

        expect(status.available, isFalse);
        expect(status.reason, startsWith('Could not reach the OCR engine:'));
        expect(status.reason, contains('vision failed'));
      },
    );
  });

  group('ChannelOcrEngine.recognize', () {
    const engine = ChannelOcrEngine();
    final pngBytes = Uint8List.fromList(<int>[137, 80, 78, 71, 1, 2, 3]);

    test('sends png bytes and parses lines and nested word boxes', () async {
      final calls = <MethodCall>[];
      setOcrMock((MethodCall call) async {
        calls.add(call);
        return <Object?, Object?>{
          'width': 640,
          'height': 320,
          'lines': <Object?>[
            <Object?, Object?>{
              'text': 'Hello world',
              'x': 12.5,
              'y': 20.0,
              'w': 140.0,
              'h': 24.0,
              'confidence': 0.98,
              'words': <Object?>[
                <Object?, Object?>{
                  'text': 'Hello',
                  'x': 12.5,
                  'y': 20.0,
                  'w': 60.0,
                  'h': 24.0,
                  'confidence': 0.99,
                },
                <Object?, Object?>{
                  'text': 'world',
                  'x': 80.5,
                  'y': 20.0,
                  'w': 72.0,
                  'h': 24.0,
                  'confidence': 0.97,
                },
              ],
            },
          ],
        };
      });

      final result = await engine.recognize(pngBytes);

      expect(calls, hasLength(1));
      expect(calls.single.method, 'recognize');
      expect(
        (calls.single.arguments as Map<Object?, Object?>)['png'],
        pngBytes,
      );
      expect(result.imageSize, const Size(640, 320));
      expect(result.plainText, 'Hello world');
      expect(result.lines, hasLength(1));

      final line = result.lines.single;
      expect(line.boundsPx, const Rect.fromLTWH(12.5, 20.0, 140.0, 24.0));
      expect(line.confidence, 0.98);
      expect(line.words, hasLength(2));
      expect(line.words.first.text, 'Hello');
      expect(
        line.words.first.boundsPx,
        const Rect.fromLTWH(12.5, 20.0, 60.0, 24.0),
      );
      expect(line.words.first.confidence, 0.99);
      expect(line.words.last.text, 'world');
    });

    test('returns OcrResult.empty when channel returns null', () async {
      setOcrMock((MethodCall call) async => null);

      final result = await engine.recognize(pngBytes);

      expect(result.isEmpty, isTrue);
      expect(result.imageSize, Size.zero);
    });

    test(
      'returns OcrResult.empty on MissingPluginException and PlatformException',
      () async {
        setOcrMock(null);
        expect((await engine.recognize(pngBytes)).isEmpty, isTrue);

        setOcrMock((MethodCall call) async {
          throw PlatformException(code: 'ERR', message: 'decode failed');
        });
        expect((await engine.recognize(pngBytes)).isEmpty, isTrue);
      },
    );

    // Gene - Dec, 16, 2026: verify native errors and timeouts surface as errored OcrResult and recognizeRegion passes region rect
    test(
      'marks OcrResult as errored on PlatformException and TimeoutException',
      () async {
        setOcrMock((MethodCall call) async {
          throw PlatformException(
            code: 'recognize_failed',
            message: 'ANE stall',
          );
        });
        final failed = await engine.recognize(pngBytes);
        expect(failed.isEmpty, isTrue);
        expect(failed.hasError, isTrue);
        expect(failed.errorMessage, isNotNull);

        const shortTimeoutEngine = ChannelOcrEngine(
          timeout: Duration(milliseconds: 20),
        );
        setOcrMock((MethodCall call) async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return <Object?, Object?>{
            'width': 10,
            'height': 10,
            'lines': <Object?>[],
          };
        });
        final timedOut = await shortTimeoutEngine.recognize(pngBytes);
        expect(timedOut.isEmpty, isTrue);
        expect(timedOut.hasError, isTrue);
        expect(timedOut.errorMessage, contains('timed out'));
      },
    );

    test(
      'recognizeRegion sends png bytes and region rect over channel',
      () async {
        final calls = <MethodCall>[];
        setOcrMock((MethodCall call) async {
          calls.add(call);
          return <Object?, Object?>{
            'width': 400,
            'height': 200,
            'lines': <Object?>[
              <Object?, Object?>{
                'text': 'Cropped',
                'x': 20.0,
                'y': 30.0,
                'w': 80.0,
                'h': 18.0,
                'confidence': 0.95,
                'words': <Object?>[],
              },
            ],
          };
        });

        final result = await engine.recognizeRegion(
          pngBytes,
          const Rect.fromLTWH(10, 20, 120, 60),
        );

        expect(calls, hasLength(1));
        expect(calls.single.method, 'recognize');
        final args = calls.single.arguments as Map<Object?, Object?>;
        expect(args['png'], pngBytes);
        expect(args['region'], <String, double>{
          'x': 10.0,
          'y': 20.0,
          'w': 120.0,
          'h': 60.0,
        });
        expect(result.hasError, isFalse);
        expect(result.imageSize, const Size(400, 200));
        expect(result.plainText, 'Cropped');
      },
    );
  });

  group('UnavailableOcrEngine', () {
    test(
      'reports configured unavailable reason and returns empty result',
      () async {
        const engine = UnavailableOcrEngine(
          'OCR is not supported in this build.',
        );

        final status = await engine.availability();
        expect(status.available, isFalse);
        expect(status.reason, 'OCR is not supported in this build.');
        expect(status.languages, isEmpty);

        final result = await engine.recognize(
          Uint8List.fromList(<int>[1, 2, 3]),
        );
        expect(result.isEmpty, isTrue);
        expect(result.imageSize, Size.zero);
      },
    );
  });
}
