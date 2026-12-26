// Gene - Dec, 26, 2026: unit tests for TesseractOcrEngine and Linux OcrService routing

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:snipsnap/services/ocr/ocr_service.dart';
import 'package:snipsnap/services/ocr/tesseract_ocr_engine.dart';
import 'package:snipsnap/services/ocr/unavailable_ocr_engine.dart';
import 'package:snipsnap/utils/image_header_parser.dart';

Uint8List _encodeTestPng(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(245, 245, 245));
  return Uint8List.fromList(img.encodePng(image));
}

Future<String> _writeTestPng(Directory dir, String name, int w, int h) async {
  final path = '${dir.path}${Platform.pathSeparator}$name';
  await File(path).writeAsBytes(_encodeTestPng(w, h));
  return path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_tesseract_test_');
  });

  tearDown(() async {
    OcrService.debugIsLinuxOverride = null;
    OcrService.debugIsMacOSOverride = null;
    OcrService.debugIsWindowsOverride = null;
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('TesseractOcrEngine.availability', () {
    test('parses available languages and skips header line', () async {
      String? capturedExe;
      List<String>? capturedArgs;

      final engine = TesseractOcrEngine(
        executable: '/usr/bin/tesseract',
        processRunner: (executable, arguments) async {
          capturedExe = executable;
          capturedArgs = arguments;
          return ProcessResult(
            0,
            0,
            'List of available languages (3):\r\neng\r\n\r\nfra \njpn\n',
            '',
          );
        },
      );

      final avail = await engine.availability();

      expect(capturedExe, '/usr/bin/tesseract');
      expect(capturedArgs, <String>['--list-langs']);
      expect(avail.available, isTrue);
      expect(avail.reason, isNull);
      expect(avail.languages, <String>['eng', 'fra', 'jpn']);
    });

    test('handles case-insensitive header line', () async {
      final engine = TesseractOcrEngine(
        processRunner: (executable, arguments) async => ProcessResult(
          0,
          0,
          'list of available languages in "/usr/share/tesseract":\neng\n',
          '',
        ),
      );

      final avail = await engine.availability();

      expect(avail.available, isTrue);
      expect(avail.languages, <String>['eng']);
    });

    test(
      'returns unavailable when binary is missing (ProcessException)',
      () async {
        final engine = TesseractOcrEngine(
          processRunner: (executable, arguments) async {
            throw const ProcessException('tesseract', <String>['--list-langs']);
          },
        );

        final avail = await engine.availability();

        expect(avail.available, isFalse);
        expect(
          avail.reason,
          'Install tesseract-ocr to enable text recognition on Linux.',
        );
        expect(avail.languages, isEmpty);
      },
    );

    test('returns unavailable when exitCode is non-zero', () async {
      final engine = TesseractOcrEngine(
        processRunner: (executable, arguments) async =>
            ProcessResult(0, 1, '', 'command failed'),
      );

      final avail = await engine.availability();

      expect(avail.available, isFalse);
      expect(
        avail.reason,
        'Install tesseract-ocr to enable text recognition on Linux.',
      );
    });
  });

  group('TesseractOcrEngine.parseTsv', () {
    test('groups words by line in document order and computes union bounds', () {
      const tsv =
          'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
          '1\t1\t0\t0\t0\t0\t0\t0\t400\t200\t-1\t\n'
          '2\t1\t1\t0\t0\t0\t10\t10\t200\t50\t-1\t\n'
          '4\t1\t1\t1\t1\t0\t10\t10\t120\t20\t-1\t\n'
          '5\t1\t1\t1\t1\t1\t10\t12\t40\t18\t90\tHello\n'
          '5\t1\t1\t1\t1\t2\t55\t10\t50\t22\t80\tWorld\n'
          '5\t1\t1\t1\t2\t1\t12\t40\t60\t15\t120\tNext\n'
          '5\t1\t2\t1\t1\t1\t10\t90\t70\t20\t-5\tBlock2\n';

      final result = TesseractOcrEngine.parseTsv(tsv, const Size(400, 200));

      expect(result.hasError, isFalse);
      expect(result.imageSize, const Size(400, 200));
      expect(result.lines, hasLength(3));

      final first = result.lines[0];
      expect(first.text, 'Hello World');
      expect(first.boundsPx, const Rect.fromLTRB(10, 10, 105, 32));
      expect(first.confidence, closeTo(0.85, 1e-6));
      expect(first.words, hasLength(2));
      expect(first.words[0].text, 'Hello');
      expect(first.words[0].boundsPx, const Rect.fromLTWH(10, 12, 40, 18));
      expect(first.words[0].confidence, closeTo(0.90, 1e-6));
      expect(first.words[1].text, 'World');
      expect(first.words[1].boundsPx, const Rect.fromLTWH(55, 10, 50, 22));
      expect(first.words[1].confidence, closeTo(0.80, 1e-6));

      final second = result.lines[1];
      expect(second.text, 'Next');
      expect(second.boundsPx, const Rect.fromLTWH(12, 40, 60, 15));
      expect(second.confidence, 1.0);

      final third = result.lines[2];
      expect(third.text, 'Block2');
      expect(third.boundsPx, const Rect.fromLTWH(10, 90, 70, 20));
      expect(third.confidence, 0.0);
    });

    test('skips empty text, non-positive sizes, and malformed rows', () {
      const tsv =
          'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
          '5\t1\t1\t1\t1\t1\t10\t10\t40\t15\t95\t   \n'
          '5\t1\t1\t1\t1\t2\t10\t10\t0\t15\t95\tZeroW\n'
          '5\t1\t1\t1\t1\t3\t10\t10\t40\t-2\t95\tNegH\n'
          '5\t1\t1\n'
          '5\t1\t1\t1\t1\t4\tbad\t10\t40\t15\t95\tBadCoord\n'
          '5\t1\t1\t1\t1\t5\t20\t30\t50\t16\t75\tValid\n';

      final result = TesseractOcrEngine.parseTsv(tsv, const Size(100, 100));

      expect(result.lines, hasLength(1));
      expect(result.lines.single.text, 'Valid');
      expect(result.lines.single.confidence, closeTo(0.75, 1e-6));
    });

    test('uses header column mapping and supports positional fallback', () {
      const reorderedHeaderTsv =
          'text\tconf\theight\twidth\ttop\tleft\tline_num\tpar_num\tblock_num\tpage_num\tword_num\tlevel\n'
          'HeaderMapped\t88\t14\t64\t22\t18\t1\t1\t1\t1\t1\t5\n';

      final mapped = TesseractOcrEngine.parseTsv(
        reorderedHeaderTsv,
        const Size(200, 100),
      );
      expect(mapped.lines, hasLength(1));
      expect(mapped.lines.single.text, 'HeaderMapped');
      expect(mapped.lines.single.boundsPx, const Rect.fromLTWH(18, 22, 64, 14));
      expect(mapped.lines.single.confidence, closeTo(0.88, 1e-6));

      const headlessTsv = '5\t1\t1\t1\t1\t1\t5\t6\t30\t12\t60\tPositional\n';
      final positional = TesseractOcrEngine.parseTsv(
        headlessTsv,
        const Size(120, 80),
      );
      expect(positional.lines, hasLength(1));
      expect(positional.lines.single.text, 'Positional');
      expect(
        positional.lines.single.boundsPx,
        const Rect.fromLTWH(5, 6, 30, 12),
      );
      expect(positional.lines.single.confidence, closeTo(0.60, 1e-6));
    });
  });

  group('TesseractOcrEngine.recognize', () {
    test('returns OcrResult.empty immediately for empty bytes', () async {
      var called = false;
      final engine = TesseractOcrEngine(
        processRunner: (executable, arguments) async {
          called = true;
          return ProcessResult(0, 0, '', '');
        },
      );

      final result = await engine.recognize(Uint8List(0));

      expect(called, isFalse);
      expect(result.isEmpty, isTrue);
      expect(result.hasError, isFalse);
      expect(result.imageSize, Size.zero);
    });

    test('writes temp PNG, runs tesseract TSV, and deletes temp file', () async {
      final pngBytes = _encodeTestPng(160, 90);
      String? capturedTempPath;
      List<String>? capturedArgs;
      Uint8List? tempBytesDuringRun;

      final engine = TesseractOcrEngine(
        processRunner: (executable, arguments) async {
          capturedArgs = arguments;
          capturedTempPath = arguments.first;
          tempBytesDuringRun = await File(capturedTempPath!).readAsBytes();
          return ProcessResult(
            0,
            0,
            'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
                '5\t1\t1\t1\t1\t1\t12\t18\t70\t20\t92\tSnipSnap\n',
            '',
          );
        },
      );

      final result = await engine.recognize(pngBytes);

      expect(capturedTempPath, isNotNull);
      expect(capturedArgs, <String>[
        capturedTempPath!,
        'stdout',
        '--psm',
        '3',
        'tsv',
      ]);
      expect(tempBytesDuringRun, pngBytes);
      expect(File(capturedTempPath!).existsSync(), isFalse);
      expect(result.hasError, isFalse);
      expect(result.imageSize, const Size(160, 90));
      expect(result.plainText, 'SnipSnap');
      expect(result.lines.single.boundsPx, const Rect.fromLTWH(12, 18, 70, 20));
    });

    test('cleans up temp file and returns error on ProcessException', () async {
      final pngBytes = _encodeTestPng(64, 48);
      String? capturedTempPath;

      final engine = TesseractOcrEngine(
        processRunner: (executable, arguments) async {
          capturedTempPath = arguments.first;
          throw const ProcessException('tesseract', <String>[]);
        },
      );

      final result = await engine.recognize(pngBytes);

      expect(capturedTempPath, isNotNull);
      expect(File(capturedTempPath!).existsSync(), isFalse);
      expect(result.hasError, isTrue);
      expect(
        result.errorMessage,
        'Install tesseract-ocr to enable text recognition on Linux.',
      );
    });

    test(
      'cleans up temp file and returns error on non-zero exitCode',
      () async {
        final pngBytes = _encodeTestPng(64, 48);
        String? capturedTempPath;

        final engine = TesseractOcrEngine(
          processRunner: (executable, arguments) async {
            capturedTempPath = arguments.first;
            return ProcessResult(0, 2, '', 'failed');
          },
        );

        final result = await engine.recognize(pngBytes);

        expect(capturedTempPath, isNotNull);
        expect(File(capturedTempPath!).existsSync(), isFalse);
        expect(result.hasError, isTrue);
        expect(result.errorMessage, 'Tesseract OCR failed (exit 2).');
      },
    );
  });

  group('OcrService Linux routing and region crop round-trip', () {
    test('selects TesseractOcrEngine when debugIsLinuxOverride is true', () {
      OcrService.debugIsMacOSOverride = false;
      OcrService.debugIsWindowsOverride = false;
      OcrService.debugIsLinuxOverride = true;

      final linuxService = OcrService();
      expect(linuxService.engine, isA<TesseractOcrEngine>());

      OcrService.debugIsLinuxOverride = false;
      final unsupportedService = OcrService();
      expect(unsupportedService.engine, isA<UnavailableOcrEngine>());
    });

    test(
      'crops region in Dart and offsets Tesseract coordinates back to full image',
      () async {
        OcrService.debugIsMacOSOverride = false;
        OcrService.debugIsWindowsOverride = false;
        OcrService.debugIsLinuxOverride = true;

        final imagePath = await _writeTestPng(tempDir, 'full.png', 300, 200);
        ({int width, int height})? croppedDimensions;
        var listLangsCalls = 0;

        final engine = TesseractOcrEngine(
          processRunner: (executable, arguments) async {
            if (arguments.contains('--list-langs')) {
              listLangsCalls++;
              return ProcessResult(
                0,
                0,
                'List of available languages (1):\neng\n',
                '',
              );
            }
            final cropFileBytes = await File(arguments.first).readAsBytes();
            croppedDimensions = ImageHeaderParser.parseHeaderBytes(
              cropFileBytes,
            );
            return ProcessResult(
              0,
              0,
              'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext\n'
                  '5\t1\t1\t1\t1\t1\t10\t5\t30\t12\t90\tCropped\n'
                  '5\t1\t1\t1\t1\t2\t44\t7\t26\t10\t80\tText\n',
              '',
            );
          },
        );

        final service = OcrService(engine: engine);
        final result = await service.recognizeCapture(
          imagePath: imagePath,
          cacheKey: 'linux_crop_test',
          regionPx: const Rect.fromLTWH(40, 20, 120, 60),
        );

        expect(listLangsCalls, 1);
        expect(croppedDimensions, (width: 120, height: 60));
        expect(result.hasError, isFalse);
        expect(result.imageSize, const Size(300, 200));
        expect(result.plainText, 'Cropped Text');
        expect(result.lines, hasLength(1));

        final line = result.lines.single;
        expect(line.boundsPx, const Rect.fromLTRB(50, 25, 110, 37));
        expect(line.words[0].boundsPx, const Rect.fromLTWH(50, 25, 30, 12));
        expect(line.words[1].boundsPx, const Rect.fromLTWH(84, 27, 26, 10));
      },
    );
  });
}
