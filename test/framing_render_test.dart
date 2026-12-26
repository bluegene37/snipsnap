import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/services/render_service.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/framing_layout.dart';
import 'package:snipsnap/views/components/framing_renderer.dart';

Future<String> _writeSolidPng(
  Directory dir,
  String name,
  int w,
  int h, {
  int r = 255,
  int g = 255,
  int b = 255,
}) async {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  final path = '${dir.path}/$name';
  await File(path).writeAsBytes(img.encodePng(image));
  return path;
}

Uint8List _encodeSolidPng(int w, int h, {int r = 0, int g = 255, int b = 0}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_framing_render');
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  test(
    '1. gradient backdrop paints preset linear gradient around image',
    () async {
      final path = await _writeSolidPng(tempDir, 'src.png', 200, 100);
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.gradient,
        presetBackdropId: 'aurora_violet',
        padding: 40,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(400, 400),
        framing: framing,
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      expect(decoded.width, 280);
      expect(decoded.height, 180);

      // Aurora Violet goes from #8B5CF6 (topLeft) to #EC4899 (bottomRight).
      final topLeft = decoded.getPixel(4, 4);
      expect(topLeft.a, 255);
      expect(topLeft.r, inInclusiveRange(120, 165));
      expect(topLeft.g, inInclusiveRange(75, 115));
      expect(topLeft.b, greaterThan(220));

      final bottomRight = decoded.getPixel(275, 175);
      expect(bottomRight.a, 255);
      expect(bottomRight.r, greaterThan(215));
      expect(bottomRight.g, inInclusiveRange(55, 95));
      expect(bottomRight.b, inInclusiveRange(135, 175));
    },
  );

  test('2. mesh backdrop paints base color layered with radial spots', () async {
    final path = await _writeSolidPng(tempDir, 'src.png', 200, 100);
    final framing = CanvasFraming(
      enabled: true,
      backdropKind: FramingBackdropKind.mesh,
      presetBackdropId: 'emerald_sky',
      padding: 40,
      cornerRadius: 0,
      shadowPreset: FramingShadowPreset.none,
      rimBorderWidth: 0,
    );

    final bytes = await RenderService.renderFlattenedPng(
      imagePath: path,
      annotations: const [],
      canvasSize: const Size(400, 400),
      framing: framing,
    );

    expect(bytes, isNotNull);
    final decoded = img.decodePng(bytes!)!;
    expect(decoded.width, 280);
    expect(decoded.height, 180);

    // Emerald Sky mesh has green spot near top-left and blue spot near bottom-right.
    final topLeft = decoded.getPixel(10, 10);
    expect(topLeft.a, 255);
    expect(topLeft.g, greaterThan(topLeft.r + 60));

    final bottomRight = decoded.getPixel(270, 170);
    expect(bottomRight.a, 255);
    expect(bottomRight.b, greaterThan(bottomRight.r + 80));
  });

  test(
    '3. transparent backdrop preserves true alpha in export padding',
    () async {
      final path = await _writeSolidPng(tempDir, 'src.png', 200, 100);
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.transparent,
        padding: 40,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(400, 400),
        framing: framing,
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      expect(decoded.width, 280);
      expect(decoded.height, 180);

      final outer = decoded.getPixel(5, 5);
      expect(outer.a, 0);

      final center = decoded.getPixel(140, 90);
      expect(center.a, 255);
      expect(center.r, 255);
      expect(center.g, 255);
      expect(center.b, 255);
    },
  );

  test('4. 16:9 aspect ratio pads output width and centers card', () async {
    final path = await _writeSolidPng(
      tempDir,
      'square.png',
      200,
      200,
      r: 0,
      g: 0,
      b: 255,
    );
    final framing = CanvasFraming(
      enabled: true,
      backdropKind: FramingBackdropKind.solid,
      solidColor: const Color(0xFF101010),
      aspectRatio: FramingAspectRatio.ratio16x9,
      padding: 40,
      cornerRadius: 0,
      shadowPreset: FramingShadowPreset.none,
      rimBorderWidth: 0,
    );
    final layout = FramingLayout.compute(
      imageSize: const Size(200, 200),
      framing: framing,
    );

    final bytes = await RenderService.renderFlattenedPng(
      imagePath: path,
      annotations: const [],
      canvasSize: const Size(400, 400),
      framing: framing,
    );

    expect(bytes, isNotNull);
    final decoded = img.decodePng(bytes!)!;
    expect(decoded.width, layout.outputSize.width.round());
    expect(decoded.height, layout.outputSize.height.round());
    expect((decoded.width / decoded.height - 16 / 9).abs(), lessThan(0.01));

    // Left margin should be backdrop (#101010), center should be blue image.
    final leftBackdrop = decoded.getPixel(20, decoded.height ~/ 2);
    expect(leftBackdrop.r, 0x10);
    expect(leftBackdrop.b, 0x10);

    final center = decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2);
    expect(center.b, 255);
    expect(center.r, 0);
  });

  test(
    '5. macOS Dark chrome renders titlebar fill and red/yellow/green traffic lights',
    () async {
      final path = await _writeSolidPng(tempDir, 'src.png', 400, 200);
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.solid,
        solidColor: const Color(0xFF000000),
        windowChrome: FramingWindowChrome.macOsDark,
        windowTitle: 'Snip',
        padding: 40,
        cornerRadius: 12,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(600, 400),
        framing: framing,
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      // unitScale = 1.0, cardLeft = 40, cardTop = 40, titlebarHeight = 36.
      final barBg = decoded.getPixel(40 + 100, 40 + 18);
      expect(barBg.r, 0x23);
      expect(barBg.g, 0x24);
      expect(barBg.b, 0x28);

      final redDot = decoded.getPixel(40 + 16, 40 + 18);
      expect(redDot.r, 0xFF);
      expect(redDot.g, inInclusiveRange(0x55, 0x68));
      expect(redDot.b, inInclusiveRange(0x4D, 0x60));

      final yellowDot = decoded.getPixel(40 + 34, 40 + 18);
      expect(yellowDot.r, 0xFF);
      expect(yellowDot.g, inInclusiveRange(0xB4, 0xC6));
      expect(yellowDot.b, inInclusiveRange(0x25, 0x38));

      final greenDot = decoded.getPixel(40 + 52, 40 + 18);
      expect(greenDot.r, inInclusiveRange(0x20, 0x32));
      expect(greenDot.g, inInclusiveRange(0xC0, 0xD2));
      expect(greenDot.b, inInclusiveRange(0x36, 0x48));
    },
  );

  test(
    '6. Windows Light and Browser Minimal chromes render expected titlebars',
    () async {
      final path = await _writeSolidPng(tempDir, 'src.png', 500, 200);

      // Windows Light
      final winFraming = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.solid,
        solidColor: const Color(0xFF000000),
        windowChrome: FramingWindowChrome.windowsLight,
        windowTitle: 'Report',
        padding: 40,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );
      final winBytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(600, 400),
        framing: winFraming,
      );
      final winImg = img.decodePng(winBytes!)!;
      // Titlebar fill #F3F4F6 at center-ish top
      final winBg = winImg.getPixel(40 + 250, 40 + 10);
      expect(winBg.r, 0xF3);
      expect(winBg.g, 0xF4);
      expect(winBg.b, 0xF6);

      // Close X glyph on the right side of the titlebar should have dark pixels.
      var darkClosePixels = 0;
      for (var y = 40 + 8; y <= 40 + 28; y++) {
        for (var x = 40 + 500 - 34; x <= 40 + 500 - 6; x++) {
          final p = winImg.getPixel(x, y);
          if (p.r < 140 && p.g < 140 && p.b < 140) {
            darkClosePixels++;
          }
        }
      }
      expect(darkClosePixels, greaterThan(4));

      // Browser Minimal
      final browserFraming = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.solid,
        solidColor: const Color(0xFF000000),
        windowChrome: FramingWindowChrome.browserMinimal,
        windowTitle: '',
        padding: 40,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );
      final browserBytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(600, 400),
        framing: browserFraming,
      );
      final browserImg = img.decodePng(browserBytes!)!;
      // Titlebar fill #F4F4F5 outside the centered address pill
      final barOuter = browserImg.getPixel(40 + 80, 40 + 18);
      expect(barOuter.r, 0xF4);
      expect(barOuter.g, 0xF4);
      expect(barOuter.b, 0xF5);

      // Inside the centered address pill (white #FFFFFF away from centered text)
      final pillInner = browserImg.getPixel(40 + 250 - 105, 40 + 18);
      expect(pillInner.r, 255);
      expect(pillInner.g, 255);
      expect(pillInner.b, 255);

      // Centered 'snipsnap.local' text (#52525B) inside the pill
      var textPixels = 0;
      for (var y = 40 + 11; y <= 40 + 25; y++) {
        for (var x = 40 + 250 - 40; x <= 40 + 250 + 40; x++) {
          final p = browserImg.getPixel(x, y);
          if (p.r < 120 && p.g < 120 && p.b < 130) {
            textPixels++;
          }
        }
      }
      expect(textPixels, greaterThan(10));
    },
  );

  test(
    '7. inset margin fills with autoEdgeColor around screenshot content',
    () async {
      final path = await _writeSolidPng(
        tempDir,
        'blue.png',
        200,
        200,
        r: 0,
        g: 0,
        b: 255,
      );
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.solid,
        solidColor: const Color(0xFF101010),
        padding: 30,
        inset: 20,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(400, 400),
        framing: framing,
        autoEdgeColor: const Color(0xFF12AB34),
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      expect(decoded.width, 300);
      expect(decoded.height, 300);

      // Padding pixel at (10, 150) -> solid backdrop
      final padPx = decoded.getPixel(10, 150);
      expect(padPx.r, 0x10);

      // Inset margin pixel at (40, 150) -> autoEdgeColor (#12AB34)
      final insetPx = decoded.getPixel(40, 150);
      expect(insetPx.r, 0x12);
      expect(insetPx.g, 0xAB);
      expect(insetPx.b, 0x34);

      // Inner image pixel at (150, 150) -> blue
      final innerPx = decoded.getPixel(150, 150);
      expect(innerPx.r, 0);
      expect(innerPx.g, 0);
      expect(innerPx.b, 255);
    },
  );

  test(
    '8. annotation pixels land at exact shifted coordinates inside macOS chrome export',
    () async {
      final path = await _writeSolidPng(tempDir, 'src.png', 800, 400);
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.solid,
        solidColor: const Color(0xFF111111),
        windowChrome: FramingWindowChrome.macOsDark,
        padding: 40,
        inset: 16,
        cornerRadius: 12,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 'rect1',
            tool: CanvasTool.shape,
            color: const Color(0xFFFF0000),
            fill: true,
            fillColor: const Color(0xFFFF0000),
            borderRadius: 0,
            strokeWidth: 1,
            startPoint: const Offset(100, 100),
            endPoint: const Offset(200, 200),
          ),
        ],
        canvasSize: const Size(400, 400),
        framing: framing,
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      // imageSize=(800,400) -> unitScale = (400/800).clamp(1.0, 2.5) = 1.0
      // contentLeft = 40 + 16 = 56; contentTop = 40 + 36 + 16 = 92.
      // Annotation (100..200, 100..200) lands at (156..256, 192..292).
      final inside = decoded.getPixel(56 + 150, 92 + 150);
      expect(inside.r, greaterThan(220));
      expect(inside.g, lessThan(40));
      expect(inside.b, lessThan(40));

      final outside = decoded.getPixel(56 + 50, 92 + 50);
      expect(outside.r, 255);
      expect(outside.g, 255);
      expect(outside.b, 255);
    },
  );

  test(
    '9. missing custom background image falls back gracefully to preset gradient',
    () async {
      final path = await _writeSolidPng(tempDir, 'src.png', 200, 100);
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.image,
        backgroundImagePath: '${tempDir.path}/does_not_exist.png',
        presetBackdropId: 'amber_crimson',
        padding: 40,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: const [],
        canvasSize: const Size(400, 400),
        framing: framing,
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      expect(decoded.width, 280);
      expect(decoded.height, 180);

      // Amber Crimson goes from #F59E0B (topLeft) to #EF4444 (bottomRight).
      final topLeft = decoded.getPixel(4, 4);
      expect(topLeft.r, greaterThan(220));
      expect(topLeft.g, inInclusiveRange(130, 180));
      expect(topLeft.b, lessThan(40));

      final bottomRight = decoded.getPixel(275, 175);
      expect(bottomRight.r, greaterThan(215));
      expect(bottomRight.g, lessThan(90));
      expect(bottomRight.b, lessThan(90));
    },
  );

  test(
    '10. overhanging imagePatch expands framed card bounds around both layers',
    () async {
      final path = await _writeSolidPng(tempDir, 'base.png', 200, 200);
      final greenPatch = _encodeSolidPng(100, 100, r: 0, g: 255, b: 0);

      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.solid,
        solidColor: const Color(0xFF1E1E2E),
        padding: 40,
        inset: 0,
        cornerRadius: 0,
        shadowPreset: FramingShadowPreset.none,
        rimBorderWidth: 0,
      );

      final bytes = await RenderService.renderFlattenedPng(
        imagePath: path,
        annotations: [
          Annotation(
            id: 'patch1',
            tool: CanvasTool.imagePatch,
            color: const Color(0x00000000),
            startPoint: const Offset(-50, 50),
            endPoint: const Offset(50, 150),
            patchBytes: greenPatch,
          ),
        ],
        canvasSize: const Size(400, 400),
        framing: framing,
      );

      expect(bytes, isNotNull);
      final decoded = img.decodePng(bytes!)!;
      // Expanded image is 250x200, plus 40px padding on each side = 330x280.
      expect(decoded.width, 330);
      expect(decoded.height, 280);

      // Overhanging left half of the green patch inside contentRect (40..290, 40..240)
      final patchPx = decoded.getPixel(40 + 25, 40 + 100);
      expect(patchPx.g, greaterThan(220));
      expect(patchPx.r, lessThan(40));

      // Shifted white base image at (40 + 150, 40 + 100)
      final basePx = decoded.getPixel(40 + 150, 40 + 100);
      expect(basePx.r, 255);
      expect(basePx.g, 255);
      expect(basePx.b, 255);
    },
  );

  // Gene - Dec, 26, 2026: verify transparency grid scales up on 5K rects instead of issuing ~58k drawRect calls
  test(
    '11. transparency grid bounds drawRect count on 5K rects and respects transparencyGridTileSize',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = _CountingCanvas(Canvas(recorder));
      const rect5k = Rect.fromLTWH(0, 0, 5120, 2880);

      FramingRenderer.paintBackdrop(
        canvas,
        rect5k,
        CanvasFraming(
          enabled: true,
          backdropKind: FramingBackdropKind.transparent,
        ),
        drawTransparencyGrid: true,
        transparencyGridTileSize: 48.0,
      );

      final picture = recorder.endRecording();
      picture.dispose();

      // With maxDim/96 = 53.33, cols=96 rows=54 -> 1 base rect + ~2592 dark tiles.
      expect(canvas.drawRectCount, lessThan(6000));
      expect(canvas.drawRectCount, greaterThan(100));
    },
  );
}

class _CountingCanvas implements Canvas {
  _CountingCanvas(this._inner);
  final Canvas _inner;
  int drawRectCount = 0;

  @override
  void drawRect(Rect rect, Paint paint) {
    drawRectCount++;
    _inner.drawRect(rect, paint);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      Function.apply(_delegate, <dynamic>[invocation]);

  dynamic _delegate(Invocation invocation) {
    // Only clipRect/save/restore/drawRect are used by _paintTransparencyGrid.
    switch (invocation.memberName) {
      case #save:
        _inner.save();
        return null;
      case #restore:
        _inner.restore();
        return null;
      case #clipRect:
        _inner.clipRect(invocation.positionalArguments[0] as Rect);
        return null;
      default:
        throw UnimplementedError('${invocation.memberName}');
    }
  }
}
