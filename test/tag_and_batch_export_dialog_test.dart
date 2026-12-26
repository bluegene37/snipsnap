import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/batch_export_service.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/dialogs/batch_export_dialog.dart';
import 'package:snipsnap/views/dialogs/save_as_dialog.dart';
import 'package:snipsnap/views/dialogs/tag_editor_dialog.dart';

CaptureItem _imageItem(String id, {String title = 'Capture'}) {
  return CaptureItem(
    id: id,
    filePath: '/tmp/$id.png',
    title: title,
    createdAt: DateTime(2026, 12, 26),
    width: 800,
    height: 600,
  );
}

CaptureItem _videoItem(String id) {
  return CaptureItem(
    id: id,
    filePath: '/tmp/$id.mp4',
    title: 'Recording',
    createdAt: DateTime(2026, 12, 26),
    mediaType: CaptureMediaType.video,
    durationMs: 4000,
  );
}

Future<void> _pumpDialog(
  WidgetTester tester, {
  required SnipThemeMode mode,
  required Widget child,
}) async {
  await tester.pumpWidget(
    SnipThemeScope(
      theme: SnipTheme.forMode(mode),
      child: MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) => Center(child: child)),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final mode in SnipThemeMode.values) {
    final label = mode.name;
    final t = SnipTheme.forMode(mode);

    group('TagEditorDialog [$label]', () {
      testWidgets(
        'single mode adds, normalizes, removes, filters suggestions, and saves pending text',
        (tester) async {
          List<String>? saved;
          await _pumpDialog(
            tester,
            mode: mode,
            child: TagEditorDialog.single(
              title: 'Receipt from coffee shop',
              initialTags: const ['receipt', 'work'],
              suggestions: const ['bug', 'ui', 'urgent', 'work'],
              onSave: (tags) => saved = tags,
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.text('Edit Tags'), findsOneWidget);
          expect(find.text('Receipt from coffee shop'), findsOneWidget);
          expect(find.text('#receipt'), findsOneWidget);
          expect(find.text('#work'), findsOneWidget);
          expect(find.text('+ #bug'), findsOneWidget);
          expect(find.text('+ #ui'), findsOneWidget);
          expect(find.text('+ #urgent'), findsOneWidget);
          expect(find.text('+ #work'), findsNothing);

          // Typing comma commits normalized tag and clears input.
          final input = find.byType(TextField);
          await tester.enterText(input, '  ##Finance ,');
          await tester.pump();
          expect(find.text('#finance'), findsOneWidget);
          expect(tester.widget<TextField>(input).controller!.text, isEmpty);

          // Submitting via Enter adds normalized tag.
          await tester.enterText(input, 'Sprint 12');
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pump();
          expect(find.text('#sprint 12'), findsOneWidget);

          // Clicking Add button commits text.
          await tester.enterText(input, 'Design');
          await tester.pump();
          await tester.tap(find.widgetWithText(OutlinedButton, 'Add'));
          await tester.pump();
          expect(find.text('#design'), findsOneWidget);

          // Filtering suggestions and clicking one adds it.
          await tester.enterText(input, 'urg');
          await tester.pump();
          expect(find.text('+ #urgent'), findsOneWidget);
          expect(find.text('+ #bug'), findsNothing);

          await tester.tap(find.text('+ #urgent'));
          await tester.pump();
          expect(find.text('#urgent'), findsOneWidget);

          // Removing a chip removes it from the active list.
          await tester.tap(find.byKey(const ValueKey('remove_tag_work')));
          await tester.pump();
          expect(find.text('#work'), findsNothing);

          // Pending text is committed on Save.
          await tester.enterText(input, 'PendingTag');
          await tester.pump();
          await tester.tap(find.text('Save'));
          await tester.pump();

          expect(tester.takeException(), isNull);
          expect(saved, [
            'receipt',
            'finance',
            'sprint 12',
            'design',
            'urgent',
            'pendingtag',
          ]);
        },
      );

      testWidgets('single mode Cancel does not invoke onSave', (tester) async {
        List<String>? saved;
        await _pumpDialog(
          tester,
          mode: mode,
          child: TagEditorDialog.single(
            title: 'Screenshot',
            initialTags: const ['alpha'],
            suggestions: const [],
            onSave: (tags) => saved = tags,
          ),
        );

        await tester.tap(find.text('Cancel'));
        await tester.pump();
        expect(saved, isNull);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'batch mode adds tags, toggles removals with danger tone, and applies delta',
        (tester) async {
          BatchTagDelta? applied;
          await _pumpDialog(
            tester,
            mode: mode,
            child: TagEditorDialog.batch(
              itemCount: 3,
              existingTags: const ['legacy', 'temp'],
              suggestions: const ['release', 'qa', 'legacy'],
              onApply: (delta) => applied = delta,
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.text('Edit Tags (3 items)'), findsOneWidget);
          expect(find.text('Add Tags'), findsOneWidget);
          expect(find.text('Remove Existing Tags'), findsOneWidget);

          await tester.tap(find.text('+ #release'));
          await tester.pump();
          expect(find.text('#release'), findsOneWidget);

          // Toggle 'temp' for removal and verify danger hairline + text.
          await tester.tap(find.text('#temp'));
          await tester.pump();

          final tempText = tester.widget<Text>(find.text('#temp'));
          expect(tempText.style?.color, t.danger);

          final tempContainer = tester.widget<Container>(
            find
                .ancestor(
                  of: find.text('#temp'),
                  matching: find.byType(Container),
                )
                .first,
          );
          final border =
              (tempContainer.decoration as BoxDecoration).border! as Border;
          expect(border.top.color, t.danger);

          // Pending text in Add Tags commits on Apply.
          await tester.enterText(find.byType(TextField), 'QA');
          await tester.pump();
          await tester.tap(find.text('Apply'));
          await tester.pump();

          expect(tester.takeException(), isNull);
          expect(applied, isNotNull);
          expect(applied!.addTags, ['release', 'qa']);
          expect(applied!.removeTags, ['temp']);
        },
      );

      testWidgets('batch mode hides Remove Existing Tags when empty', (
        tester,
      ) async {
        await _pumpDialog(
          tester,
          mode: mode,
          child: TagEditorDialog.batch(
            itemCount: 2,
            existingTags: const [],
            suggestions: const ['docs'],
            onApply: (_) {},
          ),
        );

        expect(find.text('Remove Existing Tags'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });

    group('BatchExportDialog [$label]', () {
      testWidgets(
        'renders video skip note, toggles modes/options, and runs PDF export',
        (tester) async {
          BatchExportOptions? capturedOptions;
          String? revealedPath;
          final items = [
            _imageItem('img-1', title: 'One'),
            _imageItem('img-2', title: 'Two'),
            _videoItem('vid-1'),
          ];

          await _pumpDialog(
            tester,
            mode: mode,
            child: BatchExportDialog(
              items: items,
              editorCanvasSize: const Size(1200, 800),
              initialOutputDirectory: '/tmp/batch_out',
              onRevealPath: (path) => revealedPath = path,
              exportRunner:
                  ({
                    required items,
                    required options,
                    required editorCanvasSize,
                    onProgress,
                    isCancelled,
                  }) async {
                    capturedOptions = options;
                    onProgress?.call(2, 2);
                    return const BatchExportResult(
                      exportedPaths: ['/tmp/batch_out/report.pdf'],
                      skippedCount: 1,
                      cancelled: false,
                    );
                  },
            ),
          );

          expect(tester.takeException(), isNull);
          expect(find.text('Batch Export'), findsOneWidget);
          expect(find.textContaining('2 images'), findsOneWidget);
          expect(find.text('1 video(s) will be skipped'), findsOneWidget);

          // Mode tiles follow exclusive-active SnipTheme tokens.
          final pdfTileText = tester.widget<Text>(find.text('Multi-Page PDF'));
          final folderTileText = tester.widget<Text>(
            find.text('Export to Folder'),
          );
          expect(pdfTileText.style?.color, t.onActive);
          expect(folderTileText.style?.color, t.ink);

          // Switch to Folder mode and check JPEG quality slider.
          await tester.tap(find.text('Export to Folder'));
          await tester.pump();
          expect(find.text('PNG (.png)'), findsOneWidget);
          expect(find.text('JPEG (.jpg)'), findsOneWidget);

          await tester.tap(find.text('JPEG (.jpg)'));
          await tester.pump();
          expect(find.byType(Slider), findsOneWidget);

          // Switch back to Multi-Page PDF and pick A4 + Standard margins.
          await tester.tap(find.text('Multi-Page PDF'));
          await tester.pump();

          await tester.enterText(find.byType(TextField), 'report');
          await tester.pump();

          await tester.tap(find.widgetWithText(ChoiceChip, 'A4 Paper'));
          await tester.pump();
          expect(find.text('Margins:'), findsOneWidget);
          await tester.tap(find.widgetWithText(ChoiceChip, 'Standard'));
          await tester.pump();

          // Toggle Include Live Backdrop off.
          final liveBackdropFinder = find.text('Include Live Backdrop');
          await tester.ensureVisible(liveBackdropFinder);
          await tester.pumpAndSettle();
          await tester.tap(liveBackdropFinder);
          await tester.pump();

          // Export and verify completion summary + reveal button.
          await tester.tap(find.widgetWithText(ElevatedButton, 'Export'));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(capturedOptions, isNotNull);
          expect(capturedOptions!.mode, BatchExportMode.multiPagePdf);
          expect(capturedOptions!.pdfFileName, 'report');
          expect(capturedOptions!.pdfPageSize, PdfPageSize.a4);
          expect(capturedOptions!.pdfMargin, PdfMargin.standard);
          expect(capturedOptions!.includeAnnotations, isTrue);
          expect(capturedOptions!.includeFraming, isFalse);
          expect(capturedOptions!.outputDirectory, '/tmp/batch_out');

          expect(find.text('Saved 2 pages to report.pdf'), findsOneWidget);
          await tester.tap(find.text('Reveal in Folder'));
          await tester.pump();
          expect(revealedPath, '/tmp/batch_out/report.pdf');

          await tester.tap(find.text('Done'));
          await tester.pump();
        },
      );

      testWidgets('folder export completion shows exported image count', (
        tester,
      ) async {
        await _pumpDialog(
          tester,
          mode: mode,
          child: BatchExportDialog(
            items: [_imageItem('a'), _imageItem('b'), _imageItem('c')],
            editorCanvasSize: const Size(800, 600),
            initialMode: BatchExportMode.folderImages,
            initialOutputDirectory: '/tmp/batch_out',
            exportRunner:
                ({
                  required items,
                  required options,
                  required editorCanvasSize,
                  onProgress,
                  isCancelled,
                }) async {
                  onProgress?.call(3, 3);
                  return const BatchExportResult(
                    exportedPaths: [
                      '/tmp/batch_out/01_a.png',
                      '/tmp/batch_out/02_b.png',
                      '/tmp/batch_out/03_c.png',
                    ],
                    skippedCount: 0,
                    cancelled: false,
                  );
                },
          ),
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Export'));
        await tester.pumpAndSettle();

        expect(find.text('Exported 3 images'), findsOneWidget);
        expect(find.text('Reveal in Folder'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('displays live progress and supports cancellation', (
        tester,
      ) async {
        final completer = Completer<BatchExportResult>();
        bool? observedCancelled;

        await _pumpDialog(
          tester,
          mode: mode,
          child: BatchExportDialog(
            items: [_imageItem('a'), _imageItem('b')],
            editorCanvasSize: const Size(800, 600),
            initialOutputDirectory: '/tmp/batch_out',
            exportRunner:
                ({
                  required items,
                  required options,
                  required editorCanvasSize,
                  onProgress,
                  isCancelled,
                }) {
                  onProgress?.call(1, 2);
                  return completer.future.then((res) {
                    observedCancelled = isCancelled?.call();
                    return res;
                  });
                },
          ),
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Export'));
        await tester.pump();

        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text('Exporting 1 / 2...'), findsOneWidget);
        expect(find.text('Cancel Export'), findsOneWidget);

        await tester.tap(find.text('Cancel Export'));
        await tester.pump();

        expect(find.text('Cancelling...'), findsOneWidget);
        final cancelBtn = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Cancelling...'),
        );
        expect(cancelBtn.onPressed, isNull);

        completer.complete(
          const BatchExportResult(
            exportedPaths: [],
            skippedCount: 0,
            cancelled: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(observedCancelled, isTrue);
        expect(find.textContaining('cancelled'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('displays error message on failure and allows retry', (
        tester,
      ) async {
        var calls = 0;
        await _pumpDialog(
          tester,
          mode: mode,
          child: BatchExportDialog(
            items: [_imageItem('a')],
            editorCanvasSize: const Size(800, 600),
            initialOutputDirectory: '/tmp/batch_out',
            exportRunner:
                ({
                  required items,
                  required options,
                  required editorCanvasSize,
                  onProgress,
                  isCancelled,
                }) async {
                  calls++;
                  if (calls == 1) {
                    return const BatchExportResult(
                      exportedPaths: [],
                      skippedCount: 0,
                      cancelled: false,
                      errorMessage: 'Disk full',
                    );
                  }
                  return const BatchExportResult(
                    exportedPaths: ['/tmp/batch_out/snipsnap_export.pdf'],
                    skippedCount: 0,
                    cancelled: false,
                  );
                },
          ),
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Export'));
        await tester.pumpAndSettle();

        expect(find.text('Disk full'), findsOneWidget);
        expect(find.text('Try Again'), findsOneWidget);

        await tester.tap(find.text('Try Again'));
        await tester.pumpAndSettle();

        expect(calls, 2);
        expect(
          find.text('Saved 1 page to snipsnap_export.pdf'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('recovers from thrown exception and exposes Retry / Close', (
        tester,
      ) async {
        await _pumpDialog(
          tester,
          mode: mode,
          child: BatchExportDialog(
            items: [_imageItem('a')],
            editorCanvasSize: const Size(800, 600),
            initialOutputDirectory: '/tmp/batch_out',
            exportRunner:
                ({
                  required items,
                  required options,
                  required editorCanvasSize,
                  onProgress,
                  isCancelled,
                }) async {
                  throw Exception('Disk full');
                },
          ),
        );

        await tester.tap(find.widgetWithText(ElevatedButton, 'Export'));
        await tester.pumpAndSettle();

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.text('Export failed: Exception: Disk full'),
          findsOneWidget,
        );
        expect(find.text('Try Again'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'PDF summary subtracts skipped renders from total page count',
        (tester) async {
          await _pumpDialog(
            tester,
            mode: mode,
            child: BatchExportDialog(
              items: [_imageItem('a'), _imageItem('b'), _imageItem('c')],
              editorCanvasSize: const Size(800, 600),
              initialOutputDirectory: '/tmp/batch_out',
              exportRunner:
                  ({
                    required items,
                    required options,
                    required editorCanvasSize,
                    onProgress,
                    isCancelled,
                  }) async {
                    onProgress?.call(3, 3);
                    return const BatchExportResult(
                      exportedPaths: ['/tmp/batch_out/partial.pdf'],
                      skippedCount: 1,
                      cancelled: false,
                    );
                  },
            ),
          );

          await tester.tap(find.widgetWithText(ElevatedButton, 'Export'));
          await tester.pumpAndSettle();

          expect(find.text('Saved 2 pages to partial.pdf'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    });
  }
}
