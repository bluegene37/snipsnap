import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/ocr_service.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/views/components/header_bar.dart';
import 'package:snipsnap/views/components/inspector_panel.dart';
import 'package:snipsnap/views/components/layers_panel.dart';
import 'package:snipsnap/views/components/style_picker.dart';
import 'package:snipsnap/views/dialogs/auto_redact_dialog.dart';
import 'package:snipsnap/views/editor_canvas.dart';
import 'package:snipsnap/views/main_screen.dart';

class _FakeOcrEngine implements OcrEngine {
  final OcrResult result;

  const _FakeOcrEngine(this.result);

  @override
  Future<OcrAvailability> availability() async =>
      const OcrAvailability(available: true, languages: ['en-US']);

  @override
  Future<OcrResult> recognize(Uint8List pngBytes) async => result;
}

Future<({Directory dir, AppDatabase db, CaptureItem capture})> _bootMainScreen(
  WidgetTester tester,
  List<String> capturedErrors, {
  List<Annotation> initialAnnotations = const [],
  OcrEngine? ocrEngine,
}) async {
  final dir = Directory.systemTemp.createTempSync('snipsnap_phase1b_wiring');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => dir.path,
      );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.leanflutter.plugins/hotkey_manager'),
        (call) async => null,
      );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.leanflutter.plugins/hotkey_manager_event'),
        (call) async => null,
      );

  final db = AppDatabase(NativeDatabase.memory());
  DatabaseService.db = db;

  final capturesDir = Directory('${dir.path}/SnipSnap/Captures')
    ..createSync(recursive: true);

  final image = img.Image(width: 800, height: 600);
  img.fill(image, color: img.ColorRgb8(236, 240, 245));
  final path = '${capturesDir.path}/snap_phase1b.png';
  File(path).writeAsBytesSync(img.encodePng(image));

  final capture = CaptureItem(
    id: 'cap_phase1b',
    filePath: path,
    title: 'Phase 1B Capture',
    createdAt: DateTime.now(),
    width: 800,
    height: 600,
    annotations: initialAnnotations,
  );

  await tester.runAsync(() async {
    await DatabaseService.saveCaptureToDb(capture);
    await DatabaseService.setSetting('active_capture_id', capture.id);

    await tester.pumpWidget(
      MainScreen(
        ocrService: ocrEngine == null ? null : OcrService(engine: ocrEngine),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await tester.pump();
  });
  await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);
  return (dir: dir, db: db, capture: capture);
}

Finder get _canvas => find.byType(EditorCanvas);

Future<void> _settle(
  WidgetTester tester,
  List<String> capturedErrors, {
  bool allowStylePickerAhemOverflow = false,
}) async {
  await tester.pumpAndSettle();
  while (tester.takeException() != null) {}
  for (final details in capturedErrors) {
    final isKnownStylePickerAhemOverflow =
        allowStylePickerAhemOverflow &&
        details.contains('style_picker.dart') &&
        details.contains('RenderFlex overflowed by 20 pixels') &&
        !details.contains('header_bar.dart') &&
        !details.contains('inspector_panel.dart') &&
        !details.contains('layers_panel.dart') &&
        !details.contains('auto_redact_dialog.dart');
    expect(
      isKnownStylePickerAhemOverflow,
      isTrue,
      reason: 'Unexpected FlutterError during MainScreen test:\n$details',
    );
  }
  capturedErrors.clear();
}

Future<void> _drag(
  WidgetTester tester,
  List<String> capturedErrors,
  Offset from,
  Offset to, {
  bool allowStylePickerAhemOverflow = false,
}) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 16));
  for (var i = 1; i <= 24; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / 24)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await _settle(
    tester,
    capturedErrors,
    allowStylePickerAhemOverflow: allowStylePickerAhemOverflow,
  );
}

Future<void> _cleanUp(
  WidgetTester tester,
  List<String> capturedErrors,
  Directory dir,
) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester, capturedErrors);
  imageCache.clear();
  imageCache.clearLiveImages();
  for (var attempt = 0; attempt < 10; attempt++) {
    try {
      dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 100));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Layers tab displays annotations, toggles hide/lock, reorders layers, and aligns multi-selected annotations',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        capturedErrors.add(details.toString());
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final rectBack = Annotation(
        id: 'rect_back',
        tool: CanvasTool.shape,
        color: const Color(0xFFFF3B30),
        shapeKind: ShapeKind.rectangle,
        startPoint: const Offset(50, 50),
        endPoint: const Offset(150, 120),
      );
      final rectFront = Annotation(
        id: 'rect_front',
        tool: CanvasTool.shape,
        color: const Color(0xFF0A84FF),
        shapeKind: ShapeKind.rectangle,
        startPoint: const Offset(220, 160),
        endPoint: const Offset(320, 230),
      );

      final app = await _bootMainScreen(
        tester,
        capturedErrors,
        initialAnnotations: [rectBack, rectFront],
      );
      addTearDown(() => _cleanUp(tester, capturedErrors, app.dir));

      // InspectorPanel renders the 3rd Layers tab with annotation count.
      expect(find.text('Layers (2)'), findsOneWidget);
      await tester.tap(find.text('Layers (2)'));
      await _settle(tester, capturedErrors);

      expect(
        tester.widget<InspectorPanel>(find.byType(InspectorPanel)).activeTab,
        InspectorTab.layers,
      );
      expect(find.byType(LayersPanel), findsOneWidget);
      expect(find.byKey(const ValueKey('layer_row_rect_back')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('layer_row_rect_front')),
        findsOneWidget,
      );

      // Toggle visibility on rect_front and verify canvas receives isHidden=true.
      final frontRow = find.byKey(const ValueKey('layer_row_rect_front'));
      await tester.tap(
        find.descendant(of: frontRow, matching: find.byTooltip('Hide Layer')),
      );
      await _settle(tester, capturedErrors);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .firstWhere((a) => a.id == 'rect_front')
            .isHidden,
        isTrue,
      );
      await tester.tap(
        find.descendant(of: frontRow, matching: find.byTooltip('Show Layer')),
      );
      await _settle(tester, capturedErrors);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .firstWhere((a) => a.id == 'rect_front')
            .isHidden,
        isFalse,
      );

      // Toggle lock on rect_front and verify locked layer cannot be deleted.
      await tester.tap(
        find.descendant(of: frontRow, matching: find.byTooltip('Lock Layer')),
      );
      await _settle(tester, capturedErrors);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .firstWhere((a) => a.id == 'rect_front')
            .isLocked,
        isTrue,
      );

      await tester.tap(
        find.descendant(of: frontRow, matching: find.byTooltip('Delete Layer')),
      );
      await _settle(tester, capturedErrors);
      expect(tester.widget<EditorCanvas>(_canvas).annotations, hasLength(2));

      // Dismiss toast and unlock rect_front.
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester, capturedErrors);
      await tester.tap(
        find.descendant(of: frontRow, matching: find.byTooltip('Unlock Layer')),
      );
      await _settle(tester, capturedErrors);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .firstWhere((a) => a.id == 'rect_front')
            .isLocked,
        isFalse,
      );

      // Reorder rect_front (top row in UI) downward past rect_back.
      final frontHandle = find.descendant(
        of: frontRow,
        matching: find.byIcon(Icons.drag_indicator_rounded),
      );
      await tester.timedDrag(
        frontHandle,
        const Offset(0, 60),
        const Duration(milliseconds: 250),
      );
      await _settle(tester, capturedErrors);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .map((a) => a.id)
            .toList(),
        ['rect_front', 'rect_back'],
      );

      // Multi-select both layers via Shift+click in LayersPanel and align left.
      await tester.tap(find.byKey(const ValueKey('layer_row_rect_back')));
      await _settle(tester, capturedErrors);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.byKey(const ValueKey('layer_row_rect_front')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester, capturedErrors);

      expect(
        tester.widget<EditorCanvas>(_canvas).selectedAnnotationIds,
        equals({'rect_back', 'rect_front'}),
      );
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Align Left'));
      await _settle(tester, capturedErrors);

      final alignedAnns = tester.widget<EditorCanvas>(_canvas).annotations;
      final alignedBack = alignedAnns.firstWhere((a) => a.id == 'rect_back');
      final alignedFront = alignedAnns.firstWhere((a) => a.id == 'rect_front');
      expect(alignedFront.startPoint!.dx, closeTo(50.0, 0.01));
      expect(alignedBack.startPoint!.dx, closeTo(50.0, 0.01));

      // Undo reverses the batch alignment in one step.
      await tester.tap(find.byIcon(Icons.undo_rounded).first);
      await _settle(tester, capturedErrors);
      final afterUndo = tester.widget<EditorCanvas>(_canvas).annotations;
      expect(
        afterUndo.firstWhere((a) => a.id == 'rect_front').startPoint!.dx,
        closeTo(220.0, 0.01),
      );
    },
  );

  testWidgets(
    'Spotlight (O) and Magnifier (Z) tools surface dim/zoom controls in StylePicker and create annotations',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        capturedErrors.add(details.toString());
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final app = await _bootMainScreen(tester, capturedErrors);
      addTearDown(() => _cleanUp(tester, capturedErrors, app.dir));

      // Focus canvas and switch to Spotlight via shortcut 'O'.
      final origin = tester
          .renderObject<RenderBox>(_canvas)
          .localToGlobal(Offset.zero);
      await tester.tapAt(
        origin + const Offset(500, 380),
        kind: PointerDeviceKind.mouse,
      );
      await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
      await _settle(tester, capturedErrors);

      expect(
        tester.widget<EditorCanvas>(_canvas).activeTool,
        CanvasTool.spotlight,
      );
      expect(find.text('DIM OPACITY'), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
      expect(tester.widget<EditorCanvas>(_canvas).dimOpacity, 0.60);

      // Draw a Spotlight annotation on the canvas.
      await _drag(
        tester,
        capturedErrors,
        origin + const Offset(200, 180),
        origin + const Offset(360, 300),
      );
      final spotAnns = tester.widget<EditorCanvas>(_canvas).annotations;
      expect(spotAnns, hasLength(1));
      expect(spotAnns.first.tool, CanvasTool.spotlight);
      expect(spotAnns.first.dimOpacity, closeTo(0.60, 0.01));

      // Switch to Magnifier via shortcut 'Z' and pick 3x zoom preset.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await _settle(tester, capturedErrors);

      expect(
        tester.widget<EditorCanvas>(_canvas).activeTool,
        CanvasTool.magnifier,
      );
      expect(find.text('LENS SHAPE'), findsOneWidget);
      expect(find.text('ZOOM LEVEL'), findsOneWidget);
      expect(find.text('2.0x'), findsOneWidget);

      await tester.tap(find.text('3x'));
      await _settle(tester, capturedErrors);
      expect(tester.widget<EditorCanvas>(_canvas).magnification, 3.0);
      expect(find.text('3.0x'), findsOneWidget);

      // Draw a Magnifier annotation on the canvas.
      await _drag(
        tester,
        capturedErrors,
        origin + const Offset(420, 220),
        origin + const Offset(560, 340),
      );
      final allAnns = tester.widget<EditorCanvas>(_canvas).annotations;
      expect(allAnns, hasLength(2));
      expect(allAnns.last.tool, CanvasTool.magnifier);
      expect(allAnns.last.magnification, closeTo(3.0, 0.01));
    },
  );

  testWidgets(
    'Smart Auto-Redact runs OCR, opens AutoRedactDialog, creates Blur annotations in 1 undo step, and Undo removes all',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        capturedErrors.add(details.toString());
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      const fakeResult = OcrResult(
        imageSize: Size(800, 600),
        lines: [
          OcrLine(
            text: 'alice@example.com',
            boundsPx: Rect.fromLTWH(40, 60, 180, 24),
            confidence: 0.99,
          ),
          OcrLine(
            text: 'sk_test_1234567890abcdef',
            boundsPx: Rect.fromLTWH(40, 110, 240, 24),
            confidence: 0.99,
          ),
          OcrLine(
            text: 'Welcome back',
            boundsPx: Rect.fromLTWH(40, 170, 140, 24),
            confidence: 0.99,
          ),
        ],
      );

      final app = await _bootMainScreen(
        tester,
        capturedErrors,
        ocrEngine: const _FakeOcrEngine(fakeResult),
      );
      addTearDown(() => _cleanUp(tester, capturedErrors, app.dir));

      expect(
        tester.widget<HeaderBar>(find.byType(HeaderBar)).onAutoRedact,
        isNotNull,
      );
      expect(
        tester.widget<StylePicker>(find.byType(StylePicker)).onAutoRedact,
        isNotNull,
      );

      // Select Blur tool to expose the Auto-Redact button in StylePicker.
      await tester.tap(find.text('Blur'));
      await _settle(tester, capturedErrors);

      final autoRedactBtn = find.text('Auto-Redact (OCR)');
      await tester.ensureVisible(autoRedactBtn);
      await tester.tap(autoRedactBtn);
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(deadline)) {
          if (find.byType(AutoRedactDialog).evaluate().isNotEmpty) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
        }
      });
      await _settle(tester, capturedErrors);

      expect(find.byType(AutoRedactDialog), findsOneWidget);
      expect(find.text('Smart Auto-Redact'), findsOneWidget);
      expect(find.text('2 items detected'), findsOneWidget);

      // Apply redactions.
      await tester.tap(find.text('Redact 2 Items'));
      await _settle(tester, capturedErrors);

      final blurAnns = tester.widget<EditorCanvas>(_canvas).annotations;
      expect(blurAnns, hasLength(2));
      expect(blurAnns.every((a) => a.tool == CanvasTool.blur), isTrue);
      expect(blurAnns.every((a) => !a.isLocked), isTrue);
      expect(
        blurAnns.map((a) => Rect.fromPoints(a.startPoint!, a.endPoint!)),
        unorderedEquals([
          const Rect.fromLTWH(40, 60, 180, 24).inflate(4.0),
          const Rect.fromLTWH(40, 110, 240, 24).inflate(4.0),
        ]),
      );

      // Single Undo removes both auto-redacted blur annotations together.
      await tester.tap(find.byIcon(Icons.undo_rounded).first);
      await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);
      expect(tester.widget<EditorCanvas>(_canvas).annotations, isEmpty);
    },
  );

  testWidgets(
    'non-batch multi-select property edit skips no-op undo, and canvas multi-delete resequences step markers',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        capturedErrors.add(details.toString());
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final rect1 = Annotation(
        id: 'rect_1',
        tool: CanvasTool.shape,
        color: const Color(0xFFFF3B30),
        shapeKind: ShapeKind.rectangle,
        fill: true,
        startPoint: const Offset(80, 80),
        endPoint: const Offset(180, 160),
      );
      final rect2 = Annotation(
        id: 'rect_2',
        tool: CanvasTool.shape,
        color: const Color(0xFF0A84FF),
        shapeKind: ShapeKind.rectangle,
        fill: true,
        startPoint: const Offset(260, 200),
        endPoint: const Offset(360, 280),
      );
      final step1 = Annotation(
        id: 'step_1',
        tool: CanvasTool.stepMarker,
        color: const Color(0xFFFF3B30),
        startPoint: const Offset(500, 120),
        stepNumber: 1,
      );
      final step2 = Annotation(
        id: 'step_2',
        tool: CanvasTool.stepMarker,
        color: const Color(0xFFFF3B30),
        startPoint: const Offset(620, 120),
        stepNumber: 2,
      );

      final app = await _bootMainScreen(
        tester,
        capturedErrors,
        initialAnnotations: [rect1, rect2, step1, step2],
      );
      addTearDown(() => _cleanUp(tester, capturedErrors, app.dir));

      // Multi-select rect_1 and rect_2 via Layers panel so coordinates are exact.
      await tester.tap(find.text('Layers (4)'));
      await _settle(tester, capturedErrors);
      await tester.tap(find.byKey(const ValueKey('layer_row_rect_1')));
      await _settle(tester, capturedErrors);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.byKey(const ValueKey('layer_row_rect_2')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester, capturedErrors);

      expect(
        tester.widget<EditorCanvas>(_canvas).selectedAnnotationIds,
        equals({'rect_1', 'rect_2'}),
      );

      // Align Left pushes 1 undo snapshot.
      await tester.tap(find.byTooltip('Align Left'));
      await _settle(tester, capturedErrors);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .firstWhere((a) => a.id == 'rect_2')
            .startPoint!
            .dx,
        closeTo(80.0, 0.01),
      );

      // Switch to Style tab and tap a non-batch property (ShapeKind.ellipse)
      // while 2 items are selected; must NOT push a no-op undo snapshot.
      await tester.tap(find.text('Style'));
      await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);
      final ellipseBtn = find.byTooltip('Ellipse');
      await tester.ensureVisible(ellipseBtn);
      await tester.tap(ellipseBtn);
      await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);

      // Single Undo must revert Align Left immediately (not consume a no-op step).
      await tester.tap(find.byIcon(Icons.undo_rounded).first);
      await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);
      expect(
        tester
            .widget<EditorCanvas>(_canvas)
            .annotations
            .firstWhere((a) => a.id == 'rect_2')
            .startPoint!
            .dx,
        closeTo(260.0, 0.01),
      );

      // Multi-select rect_1 and step_1 in Layers, focus canvas, and press Delete
      // on the canvas so EditorCanvas._deleteSelectedAnnotation handles it.
      await tester.tap(find.text('Layers (4)'));
      await _settle(tester, capturedErrors);
      await tester.tap(find.byKey(const ValueKey('layer_row_rect_1')));
      await _settle(tester, capturedErrors);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.byKey(const ValueKey('layer_row_step_1')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester, capturedErrors);

      final canvasFocus = tester.widget<Focus>(
        find.descendant(of: _canvas, matching: find.byType(Focus)).first,
      );
      canvasFocus.focusNode?.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await _settle(tester, capturedErrors);

      final remaining = tester.widget<EditorCanvas>(_canvas).annotations;
      expect(remaining.map((a) => a.id).toList(), ['rect_2', 'step_2']);
      expect(remaining.firstWhere((a) => a.id == 'step_2').stepNumber, 1);
    },
  );
}
