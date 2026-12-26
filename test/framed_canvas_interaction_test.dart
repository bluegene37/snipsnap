import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/services/render_service.dart';
import 'package:snipsnap/utils/canvas_projection.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/framing_layout.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/editor_canvas.dart';

import 'support/base_image_settle.dart';

class _FramedHarness {
  _FramedHarness(this.dir, this.imagePath, this.repaintKey, this.canvasKey);

  final Directory dir;
  final String imagePath;
  final GlobalKey repaintKey;
  final GlobalKey<EditorCanvasState> canvasKey;

  List<Annotation> latest = const [];
  String? selectedId;
  Rect? appliedCrop;
  double? reportedMaxZoom;
  CanvasTool activeTool = CanvasTool.select;
  CanvasFraming? framing;
  Color? sampledEdgeColor;
  final List<Color> sampledEdgeColors = [];
  final List<bool> missingBackdropStates = [];
  late StateSetter setState;

  RenderBox get box =>
      repaintKey.currentContext!.findRenderObject() as RenderBox;
}

Future<_FramedHarness> _pumpFramedCanvas(
  WidgetTester tester, {
  required Size imageSize,
  required img.ColorRgb8 fillColor,
  CanvasFraming? framing,
  CanvasTool activeTool = CanvasTool.select,
  List<Annotation> seed = const [],
  Size canvasWidgetSize = const Size(900, 700),
  img.Image? customImage,
}) async {
  final dir = Directory.systemTemp.createTempSync('snipsnap_framed_canvas');
  final imagePath = '${dir.path}/capture.png';
  final image =
      customImage ??
      img.Image(
        width: imageSize.width.toInt(),
        height: imageSize.height.toInt(),
      );
  if (customImage == null) {
    img.fill(image, color: fillColor);
  }
  File(imagePath).writeAsBytesSync(img.encodePng(image));

  final harness =
      _FramedHarness(
          dir,
          imagePath,
          GlobalKey(),
          GlobalKey<EditorCanvasState>(),
        )
        ..latest = List<Annotation>.from(seed)
        ..activeTool = activeTool
        ..framing = framing;

  await tester.runAsync(() async {
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (ctx, setState) {
          harness.setState = setState;
          return SnipThemeScope(
            theme: SnipTheme.forMode(SnipThemeMode.dark),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: canvasWidgetSize.width,
                  height: canvasWidgetSize.height,
                  child: EditorCanvas(
                    key: harness.canvasKey,
                    imagePath: imagePath,
                    annotations: harness.latest,
                    activeTool: harness.activeTool,
                    selectedAnnotationId: harness.selectedId,
                    activeColor: const Color(0xFFEF4444),
                    strokeWidth: 4,
                    fontSize: 18,
                    isFilled: false,
                    stepCounter: 1,
                    framing: harness.framing,
                    sampledEdgeColor: harness.sampledEdgeColor,
                    onEdgeColorSampled: (color) {
                      harness.sampledEdgeColors.add(color);
                      setState(() => harness.sampledEdgeColor = color);
                    },
                    onBackdropImageMissingChanged: (missing) {
                      harness.missingBackdropStates.add(missing);
                    },
                    onApplyCrop: (rect) {
                      setState(() => harness.appliedCrop = rect);
                    },
                    onMaxZoomChanged: (maxZoom) {
                      harness.reportedMaxZoom = maxZoom;
                    },
                    onSelectAnnotation: (ann) {
                      setState(() => harness.selectedId = ann?.id);
                    },
                    onAnnotationAdded: (ann) {
                      setState(() => harness.latest = [...harness.latest, ann]);
                    },
                    onAnnotationsUpdated: (list) {
                      setState(() => harness.latest = list);
                    },
                    onAnnotationsLiveUpdated: (list) {
                      setState(() => harness.latest = list);
                    },
                    onStepCounterIncremented: (_) {},
                    repaintBoundaryKey: harness.repaintKey,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    await settleBaseImage(tester);
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (harness.sampledEdgeColors.isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _dragGlobal(WidgetTester tester, Offset from, Offset to) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 16));
  final dist = (to - from).distance;
  final dir = dist > 0 ? (to - from) / dist : Offset.zero;
  await gesture.moveTo(from + dir * 2);
  await tester.pump(const Duration(milliseconds: 16));
  final steps = math.max(10, (dist / 4).round());
  for (var i = 1; i <= steps; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / steps)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

Offset _framedImageToGlobal({
  required Offset imagePoint,
  required Size imageSize,
  required CanvasFraming framing,
  required RenderBox box,
}) {
  final layout = FramingLayout.compute(imageSize: imageSize, framing: framing);
  final fit = layout.fitInViewport(box.size);
  final projection = CanvasProjection.fromImageRect(
    imageSize: imageSize,
    canvasSize: box.size,
    imageRect: fit.imageRect,
  );
  return box.localToGlobal(projection.toCanvas(imagePoint));
}

Offset _unframedImageToGlobal({
  required Offset imagePoint,
  required Size imageSize,
  required RenderBox box,
}) {
  final projection = CanvasProjection(
    imageSize: imageSize,
    canvasSize: box.size,
  );
  return box.localToGlobal(projection.toCanvas(imagePoint));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'framed EditorCanvas pumps cleanly and fires onEdgeColorSampled with border color',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final framing = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio16x9,
        padding: 48,
      );

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: const Size(1200, 800),
        fillColor: img.ColorRgb8(24, 110, 200),
        framing: framing,
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      expect(h.sampledEdgeColors, isNotEmpty);
      expect(h.sampledEdgeColors.last, const Color(0xFF186EC8));
      expect(find.byType(RawImage), findsOneWidget);
    },
  );

  testWidgets(
    'drawing a rectangle inside framed canvas stores exact raw screenshot pixels',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(1200, 800);
      final framing = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio16x9,
        padding: 48,
      );

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: imageSize,
        fillColor: img.ColorRgb8(240, 240, 240),
        framing: framing,
        activeTool: CanvasTool.shape,
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      final from = _framedImageToGlobal(
        imagePoint: const Offset(200, 150),
        imageSize: imageSize,
        framing: framing,
        box: h.box,
      );
      final to = _framedImageToGlobal(
        imagePoint: const Offset(700, 500),
        imageSize: imageSize,
        framing: framing,
        box: h.box,
      );

      await _dragGlobal(tester, from, to);

      expect(h.latest, hasLength(1));
      final ann = h.latest.single;
      expect(ann.tool, CanvasTool.shape);
      expect(ann.startPoint!.dx, closeTo(200, 3.0));
      expect(ann.startPoint!.dy, closeTo(150, 3.0));
      expect(ann.endPoint!.dx, closeTo(700, 3.0));
      expect(ann.endPoint!.dy, closeTo(500, 3.0));
    },
  );

  testWidgets(
    'toggling framing off and back on preserves coordinates and hit-testing',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(1200, 800);
      final seedRect = Annotation(
        id: 'rect-1',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        strokeWidth: 8,
        startPoint: const Offset(240, 180),
        endPoint: const Offset(720, 520),
      );

      final framed = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio16x9,
        padding: 48,
      );

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: imageSize,
        fillColor: img.ColorRgb8(240, 240, 240),
        framing: framed,
        activeTool: CanvasTool.select,
        seed: [seedRect],
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      const topEdgeImagePt = Offset(480, 180);

      // 1. Select while framed.
      await tester.tapAt(
        _framedImageToGlobal(
          imagePoint: topEdgeImagePt,
          imageSize: imageSize,
          framing: framed,
          box: h.box,
        ),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(h.selectedId, seedRect.id);

      // 2. Toggle framing off and select at unframed coordinates.
      h.setState(() {
        h.selectedId = null;
        h.framing = framed.copyWith(enabled: false);
      });
      await tester.pumpAndSettle();

      await tester.tapAt(
        _unframedImageToGlobal(
          imagePoint: topEdgeImagePt,
          imageSize: imageSize,
          box: h.box,
        ),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(h.selectedId, seedRect.id);
      expect(h.latest.single.startPoint, const Offset(240, 180));
      expect(h.latest.single.endPoint, const Offset(720, 520));

      // 3. Toggle framing back on and select at framed coordinates again.
      h.setState(() {
        h.selectedId = null;
        h.framing = framed.copyWith(enabled: true);
      });
      await tester.pumpAndSettle();

      await tester.tapAt(
        _framedImageToGlobal(
          imagePoint: topEdgeImagePt,
          imageSize: imageSize,
          framing: framed,
          box: h.box,
        ),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(h.selectedId, seedRect.id);
      expect(h.latest.single.startPoint, const Offset(240, 180));
      expect(h.latest.single.endPoint, const Offset(720, 520));
    },
  );

  testWidgets(
    'custom backdrop image loads, missing backdrop notifies, and widget disposes cleanly',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: const Size(800, 600),
        fillColor: img.ColorRgb8(245, 245, 245),
        framing: CanvasFraming(enabled: true),
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      final backdropPath = '${h.dir.path}/backdrop.png';
      final backdropImg = img.Image(width: 64, height: 64);
      img.fill(backdropImg, color: img.ColorRgb8(40, 180, 120));
      File(backdropPath).writeAsBytesSync(img.encodePng(backdropImg));

      await tester.runAsync(() async {
        h.setState(() {
          h.framing = CanvasFraming(
            enabled: true,
            backdropKind: FramingBackdropKind.image,
            backgroundImagePath: backdropPath,
          );
        });
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      });
      await tester.pumpAndSettle();

      expect(h.missingBackdropStates.contains(true), isFalse);

      // Now switch to a nonexistent backdrop image path.
      final missingPath = '${h.dir.path}/missing_backdrop.png';
      await tester.runAsync(() async {
        h.setState(() {
          h.framing = CanvasFraming(
            enabled: true,
            backdropKind: FramingBackdropKind.image,
            backgroundImagePath: missingPath,
          );
        });
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (!h.missingBackdropStates.contains(true) &&
            DateTime.now().isBefore(deadline)) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(h.missingBackdropStates, isNotEmpty);
      expect(h.missingBackdropStates.last, isTrue);

      // Unmount to verify clean disposal of base and backdrop images.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'applying crop while framed emits unframed-equivalent rect matching exact screenshot pixels',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(1200, 800);
      final twoTone = img.Image(width: 1200, height: 800);
      img.fill(twoTone, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(
        twoTone,
        x1: 200,
        y1: 150,
        x2: 600,
        y2: 450,
        color: img.ColorRgb8(0, 220, 60),
      );

      final framing = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio16x9,
        padding: 64,
      );

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: imageSize,
        fillColor: img.ColorRgb8(255, 255, 255),
        customImage: twoTone,
        framing: framing,
        activeTool: CanvasTool.crop,
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      final from = _framedImageToGlobal(
        imagePoint: const Offset(220, 170),
        imageSize: imageSize,
        framing: framing,
        box: h.box,
      );
      final to = _framedImageToGlobal(
        imagePoint: const Offset(580, 430),
        imageSize: imageSize,
        framing: framing,
        box: h.box,
      );

      await _dragGlobal(tester, from, to);
      await tester.tap(find.textContaining('Apply'));
      await tester.pumpAndSettle();

      expect(h.appliedCrop, isNotNull);
      final unframedProj = CanvasProjection(
        imageSize: imageSize,
        canvasSize: h.box.size,
      );
      final cropInImagePx = unframedProj.toImageRect(h.appliedCrop!);
      expect(cropInImagePx.left, closeTo(220, 5.0));
      expect(cropInImagePx.top, closeTo(170, 5.0));
      expect(cropInImagePx.right, closeTo(580, 5.0));
      expect(cropInImagePx.bottom, closeTo(430, 5.0));

      final rendered = await tester.runAsync(
        () => RenderService.renderCroppedOrExpandedPng(
          imagePath: h.imagePath,
          annotations: const [],
          canvasSize: h.box.size,
          cropRectInCanvas: h.appliedCrop!,
        ),
      );
      expect(rendered, isNotNull);
      final outImg = img.decodePng(rendered!.bytes)!;
      final centerPx = outImg.getPixel(outImg.width ~/ 2, outImg.height ~/ 2);
      expect(centerPx.r.toInt(), closeTo(0, 5));
      expect(centerPx.g.toInt(), closeTo(220, 5));
      expect(centerPx.b.toInt(), closeTo(60, 5));
    },
  );

  testWidgets(
    'framed marquee selection copy rect maps exact screenshot pixels through RenderService',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(1200, 800);
      final twoTone = img.Image(width: 1200, height: 800);
      img.fill(twoTone, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(
        twoTone,
        x1: 200,
        y1: 150,
        x2: 600,
        y2: 450,
        color: img.ColorRgb8(0, 220, 60),
      );

      final framing = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio16x9,
        padding: 64,
      );

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: imageSize,
        fillColor: img.ColorRgb8(255, 255, 255),
        customImage: twoTone,
        framing: framing,
        activeTool: CanvasTool.select,
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      final from = _framedImageToGlobal(
        imagePoint: const Offset(230, 180),
        imageSize: imageSize,
        framing: framing,
        box: h.box,
      );
      final to = _framedImageToGlobal(
        imagePoint: const Offset(570, 420),
        imageSize: imageSize,
        framing: framing,
        box: h.box,
      );

      await _dragGlobal(tester, from, to);

      final copyRect = h.canvasKey.currentState!.activeSelectionCopyRectForTest;
      expect(copyRect, isNotNull);

      final unframedProj = CanvasProjection(
        imageSize: imageSize,
        canvasSize: h.box.size,
      );
      final copyInImagePx = unframedProj.toImageRect(copyRect!);
      expect(copyInImagePx.left, closeTo(230, 5.0));
      expect(copyInImagePx.top, closeTo(180, 5.0));
      expect(copyInImagePx.right, closeTo(570, 5.0));
      expect(copyInImagePx.bottom, closeTo(420, 5.0));

      final rendered = await tester.runAsync(
        () => RenderService.renderCroppedOrExpandedPng(
          imagePath: h.imagePath,
          annotations: const [],
          canvasSize: h.box.size,
          cropRectInCanvas: copyRect,
        ),
      );
      expect(rendered, isNotNull);
      final outImg = img.decodePng(rendered!.bytes)!;
      expect(outImg.width, closeTo(340, 10));
      expect(outImg.height, closeTo(240, 10));
      final centerPx = outImg.getPixel(outImg.width ~/ 2, outImg.height ~/ 2);
      expect(centerPx.r.toInt(), closeTo(0, 5));
      expect(centerPx.g.toInt(), closeTo(220, 5));
      expect(centerPx.b.toInt(), closeTo(60, 5));
    },
  );

  testWidgets(
    '1:1 native zoom while framed scales screenshot to native 1:1 pixels beyond 4x base cap',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(2400, 1600);
      final framing = CanvasFraming(
        enabled: true,
        windowChrome: FramingWindowChrome.macOsDark,
        aspectRatio: FramingAspectRatio.ratio9x16,
        padding: 120,
      );

      final h = await _pumpFramedCanvas(
        tester,
        imageSize: imageSize,
        fillColor: img.ColorRgb8(230, 230, 230),
        framing: framing,
        canvasWidgetSize: const Size(600, 500),
      );
      addTearDown(() => h.dir.deleteSync(recursive: true));

      final fit = FramingLayout.compute(
        imageSize: imageSize,
        framing: framing,
      ).fitInViewport(h.box.size);
      final expectedNativeZoom = imageSize.width / fit.imageRect.width;
      // Ensure this test exercises a framed 1:1 zoom above the 4.0 base cap.
      expect(expectedNativeZoom, greaterThan(4.0));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      final actualZoom = viewer.transformationController!.value
          .getMaxScaleOnAxis();
      expect(actualZoom, closeTo(expectedNativeZoom, 0.01));
    },
  );
}
