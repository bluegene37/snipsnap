import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/utils/annotation_alignment.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/header_bar.dart';
import 'package:snipsnap/views/components/inspector_panel.dart';
import 'package:snipsnap/views/components/layers_panel.dart';
import 'package:snipsnap/views/components/style_picker.dart';
import 'package:snipsnap/views/components/tool_sidebar.dart';

Widget _wrapTheme(SnipThemeMode mode, Widget child) {
  return SnipThemeScope(
    theme: SnipTheme.forMode(mode),
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

Annotation _rectAnn(
  String id, {
  Rect rect = const Rect.fromLTWH(10, 10, 50, 40),
  bool isHidden = false,
  bool isLocked = false,
}) {
  return Annotation(
    id: id,
    tool: CanvasTool.shape,
    color: const Color(0xFF0EA5E9),
    rect: rect,
    isHidden: isHidden,
    isLocked: isLocked,
  );
}

void main() {
  group('LayersPanel', () {
    for (final mode in SnipThemeMode.values) {
      testWidgets('[${mode.name}] renders empty state cleanly at 250px', (
        tester,
      ) async {
        await tester.pumpWidget(
          _wrapTheme(
            mode,
            SizedBox(
              width: 250,
              height: 500,
              child: LayersPanel(
                annotations: const [],
                selectedIds: const {},
                onSelectLayer: (_, {bool additive = false}) {},
                onReorderLayers: (_, _) {},
                onToggleVisibility: (_) {},
                onToggleLock: (_) {},
                onDeleteLayer: (_) {},
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.text('No annotations yet'), findsOneWidget);
        expect(find.text('Clear All'), findsNothing);
      });
    }

    test('labelFor returns descriptive labels for all tool types', () {
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 't1',
            tool: CanvasTool.text,
            color: Colors.white,
            text: 'Hello world',
            startPoint: Offset.zero,
          ),
        ),
        'Text "Hello world"',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 's1',
            tool: CanvasTool.stepMarker,
            color: Colors.red,
            stepNumber: 3,
            startPoint: Offset.zero,
          ),
        ),
        'Step #3',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'sp1',
            tool: CanvasTool.spotlight,
            color: Colors.white,
            rect: const Rect.fromLTWH(0, 0, 50, 50),
          ),
        ),
        'Spotlight',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'm1',
            tool: CanvasTool.magnifier,
            color: Colors.white,
            magnification: 2.5,
            rect: const Rect.fromLTWH(0, 0, 50, 50),
          ),
        ),
        'Magnifier 2.5x',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'b1',
            tool: CanvasTool.blur,
            color: Colors.grey,
            blurType: BlurType.pixelate,
            rect: const Rect.fromLTWH(0, 0, 50, 50),
          ),
        ),
        'Blur (Pixelate)',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'a1',
            tool: CanvasTool.arrow,
            color: Colors.red,
            startPoint: Offset.zero,
            endPoint: const Offset(10, 10),
          ),
        ),
        'Arrow',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'l1',
            tool: CanvasTool.line,
            color: Colors.red,
            startPoint: Offset.zero,
            endPoint: const Offset(10, 10),
          ),
        ),
        'Line',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'p1',
            tool: CanvasTool.pen,
            color: Colors.red,
            points: const [Offset.zero, Offset(5, 5)],
          ),
        ),
        'Pen',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'h1',
            tool: CanvasTool.highlight,
            color: Colors.yellow,
            points: const [Offset.zero, Offset(5, 5)],
          ),
        ),
        'Highlight',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'r1',
            tool: CanvasTool.ruler,
            color: Colors.amber,
            startPoint: Offset.zero,
            endPoint: const Offset(10, 10),
          ),
        ),
        'Ruler',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'sh1',
            tool: CanvasTool.shape,
            color: Colors.blue,
            rect: const Rect.fromLTWH(0, 0, 50, 50),
          ),
        ),
        'Shape',
      );
      expect(
        LayersPanel.labelFor(
          Annotation(
            id: 'ip1',
            tool: CanvasTool.imagePatch,
            color: Colors.white,
            rect: const Rect.fromLTWH(0, 0, 50, 50),
          ),
        ),
        'Cut Patch',
      );
    });

    testWidgets(
      'displays annotations front-to-back and avoids overflow with long text',
      (tester) async {
        final back = Annotation(
          id: 'back',
          tool: CanvasTool.text,
          color: Colors.white,
          text: 'Bottom Layer',
          startPoint: Offset.zero,
        );
        final front = Annotation(
          id: 'front',
          tool: CanvasTool.text,
          color: Colors.white,
          text:
              'Top Layer With A Very Long Label That Must Ellipsize At 250px Width',
          startPoint: Offset.zero,
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.dark,
            SizedBox(
              width: 250,
              height: 500,
              child: LayersPanel(
                annotations: [back, front],
                selectedIds: const {'front'},
                onSelectLayer: (_, {bool additive = false}) {},
                onReorderLayers: (_, _) {},
                onToggleVisibility: (_) {},
                onToggleLock: (_) {},
                onDeleteLayer: (_) {},
                onClearAll: () {},
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);

        final topLabel = find.text(LayersPanel.labelFor(front));
        final bottomLabel = find.text(LayersPanel.labelFor(back));
        expect(topLabel, findsOneWidget);
        expect(bottomLabel, findsOneWidget);

        // Front-most item renders higher (smaller dy) than back-most item.
        expect(
          tester.getTopLeft(topLabel).dy,
          lessThan(tester.getTopLeft(bottomLabel).dy),
        );
        expect(find.text('Clear All'), findsOneWidget);
      },
    );

    testWidgets(
      'handles select, additive shift-select, visibility, lock, delete, and clear all',
      (tester) async {
        String? selectedId;
        bool? selectedAdditive;
        String? toggledVis;
        String? toggledLock;
        String? deletedId;
        var cleared = false;

        final a1 = _rectAnn('a1', isHidden: true, isLocked: false);
        final a2 = _rectAnn('a2', isHidden: false, isLocked: true);

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            SizedBox(
              width: 250,
              height: 500,
              child: LayersPanel(
                annotations: [a1, a2],
                selectedIds: const {'a2'},
                onSelectLayer: (id, {bool additive = false}) {
                  selectedId = id;
                  selectedAdditive = additive;
                },
                onReorderLayers: (_, _) {},
                onToggleVisibility: (id) => toggledVis = id,
                onToggleLock: (id) => toggledLock = id,
                onDeleteLayer: (id) => deletedId = id,
                onClearAll: () => cleared = true,
              ),
            ),
          ),
        );

        // Tap row for a1 without Shift
        await tester.tap(find.byKey(const ValueKey('layer_row_a1')));
        expect(selectedId, 'a1');
        expect(selectedAdditive, isFalse);

        // Hold Shift and tap row for a2
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        addTearDown(() async {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        });
        await tester.tap(find.byKey(const ValueKey('layer_row_a2')));
        expect(selectedId, 'a2');
        expect(selectedAdditive, isTrue);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

        // Visibility button on a1 (currently hidden)
        await tester.tap(find.byIcon(Icons.visibility_off_outlined));
        expect(toggledVis, 'a1');

        // Lock button on a2 (currently locked)
        await tester.tap(find.byIcon(Icons.lock_rounded));
        expect(toggledLock, 'a2');

        // Delete button on first row (a2 is at top)
        await tester.tap(find.byIcon(Icons.close_rounded).first);
        expect(deletedId, 'a2');

        // Clear All
        await tester.tap(find.text('Clear All'));
        expect(cleared, isTrue);
      },
    );

    test('mapUiReorderToBackToFront converts UI indices to back-to-front', () {
      // Back-to-front: [A, B, C] (n=3). UI: [C (0), B (1), A (2)].
      // Drag C (uiOld=0) below B (Flutter passes uiNew=2 -> adjustedUiNew=1).
      final dragDown = LayersPanel.mapUiReorderToBackToFront(3, 0, 2);
      expect(dragDown.oldIndex, 2);
      expect(dragDown.newIndex, 1);

      final listDown = ['A', 'B', 'C'];
      final movedDown = listDown.removeAt(dragDown.oldIndex);
      listDown.insert(dragDown.newIndex, movedDown);
      expect(listDown, ['A', 'C', 'B']);

      // Drag A (uiOld=2) to top (uiNew=0 -> adjustedUiNew=0).
      final dragUp = LayersPanel.mapUiReorderToBackToFront(3, 2, 0);
      expect(dragUp.oldIndex, 0);
      expect(dragUp.newIndex, 2);

      final listUp = ['A', 'B', 'C'];
      final movedUp = listUp.removeAt(dragUp.oldIndex);
      listUp.insert(dragUp.newIndex, movedUp);
      expect(listUp, ['B', 'C', 'A']);
    });

    testWidgets('dragging a layer row emits mapped back-to-front indices', (
      tester,
    ) async {
      int? emittedOld;
      int? emittedNew;

      final items = [_rectAnn('a0'), _rectAnn('a1'), _rectAnn('a2')];
      await tester.pumpWidget(
        _wrapTheme(
          SnipThemeMode.light,
          SizedBox(
            width: 250,
            height: 500,
            child: LayersPanel(
              annotations: items,
              selectedIds: const {},
              onSelectLayer: (_, {bool additive = false}) {},
              onReorderLayers: (oldIdx, newIdx) {
                emittedOld = oldIdx;
                emittedNew = newIdx;
              },
              onToggleVisibility: (_) {},
              onToggleLock: (_) {},
              onDeleteLayer: (_) {},
            ),
          ),
        ),
      );

      // Top row in UI is a2 (back-to-front index 2). Drag its handle down past a1.
      final firstHandle = find.byIcon(Icons.drag_indicator_rounded).first;
      await tester.drag(firstHandle, const Offset(0, 40));
      await tester.pumpAndSettle();

      expect(emittedOld, 2);
      expect(emittedNew, 1);
    });

    testWidgets(
      'shows multi-select align and distribute strip without overflow at 250px',
      (tester) async {
        AlignmentAxis? aligned;
        DistributeAxis? distributed;
        var duplicated = false;
        var deletedSelected = false;

        final items = [_rectAnn('a1'), _rectAnn('a2'), _rectAnn('a3')];

        for (final mode in SnipThemeMode.values) {
          await tester.pumpWidget(
            _wrapTheme(
              mode,
              SizedBox(
                width: 250,
                height: 600,
                child: LayersPanel(
                  annotations: items,
                  selectedIds: const {'a1', 'a2'},
                  onSelectLayer: (_, {bool additive = false}) {},
                  onReorderLayers: (_, _) {},
                  onToggleVisibility: (_) {},
                  onToggleLock: (_) {},
                  onDeleteLayer: (_) {},
                  onDuplicateSelected: () => duplicated = true,
                  onDeleteSelected: () => deletedSelected = true,
                  onAlignSelected: (axis) => aligned = axis,
                  onDistributeSelected: (axis) => distributed = axis,
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.text('2 selected'), findsOneWidget);
        }

        // Distribute buttons disabled when < 3 selected
        await tester.tap(find.byTooltip('Distribute Horizontally'));
        expect(distributed, isNull);

        await tester.tap(find.byTooltip('Align Left'));
        expect(aligned, AlignmentAxis.left);

        await tester.tap(find.byTooltip('Duplicate Selected'));
        expect(duplicated, isTrue);

        await tester.tap(find.byTooltip('Delete Selected'));
        expect(deletedSelected, isTrue);

        // With 3 selected, distribute is enabled
        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            SizedBox(
              width: 250,
              height: 600,
              child: LayersPanel(
                annotations: items,
                selectedIds: const {'a1', 'a2', 'a3'},
                onSelectLayer: (_, {bool additive = false}) {},
                onReorderLayers: (_, _) {},
                onToggleVisibility: (_) {},
                onToggleLock: (_) {},
                onDeleteLayer: (_) {},
                onAlignSelected: (axis) => aligned = axis,
                onDistributeSelected: (axis) => distributed = axis,
              ),
            ),
          ),
        );

        await tester.tap(find.byTooltip('Distribute Horizontally'));
        expect(distributed, DistributeAxis.horizontal);
        await tester.tap(find.byTooltip('Distribute Vertically'));
        expect(distributed, DistributeAxis.vertical);
      },
    );
  });

  group('InspectorPanel 3-tab mode', () {
    for (final mode in SnipThemeMode.values) {
      testWidgets(
        '[${mode.name}] renders Style | Backdrop | Layers at 250px with zero overflow',
        (tester) async {
          var activeTab = InspectorTab.style;

          await tester.pumpWidget(
            _wrapTheme(
              mode,
              SizedBox(
                width: 250,
                height: 600,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    return InspectorPanel(
                      activeTab: activeTab,
                      onTabChanged: (tab) => setState(() => activeTab = tab),
                      isBackdropEnabled: true,
                      layerCount: 3,
                      styleChild: const Text('Style Body'),
                      backdropChild: const Text('Backdrop Body'),
                      layersChild: const Text('Layers Body'),
                      onCloseDrawer: () {},
                    );
                  },
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.textContaining('Layers'), findsOneWidget);

          await tester.tap(find.textContaining('Layers'));
          await tester.pump();
          expect(activeTab, InspectorTab.layers);
          expect(find.text('Layers Body'), findsOneWidget);
        },
      );
    }
  });

  group('ToolSidebar, StylePicker, HeaderBar Phase 1B Task 5 additions', () {
    testWidgets('ToolSidebar includes Spot (O) and Zoom (Z) tools', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      CanvasTool? picked;
      await tester.pumpWidget(
        _wrapTheme(
          SnipThemeMode.dark,
          SizedBox(
            height: 1400,
            child: ToolSidebar(
              activeTool: CanvasTool.select,
              onToolSelected: (t) => picked = t,
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Spot'), findsOneWidget);
      expect(find.text('Zoom'), findsOneWidget);

      await tester.tap(find.text('Spot'));
      expect(picked, CanvasTool.spotlight);

      await tester.tap(find.text('Zoom'));
      expect(picked, CanvasTool.magnifier);
    });

    testWidgets(
      'StylePicker renders Spotlight, Magnifier, Auto-Redact, and Align sections',
      (tester) async {
        double? newDim;
        double? newZoom;
        var resetTarget = false;
        var autoRedacted = false;
        AlignmentAxis? aligned;

        Widget buildPicker({
          required CanvasTool tool,
          Annotation? selectedAnnotation,
          int selectedCount = 0,
        }) {
          return _wrapTheme(
            SnipThemeMode.dark,
            StylePicker(
              selectedColor: Colors.white,
              onColorChanged: (_) {},
              strokeWidth: 3.0,
              onStrokeWidthChanged: (_) {},
              opacity: 1.0,
              onOpacityChanged: (_) {},
              fontSize: 18.0,
              onFontSizeChanged: (_) {},
              isFilled: false,
              onFillChanged: (_) {},
              activeTool: tool,
              shapeKind: ShapeKind.rectangle,
              onShapeKindChanged: (_) {},
              dimOpacity: 0.60,
              onDimOpacityChanged: (v) => newDim = v,
              magnification: 2.0,
              onMagnificationChanged: (v) => newZoom = v,
              onResetMagnifierTarget: () => resetTarget = true,
              onAutoRedact: () => autoRedacted = true,
              selectedCount: selectedCount,
              onAlignSelected: (a) => aligned = a,
              onDistributeSelected: (_) {},
              selectedAnnotation: selectedAnnotation,
            ),
          );
        }

        // Spotlight controls
        await tester.pumpWidget(buildPicker(tool: CanvasTool.spotlight));
        expect(find.text('SPOTLIGHT SHAPE'), findsOneWidget);
        expect(find.text('DIM OPACITY'), findsOneWidget);
        final dimSlider = find.byType(Slider).first;
        await tester.ensureVisible(dimSlider);
        await tester.drag(dimSlider, const Offset(30, 0));
        expect(newDim, isNotNull);

        // Magnifier controls + Center Lens button when controlPoint is set
        final magAnn = Annotation(
          id: 'mag_1',
          tool: CanvasTool.magnifier,
          color: Colors.white,
          rect: const Rect.fromLTWH(20, 20, 80, 80),
          controlPoint: const Offset(10, 10),
        );
        await tester.pumpWidget(
          buildPicker(
            tool: CanvasTool.magnifier,
            selectedAnnotation: magAnn,
            selectedCount: 2,
          ),
        );
        expect(find.text('ALIGN & DISTRIBUTE (2)'), findsOneWidget);
        expect(find.text('LENS SHAPE'), findsOneWidget);
        expect(find.text('ZOOM LEVEL'), findsOneWidget);
        expect(find.text('Center Lens'), findsOneWidget);

        await tester.tap(find.byTooltip('Align Right'));
        expect(aligned, AlignmentAxis.right);

        await tester.ensureVisible(find.text('3x'));
        await tester.tap(find.text('3x'));
        expect(newZoom, 3.0);

        await tester.ensureVisible(find.text('Center Lens'));
        await tester.tap(find.text('Center Lens'));
        expect(resetTarget, isTrue);

        // Blur Auto-Redact button
        await tester.pumpWidget(buildPicker(tool: CanvasTool.blur));
        await tester.ensureVisible(find.text('Auto-Redact (OCR)'));
        await tester.tap(find.text('Auto-Redact (OCR)'));
        expect(autoRedacted, isTrue);
      },
    );

    testWidgets('HeaderBar overflow menu triggers onAutoRedact when wired', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var triggered = false;
      await tester.pumpWidget(
        _wrapTheme(
          SnipThemeMode.dark,
          SizedBox(
            width: 1440,
            child: HeaderBar(
              onSnipInteractive: () {},
              onImportImage: () {},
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
              onAutoRedact: () => triggered = true,
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('More Options'));
      await tester.pumpAndSettle();

      final item = find.text('Auto-Redact Sensitive Text (OCR)');
      expect(item, findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();

      expect(triggered, isTrue);
    });
  });
}
