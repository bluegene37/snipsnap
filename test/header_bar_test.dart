// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/services/update/update_controller.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/header_bar.dart';

// Gene - Oct, 27, 2026: Added optional onSnipScrolling parameter to _harness.
// Old implementation:
// Widget _harness({
//   required double width,
//   bool hasCapture = true,
//   bool canUndo = true,
//   bool canRedo = true,
//   bool canClear = true,
//   bool isDarkMode = true,
//   VoidCallback? onFlattenCanvas,
// }) {
Widget _harness({
  required double width,
  bool hasCapture = true,
  bool canUndo = true,
  bool canRedo = true,
  bool canClear = true,
  bool isDarkMode = true,
  VoidCallback? onFlattenCanvas,
  VoidCallback? onSnipScrolling,
  // Gene - Dec, 20, 2026: wire Pin to Screen callback in HeaderBar test harness
  VoidCallback? onPinToScreen,
}) {
  return SnipThemeScope(
    theme: SnipTheme.forMode(
      isDarkMode ? SnipThemeMode.dark : SnipThemeMode.light,
    ),
    child: MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: width,
          child: HeaderBar(
            onSnipInteractive: () {},
            onSnipScrolling: onSnipScrolling,
            onSnipFullScreen: () {},
            onSnipTimer: () {},
            onImportImage: () {},
            onUndo: () {},
            onRedo: () {},
            onClear: () {},
            onCopyToClipboard: () {},
            onSaveAs: () {},
            onFlattenCanvas: onFlattenCanvas,
            onPinToScreen: onPinToScreen,
            onToggleSidebar: () {},
            onToggleProperties: () {},
            onOpenShortcutSettings: () {},
            onToggleThemeMode: () {},
            onOpenAboutDialog: () {},
            canUndo: canUndo,
            canRedo: canRedo,
            canClear: canClear,
            hasCapture: hasCapture,
            isSidebarOpen: true,
          ),
        ),
      ),
    ),
  );
}

void main() {
  // The header must never overflow: anything pushed off the edge is a control
  // the user simply cannot reach.
  for (final width in <double>[1920, 1440, 1180, 1100, 940, 900, 800, 720]) {
    testWidgets('lays out without overflow at ${width.toInt()}px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_harness(width: width, onPinToScreen: () {}));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('always shows capture, export and view controls', (tester) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(width: 1440));

    expect(find.text('SnipSnap'), findsOneWidget);
    expect(find.text('Snip'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Save As'), findsOneWidget);
    // Gene - Oct, 27, 2026: Screen icon button (photo_library) was removed from HeaderBar; view group now holds properties toggle and overflow menu.
    // Old implementation:
    // expect(find.byIcon(Icons.photo_library_rounded), findsOneWidget);
    expect(find.byIcon(Icons.photo_library_rounded), findsNothing);
    expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget);
  });

  testWidgets('drops button labels but keeps the icons when space is tight', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_harness(width: 1000));

    expect(find.text('Copy'), findsNothing);
    expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'disables destructive and export actions when nothing is loaded',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _harness(
          width: 1440,
          hasCapture: false,
          canUndo: false,
          canRedo: false,
          canClear: false,
        ),
      );

      ElevatedButton buttonWithText(String label) =>
          tester.widget<ElevatedButton>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(ElevatedButton),
            ),
          );

      expect(
        buttonWithText('Copy').onPressed,
        isNull,
        reason: 'no image to copy',
      );
      expect(
        buttonWithText('Save As').onPressed,
        isNull,
        reason: 'no image to save',
      );
      expect(
        buttonWithText('Flatten').onPressed,
        isNull,
        reason: 'no annotations to flatten',
      );

      // Clear must be disabled when there is nothing to clear — previously it
      // was always enabled.
      final clear = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.byIcon(Icons.delete_outline_rounded),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(clear.onPressed, isNull);
    },
  );

  testWidgets('enables the edit pill only when history is available', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _harness(width: 1440, canUndo: true, canRedo: false),
    );

    ElevatedButton button(IconData icon) => tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.byIcon(icon),
        matching: find.byType(ElevatedButton),
      ),
    );

    expect(button(Icons.undo_rounded).onPressed, isNotNull);
    expect(button(Icons.redo_rounded).onPressed, isNull);
  });

  testWidgets('zoom stepper appears with a capture and reports the level', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    double? requested;
    await tester.pumpWidget(
      SnipThemeScope(
        theme: SnipTheme.forMode(SnipThemeMode.dark),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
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
                zoomScale: 1.5,
                onZoomScaleChanged: (v) => requested = v,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('150%'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.remove_rounded));
    expect(requested, closeTo(1.25, 0.001));
  });

  for (final dark in [false, true]) {
    testWidgets('lays out without overflow in ${dark ? "dark" : "light"}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1180, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_harness(width: 1180, isDarkMode: dark));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('direct theme mode button toggles theme on tap', (tester) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    bool toggled = false;
    await tester.pumpWidget(
      SnipThemeScope(
        theme: SnipTheme.forMode(SnipThemeMode.dark),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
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
                onToggleThemeMode: () => toggled = true,
                onOpenShortcutSettings: () {},
                onOpenAboutDialog: () {},
                canUndo: false,
                canRedo: false,
                isSidebarOpen: true,
              ),
            ),
          ),
        ),
      ),
    );

    final themeButtonFinder = find.byIcon(Icons.light_mode_rounded);
    expect(themeButtonFinder, findsOneWidget);

    await tester.tap(themeButtonFinder);
    expect(toggled, isTrue);
  });

  testWidgets('overflow menu triggers onOpenUserManual', (tester) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    bool manualOpened = false;
    await tester.pumpWidget(
      SnipThemeScope(
        theme: SnipTheme.forMode(SnipThemeMode.dark),
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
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
                onToggleThemeMode: () {},
                onOpenShortcutSettings: () {},
                onOpenAboutDialog: () {},
                onOpenUserManual: () => manualOpened = true,
                canUndo: false,
                canRedo: false,
                isSidebarOpen: true,
              ),
            ),
          ),
        ),
      ),
    );

    final moreFinder = find.byTooltip('More Options');
    expect(moreFinder, findsOneWidget);

    await tester.tap(moreFinder);
    await tester.pumpAndSettle();

    final manualOptionFinder = find.text('User Guide & Manual (F1)');
    expect(manualOptionFinder, findsOneWidget);

    await tester.tap(manualOptionFinder);
    await tester.pumpAndSettle();

    expect(manualOpened, isTrue);
  });

  // Gene - Oct, 27, 2026: Verifies Panoramic capture button is omitted from top left bar as requested.
  // Old implementation:
  // testWidgets('shows Panoramic capture button beside Snip when onSnipScrolling is provided', (
  //   tester,
  // ) async {
  //   tester.view.physicalSize = const Size(1440, 700);
  //   tester.view.devicePixelRatio = 1.0;
  //   addTearDown(tester.view.reset);
  //
  //   bool scrolled = false;
  //   await tester.pumpWidget(
  //     _harness(
  //       width: 1440,
  //       onSnipScrolling: () => scrolled = true,
  //     ),
  //   );
  //
  //   expect(find.text('Panoramic'), findsOneWidget);
  //   expect(find.byIcon(Icons.unfold_more_rounded), findsOneWidget);
  //
  //   await tester.tap(find.text('Panoramic'));
  //   await tester.pump();
  //
  //   expect(scrolled, isTrue);
  // });
  testWidgets(
    'omits Panoramic capture button from HeaderBar when onSnipScrolling is provided',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_harness(width: 1440, onSnipScrolling: () {}));

      expect(find.text('Panoramic'), findsNothing);
      expect(find.byIcon(Icons.unfold_more_rounded), findsNothing);
    },
  );

  // Gene - Dec, 20, 2026: verify fallback shortcut tooltips use Ctrl+ off macOS when shortcuts map is null
  testWidgets(
    'uses Ctrl+ fallback shortcut tooltips off macOS when shortcuts are unset',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      HeaderBar.debugIsMacOSOverride = false;
      addTearDown(() => HeaderBar.debugIsMacOSOverride = null);

      await tester.pumpWidget(_harness(width: 1440));

      expect(find.byTooltip('Undo (Ctrl+Z)'), findsOneWidget);
      expect(
        find.byTooltip('Copy Image to Clipboard (Ctrl+C)'),
        findsOneWidget,
      );
      expect(find.byTooltip('Save Image to Disk (Ctrl+S)'), findsOneWidget);
      expect(find.byTooltip('Undo (Cmd+Z)'), findsNothing);
    },
  );

  // Gene - Dec, 20, 2026: cover Pin button enablement, callback, and platform shortcut tooltip
  testWidgets('Pin button invokes callback when capture is loaded', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    HeaderBar.debugIsMacOSOverride = true;
    addTearDown(() => HeaderBar.debugIsMacOSOverride = null);

    var pinned = false;
    await tester.pumpWidget(
      _harness(
        width: 1440,
        hasCapture: true,
        onPinToScreen: () => pinned = true,
      ),
    );

    expect(find.text('Pin'), findsOneWidget);
    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
    expect(find.byTooltip('Pin to Screen (Cmd+Shift+T)'), findsOneWidget);

    await tester.tap(find.text('Pin'));
    await tester.pump();
    expect(pinned, isTrue);
  });

  testWidgets('Pin button disables without capture or callback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    HeaderBar.debugIsMacOSOverride = false;
    addTearDown(() => HeaderBar.debugIsMacOSOverride = null);

    ElevatedButton pinButton() => tester.widget<ElevatedButton>(
      find.ancestor(
        of: find.text('Pin'),
        matching: find.byType(ElevatedButton),
      ),
    );

    await tester.pumpWidget(
      _harness(width: 1440, hasCapture: false, onPinToScreen: () {}),
    );
    expect(pinButton().onPressed, isNull);
    expect(find.byTooltip('Pin to Screen (Ctrl+Shift+T)'), findsOneWidget);

    await tester.pumpWidget(
      _harness(width: 1440, hasCapture: true, onPinToScreen: null),
    );
    expect(pinButton().onPressed, isNull);
  });

  // Gene - Dec, 26, 2026: verify zero overflow across widths when all MainScreen header controls are wired
  group('all MainScreen controls wired simultaneously', () {
    for (final width in <double>[1920, 1440, 1280, 1180, 1000, 940, 800, 720]) {
      testWidgets('zero overflow at ${width.toInt()}px with all controls', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final updateController = UpdateController();
        addTearDown(updateController.dispose);

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(SnipThemeMode.dark),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  child: HeaderBar(
                    onSnipInteractive: () {},
                    onSnipFullScreen: () {},
                    onSnipTimer: () {},
                    onSnipScrolling: () {},
                    onImportImage: () {},
                    onUndo: () {},
                    onRedo: () {},
                    onClear: () {},
                    onCopyToClipboard: () {},
                    onSaveAs: () {},
                    onFlattenCanvas: () {},
                    onPinToScreen: () {},
                    onToggleSidebar: () {},
                    onToggleProperties: () {},
                    isBackdropActive: true,
                    onToggleBackdrop: () {},
                    onCopyRawToClipboard: () {},
                    onOpenShortcutSettings: () {},
                    onToggleThemeMode: () {},
                    onOpenAboutDialog: () {},
                    canUndo: true,
                    canRedo: true,
                    canClear: true,
                    hasCapture: true,
                    isSidebarOpen: true,
                    zoomScale: 1.0,
                    onZoomScaleChanged: (_) {},
                    updateController: updateController,
                  ),
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        if (width >= 1440) {
          expect(find.text('Snip'), findsOneWidget);
          expect(find.text('Open'), findsOneWidget);
          expect(find.text('Copy'), findsOneWidget);
          expect(find.text('Pin'), findsOneWidget);
          expect(find.text('Flatten'), findsOneWidget);
          expect(find.text('Save As'), findsOneWidget);
        }
      });
    }
  });
}
