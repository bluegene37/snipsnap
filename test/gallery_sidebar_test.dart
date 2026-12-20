// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/gallery_sidebar.dart';

// GallerySidebar embeds Image.file for its thumbnails, which hangs
// flutter_tester indefinitely once the file actually exists (see
// editor_canvas_projection_test.dart's bisection and the task-5 report).
// It only reaches Image.file when File(item.filePath).existsSync() is true,
// so every item constructed here points at a path that does not exist —
// the widget takes its fileExists == false branch (a plain fallback icon,
// no Image.file call at all) and stays safely pumpable while still
// exercising the card chrome (selection, delete/reveal buttons, the
// extension badge) that this task converted.

CaptureItem _item(
  String id, {
  int width = 0,
  int height = 0,
  // Gene - Nov, 22, 2026: Added mediaType parameter so tests can cover Videos/Images filter pagination.
  CaptureMediaType mediaType = CaptureMediaType.image,
  // Gene - Nov, 25, 2026: Added optional createdAt parameter for date-grouping tests.
  DateTime? createdAt,
}) => CaptureItem(
  id: id,
  filePath: mediaType == CaptureMediaType.video
      ? '/nonexistent/$id.mp4'
      : '/nonexistent/$id.png',
  title: 'Capture $id',
  createdAt: createdAt ?? DateTime(2026, 1, 1),
  width: width,
  height: height,
  mediaType: mediaType,
);

// Gene - Oct, 27, 2026: Updated _pump to support testing isOpen and onToggleCollapse.
// Old implementation:
// Future<void> _pump(
//   WidgetTester tester, {
//   required SnipThemeMode mode,
//   required List<CaptureItem> items,
//   CaptureItem? activeItem,
//   ValueChanged<CaptureItem>? onSelectItem,
//   ValueChanged<CaptureItem>? onDeleteItem,
//   double zoomScale = 1.0,
//   ValueChanged<double>? onZoomScaleChanged,
// }) {
//   return tester.pumpWidget(
//     SnipThemeScope(
//       theme: SnipTheme.forMode(mode),
//       child: MaterialApp(
//         home: Scaffold(
//           body: GallerySidebar(
//             items: items,
//             activeItem: activeItem,
//             onSelectItem: onSelectItem ?? (_) {},
//             onDeleteItem: onDeleteItem ?? (_) {},
//             onClose: () {},
//             zoomScale: zoomScale,
//             onZoomScaleChanged: onZoomScaleChanged,
//           ),
//         ),
//       ),
//     ),
//   );
// }
// Gene - Nov, 17, 2026: Added optional onLoadMore parameter to _pump for scroll pagination tests.
// Old implementation:
// Future<void> _pump(
//   WidgetTester tester, {
//   required SnipThemeMode mode,
//   required List<CaptureItem> items,
//   CaptureItem? activeItem,
//   ValueChanged<CaptureItem>? onSelectItem,
//   ValueChanged<CaptureItem>? onDeleteItem,
//   double zoomScale = 1.0,
//   ValueChanged<double>? onZoomScaleChanged,
//   bool isOpen = true,
//   VoidCallback? onToggleCollapse,
// }) {
//   return tester.pumpWidget(
//     SnipThemeScope(
//       theme: SnipTheme.forMode(mode),
//       child: MaterialApp(
//         home: Scaffold(
//           body: GallerySidebar(
//             items: items,
//             activeItem: activeItem,
//             onSelectItem: onSelectItem ?? (_) {},
//             onDeleteItem: onDeleteItem ?? (_) {},
//             onClose: () {},
//             zoomScale: zoomScale,
//             onZoomScaleChanged: onZoomScaleChanged,
//             isOpen: isOpen,
//             onToggleCollapse: onToggleCollapse,
//           ),
//         ),
//       ),
//     ),
//   );
// }
// Gene - Nov, 25, 2026: Added olderCount, onBrowseArchive, onOpenLibraryLocation, and nowOverride parameters to _pump for date-group and archive tests.
// Old implementation:
// Future<void> _pump(
//   WidgetTester tester, {
//   required SnipThemeMode mode,
//   required List<CaptureItem> items,
//   CaptureItem? activeItem,
//   ValueChanged<CaptureItem>? onSelectItem,
//   ValueChanged<CaptureItem>? onDeleteItem,
//   double zoomScale = 1.0,
//   ValueChanged<double>? onZoomScaleChanged,
//   bool isOpen = true,
//   VoidCallback? onToggleCollapse,
//   VoidCallback? onLoadMore,
// }) { ... }
Future<void> _pump(
  WidgetTester tester, {
  required SnipThemeMode mode,
  required List<CaptureItem> items,
  CaptureItem? activeItem,
  ValueChanged<CaptureItem>? onSelectItem,
  ValueChanged<CaptureItem>? onDeleteItem,
  double zoomScale = 1.0,
  ValueChanged<double>? onZoomScaleChanged,
  bool isOpen = true,
  VoidCallback? onToggleCollapse,
  VoidCallback? onLoadMore,
  int olderCount = 0,
  VoidCallback? onBrowseArchive,
  VoidCallback? onOpenLibraryLocation,
  DateTime? nowOverride,
}) {
  return tester.pumpWidget(
    SnipThemeScope(
      theme: SnipTheme.forMode(mode),
      child: MaterialApp(
        home: Scaffold(
          body: GallerySidebar(
            items: items,
            activeItem: activeItem,
            onSelectItem: onSelectItem ?? (_) {},
            onDeleteItem: onDeleteItem ?? (_) {},
            onClose: () {},
            zoomScale: zoomScale,
            onZoomScaleChanged: onZoomScaleChanged,
            isOpen: isOpen,
            onToggleCollapse: onToggleCollapse,
            onLoadMore: onLoadMore,
            olderCount: olderCount,
            onBrowseArchive: onBrowseArchive,
            onOpenLibraryLocation: onOpenLibraryLocation,
            nowOverride: nowOverride,
          ),
        ),
      ),
    ),
  );
}

void _runStateTests(SnipThemeMode mode) {
  final label = mode.name;
  final t = SnipTheme.forMode(mode);

  testWidgets('[$label] empty state pumps cleanly and shows the hint text', (
    tester,
  ) async {
    await _pump(tester, mode: mode, items: const []);
    expect(
      find.text('No captures yet. Click "Snip" to start!'),
      findsOneWidget,
    );
  });

  testWidgets(
    '[$label] a populated tray pumps cleanly with no Image.file hang',
    (tester) async {
      final items = [_item('a'), _item('b'), _item('c')];
      await _pump(tester, mode: mode, items: items, activeItem: items[1]);

      expect(find.text('Capture a'), findsOneWidget);
      expect(find.text('Capture b'), findsOneWidget);
      expect(find.text('Capture c'), findsOneWidget);
      // fileExists is false for all three, so the fallback glyph renders
      // instead of Image.file.
      expect(find.byIcon(Icons.image_not_supported_rounded), findsNWidgets(3));
    },
  );

  testWidgets(
    '[$label] the selected capture uses selectedFill, not the exclusive plate',
    (tester) async {
      final items = [_item('a'), _item('b')];
      await _pump(tester, mode: mode, items: items, activeItem: items[0]);

      // Card containers are the ones carrying a BorderRadius.circular(6)
      // decoration with no border side — find both and match by fill colour.
      final containers = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.decoration is BoxDecoration)
          .map((c) => c.decoration as BoxDecoration)
          .where((d) => d.color == t.selectedFill || d.color == t.surfaceRaised)
          .toList();

      expect(
        containers.any((d) => d.color == t.selectedFill),
        isTrue,
        reason: '$label: the selected card must use selectedFill',
      );
      expect(
        containers.any((d) => d.color == t.surfaceRaised),
        isTrue,
        reason:
            '$label: the unselected card must use surfaceRaised, not selectedFill',
      );
      // Never the app's exclusive-active plate — that stays reserved for the
      // tool sidebar's single active tool.
      expect(
        containers.any((d) => d.color == t.activeFill),
        isFalse,
        reason:
            '$label: gallery selection must never use the exclusive activeFill plate',
      );
    },
  );

  // Gene - Oct, 04, 2026: Verifies that the selected capture card carries a high-contrast borderStrong frame and resting card has hairline border.
  testWidgets(
    '[$label] the selected capture card has a prominent borderStrong frame and resting card has hairline border',
    (tester) async {
      final items = [_item('a'), _item('b')];
      await _pump(tester, mode: mode, items: items, activeItem: items[0]);

      /*
      final containers = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.decoration is BoxDecoration)
          .map((c) => c.decoration as BoxDecoration)
          .where((d) => d.color == t.selectedFill || d.color == t.surfaceRaised)
          .toList();

      final selectedBox = containers.firstWhere((d) => d.color == t.selectedFill);
      final unselectedBox = containers.firstWhere((d) => d.color == t.surfaceRaised);
      */
      // Gene - Oct, 04, 2026: Accurately locate the card containers via title text ancestors to avoid matching sub-header panels.
      final cardA = tester
          .widgetList<Container>(
            find.ancestor(
              of: find.text('Capture a'),
              matching: find.byType(Container),
            ),
          )
          .firstWhere(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration as BoxDecoration).color == t.selectedFill,
          );
      final cardB = tester
          .widgetList<Container>(
            find.ancestor(
              of: find.text('Capture b'),
              matching: find.byType(Container),
            ),
          )
          .firstWhere(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration as BoxDecoration).color == t.surfaceRaised,
          );

      final selectedBox = cardA.decoration as BoxDecoration;
      final unselectedBox = cardB.decoration as BoxDecoration;

      expect(selectedBox.border, isNotNull);
      expect(selectedBox.border?.top.color, t.borderStrong);
      expect(selectedBox.border?.top.width, 2.0);

      expect(unselectedBox.border, isNotNull);
      expect(unselectedBox.border?.top.color, t.border);
      expect(unselectedBox.border?.top.width, t.hairline);
    },
  );

  // Gene - Oct, 04, 2026: Verifies that the selected capture displays an active checkmark badge on the thumbnail.
  testWidgets(
    '[$label] the selected capture displays an active checkmark badge on the thumbnail',
    (tester) async {
      final items = [_item('a'), _item('b')];
      await _pump(tester, mode: mode, items: items, activeItem: items[0]);

      expect(find.byIcon(Icons.check_rounded), findsOneWidget);

      final checkIcon = tester.widget<Icon>(find.byIcon(Icons.check_rounded));
      expect(checkIcon.color, t.onActive);
    },
  );

  testWidgets(
    '[$label] delete routes through the danger tone, never an inline red',
    (tester) async {
      final items = [_item('a')];
      await _pump(tester, mode: mode, items: items);

      final deleteButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.delete_outline_rounded),
          matching: find.byType(IconButton),
        ),
      );
      expect(
        deleteButton.color,
        t.danger,
        reason: '$label: delete icon must use SnipTheme.danger',
      );
      expect(deleteButton.color, isNot(equals(Colors.redAccent)));
    },
  );

  testWidgets('[$label] tapping a card fires onSelectItem', (tester) async {
    final items = [_item('a'), _item('b')];
    CaptureItem? selected;
    await _pump(
      tester,
      mode: mode,
      items: items,
      onSelectItem: (i) => selected = i,
    );

    await tester.tap(find.text('Capture b'));
    await tester.pump();

    expect(selected?.id, 'b');
  });

  testWidgets(
    '[$label] the extension badge uses the ink/onActive plate over the thumbnail',
    (tester) async {
      final items = [_item('a')];
      await _pump(tester, mode: mode, items: items);

      final badgeText = tester.widget<Text>(find.text('png'));
      expect(badgeText.style?.color, t.onActive, reason: '$label: badge text');

      final badgeContainer = tester.widget<Container>(
        find
            .ancestor(of: find.text('png'), matching: find.byType(Container))
            .first,
      );
      final decoration = badgeContainer.decoration as BoxDecoration;
      expect(decoration.color, t.ink, reason: '$label: badge fill');
    },
  );

  // Gene - Oct, 27, 2026: Added tests verifying that when collapsed (isOpen: false), the gallery header bar remains visible and clicking "Screenshots" toggles it.
  testWidgets(
    '[$label] collapsed tray keeps header bar visible and hides thumbnail cards',
    (tester) async {
      final items = [_item('a'), _item('b')];
      await _pump(tester, mode: mode, items: items, isOpen: false);

      // Header bar with "Screenshots" text is still visible
      expect(find.text('Screenshots'), findsOneWidget);
      expect(find.byIcon(Icons.photo_library_rounded), findsOneWidget);
      expect(
        find.byIcon(Icons.keyboard_arrow_up_rounded),
        findsNWidgets(2),
      ); // left chevron + right button

      // Thumbnail cards are not rendered
      expect(find.text('Capture a'), findsNothing);
      expect(find.text('Capture b'), findsNothing);

      // Gallery container height is 33 (32px header bar + 1px top border)
      final animatedContainer = tester.widget<AnimatedContainer>(
        find.byType(AnimatedContainer),
      );
      expect(animatedContainer.constraints?.maxHeight ?? 33, 33);
    },
  );

  testWidgets(
    '[$label] clicking the Screenshots text/icon or right toggle button triggers onToggleCollapse',
    (tester) async {
      int toggleCount = 0;
      final items = [_item('a')];
      await _pump(
        tester,
        mode: mode,
        items: items,
        isOpen: true,
        onToggleCollapse: () => toggleCount++,
      );

      // 1. Click the "Screenshots" header text
      await tester.tap(find.text('Screenshots'));
      await tester.pump();
      expect(toggleCount, 1);

      // 2. Click the chevron icon button on the right
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded).last);
      await tester.pump();
      expect(toggleCount, 2);
    },
  );

  // Gene - Nov, 13, 2026: Regression tests ensuring tray expand/collapse animation frames and tight external height constraints never cause RenderFlex overflow.
  testWidgets(
    '[$label] transitioning isOpen false -> true -> false steps through animation without RenderFlex overflow',
    (tester) async {
      final items = [_item('a'), _item('b')];
      Widget buildHarness(bool open) => SnipThemeScope(
        theme: SnipTheme.forMode(mode),
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GallerySidebar(
                items: items,
                activeItem: items.first,
                onSelectItem: (_) {},
                onDeleteItem: (_) {},
                onClose: () {},
                isOpen: open,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildHarness(false));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(buildHarness(true));
      for (final ms in [16, 16, 16, 32, 40, 80]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(tester.takeException(), isNull);
      }

      await tester.pumpWidget(buildHarness(false));
      for (final ms in [16, 16, 16, 32, 40, 80]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    '[$label] tight height constraint on open tray never throws RenderFlex overflow',
    (tester) async {
      final items = [_item('a'), _item('b')];
      await tester.pumpWidget(
        SnipThemeScope(
          theme: SnipTheme.forMode(mode),
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                height: 55,
                child: GallerySidebar(
                  items: items,
                  activeItem: items.first,
                  onSelectItem: (_) {},
                  onDeleteItem: (_) {},
                  onClose: () {},
                  isOpen: true,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );
  // Gene - Nov, 17, 2026: Scroll pagination tests for initial batch limit, incremental right-edge loading, and activeItem reachability.
  int? listChildCount(WidgetTester tester) {
    final listView = tester.widget<ListView>(find.byType(ListView));
    return (listView.childrenDelegate as SliverChildBuilderDelegate).childCount;
  }

  testWidgets(
    '[$label] limits initial list count to kGalleryInitialBatchSize when given 50 items',
    (tester) async {
      final items = List.generate(50, (i) => _item('item_$i'));
      await _pump(tester, mode: mode, items: items, activeItem: items.first);

      // Gene - Nov, 25, 2026: Account for the single shared date group header rail prepended to the 20 visible items.
      // Old implementation:
      // expect(listChildCount(tester), kGalleryInitialBatchSize);
      expect(listChildCount(tester), kGalleryInitialBatchSize + 1);
      expect(find.text('Capture item_0'), findsOneWidget);
      expect(find.text('Capture item_20'), findsNothing);
    },
  );

  testWidgets(
    '[$label] scrolling right near the edge loads the next batch and eventually fires onLoadMore',
    (tester) async {
      final items = List.generate(50, (i) => _item('item_$i'));
      var loadMoreCalls = 0;
      await _pump(
        tester,
        mode: mode,
        items: items,
        activeItem: items.first,
        onLoadMore: () => loadMoreCalls++,
      );

      // Gene - Nov, 25, 2026: Account for the 1 date group header rail in listChildCount and jumpTo offset.
      // Old implementation:
      // expect(listChildCount(tester), kGalleryInitialBatchSize);
      expect(listChildCount(tester), kGalleryInitialBatchSize + 1);
      expect(loadMoreCalls, 0);

      final listView = tester.widget<ListView>(find.byType(ListView));
      final controller = listView.controller!;

      // First scroll near right edge of the initial 20 items -> expands to 40.
      controller.jumpTo(controller.position.maxScrollExtent - 50);
      await tester.pump();

      // expect(
      //   listChildCount(tester),
      //   kGalleryInitialBatchSize + kGalleryBatchIncrement,
      // );
      expect(
        listChildCount(tester),
        kGalleryInitialBatchSize + kGalleryBatchIncrement + 1,
      );
      expect(loadMoreCalls, 0);

      // Item 20 is now in the list and reachable before the next scroll threshold.
      // controller.jumpTo(20 * 158.0);
      controller.jumpTo(76 + 20 * 158.0);
      await tester.pump();
      expect(find.text('Capture item_20'), findsOneWidget);
      // expect(
      //   listChildCount(tester),
      //   kGalleryInitialBatchSize + kGalleryBatchIncrement,
      // );
      expect(
        listChildCount(tester),
        kGalleryInitialBatchSize + kGalleryBatchIncrement + 1,
      );

      // Second scroll near right edge of the 40 items -> loads remaining 10 and calls onLoadMore.
      controller.jumpTo(controller.position.maxScrollExtent - 50);
      await tester.pump();

      // expect(listChildCount(tester), 50);
      expect(listChildCount(tester), 51);
      expect(loadMoreCalls, 1);

      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      expect(find.text('Capture item_49'), findsOneWidget);
    },
  );

  testWidgets(
    '[$label] activeItem beyond initialBatchSize expands effective item count so it is reachable',
    (tester) async {
      final items = List.generate(50, (i) => _item('item_$i'));
      await _pump(tester, mode: mode, items: items, activeItem: items[35]);

      // Gene - Nov, 25, 2026: Account for the 1 date group header rail in listChildCount.
      // Old implementation:
      // expect(listChildCount(tester), 36);
      expect(listChildCount(tester), 37);

      final listView = tester.widget<ListView>(find.byType(ListView));
      final controller = listView.controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      // Gene - Nov, 25, 2026: After initial ListView extent estimate settles across mixed-width header + cards, jump to item 35's scroll offset.
      controller.jumpTo(76 + 35 * 158.0 - 400);
      await tester.pump();

      expect(find.text('Capture item_35'), findsOneWidget);
    },
  );

  // Gene - Nov, 22, 2026: Regression test ensuring switching to sparse Videos filter invokes onLoadMore even when list is not scrollable.
  testWidgets(
    '[$label] switching to Videos filter with sparse results calls onLoadMore without scrolling',
    (tester) async {
      final items = [
        for (var i = 0; i < 19; i++) _item('img_$i'),
        _item('vid_0', mediaType: CaptureMediaType.video),
      ];
      var loadMoreCalls = 0;
      await _pump(
        tester,
        mode: mode,
        items: items,
        activeItem: items.first,
        onLoadMore: () => loadMoreCalls++,
      );

      expect(loadMoreCalls, 0);

      await tester.tap(find.byKey(const ValueKey('gallery-filter-videos')));
      await tester.pump();
      await tester.pump();

      expect(find.text('Capture vid_0'), findsOneWidget);
      expect(find.text('Capture img_0'), findsNothing);
      expect(loadMoreCalls, 1);
    },
  );

  // Gene - Nov, 25, 2026: Tests for date group header rails, end-of-list Older Captures / Open Folder card, and 7-day empty state.
  testWidgets(
    '[$label] renders date group headers across multiple days with count pills',
    (tester) async {
      final now = DateTime(2026, 11, 25, 14, 0);
      final items = [
        _item('t1', createdAt: DateTime(2026, 11, 25, 12, 0)),
        _item('t2', createdAt: DateTime(2026, 11, 25, 9, 0)),
        _item('y1', createdAt: DateTime(2026, 11, 24, 17, 0)),
      ];
      await _pump(
        tester,
        mode: mode,
        items: items,
        activeItem: items.first,
        nowOverride: now,
      );

      expect(
        find.byKey(const ValueKey('gallery-date-group-2026-11-25')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('gallery-date-group-2026-11-24')),
        findsOneWidget,
      );
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    },
  );

  testWidgets(
    '[$label] renders end-of-list Older Captures card and wires browse archive and open folder actions',
    (tester) async {
      final now = DateTime(2026, 11, 25, 14, 0);
      final items = [_item('t1', createdAt: DateTime(2026, 11, 25, 12, 0))];
      var browseCalls = 0;
      var folderCalls = 0;
      await _pump(
        tester,
        mode: mode,
        items: items,
        activeItem: items.first,
        olderCount: 4,
        onBrowseArchive: () => browseCalls++,
        onOpenLibraryLocation: () => folderCalls++,
        nowOverride: now,
      );

      expect(
        find.byKey(const ValueKey('gallery-older-history-card')),
        findsOneWidget,
      );
      expect(find.text('Older Captures'), findsOneWidget);
      expect(find.text('4 more by date'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('gallery-older-open-folder')));
      await tester.pump();
      expect(folderCalls, 1);
      expect(browseCalls, 0);

      await tester.tap(find.text('Older Captures'));
      await tester.pump();
      expect(browseCalls, 1);
    },
  );

  testWidgets(
    '[$label] empty 7-day tray with older captures offers Browse older by date action',
    (tester) async {
      var browseCalls = 0;
      await _pump(
        tester,
        mode: mode,
        items: const [],
        olderCount: 5,
        onBrowseArchive: () => browseCalls++,
      );

      expect(find.text('No captures in the last 7 days.'), findsOneWidget);
      expect(find.text('Browse 5 older by date'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('gallery-empty-browse-older')),
      );
      await tester.pump();
      expect(browseCalls, 1);
    },
  );
}

void main() {
  for (final mode in SnipThemeMode.values) {
    _runStateTests(mode);
  }

  // Gene - Dec, 20, 2026: verify tray toggle tooltip uses Ctrl+H off macOS and honors custom label
  testWidgets(
    'tray toggle tooltip uses Ctrl+H off macOS and honors custom label',
    (tester) async {
      GallerySidebar.debugIsMacOSOverride = false;
      addTearDown(() => GallerySidebar.debugIsMacOSOverride = null);

      await tester.pumpWidget(
        SnipThemeScope(
          theme: SnipTheme.forMode(SnipThemeMode.light),
          child: MaterialApp(
            home: Scaffold(
              body: GallerySidebar(
                items: const [],
                activeItem: null,
                onSelectItem: (_) {},
                onDeleteItem: (_) {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.byTooltip('Hide Screenshots Tray (Ctrl+H)'), findsOneWidget);

      await tester.pumpWidget(
        SnipThemeScope(
          theme: SnipTheme.forMode(SnipThemeMode.light),
          child: MaterialApp(
            home: Scaffold(
              body: GallerySidebar(
                items: const [],
                activeItem: null,
                onSelectItem: (_) {},
                onDeleteItem: (_) {},
                onClose: () {},
                toggleHistoryShortcutLabel: 'Ctrl+Alt+T',
              ),
            ),
          ),
        ),
      );
      expect(
        find.byTooltip('Hide Screenshots Tray (Ctrl+Alt+T)'),
        findsOneWidget,
      );
    },
  );
}
