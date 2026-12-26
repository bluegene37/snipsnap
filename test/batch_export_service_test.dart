import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/batch_export_service.dart';
import 'package:snipsnap/services/pdf_export_service.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/views/dialogs/save_as_dialog.dart';

Uint8List _createSolidPngBytes(
  int width,
  int height, {
  int r = 40,
  int g = 100,
  int b = 180,
}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(image));
}

Future<String> _writePngFile(
  Directory dir,
  String name,
  int width,
  int height, {
  int r = 40,
  int g = 100,
  int b = 180,
}) async {
  final filePath = p.join(dir.path, name);
  await File(
    filePath,
  ).writeAsBytes(_createSolidPngBytes(width, height, r: r, g: g, b: b));
  return filePath;
}

Annotation _redRectangleAnnotation() {
  return Annotation(
    id: 'rect-1',
    tool: CanvasTool.shape,
    shapeKind: ShapeKind.rectangle,
    color: const Color(0xFFFF0000),
    fill: true,
    fillColor: const Color(0xFFFF0000),
    strokeWidth: 4.0,
    rect: const Rect.fromLTWH(10, 10, 40, 40),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_batch_export_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('PdfExportService.generateMultiPagePdf', () {
    test('throws ArgumentError when pageImageBytes is empty', () async {
      expect(
        () => PdfExportService.generateMultiPagePdf(pageImageBytes: const []),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError when any page contains invalid bytes', () async {
      final validPng = _createSolidPngBytes(120, 80);
      expect(
        () => PdfExportService.generateMultiPagePdf(
          pageImageBytes: [
            validPng,
            Uint8List.fromList([1, 2, 3, 4]),
          ],
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('compiles multiple images into one valid PDF document', () async {
      final page1 = _createSolidPngBytes(300, 150, r: 255, g: 0, b: 0);
      final page2 = _createSolidPngBytes(150, 300, r: 0, g: 255, b: 0);
      final page3 = _createSolidPngBytes(200, 200, r: 0, g: 0, b: 255);

      final singlePdf = await PdfExportService.generatePdf(
        imageBytes: page1,
        pageSize: PdfPageSize.fitImage,
        margin: PdfMargin.none,
      );
      final multiPdf = await PdfExportService.generateMultiPagePdf(
        pageImageBytes: [page1, page2, page3],
        pageSize: PdfPageSize.fitImage,
        margin: PdfMargin.none,
      );

      expect(ascii.decode(multiPdf.sublist(0, 5)), '%PDF-');
      expect(multiPdf.length, greaterThan(singlePdf.length));
    });

    test('supports A4 and Letter with standard and none margins', () async {
      final wide = _createSolidPngBytes(400, 200);
      final tall = _createSolidPngBytes(200, 400);

      final a4Bytes = await PdfExportService.generateMultiPagePdf(
        pageImageBytes: [wide, tall],
        pageSize: PdfPageSize.a4,
        margin: PdfMargin.standard,
      );
      final letterBytes = await PdfExportService.generateMultiPagePdf(
        pageImageBytes: [tall, wide],
        pageSize: PdfPageSize.letter,
        margin: PdfMargin.none,
      );

      expect(ascii.decode(a4Bytes.sublist(0, 5)), '%PDF-');
      expect(ascii.decode(letterBytes.sublist(0, 5)), '%PDF-');
    });
  });

  group('BatchExportService filename helpers', () {
    test('sanitizeFileBaseName strips illegal chars, extensions, spaces', () {
      expect(
        BatchExportService.sanitizeFileBaseName('My Screen: Shot?.png'),
        'My_Screen_Shot',
      );
      expect(
        BatchExportService.sanitizeFileBaseName(r'a\b/c*d"e<f>g|h.JPEG'),
        'abcdefgh',
      );
      expect(
        BatchExportService.sanitizeFileBaseName('  report___final   v2.pdf  '),
        'report_final_v2',
      );
      expect(BatchExportService.sanitizeFileBaseName('???.jpg'), 'screenshot');
      expect(
        BatchExportService.sanitizeFileBaseName(
          '   ',
          fallback: 'snipsnap_export',
        ),
        'snipsnap_export',
      );
    });

    test('uniqueFilePath avoids overwriting existing files', () async {
      final first = BatchExportService.uniqueFilePath(
        tempDir.path,
        'capture',
        'png',
      );
      expect(first, p.join(tempDir.path, 'capture.png'));

      await File(first).writeAsBytes([1, 2, 3]);
      final second = BatchExportService.uniqueFilePath(
        tempDir.path,
        'capture',
        'png',
      );
      expect(second, p.join(tempDir.path, 'capture_2.png'));

      await File(second).writeAsBytes([4, 5, 6]);
      final third = BatchExportService.uniqueFilePath(
        tempDir.path,
        'capture',
        'png',
      );
      expect(third, p.join(tempDir.path, 'capture_3.png'));
    });
  });

  group('BatchExportService.exportCaptures', () {
    test('returns error when no exportable image captures exist', () async {
      final videoPath = await _writePngFile(tempDir, 'clip.mp4', 100, 100);
      final outDir = p.join(tempDir.path, 'nested', 'out');

      final items = [
        CaptureItem(
          id: 'vid-1',
          filePath: videoPath,
          title: 'Video',
          createdAt: DateTime(2026, 12, 26),
          mediaType: CaptureMediaType.video,
        ),
        CaptureItem(
          id: 'missing-1',
          filePath: p.join(tempDir.path, 'does_not_exist.png'),
          title: 'Missing',
          createdAt: DateTime(2026, 12, 26),
        ),
      ];

      final result = await BatchExportService.exportCaptures(
        items: items,
        options: BatchExportOptions(
          mode: BatchExportMode.folderImages,
          outputDirectory: outDir,
        ),
        editorCanvasSize: const Size(800, 600),
      );

      expect(result.isSuccess, isFalse);
      expect(result.exportedPaths, isEmpty);
      expect(result.skippedCount, 2);
      expect(result.cancelled, isFalse);
      expect(result.errorMessage, 'No exportable images selected.');
      expect(Directory(outDir).existsSync(), isTrue);
    });

    test(
      'exports PNG folder images sequentially with progress and collision safety',
      () async {
        final src1 = await _writePngFile(tempDir, 'src1.png', 100, 80);
        final src2 = await _writePngFile(tempDir, 'src2.png', 120, 90);
        final videoPath = await _writePngFile(tempDir, 'vid.mp4', 50, 50);
        final outDir = p.join(tempDir.path, 'out_png');

        final items = [
          CaptureItem(
            id: '1',
            filePath: src1,
            title: 'First Shot.png',
            createdAt: DateTime(2026, 12, 26),
            width: 100,
            height: 80,
          ),
          CaptureItem(
            id: 'vid',
            filePath: videoPath,
            title: 'Skip Me',
            createdAt: DateTime(2026, 12, 26),
            mediaType: CaptureMediaType.video,
          ),
          CaptureItem(
            id: '2',
            filePath: src2,
            title: 'Second:Shot',
            createdAt: DateTime(2026, 12, 26),
            width: 120,
            height: 90,
          ),
        ];

        final progressCalls = <(int, int)>[];
        final firstRun = await BatchExportService.exportCaptures(
          items: items,
          options: BatchExportOptions(
            mode: BatchExportMode.folderImages,
            format: SaveFormat.png,
            outputDirectory: outDir,
          ),
          editorCanvasSize: const Size(800, 600),
          onProgress: (completed, total) =>
              progressCalls.add((completed, total)),
        );

        expect(firstRun.isSuccess, isTrue);
        expect(firstRun.skippedCount, 1);
        expect(firstRun.exportedPaths, [
          p.join(outDir, '01_First_Shot.png'),
          p.join(outDir, '02_SecondShot.png'),
        ]);
        expect(progressCalls, [(1, 2), (2, 2)]);
        for (final filePath in firstRun.exportedPaths) {
          expect(File(filePath).existsSync(), isTrue);
        }

        // Running again into the same directory should suffix _2 instead of overwriting.
        final secondRun = await BatchExportService.exportCaptures(
          items: items,
          options: BatchExportOptions(
            mode: BatchExportMode.folderImages,
            format: SaveFormat.png,
            outputDirectory: outDir,
          ),
          editorCanvasSize: const Size(800, 600),
        );

        expect(secondRun.isSuccess, isTrue);
        expect(secondRun.exportedPaths, [
          p.join(outDir, '01_First_Shot_2.png'),
          p.join(outDir, '02_SecondShot_2.png'),
        ]);
      },
    );

    test('exports JPG folder images with JPEG encoding', () async {
      final src1 = await _writePngFile(tempDir, 'src1.png', 100, 80);
      final outDir = p.join(tempDir.path, 'out_jpg');

      final clampedLow = BatchExportOptions(
        mode: BatchExportMode.folderImages,
        format: SaveFormat.jpg,
        jpgQuality: 10,
        outputDirectory: outDir,
      );
      final clampedHigh = BatchExportOptions(
        mode: BatchExportMode.folderImages,
        format: SaveFormat.jpg,
        jpgQuality: 150,
        outputDirectory: outDir,
      );
      expect(clampedLow.jpgQuality, 30);
      expect(clampedHigh.jpgQuality, 100);

      final items = [
        CaptureItem(
          id: '1',
          filePath: src1,
          title: 'Photo One',
          createdAt: DateTime(2026, 12, 26),
          width: 100,
          height: 80,
        ),
      ];

      final result = await BatchExportService.exportCaptures(
        items: items,
        options: BatchExportOptions(
          mode: BatchExportMode.folderImages,
          format: SaveFormat.jpg,
          jpgQuality: 85,
          outputDirectory: outDir,
        ),
        editorCanvasSize: const Size(800, 600),
      );

      expect(result.isSuccess, isTrue);
      expect(result.exportedPaths, [p.join(outDir, '01_Photo_One.jpg')]);
      final bytes = await File(result.exportedPaths.single).readAsBytes();
      expect(bytes[0], 0xFF);
      expect(bytes[1], 0xD8);
    });

    test('exports multi-page PDF into unique sanitized path', () async {
      final src1 = await _writePngFile(tempDir, 'p1.png', 120, 80, r: 220);
      final src2 = await _writePngFile(tempDir, 'p2.png', 80, 120, g: 220);
      final outDir = p.join(tempDir.path, 'out_pdf');

      final items = [
        CaptureItem(
          id: '1',
          filePath: src1,
          title: 'Page 1',
          createdAt: DateTime(2026, 12, 26),
          width: 120,
          height: 80,
        ),
        CaptureItem(
          id: '2',
          filePath: src2,
          title: 'Page 2',
          createdAt: DateTime(2026, 12, 26),
          width: 80,
          height: 120,
        ),
      ];

      final progressCalls = <(int, int)>[];
      final result = await BatchExportService.exportCaptures(
        items: items,
        options: BatchExportOptions(
          mode: BatchExportMode.multiPagePdf,
          outputDirectory: outDir,
          pdfFileName: 'Team:Review.pdf',
          pdfPageSize: PdfPageSize.a4,
          pdfMargin: PdfMargin.standard,
        ),
        editorCanvasSize: const Size(800, 600),
        onProgress: (c, t) => progressCalls.add((c, t)),
      );

      expect(result.isSuccess, isTrue);
      expect(result.exportedPaths, [p.join(outDir, 'TeamReview.pdf')]);
      expect(progressCalls, [(1, 2), (2, 2)]);

      final pdfBytes = await File(result.exportedPaths.single).readAsBytes();
      expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');
    });

    test(
      'honors includeAnnotations and includeFraming (including auto edge inset)',
      () async {
        final src = await _writePngFile(
          tempDir,
          'annotated.png',
          100,
          100,
          r: 20,
          g: 40,
          b: 60,
        );
        final outDir = p.join(tempDir.path, 'out_render');

        final item = CaptureItem(
          id: '1',
          filePath: src,
          title: 'Styled',
          createdAt: DateTime(2026, 12, 26),
          width: 100,
          height: 100,
          annotations: [_redRectangleAnnotation()],
          framing: CanvasFraming(
            enabled: true,
            backdropKind: FramingBackdropKind.solid,
            solidColor: const Color(0xFF101010),
            padding: 24,
            inset: 12,
            cornerRadius: 0,
            shadowPreset: FramingShadowPreset.none,
          ),
        );

        final withBoth = await BatchExportService.exportCaptures(
          items: [item],
          options: BatchExportOptions(
            mode: BatchExportMode.folderImages,
            includeAnnotations: true,
            includeFraming: true,
            outputDirectory: outDir,
          ),
          editorCanvasSize: const Size(100, 100),
        );
        expect(withBoth.isSuccess, isTrue);
        final decodedFramed = img.decodeImage(
          await File(withBoth.exportedPaths.single).readAsBytes(),
        )!;
        // Padding (24 * 2) + inset (12 * 2) expands output beyond 100x100.
        expect(decodedFramed.width, greaterThan(100));
        expect(decodedFramed.height, greaterThan(100));

        // Disabling both exports the raw 100x100 image untouched.
        final rawOnly = await BatchExportService.exportCaptures(
          items: [item],
          options: BatchExportOptions(
            mode: BatchExportMode.folderImages,
            includeAnnotations: false,
            includeFraming: false,
            outputDirectory: outDir,
          ),
          editorCanvasSize: const Size(100, 100),
        );
        expect(rawOnly.isSuccess, isTrue);
        final decodedRaw = img.decodeImage(
          await File(rawOnly.exportedPaths.single).readAsBytes(),
        )!;
        expect(decodedRaw.width, 100);
        expect(decodedRaw.height, 100);
        final pixel = decodedRaw.getPixel(25, 25);
        expect(pixel.r.toInt(), 20);
        expect(pixel.g.toInt(), 40);
        expect(pixel.b.toInt(), 60);
      },
    );

    test(
      'cancellation stops folderImages after written items and writes nothing for multiPagePdf',
      () async {
        final src1 = await _writePngFile(tempDir, 'c1.png', 80, 80);
        final src2 = await _writePngFile(tempDir, 'c2.png', 80, 80);
        final items = [
          CaptureItem(
            id: '1',
            filePath: src1,
            title: 'One',
            createdAt: DateTime(2026, 12, 26),
            width: 80,
            height: 80,
          ),
          CaptureItem(
            id: '2',
            filePath: src2,
            title: 'Two',
            createdAt: DateTime(2026, 12, 26),
            width: 80,
            height: 80,
          ),
        ];

        final folderOut = p.join(tempDir.path, 'cancel_folder');
        var folderCompleted = 0;
        final folderCancel = await BatchExportService.exportCaptures(
          items: items,
          options: BatchExportOptions(
            mode: BatchExportMode.folderImages,
            outputDirectory: folderOut,
          ),
          editorCanvasSize: const Size(80, 80),
          onProgress: (c, _) => folderCompleted = c,
          isCancelled: () => folderCompleted >= 1,
        );

        expect(folderCancel.cancelled, isTrue);
        expect(folderCancel.isSuccess, isFalse);
        expect(folderCancel.exportedPaths, [p.join(folderOut, '01_One.png')]);
        expect(File(p.join(folderOut, '02_Two.png')).existsSync(), isFalse);

        final pdfOut = p.join(tempDir.path, 'cancel_pdf');
        var pdfCompleted = 0;
        final pdfCancel = await BatchExportService.exportCaptures(
          items: items,
          options: BatchExportOptions(
            mode: BatchExportMode.multiPagePdf,
            outputDirectory: pdfOut,
            pdfFileName: 'should_not_exist',
          ),
          editorCanvasSize: const Size(80, 80),
          onProgress: (c, _) => pdfCompleted = c,
          isCancelled: () => pdfCompleted >= 1,
        );

        expect(pdfCancel.cancelled, isTrue);
        expect(pdfCancel.isSuccess, isFalse);
        expect(pdfCancel.exportedPaths, isEmpty);
        expect(
          File(p.join(pdfOut, 'should_not_exist.pdf')).existsSync(),
          isFalse,
        );
      },
    );

    test(
      'null render advances onProgress to total in folderImages mode',
      () async {
        final validPath = await _writePngFile(tempDir, 'valid.png', 80, 80);
        final corruptPath = p.join(tempDir.path, 'corrupt.png');
        await File(corruptPath).writeAsBytes([1, 2, 3, 4]);
        final outDir = p.join(tempDir.path, 'null_render_out');

        final items = [
          CaptureItem(
            id: 'ok',
            filePath: validPath,
            title: 'Valid',
            createdAt: DateTime(2026, 12, 26),
            width: 80,
            height: 80,
          ),
          CaptureItem(
            id: 'bad',
            filePath: corruptPath,
            title: 'Corrupt',
            createdAt: DateTime(2026, 12, 26),
            width: 80,
            height: 80,
            annotations: [_redRectangleAnnotation()],
          ),
        ];

        final progressCalls = <(int, int)>[];
        final result = await BatchExportService.exportCaptures(
          items: items,
          options: BatchExportOptions(
            mode: BatchExportMode.folderImages,
            outputDirectory: outDir,
          ),
          editorCanvasSize: const Size(80, 80),
          onProgress: (c, t) => progressCalls.add((c, t)),
        );

        expect(result.isSuccess, isTrue);
        expect(result.skippedCount, 1);
        expect(result.exportedPaths, [p.join(outDir, '01_Valid.png')]);
        expect(progressCalls, [(1, 2), (2, 2)]);
      },
    );

    test(
      'cancellation after PDF generation prevents writing the PDF file',
      () async {
        final src = await _writePngFile(tempDir, 'single.png', 80, 80);
        final outDir = p.join(tempDir.path, 'cancel_after_pdf');
        final items = [
          CaptureItem(
            id: '1',
            filePath: src,
            title: 'Single',
            createdAt: DateTime(2026, 12, 26),
            width: 80,
            height: 80,
          ),
        ];

        var cancelChecks = 0;
        final result = await BatchExportService.exportCaptures(
          items: items,
          options: BatchExportOptions(
            mode: BatchExportMode.multiPagePdf,
            outputDirectory: outDir,
            pdfFileName: 'never_written',
          ),
          editorCanvasSize: const Size(80, 80),
          // 1st check: loop start, 2nd check: before PDF generation, 3rd check: after PDF generation.
          isCancelled: () {
            cancelChecks++;
            return cancelChecks >= 3;
          },
        );

        expect(cancelChecks, 3);
        expect(result.cancelled, isTrue);
        expect(result.isSuccess, isFalse);
        expect(result.exportedPaths, isEmpty);
        expect(File(p.join(outDir, 'never_written.pdf')).existsSync(), isFalse);
      },
    );
  });
}
