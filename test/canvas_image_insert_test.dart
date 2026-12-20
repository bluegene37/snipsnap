// Gene - Nov, 27, 2026: Unit & widget tests for inserting external images onto the active canvas via CanvasImageInsert, ClipboardService, EditorCanvas, StylePicker, HeaderBar, ToolSidebar, GallerySidebar, and CaptureHistoryDialog.
import 'dart:io';
// Gene - Dec, 8, 2026: imports for rotated bounds, marquee drag test, and StorageService file picker check
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/clipboard_service.dart';
import 'package:snipsnap/services/render_service.dart';
import 'package:snipsnap/services/storage_service.dart';
import 'package:snipsnap/utils/canvas_image_insert.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/header_bar.dart';
import 'package:snipsnap/views/components/style_picker.dart';
import 'package:snipsnap/views/components/tool_sidebar.dart';
import 'package:snipsnap/views/dialogs/capture_history_dialog.dart';
import 'package:snipsnap/views/editor_canvas.dart';
import 'package:snipsnap/views/gallery_sidebar.dart';

import 'support/base_image_settle.dart';

Uint8List _solidPng(int w, int h, {int r = 20, int g = 140, int b = 220}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(image));
}

Uint8List _solidJpg(int w, int h, {int r = 220, int g = 80, int b = 40}) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodeJpg(image));
}

CaptureItem _captureItem(
  String id, {
  CaptureMediaType mediaType = CaptureMediaType.image,
  DateTime? createdAt,
}) => CaptureItem(
  id: id,
  filePath: mediaType == CaptureMediaType.video
      ? '/nonexistent/$id.mp4'
      : '/nonexistent/$id.png',
  title: 'Capture $id',
  createdAt: createdAt ?? DateTime(2026, 11, 27, 12, 0),
  mediaType: mediaType,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CanvasImageInsert.computePlacementRect', () {
    test('keeps 1:1 native pixel size and centers small overlays', () {
      final rect = CanvasImageInsert.computePlacementRect(
        baseSize: const Size(1000, 800),
        overlaySize: const Size(200, 100),
      );
      expect(rect, const Rect.fromLTWH(400, 350, 200, 100));
    });

    test('scales oversized landscape overlay proportionally within 80%', () {
      final rect = CanvasImageInsert.computePlacementRect(
        baseSize: const Size(1000, 800),
        overlaySize: const Size(2000, 1000),
      );
      // Max allowed box is 800 x 640; width binds: scale = 800 / 2000 = 0.4
      expect(rect.width, closeTo(800, 0.01));
      expect(rect.height, closeTo(400, 0.01));
      expect(rect.left, closeTo(100, 0.01));
      expect(rect.top, closeTo(200, 0.01));
    });

    test('scales oversized portrait overlay proportionally within 80%', () {
      final rect = CanvasImageInsert.computePlacementRect(
        baseSize: const Size(1000, 800),
        overlaySize: const Size(500, 1600),
      );
      // Max allowed box is 800 x 640; height binds: scale = 640 / 1600 = 0.4
      expect(rect.width, closeTo(200, 0.01));
      expect(rect.height, closeTo(640, 0.01));
      expect(rect.left, closeTo(400, 0.01));
      expect(rect.top, closeTo(80, 0.01));
    });

    test('cascades consecutive inserts diagonally and stays inside bounds', () {
      final first = CanvasImageInsert.buildPatchAnnotation(
        id: 'p1',
        imageBytes: Uint8List(0),
        baseSize: const Size(1000, 800),
        overlaySize: const Size(200, 100),
      );
      final second = CanvasImageInsert.computePlacementRect(
        baseSize: const Size(1000, 800),
        overlaySize: const Size(200, 100),
        existingAnnotations: [first],
      );
      final firstRect = Rect.fromPoints(first.startPoint!, first.endPoint!);
      expect(second.topLeft.dx, greaterThan(firstRect.topLeft.dx));
      expect(second.topLeft.dy, greaterThan(firstRect.topLeft.dy));
      expect(second.right, lessThanOrEqualTo(1000));
      expect(second.bottom, lessThanOrEqualTo(800));
    });

    test('returns Rect.zero for degenerate sizes', () {
      expect(
        CanvasImageInsert.computePlacementRect(
          baseSize: Size.zero,
          overlaySize: const Size(100, 100),
        ),
        Rect.zero,
      );
      expect(
        CanvasImageInsert.computePlacementRect(
          baseSize: const Size(800, 600),
          overlaySize: const Size(0, 100),
        ),
        Rect.zero,
      );
    });
  });

  group('CanvasImageInsert.prepareImageBytes', () {
    test(
      'accepts valid PNG and returns original bytes and dimensions',
      () async {
        final png = _solidPng(64, 48);
        final prepared = await CanvasImageInsert.prepareImageBytes(png);
        expect(prepared, isNotNull);
        expect(prepared!.bytes, same(png));
        expect(prepared.size, const Size(64, 48));
      },
    );

    test('accepts valid JPEG and returns dimensions', () async {
      final jpg = _solidJpg(90, 60);
      final prepared = await CanvasImageInsert.prepareImageBytes(jpg);
      expect(prepared, isNotNull);
      expect(prepared!.size, const Size(90, 60));
    });

    test('returns null for empty or corrupt bytes', () async {
      expect(await CanvasImageInsert.prepareImageBytes(Uint8List(0)), isNull);
      expect(
        await CanvasImageInsert.prepareImageBytes(
          Uint8List.fromList([1, 2, 3, 4, 5, 6]),
        ),
        isNull,
      );
    });
  });

  group('CanvasImageInsert + RenderService.renderFlattenedPng', () {
    test('composites an inserted imagePatch onto the base canvas', () async {
      final tempDir = await Directory.systemTemp.createTemp('snipsnap_ins_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final basePath = '${tempDir.path}/base.png';
      await File(
        basePath,
      ).writeAsBytes(_solidPng(200, 200, r: 240, g: 240, b: 240));
      final overlayBytes = _solidPng(60, 40, r: 220, g: 30, b: 30);

      final patch = CanvasImageInsert.buildPatchAnnotation(
        id: 'overlay-1',
        imageBytes: overlayBytes,
        baseSize: const Size(200, 200),
        overlaySize: const Size(60, 40),
      );
      expect(patch.tool, CanvasTool.imagePatch);
      expect(patch.patchBytes, same(overlayBytes));

      final flattened = await RenderService.renderFlattenedPng(
        imagePath: basePath,
        annotations: [patch],
        canvasSize: const Size(400, 400),
      );
      expect(flattened, isNotNull);

      final decoded = img.decodePng(flattened!)!;
      expect(decoded.width, 200);
      expect(decoded.height, 200);

      // Center pixel should now reflect the red overlay.
      final center = decoded.getPixel(100, 100);
      expect(center.r, greaterThan(180));
      expect(center.g, lessThan(80));
      expect(center.b, lessThan(80));

      // Corner pixel should remain light gray background.
      final corner = decoded.getPixel(5, 5);
      expect(corner.r, greaterThan(200));
      expect(corner.g, greaterThan(200));
    });
  });

  group('ClipboardService.readClipboardImageBytes', () {
    const channel = MethodChannel('snipsnap/capture');
    final skipWithoutNativeChannel = !(Platform.isMacOS || Platform.isWindows);

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('returns pasted PNG bytes and deletes the temporary file', () async {
      final payload = _solidPng(16, 12);
      String? createdTempPath;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'pasteImageFromClipboard') {
              final args = call.arguments as Map<Object?, Object?>;
              createdTempPath = args['targetPath'] as String;
              await File(createdTempPath!).writeAsBytes(payload);
              return createdTempPath;
            }
            return null;
          });

      final bytes = await ClipboardService.readClipboardImageBytes();
      expect(bytes, isNotNull);
      expect(bytes, equals(payload));
      expect(createdTempPath, isNotNull);
      expect(File(createdTempPath!).existsSync(), isFalse);
    }, skip: skipWithoutNativeChannel);

    test('returns null when clipboard has no image', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async => null);

      final bytes = await ClipboardService.readClipboardImageBytes();
      expect(bytes, isNull);
    });
  });

  group('EditorCanvas patch sync & selection preservation', () {
    testWidgets(
      'switching tool to Select while assigning a new imagePatch preserves selection chrome',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('snipsnap_ec_');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final basePath = '${tempDir.path}/base.png';
        File(basePath).writeAsBytesSync(_solidPng(400, 300));

        final repaintKey = GlobalKey();
        final selectCallbacks = <Annotation?>[];

        Widget buildCanvas({
          required CanvasTool tool,
          required List<Annotation> annotations,
          String? selectedId,
        }) {
          return SnipThemeScope(
            theme: SnipTheme.forMode(SnipThemeMode.dark),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 600,
                  height: 500,
                  child: EditorCanvas(
                    imagePath: basePath,
                    annotations: annotations,
                    activeTool: tool,
                    selectedAnnotationId: selectedId,
                    onSelectAnnotation: selectCallbacks.add,
                    activeColor: const Color(0xFFEF4444),
                    strokeWidth: 4,
                    fontSize: 16,
                    isFilled: false,
                    stepCounter: 1,
                    onAnnotationAdded: (_) {},
                    onStepCounterIncremented: (_) {},
                    repaintBoundaryKey: repaintKey,
                  ),
                ),
              ),
            ),
          );
        }

        await tester.runAsync(() async {
          await tester.pumpWidget(
            buildCanvas(tool: CanvasTool.arrow, annotations: const []),
          );
          await settleBaseImage(tester, expected: const Size(400, 300));
        });
        await tester.pumpAndSettle();

        final patch = CanvasImageInsert.buildPatchAnnotation(
          id: 'pasted-1',
          imageBytes: _solidPng(80, 60, r: 220, g: 40, b: 40),
          baseSize: const Size(400, 300),
          overlaySize: const Size(80, 60),
        );

        await tester.runAsync(() async {
          await tester.pumpWidget(
            buildCanvas(
              tool: CanvasTool.select,
              annotations: [patch],
              selectedId: patch.id,
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));
          await tester.pump();
        });
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('selection-action-duplicate')),
          findsOneWidget,
        );
        expect(selectCallbacks, isNot(contains(null)));
      },
    );

    testWidgets('rapid consecutive patch list updates settle without errors', (
      tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('snipsnap_ec_race_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final basePath = '${tempDir.path}/base.png';
      File(basePath).writeAsBytesSync(_solidPng(400, 300));
      final repaintKey = GlobalKey();

      Widget buildCanvas(List<Annotation> annotations) {
        return SnipThemeScope(
          theme: SnipTheme.forMode(SnipThemeMode.light),
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 600,
                height: 500,
                child: EditorCanvas(
                  imagePath: basePath,
                  annotations: annotations,
                  activeTool: CanvasTool.select,
                  activeColor: const Color(0xFF000000),
                  strokeWidth: 4,
                  fontSize: 16,
                  isFilled: false,
                  stepCounter: 1,
                  onAnnotationAdded: (_) {},
                  onStepCounterIncremented: (_) {},
                  repaintBoundaryKey: repaintKey,
                ),
              ),
            ),
          ),
        );
      }

      await tester.runAsync(() async {
        await tester.pumpWidget(buildCanvas(const []));
        await settleBaseImage(tester, expected: const Size(400, 300));
      });
      await tester.pumpAndSettle();

      final p1 = CanvasImageInsert.buildPatchAnnotation(
        id: 'p1',
        imageBytes: _solidPng(60, 40, r: 200, g: 30, b: 30),
        baseSize: const Size(400, 300),
        overlaySize: const Size(60, 40),
      );
      final p2 = CanvasImageInsert.buildPatchAnnotation(
        id: 'p2',
        imageBytes: _solidPng(70, 50, r: 30, g: 200, b: 30),
        baseSize: const Size(400, 300),
        overlaySize: const Size(70, 50),
        existingAnnotations: [p1],
      );

      await tester.runAsync(() async {
        await tester.pumpWidget(buildCanvas([p1]));
        await tester.pumpWidget(buildCanvas([p1, p2]));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      });
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('StylePicker imagePatch properties', () {
    testWidgets(
      'hides Color swatches while keeping Opacity and layer quick actions',
      (tester) async {
        final patch = CanvasImageInsert.buildPatchAnnotation(
          id: 'patch-1',
          imageBytes: _solidPng(50, 50),
          baseSize: const Size(500, 500),
          overlaySize: const Size(50, 50),
        );

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(SnipThemeMode.dark),
            child: MaterialApp(
              home: Scaffold(
                body: StylePicker(
                  selectedColor: const Color(0xFFEF4444),
                  onColorChanged: (_) {},
                  strokeWidth: 4,
                  onStrokeWidthChanged: (_) {},
                  opacity: 0.8,
                  onOpacityChanged: (_) {},
                  fontSize: 18,
                  onFontSizeChanged: (_) {},
                  isFilled: false,
                  onFillChanged: (_) {},
                  activeTool: CanvasTool.select,
                  selectedAnnotation: patch,
                  onDuplicateSelected: () {},
                  onBringToFront: () {},
                  onSendToBack: () {},
                  onDeleteSelected: () {},
                ),
              ),
            ),
          ),
        );
        tester.takeException();

        expect(find.text('COLOR'), findsNothing);
        expect(find.text('OPACITY'), findsOneWidget);
        expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
        expect(find.byIcon(Icons.flip_to_front_rounded), findsOneWidget);
        expect(find.byIcon(Icons.flip_to_back_rounded), findsOneWidget);
        expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
      },
    );
  });

  group('HeaderBar canvas insert & paste menu', () {
    Widget buildHeader(
      double width, {
      VoidCallback? onPasteOntoCanvas,
      VoidCallback? onInsertImageOnCanvas,
      VoidCallback? onPasteFromClipboard,
    }) {
      return SnipThemeScope(
        theme: SnipTheme.forMode(SnipThemeMode.dark),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: HeaderBar(
                onSnipInteractive: () {},
                onImportImage: () {},
                onPasteFromClipboard: onPasteFromClipboard,
                onPasteOntoCanvas: onPasteOntoCanvas,
                onInsertImageOnCanvas: onInsertImageOnCanvas,
                onUndo: () {},
                onRedo: () {},
                onClear: () {},
                onCopyToClipboard: () {},
                onSaveAs: () {},
                onToggleSidebar: () {},
                onOpenShortcutSettings: () {},
                onToggleThemeMode: () {},
                onOpenAboutDialog: () {},
                canUndo: false,
                canRedo: false,
                isSidebarOpen: true,
                hasCapture: true,
              ),
            ),
          ),
        ),
      );
    }

    for (final width in <double>[720, 1440]) {
      testWidgets('lays out without overflow at ${width.toInt()}px', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          buildHeader(
            width,
            onPasteOntoCanvas: () {},
            onInsertImageOnCanvas: () {},
            onPasteFromClipboard: () {},
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'Capture Modes menu shows and triggers Paste onto Canvas, Insert Image, and Paste as New Capture',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var pastedCanvas = 0;
        var insertedFile = 0;
        var pastedNew = 0;

        await tester.pumpWidget(
          buildHeader(
            1440,
            onPasteOntoCanvas: () => pastedCanvas++,
            onInsertImageOnCanvas: () => insertedFile++,
            onPasteFromClipboard: () => pastedNew++,
          ),
        );

        Future<void> openMenuAndTap(String label) async {
          await tester.tap(find.byTooltip('Capture Modes'));
          await tester.pumpAndSettle();
          expect(find.text(label), findsOneWidget);
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }

        await openMenuAndTap('Paste onto Canvas');
        expect(pastedCanvas, 1);

        await openMenuAndTap('Insert Image onto Canvas…');
        expect(insertedFile, 1);

        await openMenuAndTap('Paste as New Capture');
        expect(pastedNew, 1);
      },
    );
  });

  group('ToolSidebar Insert Image button', () {
    testWidgets('renders Image button when wired and triggers callback', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var tapped = 0;
      await tester.pumpWidget(
        SnipThemeScope(
          theme: SnipTheme.forMode(SnipThemeMode.light),
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 1300,
                child: ToolSidebar(
                  activeTool: CanvasTool.select,
                  onToolSelected: (_) {},
                  onInsertImage: () => tapped++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const ValueKey('tool-sidebar-insert-image'));
      expect(btn, findsOneWidget);
      await tester.tap(btn);
      expect(tapped, 1);
    });
  });

  group('GallerySidebar quick-insert overlay', () {
    testWidgets(
      'shows insert button only on non-active image cards and inserts without switching capture',
      (tester) async {
        final active = _captureItem('a');
        final otherImg = _captureItem('b');
        final video = _captureItem('v', mediaType: CaptureMediaType.video);

        final selected = <CaptureItem>[];
        final inserted = <CaptureItem>[];

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(SnipThemeMode.dark),
            child: MaterialApp(
              home: Scaffold(
                body: GallerySidebar(
                  items: [active, otherImg, video],
                  activeItem: active,
                  onSelectItem: selected.add,
                  onDeleteItem: (_) {},
                  onClose: () {},
                  onInsertItemOnCanvas: inserted.add,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('insert-item-on-canvas-a')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('insert-item-on-canvas-v')),
          findsNothing,
        );
        final insertBtn = find.byKey(const ValueKey('insert-item-on-canvas-b'));
        expect(insertBtn, findsOneWidget);

        await tester.tap(insertBtn);
        await tester.pumpAndSettle();

        expect(inserted.map((c) => c.id), ['b']);
        expect(selected, isEmpty);
      },
    );

    testWidgets('hides insert buttons when active capture is a video', (
      tester,
    ) async {
      final activeVideo = _captureItem('v', mediaType: CaptureMediaType.video);
      final otherImg = _captureItem('b');

      await tester.pumpWidget(
        SnipThemeScope(
          theme: SnipTheme.forMode(SnipThemeMode.dark),
          child: MaterialApp(
            home: Scaffold(
              body: GallerySidebar(
                items: [activeVideo, otherImg],
                activeItem: activeVideo,
                onSelectItem: (_) {},
                onDeleteItem: (_) {},
                onClose: () {},
                onInsertItemOnCanvas: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('insert-item-on-canvas-b')),
        findsNothing,
      );
    });
  });

  group('CaptureHistoryDialog quick-insert overlay', () {
    testWidgets(
      'shows insert button on non-active image cards and calls onInsertItemOnCanvas',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime(2026, 11, 27, 12, 0);
        final cutoff = DateTime(2026, 11, 20);
        final active = _captureItem('active', createdAt: now);
        final oldImg = _captureItem(
          'old_img',
          createdAt: DateTime(2026, 11, 18, 10, 0),
        );
        final oldVid = _captureItem(
          'old_vid',
          mediaType: CaptureMediaType.video,
          createdAt: DateTime(2026, 11, 18, 9, 0),
        );

        final inserted = <CaptureItem>[];
        final selected = <CaptureItem>[];

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(SnipThemeMode.light),
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () {
                      showDialog<void>(
                        context: context,
                        builder: (_) => CaptureHistoryDialog(
                          recentCutoff: cutoff,
                          olderCount: 2,
                          activeItem: active,
                          nowOverride: now,
                          onSelectItem: selected.add,
                          onDeleteItem: (_) async {},
                          onInsertItemOnCanvas: inserted.add,
                          loadPage:
                              ({
                                before,
                                required limit,
                                required offset,
                              }) async {
                                final pool = [oldImg, oldVid];
                                return (
                                  items: pool,
                                  dbCount: pool.length,
                                  hasMore: false,
                                );
                              },
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('history-dialog-insert-old_vid')),
          findsNothing,
        );
        final insertBtn = find.byKey(
          const ValueKey('history-dialog-insert-old_img'),
        );
        expect(insertBtn, findsOneWidget);

        await tester.tap(insertBtn);
        await tester.pumpAndSettle();

        expect(inserted.map((c) => c.id), ['old_img']);
        expect(selected, isEmpty);
      },
    );
  });

  // Gene - Dec, 8, 2026: tests for macOS file_picker skip check, 1:1 expanding paste/flatten, and non-destructive region copy
  group('StorageService.ensureFilePickerReady', () {
    test('completes cleanly and caches without throwing in tests', () async {
      StorageService.resetFilePickerReadyForTest();
      await StorageService.ensureFilePickerReady();
      await StorageService.ensureFilePickerReady();
    });
  });

  group('CanvasImageInsert expanding canvas placement & bounds', () {
    test(
      'preserveNativeSize keeps 1:1 dimensions for oversized images and offsets past origin',
      () {
        final rect = CanvasImageInsert.computePlacementRect(
          baseSize: const Size(1000, 800),
          overlaySize: const Size(2000, 1000),
          preserveNativeSize: true,
        );
        expect(rect.width, 2000);
        expect(rect.height, 1000);
        expect(rect.left, greaterThan(0));
        expect(rect.top, greaterThan(0));
      },
    );

    test(
      'preserveNativeSize cascades consecutive large inserts without clamping',
      () {
        final first = CanvasImageInsert.buildPatchAnnotation(
          id: 'p1',
          imageBytes: Uint8List(0),
          baseSize: const Size(500, 400),
          overlaySize: const Size(600, 500),
          preserveNativeSize: true,
        );
        final secondRect = CanvasImageInsert.computePlacementRect(
          baseSize: const Size(500, 400),
          overlaySize: const Size(600, 500),
          existingAnnotations: [first],
          preserveNativeSize: true,
        );
        expect(secondRect.left, greaterThan(first.startPoint!.dx));
        expect(secondRect.top, greaterThan(first.startPoint!.dy));
        expect(secondRect.width, 600);
        expect(secondRect.height, 500);
      },
    );

    test('computeRequiredExpansion returns null when patches stay inside', () {
      final inside = CanvasImageInsert.buildPatchAnnotation(
        id: 'inside',
        imageBytes: Uint8List(0),
        baseSize: const Size(800, 600),
        overlaySize: const Size(100, 100),
      );
      expect(
        CanvasImageInsert.computeRequiredExpansion(
          baseSize: const Size(800, 600),
          annotations: [inside],
        ),
        isNull,
      );
      expect(
        CanvasImageInsert.computeRequiredExpansion(
          baseSize: Size.zero,
          annotations: [inside],
        ),
        isNull,
      );
    });

    test(
      'computeRequiredExpansion handles positive, negative, and rotated overhangs',
      () {
        final bottomRight = Annotation(
          id: 'br',
          tool: CanvasTool.imagePatch,
          color: const Color(0x00000000),
          startPoint: const Offset(150, 100),
          endPoint: const Offset(300, 260),
        );
        final brExp = CanvasImageInsert.computeRequiredExpansion(
          baseSize: const Size(200, 200),
          annotations: [bottomRight],
        );
        expect(brExp, isNotNull);
        expect(brExp!.targetLeft, 0);
        expect(brExp.targetTop, 0);
        expect(brExp.width, 300);
        expect(brExp.height, 260);
        expect(brExp.shift, Offset.zero);

        final topLeft = Annotation(
          id: 'tl',
          tool: CanvasTool.imagePatch,
          color: const Color(0x00000000),
          startPoint: const Offset(-40, -25),
          endPoint: const Offset(60, 75),
        );
        final tlExp = CanvasImageInsert.computeRequiredExpansion(
          baseSize: const Size(200, 200),
          annotations: [topLeft],
        );
        expect(tlExp, isNotNull);
        expect(tlExp!.targetLeft, -40);
        expect(tlExp.targetTop, -25);
        expect(tlExp.width, 240);
        expect(tlExp.height, 225);
        expect(tlExp.shift, const Offset(40, 25));

        final rotatedNearEdge = Annotation(
          id: 'rot',
          tool: CanvasTool.imagePatch,
          color: const Color(0x00000000),
          startPoint: const Offset(110, 10),
          endPoint: const Offset(198, 90),
          rotation: math.pi / 4,
        );
        final rotExp = CanvasImageInsert.computeRequiredExpansion(
          baseSize: const Size(200, 200),
          annotations: [rotatedNearEdge],
        );
        expect(rotExp, isNotNull);
        expect(rotExp!.width, greaterThan(200));
      },
    );
  });

  group('RenderService canvas expansion & flattened overhang', () {
    test(
      'expandBaseImagePng pads transparently and offsets original pixels',
      () async {
        final baseBytes = _solidPng(100, 80, r: 30, g: 160, b: 90);
        final expandedBytes = await RenderService.expandBaseImagePng(
          imageBytes: baseBytes,
          targetLeft: -20,
          targetTop: -10,
          width: 150,
          height: 110,
        );
        expect(expandedBytes, isNotNull);

        final decoded = img.decodePng(expandedBytes!)!;
        expect(decoded.width, 150);
        expect(decoded.height, 110);

        final paddedCorner = decoded.getPixel(5, 5);
        expect(paddedCorner.a, 0);

        final shiftedOriginal = decoded.getPixel(40, 30);
        expect(shiftedOriginal.a, greaterThan(240));
        expect(shiftedOriginal.g, greaterThan(130));
      },
    );

    test(
      'renderFlattenedPng expands output for overhanging imagePatch without clipping',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('snipsnap_exp_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final basePath = '${tempDir.path}/base.png';
        await File(
          basePath,
        ).writeAsBytes(_solidPng(120, 100, r: 220, g: 220, b: 220));
        final patchBytes = _solidPng(160, 140, r: 20, g: 90, b: 230);

        final patch = CanvasImageInsert.buildPatchAnnotation(
          id: 'overhang-1',
          imageBytes: patchBytes,
          baseSize: const Size(120, 100),
          overlaySize: const Size(160, 140),
          preserveNativeSize: true,
        );
        expect(patch.endPoint!.dx, greaterThan(120));
        expect(patch.endPoint!.dy, greaterThan(100));

        final flattened = await RenderService.renderFlattenedPng(
          imagePath: basePath,
          annotations: [patch],
          canvasSize: const Size(400, 400),
        );
        expect(flattened, isNotNull);

        final decoded = img.decodePng(flattened!)!;
        expect(decoded.width, patch.endPoint!.dx.ceil());
        expect(decoded.height, patch.endPoint!.dy.ceil());

        // Top-left corner belongs to the original gray base image.
        final baseCorner = decoded.getPixel(4, 4);
        expect(baseCorner.r, greaterThan(190));
        expect(baseCorner.g, greaterThan(190));
        expect(baseCorner.b, greaterThan(190));

        // Area past old 120x100 boundary has the blue pasted image pixels.
        final overhangPixel = decoded.getPixel(
          decoded.width - 10,
          decoded.height - 10,
        );
        expect(overhangPixel.b, greaterThan(190));
        expect(overhangPixel.r, lessThan(60));
      },
    );
  });

  group('EditorCanvas non-destructive marquee copy', () {
    // Gene - Dec, 16, 2026: override ClipboardService directly so Linux CI does not shell out to xclip/wl-copy
    // Old implementation:
    // const captureChannel = MethodChannel('snipsnap/capture');
    //
    // tearDown(() {
    //   TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    //       .setMockMethodCallHandler(captureChannel, null);
    // });
    tearDown(() {
      ClipboardService.debugCopyImageBytesOverride = null;
    });

    testWidgets(
      'marquee selection shows Copy pill and copies region without cutting the source file',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(700, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final tempDir = Directory.systemTemp.createTempSync(
          'snipsnap_marquee_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final imagePath = '${tempDir.path}/source.png';
        File(
          imagePath,
        ).writeAsBytesSync(_solidPng(400, 300, r: 210, g: 40, b: 40));

        Uint8List? copiedClipboardBytes;
        // Gene - Dec, 16, 2026: capture clipboard bytes via debugCopyImageBytesOverride instead of MethodChannel
        // Old implementation:
        // String? copiedClipboardPath;
        // TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        //     .setMockMethodCallHandler(captureChannel, (MethodCall call) async {
        //       if (call.method == 'copyImageToClipboard') {
        //         final args = call.arguments as Map<Object?, Object?>;
        //         copiedClipboardBytes = args['bytes'] as Uint8List?;
        //         copiedClipboardPath = args['filePath'] as String?;
        //         return true;
        //       }
        //       return null;
        //     });
        ClipboardService.debugCopyImageBytesOverride = (Uint8List bytes) async {
          copiedClipboardBytes = bytes;
          return true;
        };

        final messages = <String>[];
        final repaintKey = GlobalKey();

        await tester.runAsync(() async {
          await tester.pumpWidget(
            SnipThemeScope(
              theme: SnipTheme.forMode(SnipThemeMode.dark),
              child: MaterialApp(
                home: Scaffold(
                  body: SizedBox(
                    width: 500,
                    height: 460,
                    child: EditorCanvas(
                      imagePath: imagePath,
                      annotations: const [],
                      activeTool: CanvasTool.select,
                      activeColor: const Color(0xFF000000),
                      strokeWidth: 4,
                      fontSize: 16,
                      isFilled: false,
                      stepCounter: 1,
                      onAnnotationAdded: (_) {},
                      onStepCounterIncremented: (_) {},
                      onShowMessage: messages.add,
                      repaintBoundaryKey: repaintKey,
                    ),
                  ),
                ),
              ),
            ),
          );
          await settleBaseImage(tester, expected: const Size(400, 300));
        });
        await tester.pumpAndSettle();

        final box = repaintKey.currentContext!.findRenderObject() as RenderBox;
        Offset at(double dx, double dy) => box.localToGlobal(Offset(dx, dy));

        await tester.runAsync(() async {
          final gesture = await tester.startGesture(
            at(100, 100),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 16));
          for (var i = 1; i <= 10; i++) {
            await gesture.moveTo(
              Offset.lerp(at(100, 100), at(240, 200), i / 10)!,
            );
            await tester.pump(const Duration(milliseconds: 16));
          }
          await gesture.up();
          await tester.pump();
        });
        await tester.pumpAndSettle();

        final copyBtn = find.byKey(
          const ValueKey('floating-selection-action-copy'),
        );
        expect(copyBtn, findsOneWidget);
        expect(
          find.byKey(const ValueKey('floating-selection-action-cut')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('floating-selection-action-delete')),
          findsOneWidget,
        );

        // Gene - Dec, 16, 2026: poll until copy callback fires instead of waiting a fixed 250ms
        // Old implementation:
        // await tester.runAsync(() async {
        //   await tester.tap(copyBtn);
        //   await Future<void>.delayed(const Duration(milliseconds: 250));
        //   await tester.pump();
        // });
        // await tester.pumpAndSettle();
        //
        // final payload =
        //     copiedClipboardBytes ??
        //     (copiedClipboardPath != null
        //         ? File(copiedClipboardPath!).readAsBytesSync()
        //         : null);
        await tester.runAsync(() async {
          await tester.tap(copyBtn);
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (copiedClipboardBytes == null &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          await tester.pump();
        });
        await tester.pumpAndSettle();

        final payload = copiedClipboardBytes;
        expect(payload, isNotNull);
        final copiedImg = img.decodePng(payload!)!;
        expect(copiedImg.width, greaterThan(10));
        expect(copiedImg.height, greaterThan(10));
        expect(messages, contains('Copied selected region to clipboard!'));

        // Verify source PNG was not mutated into a transparent cutout.
        final sourceAfter = img.decodePng(File(imagePath).readAsBytesSync())!;
        var opaqueRedPixels = 0;
        for (var y = 0; y < sourceAfter.height; y++) {
          for (var x = 0; x < sourceAfter.width; x++) {
            final p = sourceAfter.getPixel(x, y);
            if (p.a > 200 && p.r > 180) opaqueRedPixels++;
          }
        }
        expect(opaqueRedPixels, 400 * 300);
      },
    );
  });
}
