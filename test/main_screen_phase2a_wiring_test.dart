// Gene - Dec, 26, 2026: End-to-end MainScreen Phase 2A wiring tests for favorites, tags, FTS OCR search, and batch archive actions.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 30, 2026: use path.join so Windows temp paths keep native separators
import 'package:path/path.dart' as p;
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/batch_export_service.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/ocr_service.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/views/dialogs/batch_export_dialog.dart';
import 'package:snipsnap/views/dialogs/capture_history_dialog.dart';
import 'package:snipsnap/views/dialogs/tag_editor_dialog.dart';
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

Future<void> _withStrictFlutterErrors(
  WidgetTester tester,
  List<String> capturedErrors,
  Future<void> Function() body,
) async {
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    capturedErrors.add(details.toString());
    previousOnError?.call(details);
  };
  try {
    await body();
  } finally {
    FlutterError.onError = previousOnError;
  }
}

void _assertNoUnexpectedErrors(
  List<String> capturedErrors, {
  bool allowStylePickerBootOverflow = false,
}) {
  for (final details in capturedErrors) {
    final isKnownStylePickerBootOverflow =
        allowStylePickerBootOverflow &&
        details.contains('style_picker.dart') &&
        details.contains('RenderFlex overflowed by 20 pixels') &&
        !details.contains('gallery_sidebar.dart') &&
        !details.contains('capture_history_dialog.dart') &&
        !details.contains('tag_editor_dialog.dart') &&
        !details.contains('batch_export_dialog.dart');
    expect(
      isKnownStylePickerBootOverflow,
      isTrue,
      reason: 'Unexpected FlutterError during MainScreen test:\n$details',
    );
  }
  capturedErrors.clear();
}

Future<void> _settle(
  WidgetTester tester,
  List<String> capturedErrors, {
  bool allowStylePickerBootOverflow = false,
}) async {
  await tester.pumpAndSettle();
  while (tester.takeException() != null) {}
  _assertNoUnexpectedErrors(
    capturedErrors,
    allowStylePickerBootOverflow: allowStylePickerBootOverflow,
  );
}

Future<({Directory dir, AppDatabase db, List<CaptureItem> captures})>
_bootMainScreenWithCaptures(
  WidgetTester tester,
  List<String> capturedErrors, {
  required List<({String id, String title, DateTime createdAt})> specs,
  OcrEngine? ocrEngine,
}) async {
  final dir = Directory.systemTemp.createTempSync('snipsnap_phase2a_wiring');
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
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('com.snipsnap/capture_service'),
        (call) async => null,
      );

  final db = AppDatabase(NativeDatabase.memory());
  DatabaseService.db = db;

  // final capturesDir = Directory('${dir.path}/SnipSnap/Captures')
  final capturesDir = Directory(p.join(dir.path, 'SnipSnap', 'Captures'))
    ..createSync(recursive: true);

  final captures = <CaptureItem>[];
  for (final spec in specs) {
    final image = img.Image(width: 800, height: 600);
    img.fill(image, color: img.ColorRgb8(236, 240, 245));
    // final path = '${capturesDir.path}/${spec.id}.png';
    final path = p.join(capturesDir.path, '${spec.id}.png');
    File(path).writeAsBytesSync(img.encodePng(image));

    captures.add(
      CaptureItem(
        id: spec.id,
        filePath: path,
        title: spec.title,
        createdAt: spec.createdAt,
        width: 800,
        height: 600,
      ),
    );
  }

  await tester.runAsync(() async {
    for (final capture in captures) {
      await DatabaseService.saveCaptureToDb(capture);
    }
    await DatabaseService.setSetting('active_capture_id', captures.first.id);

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
  await _settle(tester, capturedErrors, allowStylePickerBootOverflow: true);
  return (dir: dir, db: db, captures: captures);
}

Future<void> _cleanUp(
  WidgetTester tester,
  List<String> capturedErrors,
  Directory dir,
  AppDatabase db,
) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester, capturedErrors);
  await tester.runAsync(() async {
    await db.close();
  });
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
    'starring and tagging a capture from the bottom tray updates UI and persists to SQLite',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(tester, capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreenWithCaptures(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_tray_1',
              title: 'Tray Primary',
              createdAt: now.subtract(const Duration(minutes: 2)),
            ),
            (
              id: 'cap_tray_2',
              title: 'Tray Secondary',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        );
        try {
          // Star cap_tray_1 from the bottom tray.
          final starFinder = find.byKey(
            const ValueKey('gallery-favorite-cap_tray_1'),
          );
          expect(starFinder, findsOneWidget);
          await tester.tap(starFinder);
          await _settle(tester, capturedErrors);

          expect(
            find.descendant(
              of: starFinder,
              matching: find.byIcon(Icons.star_rounded),
            ),
            findsOneWidget,
          );

          // Favorites filter hides unstarred capture and keeps starred capture.
          await tester.tap(
            find.byKey(const ValueKey('gallery-filter-favorites')),
          );
          await _settle(tester, capturedErrors);
          expect(find.text('Tray Primary'), findsOneWidget);
          expect(find.text('Tray Secondary'), findsNothing);

          await tester.tap(
            find.byKey(const ValueKey('gallery-filter-favorites')),
          );
          await _settle(tester, capturedErrors);
          expect(find.text('Tray Secondary'), findsOneWidget);

          final starredRow = await tester.runAsync(
            () => app.db.getCaptureById('cap_tray_1'),
          );
          expect(starredRow?.isFavorite, isTrue);

          // Tag cap_tray_1 from the bottom tray via TagEditorDialog.
          await tester.tap(
            find.byKey(const ValueKey('gallery-edit-tags-cap_tray_1')),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsOneWidget);

          await tester.enterText(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.byType(TextField),
            ),
            'release, ui',
          );
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Add'),
            ),
          );
          await _settle(tester, capturedErrors);

          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Save'),
            ),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsNothing);

          // Bottom tray reflects updated tags immediately.
          expect(find.text('#release'), findsOneWidget);
          expect(find.text('#ui'), findsOneWidget);

          final taggedRow = await tester.runAsync(
            () => app.db.getCaptureById('cap_tray_1'),
          );
          expect(taggedRow?.tags, 'release,ui');
        } finally {
          await _cleanUp(tester, capturedErrors, app.dir, app.db);
        }
      });
    },
  );

  testWidgets(
    'extracting text indexes ocr_text into captures_fts and Archive Browser search renders OCR snippet',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(tester, capturedErrors, () async {
        const fakeResult = OcrResult(
          imageSize: Size(800, 600),
          lines: [
            OcrLine(
              text: 'Quarterly Kubernetes Billing Summary',
              boundsPx: Rect.fromLTWH(24, 30, 320, 26),
              confidence: 0.99,
            ),
          ],
        );

        final now = DateTime.now();
        final app = await _bootMainScreenWithCaptures(
          tester,
          capturedErrors,
          ocrEngine: const _FakeOcrEngine(fakeResult),
          specs: [
            (
              id: 'cap_ocr_invoice',
              title: 'Invoice Alpha',
              createdAt: now.subtract(const Duration(minutes: 2)),
            ),
            (
              id: 'cap_ocr_other',
              title: 'Blank Note',
              createdAt: now.subtract(const Duration(minutes: 10)),
            ),
          ],
        );
        try {
          final canvasFinder = find.byType(EditorCanvas);
          final origin = tester
              .renderObject<RenderBox>(canvasFinder)
              .localToGlobal(Offset.zero);

          // Focus canvas and switch to OCR Extract tool via shortcut 'E'.
          await tester.tapAt(
            origin + const Offset(480, 340),
            kind: PointerDeviceKind.mouse,
          );
          await _settle(
            tester,
            capturedErrors,
            allowStylePickerBootOverflow: true,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
          await _settle(tester, capturedErrors);

          expect(
            tester.widget<EditorCanvas>(canvasFinder).activeTool,
            CanvasTool.ocr,
          );

          // Tap the canvas to extract full-image OCR text.
          await tester.tapAt(
            origin + const Offset(400, 300),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('cap_ocr_invoice');
              if ((row?.ocrText ?? '').contains('Kubernetes') &&
                  find
                      .textContaining('Quarterly Kubernetes')
                      .evaluate()
                      .isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 50));
              // Gene - Dec, 30, 2026: advance fake clock so Windows file-delete retry timers complete
              // await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));
            }
          });
          await _settle(tester, capturedErrors);

          // Verify SQLite captures_fts search finds cap_ocr_invoice with snippet.
          final ftsResult = await tester.runAsync(
            () => DatabaseService.searchCaptures(query: 'Kubernetes'),
          );
          expect(ftsResult, isNotNull);
          expect(ftsResult!.hits, hasLength(1));
          expect(ftsResult.hits.first.item.id, 'cap_ocr_invoice');
          expect(ftsResult.hits.first.ocrSnippet, contains('Kubernetes'));

          // Dismiss the OCR toast before tapping the bottom tray archive card.
          await tester.pump(const Duration(seconds: 4));
          await _settle(tester, capturedErrors);

          // Open Archive Browser from the bottom tray end card.
          final archiveCard = find.byKey(
            const ValueKey('gallery-older-history-card'),
          );
          expect(archiveCard, findsOneWidget);
          await tester.tap(archiveCard);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);

          expect(find.byType(CaptureHistoryDialog), findsOneWidget);

          // Search for a word from the extracted OCR text inside Archive Browser.
          await tester.enterText(
            find.byKey(const ValueKey('history-dialog-search')),
            'Kubernetes',
          );
          await tester.pump(const Duration(milliseconds: 260));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);

          final matchingCard = find.byKey(
            const ValueKey('history-dialog-card-cap_ocr_invoice'),
          );
          expect(matchingCard, findsOneWidget);
          expect(
            find.byKey(const ValueKey('history-dialog-card-cap_ocr_other')),
            findsNothing,
          );
          expect(
            find.descendant(
              of: matchingCard,
              matching: find.textContaining('Kubernetes'),
            ),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const ValueKey('history-dialog-close')));
          await _settle(tester, capturedErrors);
        } finally {
          await _cleanUp(tester, capturedErrors, app.dir, app.db);
        }
      });
    },
  );

  testWidgets(
    'Archive Browser multi-select supports batch-favorite, batch-tag, BatchExportDialog PDF mode, and confirmed batch-delete',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(tester, capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreenWithCaptures(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_batch_1',
              title: 'Batch One',
              createdAt: now.subtract(const Duration(minutes: 2)),
            ),
            (
              id: 'cap_batch_2',
              title: 'Batch Two',
              createdAt: now.subtract(const Duration(minutes: 4)),
            ),
            (
              id: 'cap_batch_3',
              title: 'Batch Three',
              createdAt: now.subtract(const Duration(minutes: 6)),
            ),
          ],
        );
        try {
          // Open Archive Browser.
          await tester.tap(
            find.byKey(const ValueKey('gallery-older-history-card')),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(CaptureHistoryDialog), findsOneWidget);

          // Enter multi-select mode and select cap_batch_1 and cap_batch_2.
          await tester.tap(
            find.byKey(const ValueKey('history-dialog-select-toggle')),
          );
          await _settle(tester, capturedErrors);

          await tester.tap(
            find.byKey(const ValueKey('history-dialog-card-cap_batch_1')),
          );
          await tester.tap(
            find.byKey(const ValueKey('history-dialog-card-cap_batch_2')),
          );
          await _settle(tester, capturedErrors);
          expect(find.text('2 selected'), findsOneWidget);

          // Batch-favorite.
          await tester.tap(find.byKey(const ValueKey('history-batch-star')));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);

          final fav1 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_1'),
          );
          final fav2 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_2'),
          );
          final fav3 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_3'),
          );
          expect(fav1?.isFavorite, isTrue);
          expect(fav2?.isFavorite, isTrue);
          expect(fav3?.isFavorite, isFalse);

          // Batch-tag.
          await tester.tap(find.byKey(const ValueKey('history-batch-tag')));
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsOneWidget);
          expect(find.text('Edit Tags (2 items)'), findsOneWidget);

          await tester.enterText(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.byType(TextField),
            ),
            'sprint2',
          );
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Add'),
            ),
          );
          await _settle(tester, capturedErrors);
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Apply'),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);

          final tag1 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_1'),
          );
          final tag2 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_2'),
          );
          final tag3 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_3'),
          );
          expect(tag1?.tags, 'sprint2');
          expect(tag2?.tags, 'sprint2');
          expect(tag3?.tags, isNull);

          // Open BatchExportDialog in Multi-Page PDF mode.
          await tester.tap(find.byKey(const ValueKey('history-batch-pdf')));
          await _settle(tester, capturedErrors);

          final exportDialogFinder = find.byType(BatchExportDialog);
          expect(exportDialogFinder, findsOneWidget);
          expect(
            tester.widget<BatchExportDialog>(exportDialogFinder).initialMode,
            BatchExportMode.multiPagePdf,
          );
          expect(find.text('Page Size:'), findsOneWidget);
          expect(find.text('Match Image'), findsOneWidget);

          await tester.tap(
            find.descendant(
              of: exportDialogFinder,
              matching: find.text('Cancel'),
            ),
          );
          await _settle(tester, capturedErrors);
          expect(exportDialogFinder, findsNothing);

          // Batch-delete with confirmation dialog.
          await tester.tap(find.byKey(const ValueKey('history-batch-delete')));
          await _settle(tester, capturedErrors);
          expect(find.text('Delete 2 captures?'), findsOneWidget);

          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Delete'),
            ),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              final goneFromDb =
                  await app.db.getCaptureById('cap_batch_1') == null &&
                  await app.db.getCaptureById('cap_batch_2') == null;
              if (goneFromDb &&
                  find
                      .byKey(const ValueKey('history-dialog-card-cap_batch_1'))
                      .evaluate()
                      .isEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 50));
              // Gene - Dec, 30, 2026: advance fake clock so Windows file-delete retry timers complete
              // await tester.pump();
              await tester.pump(const Duration(milliseconds: 50));
            }
          });
          await _settle(tester, capturedErrors);

          expect(
            find.byKey(const ValueKey('history-dialog-card-cap_batch_1')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('history-dialog-card-cap_batch_2')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('history-dialog-card-cap_batch_3')),
            findsOneWidget,
          );

          final deleted1 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_1'),
          );
          final deleted2 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_2'),
          );
          final remaining3 = await tester.runAsync(
            () => app.db.getCaptureById('cap_batch_3'),
          );
          expect(deleted1, isNull);
          expect(deleted2, isNull);
          expect(remaining3, isNotNull);
          expect(File(app.captures[0].filePath).existsSync(), isFalse);
          expect(File(app.captures[1].filePath).existsSync(), isFalse);
          expect(File(app.captures[2].filePath).existsSync(), isTrue);

          // Close Archive Browser and confirm MainScreen remains healthy with cap_batch_3.
          await tester.tap(find.byKey(const ValueKey('history-dialog-close')));
          await _settle(tester, capturedErrors);
          expect(find.byType(CaptureHistoryDialog), findsNothing);
          expect(find.text('Batch Three'), findsOneWidget);
        } finally {
          await _cleanUp(tester, capturedErrors, app.dir, app.db);
        }
      });
    },
  );

  testWidgets(
    'editing tags twice on an older (>7 day) capture inside Archive Browser preserves first edit and refreshes card pills',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(tester, capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreenWithCaptures(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_recent_active',
              title: 'Recent Active',
              createdAt: now.subtract(const Duration(minutes: 2)),
            ),
            (
              id: 'cap_older_archived',
              title: 'Older Archived',
              createdAt: now.subtract(const Duration(days: 10)),
            ),
          ],
        );
        try {
          // Open Archive Browser from the bottom tray end card.
          await tester.tap(
            find.byKey(const ValueKey('gallery-older-history-card')),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(CaptureHistoryDialog), findsOneWidget);

          final olderCard = find.byKey(
            const ValueKey('history-dialog-card-cap_older_archived'),
          );
          expect(olderCard, findsOneWidget);

          final editTagsBtn = find.byKey(
            const ValueKey('history-dialog-edit-tags-cap_older_archived'),
          );
          expect(editTagsBtn, findsOneWidget);

          // First tag edit on older capture.
          await tester.tap(editTagsBtn);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsOneWidget);

          await tester.enterText(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.byType(TextField),
            ),
            'alpha',
          );
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Add'),
            ),
          );
          await _settle(tester, capturedErrors);
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Save'),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsNothing);

          // Card pills and top tag filter chip refresh while dialog remains open.
          expect(
            find.descendant(of: olderCard, matching: find.text('#alpha')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('history-dialog-tag-filter-alpha')),
            findsOneWidget,
          );

          // Second tag edit on the same older capture without closing the dialog.
          await tester.tap(editTagsBtn);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('#alpha'),
            ),
            findsOneWidget,
          );

          await tester.enterText(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.byType(TextField),
            ),
            'beta',
          );
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Add'),
            ),
          );
          await _settle(tester, capturedErrors);
          await tester.tap(
            find.descendant(
              of: find.byType(TagEditorDialog),
              matching: find.text('Save'),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);
          expect(find.byType(TagEditorDialog), findsNothing);

          expect(
            find.descendant(of: olderCard, matching: find.text('#alpha')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: olderCard, matching: find.text('#beta')),
            findsOneWidget,
          );

          final savedRow = await tester.runAsync(
            () => app.db.getCaptureById('cap_older_archived'),
          );
          expect(savedRow?.tags, 'alpha,beta');
        } finally {
          await _cleanUp(tester, capturedErrors, app.dir, app.db);
        }
      });
    },
  );
}
