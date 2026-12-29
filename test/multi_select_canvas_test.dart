import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/utils/canvas_projection.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/editor_canvas.dart';

import 'support/base_image_settle.dart';

class _MultiHarness {
  _MultiHarness(this.dir, this.imagePath, this.repaintKey);

  final Directory dir;
  final String imagePath;
  final GlobalKey repaintKey;

  List<Annotation> latest = const [];
  Set<String> selectedIds = <String>{};
  String? selectedId;
  CanvasTool activeTool = CanvasTool.select;
  late StateSetter setState;

  RenderBox get box =>
      repaintKey.currentContext!.findRenderObject() as RenderBox;
}

Future<_MultiHarness> _pumpMultiCanvas(
  WidgetTester tester, {
  required List<Annotation> seed,
  Size imageSize = const Size(800, 600),
  Size canvasWidgetSize = const Size(800, 640),
  CanvasTool activeTool = CanvasTool.select,
  Set<String> initialSelectedIds = const <String>{},
  double magnification = 2.0,
  double dimOpacity = 0.60,
  void Function(_MultiHarness harness)? onDeleteSelected,
}) async {
  final dir = Directory.systemTemp.createTempSync('snipsnap_multi_select');
  final imagePath = '${dir.path}/capture.png';
  final image = img.Image(
    width: imageSize.width.toInt(),
    height: imageSize.height.toInt(),
  );
  img.fill(image, color: img.ColorRgb8(240, 240, 240));
  File(imagePath).writeAsBytesSync(img.encodePng(image));

  final harness = _MultiHarness(dir, imagePath, GlobalKey())
    ..latest = List<Annotation>.from(seed)
    ..selectedIds = Set<String>.from(initialSelectedIds)
    ..selectedId = initialSelectedIds.isNotEmpty
        ? initialSelectedIds.last
        : null
    ..activeTool = activeTool;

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
                    key: ValueKey(imagePath),
                    imagePath: imagePath,
                    annotations: harness.latest,
                    activeTool: harness.activeTool,
                    selectedAnnotationId: harness.selectedId,
                    selectedAnnotationIds: harness.selectedIds,
                    activeColor: const Color(0xFFEF4444),
                    strokeWidth: 4,
                    fontSize: 18,
                    isFilled: true,
                    stepCounter: 1,
                    magnification: magnification,
                    dimOpacity: dimOpacity,
                    onToolSelected: (tool) {
                      setState(() => harness.activeTool = tool);
                    },
                    onSelectAnnotation: (ann) {
                      setState(() => harness.selectedId = ann?.id);
                    },
                    onSelectedAnnotationIdsChanged: (ids) {
                      setState(() => harness.selectedIds = ids);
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
                    onDeleteSelected: onDeleteSelected == null
                        ? null
                        : () => onDeleteSelected(harness),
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
  });
  await tester.pumpAndSettle();
  return harness;
}

CanvasProjection _projectionFor(Size imageSize, RenderBox box) =>
    CanvasProjection(imageSize: imageSize, canvasSize: box.size);

Offset _imageToGlobal(Offset imgPt, Size imageSize, RenderBox box) {
  final p = _projectionFor(imageSize, box);
  return box.localToGlobal(p.toCanvas(imgPt));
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

Future<void> _sendChord(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

// Gene - Dec, 29, 2026: unmount widget tree and clear imageCache before deleting temp dir on Windows
Future<void> _disposeAndDeleteDir(WidgetTester tester, Directory dir) async {
  await tester.pumpWidget(const SizedBox());
  imageCache.clear();
  imageCache.clearLiveImages();
  for (var attempt = 0; attempt < 10; attempt++) {
    try {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('O switches to Spotlight and drag creates spotlight annotation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const imageSize = Size(800, 600);
    final h = await _pumpMultiCanvas(tester, seed: const [], dimOpacity: 0.75);
    // addTearDown(() => h.dir.deleteSync(recursive: true));
    addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyO);
    await tester.pumpAndSettle();

    expect(h.activeTool, CanvasTool.spotlight);

    await _dragGlobal(
      tester,
      _imageToGlobal(const Offset(150, 120), imageSize, h.box),
      _imageToGlobal(const Offset(450, 360), imageSize, h.box),
    );

    expect(h.latest, hasLength(1));
    final created = h.latest.single;
    expect(created.tool, CanvasTool.spotlight);
    expect(created.dimOpacity, closeTo(0.75, 0.01));
    expect(created.startPoint!.dx, closeTo(150, 3));
    expect(created.endPoint!.dx, closeTo(450, 3));
  });

  testWidgets(
    'Z switches to Magnifier, drag creates loupe, and dragging magnifierTarget updates & double-tap resets controlPoint',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(800, 600);
      final h = await _pumpMultiCanvas(
        tester,
        seed: const [],
        magnification: 3.0,
      );
      // addTearDown(() => h.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyZ);
      await tester.pumpAndSettle();

      expect(h.activeTool, CanvasTool.magnifier);

      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(200, 150), imageSize, h.box),
        _imageToGlobal(const Offset(400, 350), imageSize, h.box),
      );

      expect(h.latest, hasLength(1));
      final loupe = h.latest.single;
      expect(loupe.tool, CanvasTool.magnifier);
      expect(loupe.magnification, closeTo(3.0, 0.01));
      expect(loupe.controlPoint, isNull);
      expect(h.selectedIds, {loupe.id});

      // Drag from the centered target dot (300, 250) out to (550, 420).
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(300, 250), imageSize, h.box),
        _imageToGlobal(const Offset(550, 420), imageSize, h.box),
      );

      final updated = h.latest.single;
      expect(updated.controlPoint, isNotNull);
      expect(updated.controlPoint!.dx, closeTo(550, 4));
      expect(updated.controlPoint!.dy, closeTo(420, 4));
      // Lens position itself stayed anchored.
      expect(updated.startPoint!.dx, closeTo(200, 3));
      expect(updated.endPoint!.dx, closeTo(400, 3));

      // Double-tap the target handle to reset controlPoint back to null.
      final targetGlobal = _imageToGlobal(
        updated.controlPoint!,
        imageSize,
        h.box,
      );
      await tester.tapAt(targetGlobal);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(targetGlobal);
      await tester.pumpAndSettle();

      expect(h.latest.single.controlPoint, isNull);
    },
  );

  testWidgets('hidden and locked annotations ignore tap, drag, and Delete', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const imageSize = Size(800, 600);
    final hidden = Annotation(
      id: 'hidden-1',
      tool: CanvasTool.shape,
      color: const Color(0xFFEF4444),
      fill: true,
      startPoint: const Offset(100, 100),
      endPoint: const Offset(220, 220),
      isHidden: true,
    );
    final locked = Annotation(
      id: 'locked-1',
      tool: CanvasTool.shape,
      color: const Color(0xFF3B82F6),
      fill: true,
      startPoint: const Offset(350, 100),
      endPoint: const Offset(470, 220),
      isLocked: true,
    );

    final h = await _pumpMultiCanvas(tester, seed: [hidden, locked]);
    // addTearDown(() => h.dir.deleteSync(recursive: true));
    addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

    // Tap hidden shape.
    await tester.tapAt(
      _imageToGlobal(const Offset(160, 160), imageSize, h.box),
    );
    await tester.pumpAndSettle();
    expect(h.selectedIds, isEmpty);

    // Tap locked shape.
    await tester.tapAt(
      _imageToGlobal(const Offset(410, 160), imageSize, h.box),
    );
    await tester.pumpAndSettle();
    expect(h.selectedIds, isEmpty);

    // Drag across locked shape.
    await _dragGlobal(
      tester,
      _imageToGlobal(const Offset(410, 160), imageSize, h.box),
      _imageToGlobal(const Offset(510, 260), imageSize, h.box),
    );
    expect(h.latest[1].startPoint, const Offset(350, 100));
    expect(h.latest[1].endPoint, const Offset(470, 220));

    // Even if parent passes a locked ID, Delete must not remove it.
    h.setState(() {
      h.selectedIds = {'locked-1'};
      h.selectedId = 'locked-1';
    });
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();

    expect(h.latest, hasLength(2));
  });

  testWidgets(
    'Shift+Click builds 2-item selection, drag moves both, nudge/duplicate/delete act on group',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(800, 600);
      final s1 = Annotation(
        id: 's1',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        fill: true,
        startPoint: const Offset(100, 100),
        endPoint: const Offset(200, 200),
      );
      final s2 = Annotation(
        id: 's2',
        tool: CanvasTool.shape,
        color: const Color(0xFF3B82F6),
        fill: true,
        startPoint: const Offset(450, 100),
        endPoint: const Offset(550, 200),
      );

      final h = await _pumpMultiCanvas(tester, seed: [s1, s2]);
      // addTearDown(() => h.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

      await tester.tapAt(
        _imageToGlobal(const Offset(150, 150), imageSize, h.box),
      );
      await tester.pumpAndSettle();
      expect(h.selectedIds, {'s1'});

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(
        _imageToGlobal(const Offset(500, 150), imageSize, h.box),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(h.selectedIds, {'s1', 's2'});

      // Drag from s1 center by (+60, +50) image pixels.
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(150, 150), imageSize, h.box),
        _imageToGlobal(const Offset(210, 200), imageSize, h.box),
      );

      final moved1 = h.latest[0];
      final moved2 = h.latest[1];
      final delta1 = moved1.startPoint! - s1.startPoint!;
      final delta2 = moved2.startPoint! - s2.startPoint!;
      expect(delta1.dx, closeTo(60, 4));
      expect(delta1.dy, closeTo(50, 4));
      expect(delta2.dx, closeTo(delta1.dx, 0.5));
      expect(delta2.dy, closeTo(delta1.dy, 0.5));

      // Arrow-key nudge moves both.
      final beforeNudge1 = h.latest[0].startPoint!;
      final beforeNudge2 = h.latest[1].startPoint!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(h.latest[0].startPoint!.dx, greaterThan(beforeNudge1.dx));
      expect(h.latest[1].startPoint!.dx, greaterThan(beforeNudge2.dx));

      // Cmd+D duplicates both and selects the clones.
      await _sendChord(
        tester,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyD,
      );
      expect(h.latest, hasLength(4));
      expect(h.selectedIds, hasLength(2));
      expect(h.selectedIds.contains('s1'), isFalse);
      expect(h.selectedIds.contains('s2'), isFalse);

      // Delete removes both selected clones.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.delete);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(h.latest, hasLength(2));
      expect(h.selectedIds, isEmpty);
    },
  );

  testWidgets(
    'Shift+Drag on empty canvas selects intersecting annotations without Cut-and-Move; unshifted drag still triggers Cut-and-Move',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(800, 600);
      final s1 = Annotation(
        id: 's1',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        fill: true,
        startPoint: const Offset(100, 100),
        endPoint: const Offset(180, 180),
      );
      final s2 = Annotation(
        id: 's2',
        tool: CanvasTool.shape,
        color: const Color(0xFF3B82F6),
        fill: true,
        startPoint: const Offset(220, 100),
        endPoint: const Offset(300, 180),
      );
      final s3 = Annotation(
        id: 's3',
        tool: CanvasTool.shape,
        color: const Color(0xFF10B981),
        fill: true,
        startPoint: const Offset(600, 420),
        endPoint: const Offset(700, 520),
      );

      final h = await _pumpMultiCanvas(tester, seed: [s1, s2, s3]);
      // addTearDown(() => h.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(60, 60), imageSize, h.box),
        _imageToGlobal(const Offset(340, 220), imageSize, h.box),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(h.selectedIds, {'s1', 's2'});
      expect(
        find.byKey(const ValueKey('floating-selection-action-bar')),
        findsNothing,
      );

      // Unshifted drag on empty canvas starts Cut-and-Move marquee.
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(60, 320), imageSize, h.box),
        _imageToGlobal(const Offset(240, 480), imageSize, h.box),
      );

      expect(
        find.byKey(const ValueKey('floating-selection-action-bar')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Cmd/Ctrl+A selects all visible unlocked annotations skipping hidden and locked',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final s1 = Annotation(
        id: 's1',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        startPoint: const Offset(60, 60),
        endPoint: const Offset(140, 140),
      );
      final s2 = Annotation(
        id: 's2',
        tool: CanvasTool.shape,
        color: const Color(0xFF3B82F6),
        startPoint: const Offset(200, 60),
        endPoint: const Offset(280, 140),
      );
      final sHidden = Annotation(
        id: 's-hidden',
        tool: CanvasTool.shape,
        color: const Color(0xFF10B981),
        startPoint: const Offset(340, 60),
        endPoint: const Offset(420, 140),
        isHidden: true,
      );
      final sLocked = Annotation(
        id: 's-locked',
        tool: CanvasTool.shape,
        color: const Color(0xFFF59E0B),
        startPoint: const Offset(480, 60),
        endPoint: const Offset(560, 140),
        isLocked: true,
      );

      final h = await _pumpMultiCanvas(
        tester,
        seed: [s1, s2, sHidden, sLocked],
      );
      // addTearDown(() => h.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

      await _sendChord(
        tester,
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.keyA,
      );

      expect(h.selectedIds, {'s1', 's2'});
    },
  );

  testWidgets(
    'dragging an annotation near image center snaps to center, and Alt bypasses snapping',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(800, 600);
      final box1 = Annotation(
        id: 'snap-box',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        fill: true,
        startPoint: const Offset(100, 250),
        endPoint: const Offset(200, 350),
      );

      final h1 = await _pumpMultiCanvas(tester, seed: [box1]);
      // addTearDown(() => h1.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h1.dir));

      // Drag center (150, 300) by +247 px so raw center is 397 (within 6px of 400).
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(150, 300), imageSize, h1.box),
        _imageToGlobal(const Offset(397, 300), imageSize, h1.box),
      );

      final snappedRect = Rect.fromPoints(
        h1.latest.single.startPoint!,
        h1.latest.single.endPoint!,
      );
      expect(snappedRect.center.dx, closeTo(400.0, 0.5));

      // Now drag a fresh box with Alt held to bypass center snap.
      final box2 = Annotation(
        id: 'nosnap-box',
        tool: CanvasTool.shape,
        color: const Color(0xFF3B82F6),
        fill: true,
        startPoint: const Offset(100, 100),
        endPoint: const Offset(200, 200),
      );
      final h2 = await _pumpMultiCanvas(tester, seed: [box2]);
      // addTearDown(() => h2.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h2.dir));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(150, 150), imageSize, h2.box),
        _imageToGlobal(const Offset(396, 150), imageSize, h2.box),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();

      final unsnappedRect = Rect.fromPoints(
        h2.latest.single.startPoint!,
        h2.latest.single.endPoint!,
      );
      expect(unsnappedRect.center.dx, closeTo(396.0, 1.5));
      expect((unsnappedRect.center.dx - 400.0).abs(), greaterThan(2.0));
    },
  );

  testWidgets(
    'single-select-only parent echoing selectedAnnotationId preserves Shift+Click multi-select',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(800, 600);
      final dir = Directory.systemTemp.createTempSync('snipsnap_single_parent');
      // addTearDown(() => dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, dir));
      final imagePath = '${dir.path}/capture.png';
      final image = img.Image(width: 800, height: 600);
      img.fill(image, color: img.ColorRgb8(240, 240, 240));
      File(imagePath).writeAsBytesSync(img.encodePng(image));

      final s1 = Annotation(
        id: 's1',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        fill: true,
        startPoint: const Offset(100, 100),
        endPoint: const Offset(200, 200),
      );
      final s2 = Annotation(
        id: 's2',
        tool: CanvasTool.shape,
        color: const Color(0xFF3B82F6),
        fill: true,
        startPoint: const Offset(400, 100),
        endPoint: const Offset(500, 200),
      );

      final repaintKey = GlobalKey();
      var latest = <Annotation>[s1, s2];
      String? selectedId;

      await tester.runAsync(() async {
        await tester.pumpWidget(
          StatefulBuilder(
            builder: (ctx, setState) {
              return SnipThemeScope(
                theme: SnipTheme.forMode(SnipThemeMode.dark),
                child: MaterialApp(
                  home: Scaffold(
                    body: SizedBox(
                      width: 800,
                      height: 640,
                      child: EditorCanvas(
                        key: ValueKey(imagePath),
                        imagePath: imagePath,
                        annotations: latest,
                        activeTool: CanvasTool.select,
                        selectedAnnotationId: selectedId,
                        activeColor: const Color(0xFFEF4444),
                        strokeWidth: 4,
                        fontSize: 18,
                        isFilled: true,
                        stepCounter: 1,
                        onSelectAnnotation: (ann) {
                          setState(() => selectedId = ann?.id);
                        },
                        onAnnotationAdded: (ann) {
                          setState(() => latest = [...latest, ann]);
                        },
                        onAnnotationsUpdated: (list) {
                          setState(() => latest = list);
                        },
                        onAnnotationsLiveUpdated: (list) {
                          setState(() => latest = list);
                        },
                        onStepCounterIncremented: (_) {},
                        repaintBoundaryKey: repaintKey,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
        await settleBaseImage(tester);
      });
      await tester.pumpAndSettle();

      final box = repaintKey.currentContext!.findRenderObject() as RenderBox;

      await tester.tapAt(
        _imageToGlobal(const Offset(150, 150), imageSize, box),
      );
      await tester.pumpAndSettle();
      expect(selectedId, 's1');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(
        _imageToGlobal(const Offset(450, 150), imageSize, box),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(selectedId, 's2');

      // Drag s1 by (+50, +40); both s1 and s2 must still move together.
      await _dragGlobal(
        tester,
        _imageToGlobal(const Offset(150, 150), imageSize, box),
        _imageToGlobal(const Offset(200, 190), imageSize, box),
      );

      final delta1 = latest[0].startPoint! - s1.startPoint!;
      final delta2 = latest[1].startPoint! - s2.startPoint!;
      expect(delta1.dx, closeTo(50, 4));
      expect(delta1.dy, closeTo(40, 4));
      expect(delta2.dx, closeTo(delta1.dx, 0.5));
      expect(delta2.dy, closeTo(delta1.dy, 0.5));
    },
  );

  testWidgets(
    'Delete with 2+ selected annotations invokes onDeleteSelected before clearing parent selection',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const imageSize = Size(800, 600);
      final s1 = Annotation(
        id: 's1',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        fill: true,
        startPoint: const Offset(100, 100),
        endPoint: const Offset(200, 200),
      );
      final s2 = Annotation(
        id: 's2',
        tool: CanvasTool.shape,
        color: const Color(0xFF3B82F6),
        fill: true,
        startPoint: const Offset(400, 100),
        endPoint: const Offset(500, 200),
      );

      var deleteCallbackCalls = 0;
      Set<String> seenIdsOnDelete = const <String>{};

      final h = await _pumpMultiCanvas(
        tester,
        seed: [s1, s2],
        onDeleteSelected: (harness) {
          deleteCallbackCalls++;
          seenIdsOnDelete = Set<String>.from(harness.selectedIds);
          harness.setState(() {
            harness.latest = harness.latest
                .where((a) => !harness.selectedIds.contains(a.id))
                .toList();
            harness.selectedIds = <String>{};
            harness.selectedId = null;
          });
        },
      );
      // addTearDown(() => h.dir.deleteSync(recursive: true));
      addTearDown(() => _disposeAndDeleteDir(tester, h.dir));

      await tester.tapAt(
        _imageToGlobal(const Offset(150, 150), imageSize, h.box),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(
        _imageToGlobal(const Offset(450, 150), imageSize, h.box),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(h.selectedIds, {'s1', 's2'});

      await tester.sendKeyDownEvent(LogicalKeyboardKey.delete);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(deleteCallbackCalls, 1);
      expect(seenIdsOnDelete, {'s1', 's2'});
      expect(h.latest, isEmpty);
      expect(h.selectedIds, isEmpty);
    },
  );
}
