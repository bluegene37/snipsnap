// Gene - Dec, 26, 2026: End-to-end MainScreen Phase 2B wiring tests for Repeat Last Region and Quick-Access Overlay.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 29, 2026: use path.join so Windows paths keep native separators
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/clipboard_service.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/last_capture_region_service.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/ocr_service.dart';
import 'package:snipsnap/views/dialogs/save_as_dialog.dart';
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

Uint8List _encodeTestPng({int width = 200, int height = 120}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(230, 236, 244));
  return Uint8List.fromList(img.encodePng(image));
}

Future<void> _withStrictFlutterErrors(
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
        details.contains('RenderFlex overflowed by 20 pixels');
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

Future<void> _dispatchNativeCaptureCall(
  String method,
  Map<String, dynamic> args,
) async {
  const codec = StandardMethodCodec();
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'snipsnap/capture',
        codec.encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
}

class _Harness {
  final Directory dir;
  final AppDatabase db;
  final List<CaptureItem> captures;
  final List<MethodCall> captureCalls;
  final Map<String, Future<dynamic> Function(MethodCall call)> channelHandlers;

  _Harness({
    required this.dir,
    required this.db,
    required this.captures,
    required this.captureCalls,
    required this.channelHandlers,
  });
}

Future<_Harness> _bootMainScreen(
  WidgetTester tester,
  List<String> capturedErrors, {
  required List<({String id, String title, DateTime createdAt})> specs,
  Map<String, Object> initialPrefs = const <String, Object>{},
  OcrEngine? ocrEngine,
  Map<String, Future<dynamic> Function(MethodCall call)>? initialHandlers,
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  CaptureService.debugIsMacOSOverride = true;
  CaptureService.debugIsWindowsOverride = false;
  // Gene - Dec, 29, 2026: disable Linux override so channel handlers run on Ubuntu CI
  CaptureService.debugIsLinuxOverride = false;
  CaptureService.clearCallbacks();
  CaptureService.resetScreenCapturePromptForTesting();

  final dir = Directory.systemTemp.createTempSync('snipsnap_phase2b_wiring');
  final captureCalls = <MethodCall>[];
  final channelHandlers = <String, Future<dynamic> Function(MethodCall call)>{
    'screenCaptureAuthorized': (_) async => true,
    'isMainWindowFrontmost': (_) async => true,
    'showQuickAccessOverlay': (_) async => true,
    'copyImageToClipboard': (_) async => true,
    'pinImage': (_) async => 'pin_1',
    ...?initialHandlers,
  };

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => dir.path,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.leanflutter.plugins/hotkey_manager'),
    (call) async => null,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.leanflutter.plugins/hotkey_manager_event'),
    (call) async => null,
  );
  String? mockClipboardText;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<dynamic, dynamic>?;
      mockClipboardText = args?['text'] as String?;
      return null;
    }
    if (call.method == 'Clipboard.getData') {
      return mockClipboardText == null
          ? null
          : <String, dynamic>{'text': mockClipboardText};
    }
    return null;
  });
  messenger.setMockMethodCallHandler(const MethodChannel('snipsnap/capture'), (
    call,
  ) async {
    captureCalls.add(call);
    final handler = channelHandlers[call.method];
    if (handler != null) {
      return await handler(call);
    }
    return null;
  });

  final db = AppDatabase(NativeDatabase.memory());
  DatabaseService.db = db;

  // final capturesDir = Directory('${dir.path}/SnipSnap/Captures')
  final capturesDir = Directory(p.join(dir.path, 'SnipSnap', 'Captures'))
    ..createSync(recursive: true);

  final pngBytes = _encodeTestPng(width: 800, height: 600);
  final captures = <CaptureItem>[];
  for (final spec in specs) {
    // final path = '${capturesDir.path}/${spec.id}.png';
    final path = p.join(capturesDir.path, '${spec.id}.png');
    File(path).writeAsBytesSync(pngBytes);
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
    if (captures.isNotEmpty) {
      await DatabaseService.setSetting('active_capture_id', captures.first.id);
    }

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
  await _settle(
    tester,
    capturedErrors,
    allowStylePickerBootOverflow: captures.isNotEmpty,
  );

  return _Harness(
    dir: dir,
    db: db,
    captures: captures,
    captureCalls: captureCalls,
    channelHandlers: channelHandlers,
  );
}

Future<void> _cleanUp(
  WidgetTester tester,
  List<String> capturedErrors,
  _Harness app,
) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester, capturedErrors);
  await tester.runAsync(() async {
    await app.db.close();
  });
  imageCache.clear();
  imageCache.clearLiveImages();
  for (var attempt = 0; attempt < 10; attempt++) {
    try {
      app.dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 100));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CaptureService.debugIsMacOSOverride = null;
    CaptureService.debugIsWindowsOverride = null;
    // Gene - Dec, 29, 2026: reset Linux override between tests
    CaptureService.debugIsLinuxOverride = null;
    CaptureService.clearCallbacks();
    ClipboardService.debugCopyImageBytesOverride = null;

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('snipsnap/capture'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.leanflutter.plugins/hotkey_manager'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.leanflutter.plugins/hotkey_manager_event'),
      null,
    );
  });

  testWidgets(
    'background capture shows Quick-Access Overlay without showing main window and persists onLastCaptureRegion',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreen(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_existing',
              title: 'Existing Capture',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        );
        try {
          app.captureCalls.clear();
          app.channelHandlers['isMainWindowFrontmost'] = (_) async => false;
          app.channelHandlers['captureInteractive'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final targetPath = args['targetPath'] as String;
            await File(targetPath).parent.create(recursive: true);
            await File(
              targetPath,
            ).writeAsBytes(_encodeTestPng(width: 320, height: 180));
            return targetPath;
          };

          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onLastCaptureRegion',
              <String, dynamic>{
                'x': 120.0,
                'y': 80.0,
                'width': 640.0,
                'height': 360.0,
                'coordinateSpace': 'quartzPoints',
              },
            );
            await Future<void>.delayed(const Duration(milliseconds: 50));
          });
          await _settle(tester, capturedErrors);

          // LastCaptureRegionService persisted the region for future sessions.
          final regionReader = LastCaptureRegionService();
          final storedRegion = await tester.runAsync(() => regionReader.load());
          expect(storedRegion, isNotNull);
          expect(storedRegion!.dimensionsLabel, '640 x 360');

          // HeaderBar Capture Modes menu reflects the saved dimensions.
          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(find.text('Repeat Last Region (640 x 360)'), findsOneWidget);
          await tester.tapAt(const Offset(10, 10));
          await _settle(tester, capturedErrors);

          // Trigger Snip while SnipSnap is in background.
          await tester.tap(find.text('Snip'));
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'showQuickAccessOverlay',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final interactiveCall = app.captureCalls.firstWhere(
            (c) => c.method == 'captureInteractive',
          );
          expect(
            (interactiveCall.arguments as Map)['keepMainWindowHidden'],
            isTrue,
          );

          final overlayCall = app.captureCalls.firstWhere(
            (c) => c.method == 'showQuickAccessOverlay',
          );
          final overlayArgs = overlayCall.arguments as Map;
          expect((overlayArgs['id'] as String).isNotEmpty, isTrue);
          expect(overlayArgs['isDark'], isTrue);
          expect(overlayArgs['autoDismissSeconds'], 8);

          final showWindowCalls = app.captureCalls.where(
            (c) =>
                c.method == 'setMainWindowVisible' &&
                (c.arguments as Map)['visible'] == true,
          );
          expect(showWindowCalls, isEmpty);

          final dbRows = await tester.runAsync(() => app.db.getAllCaptures());
          expect(dbRows, hasLength(2));
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'frontmost capture opens directly in editor without showing Quick-Access Overlay',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreen(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_front_0',
              title: 'Initial Frontmost',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        );
        try {
          app.captureCalls.clear();
          app.channelHandlers['isMainWindowFrontmost'] = (_) async => true;
          app.channelHandlers['captureInteractive'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final targetPath = args['targetPath'] as String;
            await File(targetPath).parent.create(recursive: true);
            await File(
              targetPath,
            ).writeAsBytes(_encodeTestPng(width: 420, height: 240));
            return targetPath;
          };

          await tester.tap(find.text('Snip'));
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              final rows = await app.db.getAllCaptures();
              if (rows.length >= 2) break;
              await Future<void>.delayed(const Duration(milliseconds: 40));
              await tester.pump();
            }
          });
          await _settle(
            tester,
            capturedErrors,
            allowStylePickerBootOverflow: true,
          );

          final interactiveCall = app.captureCalls.firstWhere(
            (c) => c.method == 'captureInteractive',
          );
          expect(
            (interactiveCall.arguments as Map)['keepMainWindowHidden'],
            isFalse,
          );
          expect(
            app.captureCalls.where((c) => c.method == 'showQuickAccessOverlay'),
            isEmpty,
          );

          final rows = await tester.runAsync(() => app.db.getAllCaptures());
          expect(rows, hasLength(2));
          final activeId = await tester.runAsync(
            () => DatabaseService.getSetting('active_capture_id'),
          );
          expect(activeId, isNot('cap_front_0'));
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'Quick-Access Overlay native actions handle copy, ocr (with captures_fts), pin, edit, and save',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        const fakeResult = OcrResult(
          imageSize: Size(320, 180),
          lines: [
            OcrLine(
              text: 'Invoice #4092 Total',
              boundsPx: Rect.fromLTWH(10, 10, 180, 22),
              confidence: 0.99,
            ),
          ],
        );

        final now = DateTime.now();
        final app = await _bootMainScreen(
          tester,
          capturedErrors,
          ocrEngine: const _FakeOcrEngine(fakeResult),
          specs: [
            (
              id: 'cap_qa_init',
              title: 'Initial Card',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        );
        try {
          final copiedBytes = <Uint8List>[];
          ClipboardService.debugCopyImageBytesOverride = (bytes) async {
            copiedBytes.add(bytes);
            return true;
          };

          app.captureCalls.clear();
          app.channelHandlers['isMainWindowFrontmost'] = (_) async => false;
          app.channelHandlers['captureInteractive'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final targetPath = args['targetPath'] as String;
            await File(targetPath).parent.create(recursive: true);
            await File(
              targetPath,
            ).writeAsBytes(_encodeTestPng(width: 320, height: 180));
            return targetPath;
          };

          // 1. Trigger background capture to produce a Quick-Access card.
          await tester.tap(find.text('Snip'));
          String? cardId;
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              final call = app.captureCalls
                  .where((c) => c.method == 'showQuickAccessOverlay')
                  .firstOrNull;
              if (call != null) {
                cardId = (call.arguments as Map)['id'] as String;
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);
          expect(cardId, isNotNull);

          // 2. Native 'copy' action copies PNG bytes and shows 'Copied' feedback.
          app.captureCalls.clear();
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onQuickAccessAction',
              <String, dynamic>{'id': cardId!, 'action': 'copy'},
            );
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'showQuickAccessFeedback',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
            }
          });
          await _settle(tester, capturedErrors);
          expect(copiedBytes, hasLength(1));
          expect(copiedBytes.single, isNotEmpty);
          final copyFeedback = app.captureCalls.firstWhere(
            (c) => c.method == 'showQuickAccessFeedback',
          );
          expect(
            copyFeedback.arguments,
            equals(<String, dynamic>{'id': cardId, 'message': 'Copied'}),
          );

          // 3. Native 'ocr' action extracts text, indexes into captures_fts, copies text, and shows 'Text copied'.
          app.captureCalls.clear();
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onQuickAccessAction',
              <String, dynamic>{'id': cardId!, 'action': 'ocr'},
            );
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              await tester.pump(const Duration(milliseconds: 30));
              final hasFeedback = app.captureCalls.any(
                (c) => c.method == 'showQuickAccessFeedback',
              );
              final hits = await DatabaseService.searchCaptures(
                query: 'Invoice',
              );
              if (hasFeedback && hits.hits.isNotEmpty) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
            }
          });
          await _settle(tester, capturedErrors);

          final fts = await tester.runAsync(
            () => DatabaseService.searchCaptures(query: 'Invoice'),
          );
          expect(fts!.hits.map((h) => h.item.id), contains(cardId));
          final ocrFeedback = app.captureCalls.firstWhere(
            (c) => c.method == 'showQuickAccessFeedback',
          );
          expect(
            ocrFeedback.arguments,
            equals(<String, dynamic>{'id': cardId, 'message': 'Text copied'}),
          );
          final clipText = await tester.runAsync(
            () => Clipboard.getData(Clipboard.kTextPlain),
          );
          expect(clipText?.text, 'Invoice #4092 Total');

          // 4. Native 'pin' action calls pinImage and dismisses card.
          app.captureCalls.clear();
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onQuickAccessAction',
              <String, dynamic>{'id': cardId!, 'action': 'pin'},
            );
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'dismissQuickAccessOverlay',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
            }
          });
          await _settle(tester, capturedErrors);
          expect(
            app.captureCalls.where((c) => c.method == 'pinImage'),
            hasLength(1),
          );
          expect(
            app.captureCalls
                .firstWhere((c) => c.method == 'dismissQuickAccessOverlay')
                .arguments,
            equals(<String, dynamic>{'id': cardId}),
          );

          // 5. Native 'edit' action dismisses card, selects capture in editor, and restores main window.
          app.captureCalls.clear();
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onQuickAccessAction',
              <String, dynamic>{'id': cardId!, 'action': 'edit'},
            );
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) =>
                    c.method == 'setMainWindowVisible' &&
                    (c.arguments as Map)['visible'] == true,
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
            }
          });
          await _settle(
            tester,
            capturedErrors,
            allowStylePickerBootOverflow: true,
          );
          expect(
            app.captureCalls.where(
              (c) =>
                  c.method == 'dismissQuickAccessOverlay' &&
                  (c.arguments as Map)['id'] == cardId,
            ),
            hasLength(1),
          );
          expect(
            await tester.runAsync(
              () => DatabaseService.getSetting('active_capture_id'),
            ),
            cardId,
          );

          // 6. Native 'save' action dismisses card, restores main window, and opens SaveAsDialog.
          app.captureCalls.clear();
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onQuickAccessAction',
              <String, dynamic>{'id': cardId!, 'action': 'save'},
            );
            await Future<void>.delayed(const Duration(milliseconds: 120));
          });
          await _settle(tester, capturedErrors);

          expect(
            app.captureCalls.where(
              (c) =>
                  c.method == 'dismissQuickAccessOverlay' &&
                  (c.arguments as Map)['id'] == cardId,
            ),
            hasLength(1),
          );
          expect(
            app.captureCalls.where(
              (c) =>
                  c.method == 'setMainWindowVisible' &&
                  (c.arguments as Map)['visible'] == true,
            ),
            isNotEmpty,
          );
          expect(find.byType(SaveAsDialog), findsOneWidget);

          await tester.tap(
            find.descendant(
              of: find.byType(SaveAsDialog),
              matching: find.text('Cancel'),
            ),
          );
          await _settle(tester, capturedErrors);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets('deleting a capture dismisses its active quick-access card', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final capturedErrors = <String>[];
    await _withStrictFlutterErrors(capturedErrors, () async {
      final now = DateTime.now();
      final app = await _bootMainScreen(
        tester,
        capturedErrors,
        specs: [
          (
            id: 'cap_del_1',
            title: 'Keep Capture',
            createdAt: now.subtract(const Duration(minutes: 5)),
          ),
        ],
      );
      try {
        app.captureCalls.clear();
        app.channelHandlers['isMainWindowFrontmost'] = (_) async => false;
        app.channelHandlers['captureInteractive'] = (call) async {
          final args = call.arguments as Map<dynamic, dynamic>;
          final targetPath = args['targetPath'] as String;
          await File(targetPath).parent.create(recursive: true);
          await File(
            targetPath,
          ).writeAsBytes(_encodeTestPng(width: 240, height: 140));
          return targetPath;
        };

        await tester.tap(find.text('Snip'));
        String? cardId;
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (DateTime.now().isBefore(deadline)) {
            final call = app.captureCalls
                .where((c) => c.method == 'showQuickAccessOverlay')
                .firstOrNull;
            if (call != null) {
              cardId = (call.arguments as Map)['id'] as String;
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 40));
            await tester.pump();
          }
        });
        await _settle(tester, capturedErrors);
        expect(cardId, isNotNull);

        app.captureCalls.clear();
        await tester.tap(find.byTooltip('Delete Capture').first);
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (DateTime.now().isBefore(deadline)) {
            if (app.captureCalls.any(
                  (c) => c.method == 'dismissQuickAccessOverlay',
                ) &&
                await app.db.getCaptureById(cardId!) == null) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 40));
            await tester.pump();
          }
        });
        await _settle(tester, capturedErrors);

        expect(
          app.captureCalls
              .firstWhere((c) => c.method == 'dismissQuickAccessOverlay')
              .arguments,
          equals(<String, dynamic>{'id': cardId}),
        );
      } finally {
        await _cleanUp(tester, capturedErrors, app);
      }
    });
  });

  testWidgets(
    'Repeat Last Region replays saved coordinates via captureRect and falls back to captureInteractive when empty',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreen(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_repeat_base',
              title: 'Base Capture',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        );
        try {
          app.captureCalls.clear();
          app.channelHandlers['isMainWindowFrontmost'] = (_) async => true;
          app.channelHandlers['captureInteractive'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final targetPath = args['targetPath'] as String;
            await File(targetPath).parent.create(recursive: true);
            await File(
              targetPath,
            ).writeAsBytes(_encodeTestPng(width: 280, height: 160));
            return targetPath;
          };

          // Case A: No region saved -> toast + fallback to captureInteractive.
          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          await tester.tap(find.text('Repeat Last Region'));
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                    (c) => c.method == 'captureInteractive',
                  ) &&
                  (await app.db.getAllCaptures()).length >= 2) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
              await tester.pump();
            }
          });
          await _settle(
            tester,
            capturedErrors,
            allowStylePickerBootOverflow: true,
          );

          expect(
            find.text('No previous region saved. Drag to select an area.'),
            findsOneWidget,
          );
          expect(
            app.captureCalls.where((c) => c.method == 'captureInteractive'),
            hasLength(1),
          );
          expect(
            app.captureCalls.where((c) => c.method == 'captureRect'),
            isEmpty,
          );

          // Dismiss toast before next action.
          await tester.pump(const Duration(seconds: 4));
          await _settle(tester, capturedErrors);

          // Case B: Record region -> Repeat Last Region snaps via captureRect.
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onLastCaptureRegion',
              <String, dynamic>{
                'x': 100.0,
                'y': 150.0,
                'width': 500.0,
                'height': 300.0,
                'coordinateSpace': 'quartzPoints',
              },
            );
            await Future<void>.delayed(const Duration(milliseconds: 40));
          });
          await _settle(tester, capturedErrors);

          app.captureCalls.clear();
          app.channelHandlers['captureRect'] = (_) async =>
              _encodeTestPng(width: 500, height: 300);

          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(find.text('Repeat Last Region (500 x 300)'), findsOneWidget);
          await tester.tap(find.text('Repeat Last Region (500 x 300)'));

          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              await tester.pump(const Duration(milliseconds: 50));
              if (app.captureCalls.any((c) => c.method == 'captureRect') &&
                  (await app.db.getAllCaptures()).length >= 3) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
            }
          });
          await _settle(
            tester,
            capturedErrors,
            allowStylePickerBootOverflow: true,
          );

          final rectCall = app.captureCalls.firstWhere(
            (c) => c.method == 'captureRect',
          );
          expect(rectCall.arguments, <String, dynamic>{
            'x': 100.0,
            'y': 150.0,
            'width': 500.0,
            'height': 300.0,
            'logicalPoints': true,
          });
          expect(
            app.captureCalls.where((c) => c.method == 'captureInteractive'),
            isEmpty,
          );
          expect(
            app.captureCalls.where(
              (c) =>
                  c.method == 'setMainWindowVisible' &&
                  (c.arguments as Map)['visible'] == false,
            ),
            hasLength(1),
          );
          expect(
            app.captureCalls.where(
              (c) =>
                  c.method == 'setMainWindowVisible' &&
                  (c.arguments as Map)['visible'] == true,
            ),
            isNotEmpty,
          );
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'off-screen Repeat Last Region when frontmost restores main window and falls back to frontmost interactive capture without quick-access card',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreen(
          tester,
          capturedErrors,
          specs: [
            (
              id: 'cap_offscreen_base',
              title: 'Base Capture',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
          ],
        );
        try {
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onLastCaptureRegion',
              <String, dynamic>{
                'x': 9000.0,
                'y': 9000.0,
                'width': 400.0,
                'height': 250.0,
                'coordinateSpace': 'quartzPoints',
              },
            );
            await Future<void>.delayed(const Duration(milliseconds: 40));
          });
          await _settle(tester, capturedErrors);

          app.captureCalls.clear();
          var frontmostQueryCount = 0;
          app.channelHandlers['isMainWindowFrontmost'] = (_) async {
            frontmostQueryCount += 1;
            // Return true on the first check in _handleRepeatLastRegion, then false
            // to verify fallback interactive capture uses wasFrontmostOverride.
            return frontmostQueryCount == 1;
          };
          app.channelHandlers['captureRect'] = (_) async => null;
          app.channelHandlers['captureInteractive'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final targetPath = args['targetPath'] as String;
            await File(targetPath).parent.create(recursive: true);
            await File(
              targetPath,
            ).writeAsBytes(_encodeTestPng(width: 320, height: 200));
            return targetPath;
          };

          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          await tester.tap(find.text('Repeat Last Region (400 x 250)'));

          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 5));
            while (DateTime.now().isBefore(deadline)) {
              await tester.pump(const Duration(milliseconds: 50));
              if (app.captureCalls.any(
                    (c) => c.method == 'captureInteractive',
                  ) &&
                  (await app.db.getAllCaptures()).length >= 2) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
            }
          });
          await _settle(
            tester,
            capturedErrors,
            allowStylePickerBootOverflow: true,
          );

          expect(
            find.text(
              'Previous region is off-screen. Drag to select a new area.',
            ),
            findsOneWidget,
          );
          expect(frontmostQueryCount, equals(1));
          expect(
            app.captureCalls.where(
              (c) =>
                  c.method == 'setMainWindowVisible' &&
                  (c.arguments as Map)['visible'] == true,
            ),
            isNotEmpty,
          );
          final interactiveCall = app.captureCalls.firstWhere(
            (c) => c.method == 'captureInteractive',
          );
          expect(
            (interactiveCall.arguments as Map)['keepMainWindowHidden'],
            isFalse,
          );
          expect(
            app.captureCalls.where((c) => c.method == 'showQuickAccessOverlay'),
            isEmpty,
          );
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );
}
