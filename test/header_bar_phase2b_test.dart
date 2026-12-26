import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/services/shortcut_service.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/header_bar.dart';
import 'package:snipsnap/views/dialogs/shortcut_settings_dialog.dart';

Widget _buildHeader(
  SnipThemeMode mode, {
  VoidCallback? onRepeatLastRegion,
  String? lastRegionDimensionsLabel,
  bool quickAccessOverlayEnabled = true,
  ValueChanged<bool>? onToggleQuickAccessOverlay,
  int quickAccessAutoDismissSeconds = 8,
  VoidCallback? onCycleQuickAccessAutoDismiss,
}) {
  return SnipThemeScope(
    theme: SnipTheme.forMode(mode),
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
            onRepeatLastRegion: onRepeatLastRegion,
            lastRegionDimensionsLabel: lastRegionDimensionsLabel,
            quickAccessOverlayEnabled: quickAccessOverlayEnabled,
            onToggleQuickAccessOverlay: onToggleQuickAccessOverlay,
            quickAccessAutoDismissSeconds: quickAccessAutoDismissSeconds,
            onCycleQuickAccessAutoDismiss: onCycleQuickAccessAutoDismiss,
          ),
        ),
      ),
    ),
  );
}

Future<void> _withStrictFlutterErrors(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  tester.view.physicalSize = const Size(1440, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final previousOnError = FlutterError.onError;
  final capturedErrors = <FlutterErrorDetails>[];
  FlutterError.onError = (details) {
    capturedErrors.add(details);
  };
  try {
    await body();
    expect(
      capturedErrors,
      isEmpty,
      reason: capturedErrors.map((e) => e.exceptionAsString()).join('\n'),
    );
  } finally {
    FlutterError.onError = previousOnError;
  }
}

void main() {
  for (final mode in SnipThemeMode.values) {
    final label = mode.name;

    group('HeaderBar Phase 2B [$label]', () {
      testWidgets(
        'Capture Modes menu shows Repeat Last Region with dimensions and fires callback',
        (tester) async {
          await _withStrictFlutterErrors(tester, () async {
            var repeated = 0;
            await tester.pumpWidget(
              _buildHeader(
                mode,
                onRepeatLastRegion: () => repeated++,
                lastRegionDimensionsLabel: '840 x 520',
              ),
            );

            await tester.tap(find.byTooltip('Capture Modes'));
            await tester.pumpAndSettle();

            final item = find.text('Repeat Last Region (840 x 520)');
            expect(item, findsOneWidget);

            await tester.tap(item);
            await tester.pumpAndSettle();
            expect(repeated, 1);
          });
        },
      );

      testWidgets(
        'Capture Modes menu shows Repeat Last Region without dimensions when label is null',
        (tester) async {
          await _withStrictFlutterErrors(tester, () async {
            var repeated = 0;
            await tester.pumpWidget(
              _buildHeader(
                mode,
                onRepeatLastRegion: () => repeated++,
                lastRegionDimensionsLabel: null,
              ),
            );

            await tester.tap(find.byTooltip('Capture Modes'));
            await tester.pumpAndSettle();

            expect(find.text('Repeat Last Region'), findsOneWidget);
            await tester.tap(find.text('Repeat Last Region'));
            await tester.pumpAndSettle();
            expect(repeated, 1);
          });
        },
      );

      testWidgets(
        'Overflow menu displays Quick-Access Overlay ON and Overlay Auto-Dismiss 8s and fires callbacks',
        (tester) async {
          await _withStrictFlutterErrors(tester, () async {
            bool? toggledTo;
            var cycled = 0;

            await tester.pumpWidget(
              _buildHeader(
                mode,
                quickAccessOverlayEnabled: true,
                onToggleQuickAccessOverlay: (v) => toggledTo = v,
                quickAccessAutoDismissSeconds: 8,
                onCycleQuickAccessAutoDismiss: () => cycled++,
              ),
            );

            await tester.tap(find.byTooltip('More Options'));
            await tester.pumpAndSettle();

            expect(find.text('Quick-Access Overlay: ON'), findsOneWidget);
            expect(find.text('Overlay Auto-Dismiss: 8s'), findsOneWidget);

            await tester.tap(find.text('Quick-Access Overlay: ON'));
            await tester.pumpAndSettle();
            expect(toggledTo, isFalse);

            await tester.tap(find.byTooltip('More Options'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Overlay Auto-Dismiss: 8s'));
            await tester.pumpAndSettle();
            expect(cycled, 1);
          });
        },
      );

      testWidgets(
        'Overflow menu shows Overlay Auto-Dismiss: Off when quickAccessAutoDismissSeconds is 0',
        (tester) async {
          await _withStrictFlutterErrors(tester, () async {
            await tester.pumpWidget(
              _buildHeader(
                mode,
                quickAccessOverlayEnabled: true,
                onToggleQuickAccessOverlay: (_) {},
                quickAccessAutoDismissSeconds: 0,
                onCycleQuickAccessAutoDismiss: () {},
              ),
            );

            await tester.tap(find.byTooltip('More Options'));
            await tester.pumpAndSettle();

            expect(find.text('Overlay Auto-Dismiss: Off'), findsOneWidget);
          });
        },
      );

      testWidgets(
        'Overflow menu hides Overlay Auto-Dismiss when quickAccessOverlayEnabled is false',
        (tester) async {
          await _withStrictFlutterErrors(tester, () async {
            bool? toggledTo;
            await tester.pumpWidget(
              _buildHeader(
                mode,
                quickAccessOverlayEnabled: false,
                onToggleQuickAccessOverlay: (v) => toggledTo = v,
                quickAccessAutoDismissSeconds: 8,
                onCycleQuickAccessAutoDismiss: () {},
              ),
            );

            await tester.tap(find.byTooltip('More Options'));
            await tester.pumpAndSettle();

            expect(find.text('Quick-Access Overlay: OFF'), findsOneWidget);
            expect(find.textContaining('Overlay Auto-Dismiss:'), findsNothing);

            await tester.tap(find.text('Quick-Access Overlay: OFF'));
            await tester.pumpAndSettle();
            expect(toggledTo, isTrue);
          });
        },
      );

      testWidgets(
        'ShortcutSettingsDialog displays Repeat Last Region row cleanly',
        (tester) async {
          await _withStrictFlutterErrors(tester, () async {
            await tester.pumpWidget(
              SnipThemeScope(
                theme: SnipTheme.forMode(mode),
                child: MaterialApp(
                  home: Scaffold(
                    body: ShortcutSettingsDialog(
                      initialShortcuts: ShortcutService.getDefaultShortcuts(),
                      onShortcutsSaved: (_) {},
                    ),
                  ),
                ),
              ),
            );

            final finder = find.text('Repeat Last Region');
            await tester.dragUntilVisible(
              finder,
              find.byType(Scrollable),
              const Offset(0, -60),
            );
            await tester.pump();
            expect(finder, findsOneWidget);
          });
        },
      );
    });
  }
}
