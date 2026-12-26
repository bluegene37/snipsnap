import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/services/render_service.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/views/components/annotation_renderer.dart';

Future<String> _writePng(Directory dir, String name, img.Image image) async {
  final path = '${dir.path}/$name';
  await File(path).writeAsBytes(img.encodePng(image));
  return path;
}

img.Image _solidWhite(int w, int h) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  return image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp(
      'snipsnap_spotlight_magnifier_test',
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test(
    '1. single spotlight dims outside pixels and keeps cutout bright',
    () async {
      final path = await _writePng(tempDir, 'white.png', _solidWhite(400, 400));

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 's1',
            tool: CanvasTool.spotlight,
            color: Colors.white,
            strokeWidth: 2,
            borderRadius: 0,
            dimOpacity: 0.60,
            startPoint: const Offset(100, 100),
            endPoint: const Offset(250, 250),
          ),
        ],
        canvasSize: const Size(400, 400),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;

      final inside = decoded.getPixel(175, 175);
      expect(inside.r, greaterThan(250));
      expect(inside.g, greaterThan(250));
      expect(inside.b, greaterThan(250));

      // 255 * (1 - 0.60) = 102
      final outside = decoded.getPixel(30, 30);
      expect(outside.r, inInclusiveRange(96, 108));
      expect(outside.g, inInclusiveRange(96, 108));
      expect(outside.b, inInclusiveRange(96, 108));
    },
  );

  test(
    '2. two spotlights keep both cutouts bright and dim outside only once',
    () async {
      final path = await _writePng(tempDir, 'white.png', _solidWhite(400, 400));

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 's1',
            tool: CanvasTool.spotlight,
            color: Colors.white,
            strokeWidth: 2,
            borderRadius: 0,
            dimOpacity: 0.60,
            startPoint: const Offset(40, 40),
            endPoint: const Offset(140, 140),
          ),
          Annotation(
            id: 's2',
            tool: CanvasTool.spotlight,
            color: Colors.white,
            strokeWidth: 2,
            borderRadius: 0,
            dimOpacity: 0.60,
            startPoint: const Offset(240, 240),
            endPoint: const Offset(340, 340),
          ),
        ],
        canvasSize: const Size(400, 400),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;

      final inFirst = decoded.getPixel(90, 90);
      expect(inFirst.r, greaterThan(250));
      expect(inFirst.g, greaterThan(250));
      expect(inFirst.b, greaterThan(250));

      final inSecond = decoded.getPixel(290, 290);
      expect(inSecond.r, greaterThan(250));
      expect(inSecond.g, greaterThan(250));
      expect(inSecond.b, greaterThan(250));

      // Must be ~102, not double-dimmed (~41).
      final outside = decoded.getPixel(200, 200);
      expect(outside.r, inInclusiveRange(96, 108));
      expect(outside.g, inInclusiveRange(96, 108));
      expect(outside.b, inInclusiveRange(96, 108));
    },
  );

  test(
    '3. ellipse spotlight keeps center bright and dims bounding-box corners',
    () async {
      final path = await _writePng(tempDir, 'white.png', _solidWhite(400, 400));

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 's_ellipse',
            tool: CanvasTool.spotlight,
            color: Colors.white,
            strokeWidth: 2,
            shapeKind: ShapeKind.ellipse,
            dimOpacity: 0.60,
            startPoint: const Offset(100, 100),
            endPoint: const Offset(300, 300),
          ),
        ],
        canvasSize: const Size(400, 400),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;

      final center = decoded.getPixel(200, 200);
      expect(center.r, greaterThan(250));
      expect(center.g, greaterThan(250));
      expect(center.b, greaterThan(250));

      // (105, 105) is inside [100..300] bounding box but outside inscribed circle.
      final corner = decoded.getPixel(105, 105);
      expect(corner.r, inInclusiveRange(96, 108));
      expect(corner.g, inInclusiveRange(96, 108));
      expect(corner.b, inInclusiveRange(96, 108));
    },
  );

  test(
    '4. centered 2.0x circular magnifier doubles a 20px red band to ~40px wide',
    () async {
      final image = _solidWhite(400, 400);
      // 20px wide red vertical band centered at x=200 (x in 190..209).
      img.fillRect(
        image,
        x1: 190,
        y1: 0,
        x2: 209,
        y2: 399,
        color: img.ColorRgb8(255, 0, 0),
      );
      final path = await _writePng(tempDir, 'band.png', image);

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 'm_center',
            tool: CanvasTool.magnifier,
            color: const Color(0xFF2563EB),
            strokeWidth: 4,
            shapeKind: ShapeKind.ellipse,
            magnification: 2.0,
            hasShadow: false,
            startPoint: const Offset(140, 140),
            endPoint: const Offset(260, 260),
          ),
        ],
        canvasSize: const Size(400, 400),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;

      // Original band only reached x=190..209; at 2x around x=200 it covers ~180..220.
      for (final x in [184, 200, 215]) {
        final px = decoded.getPixel(x, 200);
        expect(
          px.r,
          greaterThan(200),
          reason: 'expected magnified red at x=$x',
        );
        expect(px.g, lessThan(80), reason: 'expected magnified red at x=$x');
        expect(px.b, lessThan(80), reason: 'expected magnified red at x=$x');
      }

      // Still inside the 120px lens (140..260), but outside the magnified 40px band.
      for (final x in [165, 235]) {
        final px = decoded.getPixel(x, 200);
        expect(
          px.r,
          greaterThan(240),
          reason: 'expected white inside lens at x=$x',
        );
        expect(
          px.g,
          greaterThan(240),
          reason: 'expected white inside lens at x=$x',
        );
        expect(
          px.b,
          greaterThan(240),
          reason: 'expected white inside lens at x=$x',
        );
      }
    },
  );

  test(
    '5. offset magnifier samples source square and paints leader line',
    () async {
      final image = _solidWhite(400, 400);
      // Bright red square centered at (50, 50).
      img.fillRect(
        image,
        x1: 30,
        y1: 30,
        x2: 69,
        y2: 69,
        color: img.ColorRgb8(255, 0, 0),
      );
      final path = await _writePng(tempDir, 'offset_src.png', image);

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 'm_offset',
            tool: CanvasTool.magnifier,
            color: const Color(0xFF2563EB),
            strokeWidth: 4,
            shapeKind: ShapeKind.ellipse,
            magnification: 2.0,
            hasShadow: false,
            startPoint: const Offset(210, 210),
            endPoint: const Offset(310, 310),
            controlPoint: const Offset(50, 50),
          ),
        ],
        canvasSize: const Size(400, 400),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;

      // Lens center (260, 260) should show the sampled red square.
      final lensCenter = decoded.getPixel(260, 260);
      expect(lensCenter.r, greaterThan(200));
      expect(lensCenter.g, lessThan(80));
      expect(lensCenter.b, lessThan(80));

      // Check that the leader line between (50, 50) and (260, 260) drew blue pixels
      // along the diagonal around (140, 140) .. (170, 170).
      bool foundLeaderPixel = false;
      for (int p = 140; p <= 170; p++) {
        final px = decoded.getPixel(p, p);
        if (px.b > 180 && px.r < 120) {
          foundLeaderPixel = true;
          break;
        }
      }
      expect(
        foundLeaderPixel,
        isTrue,
        reason: 'expected leader line pixels between (50,50) and (260,260)',
      );
    },
  );

  test(
    '6. isHidden skips spotlight, magnifier, and shape on export and hitTest',
    () async {
      final path = await _writePng(tempDir, 'white.png', _solidWhite(400, 400));

      final hiddenSpotlight = Annotation(
        id: 'hs',
        tool: CanvasTool.spotlight,
        color: Colors.white,
        dimOpacity: 0.60,
        isHidden: true,
        startPoint: const Offset(100, 100),
        endPoint: const Offset(200, 200),
      );
      final hiddenMagnifier = Annotation(
        id: 'hm',
        tool: CanvasTool.magnifier,
        color: Colors.blue,
        isHidden: true,
        startPoint: const Offset(220, 220),
        endPoint: const Offset(320, 320),
      );
      final hiddenShape = Annotation(
        id: 'hr',
        tool: CanvasTool.shape,
        color: Colors.red,
        fill: true,
        fillColor: Colors.red,
        isHidden: true,
        startPoint: const Offset(20, 20),
        endPoint: const Offset(80, 80),
      );

      expect(
        AnnotationRenderer.hitTest(hiddenSpotlight, const Offset(150, 150)),
        isFalse,
      );
      expect(
        AnnotationRenderer.hitTest(hiddenMagnifier, const Offset(270, 270)),
        isFalse,
      );
      expect(
        AnnotationRenderer.hitTest(hiddenShape, const Offset(50, 50)),
        isFalse,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [hiddenSpotlight, hiddenMagnifier, hiddenShape],
        canvasSize: const Size(400, 400),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;

      // Outside spotlight area, inside shape area, and inside magnifier area
      // must all remain pure white.
      for (final pt in [
        const Offset(10, 10),
        const Offset(50, 50),
        const Offset(270, 270),
      ]) {
        final px = decoded.getPixel(pt.dx.toInt(), pt.dy.toInt());
        expect(px.r, greaterThan(250));
        expect(px.g, greaterThan(250));
        expect(px.b, greaterThan(250));
      }
    },
  );

  test('7. isLocked still paints normally on export', () async {
    final path = await _writePng(tempDir, 'white.png', _solidWhite(400, 400));

    final bytes = await RenderService.renderFlattenedPng(
      imagePath: path,
      annotations: [
        Annotation(
          id: 'locked_rect',
          tool: CanvasTool.shape,
          color: const Color(0xFFFF0000),
          fill: true,
          fillColor: const Color(0xFFFF0000),
          borderRadius: 0,
          isLocked: true,
          startPoint: const Offset(100, 100),
          endPoint: const Offset(200, 200),
        ),
      ],
      canvasSize: const Size(400, 400),
    );

    expect(bytes, isNotNull);
    final decoded = img.decodePng(bytes!)!;
    final inside = decoded.getPixel(150, 150);
    expect(inside.r, greaterThan(200));
    expect(inside.g, lessThan(80));
  });

  test('8. geometry and hit-test helpers for spotlight and magnifier', () {
    final spotlight = Annotation(
      id: 's',
      tool: CanvasTool.spotlight,
      color: Colors.white,
      shapeKind: ShapeKind.ellipse,
      startPoint: const Offset(100, 100),
      endPoint: const Offset(200, 200),
    );
    expect(AnnotationRenderer.supportsRotation(CanvasTool.spotlight), isTrue);
    expect(AnnotationRenderer.supportsRotation(CanvasTool.magnifier), isFalse);
    expect(
      AnnotationRenderer.boundingRect(spotlight),
      const Rect.fromLTRB(100, 100, 200, 200),
    );
    expect(
      AnnotationRenderer.hitTest(spotlight, const Offset(150, 150)),
      isTrue,
    );
    expect(
      AnnotationRenderer.hitTest(spotlight, const Offset(102, 102)),
      isFalse,
    );

    final magnifier = Annotation(
      id: 'm',
      tool: CanvasTool.magnifier,
      color: Colors.blue,
      shapeKind: ShapeKind.ellipse,
      startPoint: const Offset(200, 200),
      endPoint: const Offset(300, 300),
      controlPoint: const Offset(50, 50),
    );
    expect(
      AnnotationRenderer.magnifierTargetPosition(magnifier),
      const Offset(50, 50),
    );
    expect(
      AnnotationRenderer.magnifierTargetPosition(
        magnifier.copyWith(controlPoint: null),
      ),
      const Offset(250, 250),
    );
    expect(
      AnnotationRenderer.hitTest(magnifier, const Offset(250, 250)),
      isTrue,
    );
    expect(AnnotationRenderer.hitTest(magnifier, const Offset(55, 55)), isTrue);
    expect(
      AnnotationRenderer.hitTest(magnifier, const Offset(120, 120)),
      isFalse,
    );
  });
}
