// Gene - Dec, 26, 2026: Widget tests for smart library search, favorites, tags, OCR snippets, indexing, and batch actions.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/batch_export_service.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/ocr_indexer_service.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/dialogs/capture_history_dialog.dart';
import 'package:snipsnap/views/gallery_sidebar.dart';

CaptureItem _item(
  String id, {
  String? title,
  DateTime? createdAt,
  CaptureMediaType mediaType = CaptureMediaType.image,
  List<String> tags = const [],
  bool isFavorite = false,
  String? ocrText,
}) => CaptureItem(
  id: id,
  filePath: mediaType == CaptureMediaType.video
      ? '/nonexistent/$id.mp4'
      : '/nonexistent/$id.png',
  title: title ?? 'Capture $id',
  createdAt: createdAt ?? DateTime(2026, 12, 26, 10, 0),
  mediaType: mediaType,
  tags: tags,
  isFavorite: isFavorite,
  ocrText: ocrText,
);

Future<void> _withGuardedFlutterErrors(Future<void> Function() body) async {
  final captured = <FlutterErrorDetails>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    captured.add(details);
  };
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  expect(
    captured,
    isEmpty,
    reason: captured.map((e) => e.exceptionAsString()).join('\n'),
  );
}

void _runGalleryTests(SnipThemeMode mode) {
  final label = mode.name;

  testWidgets(
    '[$label] GallerySidebar filters by favorites, title/tag/ocr/date query, and triggers Search archive',
    (tester) async {
      await _withGuardedFlutterErrors(() async {
        tester.view.physicalSize = const Size(1100, 500);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final now = DateTime(2026, 12, 26, 14, 0);
        final items = [
          _item(
            'a',
            title: 'Login Screen',
            createdAt: DateTime(2026, 12, 26, 12, 0),
            tags: const ['auth', 'ui', 'extra'],
            isFavorite: true,
            ocrText: 'Sign in to continue',
          ),
          _item(
            'b',
            title: 'Receipt',
            createdAt: DateTime(2026, 12, 25, 9, 0),
            tags: const ['finance'],
            isFavorite: false,
            ocrText: 'Total amount 42.00',
          ),
        ];

        String? archiveQuery;
        CaptureItem? favToggled;
        CaptureItem? tagsEdited;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(mode),
            child: MaterialApp(
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: GallerySidebar(
                    items: items,
                    activeItem: items.first,
                    olderCount: 4,
                    nowOverride: now,
                    onSelectItem: (_) {},
                    onDeleteItem: (_) {},
                    onClose: () {},
                    onZoomScaleChanged: (_) {},
                    onToggleFavorite: (item) => favToggled = item,
                    onEditTags: (item) => tagsEdited = item,
                    onBrowseArchiveWithQuery: (q) => archiveQuery = q,
                  ),
                ),
              ),
            ),
          ),
        );

        // Up to 2 tag pills shown for item a
        expect(find.text('#auth'), findsOneWidget);
        expect(find.text('#ui'), findsOneWidget);
        expect(find.text('#extra'), findsNothing);

        // Search field is visible at >= 760 width
        final searchField = find.byKey(const ValueKey('gallery-tray-search'));
        expect(searchField, findsOneWidget);

        // Filter by OCR text
        await tester.enterText(searchField, '42.00');
        await tester.pump();
        expect(find.text('Login Screen'), findsNothing);
        expect(find.text('Receipt'), findsOneWidget);

        // Search archive pill appears when query is non-empty and olderCount > 0
        final searchArchive = find.text('Search archive');
        expect(searchArchive, findsOneWidget);
        await tester.tap(searchArchive);
        await tester.pump();
        expect(archiveQuery, '42.00');

        // Filter by tag
        await tester.enterText(searchField, 'auth');
        await tester.pump();
        expect(find.text('Login Screen'), findsOneWidget);
        expect(find.text('Receipt'), findsNothing);

        // Filter by date label
        await tester.enterText(searchField, 'Yesterday');
        await tester.pump();
        expect(find.text('Login Screen'), findsNothing);
        expect(find.text('Receipt'), findsOneWidget);

        // Empty query results still show Search archive pill
        await tester.enterText(searchField, 'no-such-match');
        await tester.pump();
        expect(find.text('Search archive'), findsOneWidget);

        // Clear search via clear button
        await tester.tap(
          find.byKey(const ValueKey('gallery-tray-search-clear')),
        );
        await tester.pump();
        expect(find.text('Login Screen'), findsOneWidget);
        expect(find.text('Receipt'), findsOneWidget);

        // Favorites filter toggle
        await tester.tap(
          find.byKey(const ValueKey('gallery-filter-favorites')),
        );
        await tester.pump();
        expect(find.text('Login Screen'), findsOneWidget);
        expect(find.text('Receipt'), findsNothing);

        // Star and Edit Tags actions on card
        await tester.tap(find.byKey(const ValueKey('gallery-favorite-a')));
        await tester.pump();
        expect(favToggled?.id, 'a');

        await tester.tap(find.byKey(const ValueKey('gallery-edit-tags-a')));
        await tester.pump();
        expect(tagsEdited?.id, 'a');
      });
    },
  );

  testWidgets(
    '[$label] GallerySidebar hides tray search below 760px width without layout overflow',
    (tester) async {
      await _withGuardedFlutterErrors(() async {
        tester.view.physicalSize = const Size(520, 400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final items = [
          _item('a', tags: const ['alpha', 'beta'], isFavorite: true),
        ];

        await tester.pumpWidget(
          SnipThemeScope(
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
                    onZoomScaleChanged: (_) {},
                    onToggleFavorite: (_) {},
                    onEditTags: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const ValueKey('gallery-tray-search')), findsNothing);
        expect(
          find.byKey(const ValueKey('gallery-filter-favorites')),
          findsOneWidget,
        );
      });
    },
  );
}

void _runHistoryDialogTests(SnipThemeMode mode) {
  final label = mode.name;
  final now = DateTime(2026, 12, 26, 12, 0);
  final cutoff = DateTime(2026, 12, 20);

  testWidgets(
    '[$label] CaptureHistoryDialog searches FTS loader, renders OCR snippets, tags, favorites, and indexing controls',
    (tester) async {
      await _withGuardedFlutterErrors(() async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final item1 = _item(
          'c1',
          title: 'Invoice 101',
          createdAt: DateTime(2026, 12, 26, 10, 0),
          tags: const ['finance', 'tax'],
          isFavorite: false,
          ocrText: 'Total due 99.00 USD',
        );
        final item2 = _item(
          'c2',
          title: 'Bug Report',
          createdAt: DateTime(2026, 12, 18, 9, 0),
          tags: const ['bug'],
          isFavorite: true,
          ocrText: 'Null check operator',
        );

        final searchCalls =
            <
              ({
                String query,
                bool favoritesOnly,
                String? tag,
                DateTime? before,
              })
            >[];
        CaptureItem? toggledFavorite;
        CaptureItem? editTagsItem;
        bool autoIndexVal = true;
        var indexCancelled = false;
        final indexCompleter = Completer<void>();

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(mode),
            child: MaterialApp(
              home: Scaffold(
                body: CaptureHistoryDialog(
                  recentCutoff: cutoff,
                  olderCount: 3,
                  initialQuery: '99.00',
                  nowOverride: now,
                  unindexedImageCount: 5,
                  autoIndexNewCaptures: autoIndexVal,
                  onToggleAutoIndexNewCaptures: (v) => autoIndexVal = v,
                  onToggleFavorite: (item) => toggledFavorite = item,
                  onEditTags: (item) => editTagsItem = item,
                  onSelectItem: (_) {},
                  onDeleteItem: (_) async {},
                  tagsLoader: () async => const [
                    (tag: 'finance', count: 2),
                    (tag: 'bug', count: 1),
                  ],
                  searchLoader:
                      ({
                        required query,
                        required favoritesOnly,
                        String? tag,
                        String? mediaType,
                        DateTime? before,
                        required limit,
                        required offset,
                      }) async {
                        searchCalls.add((
                          query: query,
                          favoritesOnly: favoritesOnly,
                          tag: tag,
                          before: before,
                        ));
                        final pool = [item1, item2].where((it) {
                          if (favoritesOnly && !it.isFavorite) return false;
                          if (tag != null && !it.tags.contains(tag)) {
                            return false;
                          }
                          if (before != null &&
                              !it.createdAt.isBefore(before)) {
                            return false;
                          }
                          if (query.trim().isNotEmpty) {
                            final q = query.trim().toLowerCase();
                            final matches =
                                it.title.toLowerCase().contains(q) ||
                                (it.ocrText ?? '').toLowerCase().contains(q) ||
                                it.tags.any((t) => t.contains(q));
                            if (!matches) return false;
                          }
                          return true;
                        }).toList();
                        return (
                          hits: [
                            for (final it in pool)
                              CaptureSearchHit(
                                item: it,
                                ocrSnippet: query.trim().isNotEmpty
                                    ? DatabaseService.extractOcrSnippet(
                                        it.ocrText,
                                        query,
                                      )
                                    : null,
                              ),
                          ],
                          hasMore: false,
                        );
                      },
                  onIndexOlderCaptures: (onProgress, isCancelled) async {
                    onProgress(
                      const OcrIndexProgress(
                        processed: 1,
                        total: 5,
                        indexed: 1,
                        failed: 0,
                        isRunning: true,
                      ),
                    );
                    await indexCompleter.future;
                    indexCancelled = isCancelled();
                    onProgress(
                      const OcrIndexProgress(
                        processed: 1,
                        total: 5,
                        indexed: 1,
                        failed: 0,
                        isRunning: false,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // initialQuery defaults scope to All Dates (before == null)
        expect(searchCalls.first.query, '99.00');
        expect(searchCalls.first.before, isNull);
        expect(find.text('Invoice 101'), findsOneWidget);
        expect(find.text('Bug Report'), findsNothing);
        expect(find.byIcon(Icons.text_snippet_outlined), findsOneWidget);
        expect(find.text('Total due 99.00 USD'), findsOneWidget);

        // Clear search -> debounced/immediate reload shows both
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-search-clear')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Bug Report'), findsOneWidget);

        // Tag filter chip triggers immediate searchLoader call
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-tag-filter-bug')),
        );
        await tester.pumpAndSettle();
        expect(searchCalls.last.tag, 'bug');
        expect(find.text('Bug Report'), findsOneWidget);
        expect(find.text('Invoice 101'), findsNothing);

        // Untoggle tag chip
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-tag-filter-bug')),
        );
        await tester.pumpAndSettle();

        // Favorites filter toggle
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-filter-favorites')),
        );
        await tester.pumpAndSettle();
        expect(searchCalls.last.favoritesOnly, isTrue);
        expect(find.text('Bug Report'), findsOneWidget);
        expect(find.text('Invoice 101'), findsNothing);

        // Untoggle favorites
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-filter-favorites')),
        );
        await tester.pumpAndSettle();

        // Debounced search query (200ms)
        final countBeforeSearch = searchCalls.length;
        await tester.enterText(
          find.byKey(const ValueKey('history-dialog-search')),
          'Null',
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(searchCalls.length, countBeforeSearch);
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pumpAndSettle();
        expect(searchCalls.last.query, 'Null');
        expect(find.text('Bug Report'), findsOneWidget);

        // Star and Edit Tags buttons on card
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-favorite-c2')),
        );
        await tester.pump();
        expect(toggledFavorite?.id, 'c2');

        await tester.tap(
          find.byKey(const ValueKey('history-dialog-edit-tags-c2')),
        );
        await tester.pump();
        expect(editTagsItem?.id, 'c2');

        // Auto-index toggle
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-auto-index')),
        );
        await tester.pump();
        expect(autoIndexVal, isFalse);

        // OCR Index button -> Indexing X/Y + Cancel
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-index-ocr')),
        );
        await tester.pump();
        expect(find.text('Indexing 1/5'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('history-dialog-index-cancel')),
        );
        await tester.pump();
        indexCompleter.complete();
        await tester.pumpAndSettle();
        expect(indexCancelled, isTrue);
      });
    },
  );

  testWidgets(
    '[$label] CaptureHistoryDialog multi-select batch toolbar handles PDF, Export, Tag, Star, and Delete confirmation',
    (tester) async {
      await _withGuardedFlutterErrors(() async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final items = [
          _item(
            'm1',
            title: 'Shot 1',
            createdAt: DateTime(2026, 12, 26, 11, 0),
            tags: const ['oldtag'],
            isFavorite: false,
          ),
          _item(
            'm2',
            title: 'Shot 2',
            createdAt: DateTime(2026, 12, 26, 10, 0),
            tags: const ['keep'],
            isFavorite: false,
          ),
        ];

        final exported = <({List<String> ids, BatchExportMode mode})>[];
        final metadataUpdates =
            <
              ({
                List<String> ids,
                bool? isFavorite,
                List<String> addTags,
                List<String> removeTags,
              })
            >[];
        List<String>? batchDeletedIds;
        var selectedSingleCount = 0;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(mode),
            child: MaterialApp(
              home: Scaffold(
                body: CaptureHistoryDialog(
                  recentCutoff: cutoff,
                  olderCount: 0,
                  nowOverride: now,
                  onSelectItem: (_) => selectedSingleCount++,
                  onDeleteItem: (_) async {},
                  onBatchExport: (selected, exportMode) => exported.add((
                    ids: selected.map((e) => e.id).toList(),
                    mode: exportMode,
                  )),
                  onBatchUpdateMetadata:
                      (
                        ids, {
                        bool? isFavorite,
                        List<String> addTags = const [],
                        List<String> removeTags = const [],
                      }) async {
                        metadataUpdates.add((
                          ids: ids,
                          isFavorite: isFavorite,
                          addTags: addTags,
                          removeTags: removeTags,
                        ));
                      },
                  onBatchDelete: (selected) async {
                    batchDeletedIds = selected.map((e) => e.id).toList();
                  },
                  searchLoader:
                      ({
                        required query,
                        required favoritesOnly,
                        String? tag,
                        String? mediaType,
                        DateTime? before,
                        required limit,
                        required offset,
                      }) async => (
                        hits: [
                          for (final it in items) CaptureSearchHit(item: it),
                        ],
                        hasMore: false,
                      ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cmd/Ctrl+Click enters multi-select and selects m1 without opening it
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.byKey(const ValueKey('history-dialog-card-m1')));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(selectedSingleCount, 0);
        expect(find.text('1 selected'), findsOneWidget);

        // Tap All to select both
        await tester.tap(
          find.byKey(const ValueKey('history-batch-select-all')),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        // PDF export
        await tester.tap(find.byKey(const ValueKey('history-batch-pdf')));
        await tester.pump();
        expect(exported.last.mode, BatchExportMode.multiPagePdf);
        expect(exported.last.ids, ['m1', 'm2']);

        // Folder export
        await tester.tap(find.byKey(const ValueKey('history-batch-export')));
        await tester.pump();
        expect(exported.last.mode, BatchExportMode.folderImages);
        expect(exported.last.ids, ['m1', 'm2']);

        // Star batch action
        await tester.tap(find.byKey(const ValueKey('history-batch-star')));
        await tester.pumpAndSettle();
        expect(metadataUpdates.last.ids, ['m1', 'm2']);
        expect(metadataUpdates.last.isFavorite, isTrue);

        // Tag batch action -> opens TagEditorDialog.batch
        await tester.tap(find.byKey(const ValueKey('history-batch-tag')));
        await tester.pumpAndSettle();
        expect(find.text('Edit Tags (2 items)'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'release',
        );
        await tester.tap(find.text('Add'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(metadataUpdates.last.addTags, contains('release'));
        expect(find.text('#release'), findsNWidgets(2));

        // Clear selection and re-select m1 via Select button
        await tester.tap(find.byKey(const ValueKey('history-batch-clear')));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('history-dialog-card-m1')));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);

        // Delete batch action shows confirmation dialog and removes item
        await tester.tap(find.byKey(const ValueKey('history-batch-delete')));
        await tester.pumpAndSettle();
        expect(find.text('Delete 1 captures?'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Delete'),
          ),
        );
        await tester.pumpAndSettle();
        expect(batchDeletedIds, ['m1']);
        expect(find.text('Shot 1'), findsNothing);
        expect(find.text('Shot 2'), findsOneWidget);
      });
    },
  );

  testWidgets(
    '[$label] CaptureHistoryDialog fits narrow viewport with tags, OCR controls, and batch bar without overflow',
    (tester) async {
      await _withGuardedFlutterErrors(() async {
        tester.view.physicalSize = const Size(480, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final items = [
          _item(
            'n1',
            title: 'Very Long Capture Name That Truncates Cleanly',
            createdAt: DateTime(2026, 12, 26, 11, 0),
            tags: const ['design', 'review'],
            isFavorite: true,
            ocrText: 'Matched narrow OCR snippet text',
          ),
        ];

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(mode),
            child: MaterialApp(
              home: Scaffold(
                body: CaptureHistoryDialog(
                  recentCutoff: cutoff,
                  olderCount: 2,
                  initialQuery: 'snippet',
                  nowOverride: now,
                  unindexedImageCount: 3,
                  onToggleAutoIndexNewCaptures: (_) {},
                  onIndexOlderCaptures: (_, _) async {},
                  onToggleFavorite: (_) {},
                  onEditTags: (_) {},
                  onBatchExport: (_, _) {},
                  onBatchUpdateMetadata:
                      (
                        _, {
                        isFavorite,
                        addTags = const [],
                        removeTags = const [],
                      }) async {},
                  onBatchDelete: (_) async {},
                  onSelectItem: (_) {},
                  onDeleteItem: (_) async {},
                  tagsLoader: () async => const [
                    (tag: 'design', count: 4),
                    (tag: 'review', count: 2),
                  ],
                  searchLoader:
                      ({
                        required query,
                        required favoritesOnly,
                        String? tag,
                        String? mediaType,
                        DateTime? before,
                        required limit,
                        required offset,
                      }) async => (
                        hits: [
                          CaptureSearchHit(
                            item: items.first,
                            ocrSnippet: 'Matched narrow OCR snippet text',
                          ),
                        ],
                        hasMore: false,
                      ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter select mode and select item so Batch Action Bar renders at narrow width too
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-select-toggle')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('history-dialog-card-n1')));
        await tester.pumpAndSettle();

        expect(find.text('1 selected'), findsOneWidget);
      });
    },
  );

  testWidgets(
    '[$label] CaptureHistoryDialog resets selection on filter/search changes and recovers from loader and batch star errors',
    (tester) async {
      await _withGuardedFlutterErrors(() async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final items = [
          _item(
            'e1',
            title: 'Alpha',
            createdAt: DateTime(2026, 12, 26, 11, 0),
            isFavorite: false,
          ),
          _item(
            'e2',
            title: 'Beta',
            createdAt: DateTime(2026, 12, 26, 10, 0),
            mediaType: CaptureMediaType.video,
            isFavorite: false,
          ),
        ];

        var failSearch = false;
        const failBatchStar = true;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.forMode(mode),
            child: MaterialApp(
              home: Scaffold(
                body: CaptureHistoryDialog(
                  recentCutoff: cutoff,
                  olderCount: 0,
                  nowOverride: now,
                  onSelectItem: (_) {},
                  onDeleteItem: (_) async {},
                  onToggleFavorite: (_) {},
                  onBatchUpdateMetadata:
                      (
                        ids, {
                        isFavorite,
                        addTags = const [],
                        removeTags = const [],
                      }) async {
                        if (failBatchStar) {
                          throw StateError('DB write failed');
                        }
                      },
                  searchLoader:
                      ({
                        required query,
                        required favoritesOnly,
                        String? tag,
                        String? mediaType,
                        DateTime? before,
                        required limit,
                        required offset,
                      }) async {
                        if (failSearch) {
                          throw StateError('Search failed');
                        }
                        final pool = items.where((it) {
                          if (mediaType == 'image' && it.isVideo) return false;
                          if (mediaType == 'video' && !it.isVideo) return false;
                          if (query.trim().isNotEmpty &&
                              !it.title.toLowerCase().contains(
                                query.trim().toLowerCase(),
                              )) {
                            return false;
                          }
                          return true;
                        }).toList();
                        return (
                          hits: [
                            for (final it in pool) CaptureSearchHit(item: it),
                          ],
                          hasMore: false,
                        );
                      },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select both items
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-select-toggle')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('history-dialog-card-e1')));
        await tester.tap(find.byKey(const ValueKey('history-dialog-card-e2')));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        // Failed batch star must NOT flip local favorite icons to star_rounded
        await tester.tap(find.byKey(const ValueKey('history-batch-star')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('history-dialog-favorite-e1')),
            matching: find.byIcon(Icons.star_border_rounded),
          ),
          findsOneWidget,
        );

        // Switching media filter resets selection cleanly
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-filter-images')),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsNothing);
        expect(find.text('1 selected'), findsNothing);
        expect(
          find.byKey(const ValueKey('history-batch-delete')),
          findsNothing,
        );

        // Re-select visible item, then search clears selection on reset
        await tester.tap(
          find.byKey(const ValueKey('history-dialog-select-toggle')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('history-dialog-card-e1')));
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);

        // Trigger a failing searchLoader load -> _isLoading recovers (no stuck spinner)
        failSearch = true;
        await tester.enterText(
          find.byKey(const ValueKey('history-dialog-search')),
          'Alpha',
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('1 selected'), findsNothing);
      });
    },
  );
}

void main() {
  for (final mode in SnipThemeMode.values) {
    _runGalleryTests(mode);
    _runHistoryDialogTests(mode);
  }
}
