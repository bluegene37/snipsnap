import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/backdrop_panel.dart';
import 'package:snipsnap/views/components/header_bar.dart';
import 'package:snipsnap/views/components/inspector_panel.dart';
import 'package:snipsnap/views/dialogs/save_as_dialog.dart';

Widget _wrapTheme(SnipThemeMode mode, Widget child) {
  return SnipThemeScope(
    theme: SnipTheme.forMode(mode),
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  group('InspectorPanel', () {
    for (final mode in SnipThemeMode.values) {
      testWidgets(
        '[${mode.name}] renders tabs, switches content, and shows backdrop dot',
        (tester) async {
          final t = SnipTheme.forMode(mode);
          var activeTab = InspectorTab.style;
          var closed = false;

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
                      styleChild: const Text('Style Body'),
                      backdropChild: const Text('Backdrop Body'),
                      onCloseDrawer: () => closed = true,
                    );
                  },
                ),
              ),
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.text('Style'), findsOneWidget);
          expect(find.text('Backdrop'), findsOneWidget);
          expect(find.text('Style Body'), findsOneWidget);
          expect(find.text('Backdrop Body'), findsNothing);

          final styleText = tester.widget<Text>(find.text('Style'));
          expect(styleText.style?.color, t.onActive);

          await tester.tap(find.text('Backdrop'));
          await tester.pump();

          expect(find.text('Backdrop Body'), findsOneWidget);
          expect(find.text('Style Body'), findsNothing);

          final backdropText = tester.widget<Text>(find.text('Backdrop'));
          expect(backdropText.style?.color, t.onActive);

          final closeFinder = find.byTooltip('Hide Properties Drawer');
          expect(closeFinder, findsOneWidget);
          await tester.tap(closeFinder);
          expect(closed, isTrue);
        },
      );
    }

    testWidgets('shows indicator dot only when isBackdropEnabled is true', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapTheme(
          SnipThemeMode.light,
          SizedBox(
            width: 250,
            height: 600,
            child: InspectorPanel(
              activeTab: InspectorTab.style,
              onTabChanged: (_) {},
              isBackdropEnabled: true,
              styleChild: const SizedBox.shrink(),
              backdropChild: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('inspector_backdrop_dot')),
        findsOneWidget,
      );

      await tester.pumpWidget(
        _wrapTheme(
          SnipThemeMode.light,
          SizedBox(
            width: 250,
            height: 600,
            child: InspectorPanel(
              activeTab: InspectorTab.style,
              onTabChanged: (_) {},
              isBackdropEnabled: false,
              styleChild: const SizedBox.shrink(),
              backdropChild: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('inspector_backdrop_dot')),
        findsNothing,
      );
    });
  });

  group('BackdropPanel', () {
    for (final mode in SnipThemeMode.values) {
      testWidgets(
        '[${mode.name}] pumps without overflow at 250px across all backdrop kinds',
        (tester) async {
          for (final kind in FramingBackdropKind.values) {
            await tester.pumpWidget(
              _wrapTheme(
                mode,
                SizedBox(
                  width: 250,
                  height: 800,
                  child: BackdropPanel(
                    framing: CanvasFraming(
                      enabled: true,
                      backdropKind: kind,
                      backgroundImagePath: kind == FramingBackdropKind.image
                          ? '/tmp/wallpapers/desk.png'
                          : null,
                      windowChrome: FramingWindowChrome.macOsDark,
                      windowTitle: 'SnipSnap Preview',
                    ),
                    onFramingChanged: (_) {},
                    autoEdgeColor: const Color(0xFF123456),
                    backdropImageMissing: kind == FramingBackdropKind.image,
                    customPresets: [
                      FramingPreset(
                        id: 'custom_1',
                        name: 'Custom Studio',
                        framing: CanvasFraming(enabled: true),
                      ),
                    ],
                    onSavePreset: (_) {},
                    onDeletePreset: (_) {},
                    applyDefaultToNewCaptures: true,
                    onToggleDefaultForNewCaptures: (_) {},
                  ),
                ),
              ),
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '${mode.name} / ${kind.name} overflowed at 250px',
            );
          }
        },
      );
    }

    testWidgets('header switch toggles enabled and Reset resets framing', (
      tester,
    ) async {
      CanvasFraming? latest;
      final initial = CanvasFraming(
        enabled: true,
        padding: 96,
        cornerRadius: 24,
        windowChrome: FramingWindowChrome.macOsLight,
      );

      await tester.pumpWidget(
        _wrapTheme(
          SnipThemeMode.light,
          SizedBox(
            width: 250,
            height: 900,
            child: BackdropPanel(
              framing: initial,
              onFramingChanged: (f) => latest = f,
            ),
          ),
        ),
      );

      await tester.tap(find.byType(Switch).first);
      expect(latest?.enabled, isFalse);

      await tester.tap(find.byTooltip('Reset Backdrop'));
      expect(latest, equals(CanvasFraming(enabled: true)));
    });

    testWidgets(
      'presets apply with enabled=true, custom preset deletes, and + Save calls onSavePreset',
      (tester) async {
        CanvasFraming? applied;
        String? savedName;
        String? deletedId;
        final custom = FramingPreset(
          id: 'custom_42',
          name: 'My Card',
          framing: CanvasFraming(
            enabled: false,
            padding: 80,
            presetBackdropId: 'emerald_sky',
          ),
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.dark,
            SizedBox(
              width: 250,
              height: 900,
              child: BackdropPanel(
                framing: CanvasFraming(enabled: false),
                onFramingChanged: (f) => applied = f,
                customPresets: [custom],
                onSavePreset: (name) => savedName = name,
                onDeletePreset: (id) => deletedId = id,
              ),
            ),
          ),
        );

        await tester.tap(find.text('Minimal Card'));
        expect(applied, isNotNull);
        expect(applied!.enabled, isTrue);
        expect(
          applied,
          kBuiltInFramingPresets.first.framing.copyWith(enabled: true),
        );

        await tester.tap(find.text('My Card'));
        expect(applied!.enabled, isTrue);
        expect(applied!.padding, 80);

        await tester.tap(find.byTooltip('Delete My Card'));
        expect(deletedId, 'custom_42');

        await tester.tap(find.text('+ Save'));
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('backdrop_preset_name_field')),
          'Deck Dark',
        );
        await tester.tap(find.byKey(const ValueKey('backdrop_preset_confirm')));
        await tester.pump();
        expect(savedName, 'Deck Dark');
      },
    );

    // Gene - Dec, 26, 2026: verify long custom preset names ellipsize without overflowing the 250px drawer
    testWidgets(
      'long custom preset name truncates with ellipsis at 250px without overflow',
      (tester) async {
        const longName =
            'Super Long Custom Documentation Showcase Backdrop Preset Name 2026';
        final custom = FramingPreset(
          id: 'custom_long',
          name: longName,
          framing: CanvasFraming(enabled: true),
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.dark,
            SizedBox(
              width: 250,
              height: 900,
              child: BackdropPanel(
                framing: CanvasFraming(enabled: true),
                onFramingChanged: (_) {},
                customPresets: [custom],
                onSavePreset: (_) {},
                onDeletePreset: (_) {},
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        final label = tester.widget<Text>(find.text(longName));
        expect(label.maxLines, 1);
        expect(label.overflow, TextOverflow.ellipsis);
      },
    );

    testWidgets(
      'gradient and mesh show 12 swatches with ringOnGradient selection ring',
      (tester) async {
        const mode = SnipThemeMode.dark;
        final t = SnipTheme.forMode(mode);
        var framing = CanvasFraming(
          enabled: true,
          backdropKind: FramingBackdropKind.gradient,
          presetBackdropId: kFramingBackdrops.first.id,
        );

        await tester.pumpWidget(
          _wrapTheme(
            mode,
            SizedBox(
              width: 250,
              height: 900,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return BackdropPanel(
                    framing: framing,
                    onFramingChanged: (f) => setState(() => framing = f),
                  );
                },
              ),
            ),
          ),
        );

        for (final spec in kFramingBackdrops) {
          expect(
            find.byTooltip(spec.name),
            findsOneWidget,
            reason: 'Expected swatch tooltip for ${spec.name}',
          );
        }

        final selectedSwatch = tester.widget<Container>(
          find.byKey(ValueKey('backdrop_swatch_${kFramingBackdrops.first.id}')),
        );
        final border =
            (selectedSwatch.decoration as BoxDecoration).border as Border;
        expect(
          border.top.color,
          t.ringOnGradient(kFramingBackdrops.first.previewStops),
        );

        await tester.tap(find.byTooltip(kFramingBackdrops[2].name));
        await tester.pump();
        expect(framing.presetBackdropId, kFramingBackdrops[2].id);

        await tester.tap(find.text('Mesh'));
        await tester.pump();
        expect(framing.backdropKind, FramingBackdropKind.mesh);
        expect(find.byTooltip(kFramingBackdrops.last.name), findsOneWidget);
      },
    );

    testWidgets(
      'solid mode shows palette, Auto button uses autoEdgeColor, and Custom opens picker',
      (tester) async {
        const autoColor = Color(0xFF336699);
        var framing = CanvasFraming(
          enabled: true,
          backdropKind: FramingBackdropKind.solid,
          solidColor: AppColors.palette.first,
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            SizedBox(
              width: 250,
              height: 900,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return BackdropPanel(
                    framing: framing,
                    autoEdgeColor: autoColor,
                    onFramingChanged: (f) => setState(() => framing = f),
                  );
                },
              ),
            ),
          ),
        );

        await tester.ensureVisible(find.text('Auto').first);
        await tester.tap(find.text('Auto').first);
        await tester.pump();
        expect(framing.solidColor.toARGB32(), autoColor.toARGB32());

        await tester.tap(find.byTooltip('Custom Backdrop Color'));
        await tester.pumpAndSettle();
        expect(find.text('Pick Backdrop Color'), findsOneWidget);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'image mode displays filename, missing notice, and Clear action',
      (tester) async {
        var framing = CanvasFraming(
          enabled: true,
          backdropKind: FramingBackdropKind.image,
          backgroundImagePath: '/Users/demo/wallpapers/studio.jpg',
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            SizedBox(
              width: 250,
              height: 900,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return BackdropPanel(
                    framing: framing,
                    backdropImageMissing: true,
                    onFramingChanged: (f) => setState(() => framing = f),
                  );
                },
              ),
            ),
          ),
        );

        expect(find.text('Choose Image…'), findsOneWidget);
        expect(find.text('studio.jpg'), findsOneWidget);
        expect(
          find.text('Image not found; using fallback gradient'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('backdrop_clear_image')));
        await tester.pump();
        expect(framing.backgroundImagePath, isNull);
      },
    );

    testWidgets(
      'layout, card & chrome controls, window title sync, and footer switch work',
      (tester) async {
        var framing = CanvasFraming(
          enabled: true,
          windowChrome: FramingWindowChrome.none,
        );
        var defaultForNew = false;

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            SizedBox(
              width: 250,
              height: 900,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return BackdropPanel(
                    framing: framing,
                    applyDefaultToNewCaptures: defaultForNew,
                    onToggleDefaultForNewCaptures: (v) =>
                        setState(() => defaultForNew = v),
                    onFramingChanged: (f) => setState(() => framing = f),
                  );
                },
              ),
            ),
          ),
        );

        expect(find.text('Window Title'), findsNothing);

        await tester.ensureVisible(find.text('16:9'));
        await tester.tap(find.text('16:9'));
        await tester.pump();
        expect(framing.aspectRatio, FramingAspectRatio.ratio16x9);

        await tester.ensureVisible(find.text('96'));
        await tester.tap(find.text('96'));
        await tester.pump();
        expect(framing.padding, 96.0);

        await tester.ensureVisible(find.text('Deep'));
        await tester.tap(find.text('Deep'));
        await tester.pump();
        expect(framing.shadowPreset, FramingShadowPreset.dramatic);

        await tester.ensureVisible(find.text('macOS Dark'));
        await tester.tap(find.text('macOS Dark'));
        await tester.pump();
        expect(framing.windowChrome, FramingWindowChrome.macOsDark);

        final titleFieldFinder = find.byKey(
          const ValueKey('backdrop_window_title_field'),
        );
        await tester.ensureVisible(titleFieldFinder);
        expect(titleFieldFinder, findsOneWidget);

        await tester.enterText(titleFieldFinder, 'Release Notes');
        await tester.pump();
        expect(framing.windowTitle, 'Release Notes');

        // Place caret in the middle and verify typing doesn't jump cursor.
        final field = tester.widget<TextField>(titleFieldFinder);
        field.controller!.selection = const TextSelection.collapsed(offset: 7);
        await tester.enterText(titleFieldFinder, 'Release v2 Notes');
        await tester.pump();
        expect(framing.windowTitle, 'Release v2 Notes');

        final footerSwitchFinder = find.byKey(
          const ValueKey('backdrop_apply_default_switch'),
        );
        await tester.ensureVisible(footerSwitchFinder);
        await tester.tap(footerSwitchFinder);
        await tester.pump();
        expect(defaultForNew, isTrue);
      },
    );
  });

  group('SaveAsDialog live framing integration', () {
    testWidgets(
      'shows Include Live Backdrop when activeFraming is enabled and hides legacy framing',
      (tester) async {
        SaveOptions? result;
        final activeFraming = CanvasFraming(
          enabled: true,
          aspectRatio: FramingAspectRatio.ratio16x9,
          windowChrome: FramingWindowChrome.macOsDark,
          padding: 64,
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.dark,
            SaveAsDialog(
              initialName: 'capture',
              activeFraming: activeFraming,
              onConfirm: (o) => result = o,
            ),
          ),
        );
        // Gene - Dec, 26, 2026: assert no layout exceptions when live framing hides the legacy framing row
        // tester.takeException();
        expect(tester.takeException(), isNull);

        expect(find.text('Include Live Backdrop'), findsOneWidget);
        expect(find.text(activeFraming.summaryLabel), findsOneWidget);
        expect(find.text('Social Framing & Padding'), findsNothing);

        await tester.tap(find.text('Save'));
        await tester.pump();
        expect(result?.useLiveFraming, isTrue);
      },
    );

    testWidgets(
      'toggling Include Live Backdrop off reveals legacy framing and sets useLiveFraming=false',
      (tester) async {
        SaveOptions? result;
        final activeFraming = CanvasFraming(
          enabled: true,
          aspectRatio: FramingAspectRatio.ratio16x9,
          windowChrome: FramingWindowChrome.macOsDark,
          padding: 64,
        );

        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.dark,
            SaveAsDialog(
              initialName: 'capture',
              activeFraming: activeFraming,
              onConfirm: (o) => result = o,
            ),
          ),
        );
        // Gene - Dec, 26, 2026: assert initial live-backdrop state pumps cleanly before toggling off
        // tester.takeException();
        expect(tester.takeException(), isNull);

        // Gene - Dec, 26, 2026: only tolerate the known Ahem overflow on the legacy Social Framing & Padding row
        // await tester.tap(
        //   find.byKey(const ValueKey('save_as_live_backdrop_switch')),
        // );
        // await tester.pump();
        // tester.takeException();
        final toggleErrors = <String>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (FlutterErrorDetails details) {
          toggleErrors.add(details.toString());
          prevOnError?.call(details);
        };
        try {
          await tester.tap(
            find.byKey(const ValueKey('save_as_live_backdrop_switch')),
          );
          await tester.pump();
        } finally {
          FlutterError.onError = prevOnError;
        }
        final legacyOverflow = tester.takeException();
        if (legacyOverflow != null) {
          expect(toggleErrors, hasLength(1));
          expect(
            toggleErrors.single,
            allOf(
              contains('RenderFlex overflowed by 9.0 pixels'),
              contains('save_as_dialog.dart:723'),
            ),
          );
        }

        expect(find.text('Social Framing & Padding'), findsOneWidget);

        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await tester.pump();
        expect(result?.useLiveFraming, isFalse);
      },
    );
  });

  group('HeaderBar Backdrop Studio and Copy Raw', () {
    Widget buildHeader({
      required double width,
      bool hasCapture = true,
      bool isBackdropActive = false,
      VoidCallback? onToggleBackdrop,
      VoidCallback? onCopyRawToClipboard,
    }) {
      return _wrapTheme(
        SnipThemeMode.dark,
        SizedBox(
          width: width,
          child: HeaderBar(
            onSnipInteractive: () {},
            onSnipFullScreen: () {},
            onSnipTimer: () {},
            onImportImage: () {},
            onUndo: () {},
            onRedo: () {},
            onClear: () {},
            onCopyToClipboard: () {},
            onSaveAs: () {},
            onPinToScreen: () {},
            onFlattenCanvas: () {},
            onToggleSidebar: () {},
            onToggleProperties: () {},
            onToggleBackdrop: onToggleBackdrop,
            isBackdropActive: isBackdropActive,
            onCopyRawToClipboard: onCopyRawToClipboard,
            onOpenShortcutSettings: () {},
            onToggleThemeMode: () {},
            onOpenAboutDialog: () {},
            canUndo: true,
            canRedo: true,
            canClear: true,
            hasCapture: hasCapture,
            isSidebarOpen: true,
          ),
        ),
      );
    }

    testWidgets('lays out with zero overflow at 720px with Backdrop wired', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(720, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        buildHeader(
          width: 720,
          isBackdropActive: true,
          onToggleBackdrop: () {},
          onCopyRawToClipboard: () {},
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Backdrop Studio button reflects active/enabled state and triggers callback',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var toggled = false;
        await tester.pumpWidget(
          buildHeader(
            width: 1440,
            hasCapture: true,
            isBackdropActive: false,
            onToggleBackdrop: () => toggled = true,
          ),
        );

        expect(find.byTooltip('Backdrop Studio'), findsOneWidget);
        expect(find.byIcon(Icons.filter_frames_outlined), findsOneWidget);

        await tester.tap(find.byTooltip('Backdrop Studio'));
        expect(toggled, isTrue);

        await tester.pumpWidget(
          buildHeader(
            width: 1440,
            hasCapture: false,
            isBackdropActive: true,
            onToggleBackdrop: () {},
          ),
        );
        expect(find.byIcon(Icons.filter_frames_rounded), findsOneWidget);
        final btn = tester.widget<ElevatedButton>(
          find.ancestor(
            of: find.byIcon(Icons.filter_frames_rounded),
            matching: find.byType(ElevatedButton),
          ),
        );
        expect(btn.onPressed, isNull);
      },
    );

    testWidgets(
      'overflow menu includes Copy Raw (Unframed) only when backdrop is active with capture',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var copiedRaw = false;
        await tester.pumpWidget(
          buildHeader(
            width: 1440,
            hasCapture: true,
            isBackdropActive: false,
            onCopyRawToClipboard: () => copiedRaw = true,
          ),
        );

        await tester.tap(find.byTooltip('More Options'));
        await tester.pumpAndSettle();
        expect(find.text('Copy Raw (Unframed)'), findsNothing);
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          buildHeader(
            width: 1440,
            hasCapture: true,
            isBackdropActive: true,
            onCopyRawToClipboard: () => copiedRaw = true,
          ),
        );

        await tester.tap(find.byTooltip('More Options'));
        await tester.pumpAndSettle();
        expect(find.text('Copy Raw (Unframed)'), findsOneWidget);
        await tester.tap(find.text('Copy Raw (Unframed)'));
        await tester.pumpAndSettle();
        expect(copiedRaw, isTrue);
      },
    );
  });
}
