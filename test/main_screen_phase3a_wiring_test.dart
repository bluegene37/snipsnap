// Gene - Dec, 26, 2026: End-to-end MainScreen Phase 3A wiring tests for Pro Video Studio.
import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 29, 2026: use path.join so Windows temp paths keep native separators
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/models/video_studio_config.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/clipboard_service.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/storage_service.dart';
import 'package:snipsnap/services/video_studio_storage.dart';
import 'package:snipsnap/views/components/backdrop_panel.dart';
import 'package:snipsnap/views/components/video_studio_panel.dart';
import 'package:snipsnap/views/main_screen.dart';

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

class _VideoSpec {
  final String id;
  final String title;
  final DateTime createdAt;
  final int durationMs;
  final CanvasFraming? framing;
  final VideoStudioConfig? studioConfig;

  const _VideoSpec({
    required this.id,
    required this.title,
    required this.createdAt,
    this.durationMs = 10000,
    this.framing,
    this.studioConfig,
  });
}

class _Harness {
  final Directory dir;
  final Directory capturesDir;
  final AppDatabase db;
  final List<CaptureItem> captures;
  final List<MethodCall> captureCalls;
  final Map<String, Future<dynamic> Function(MethodCall call)> channelHandlers;

  _Harness({
    required this.dir,
    required this.capturesDir,
    required this.db,
    required this.captures,
    required this.captureCalls,
    required this.channelHandlers,
  });
}

Future<_Harness> _bootMainScreenWithVideos(
  WidgetTester tester,
  List<String> capturedErrors, {
  List<_VideoSpec> specs = const <_VideoSpec>[],
  Map<String, Object> initialPrefs = const <String, Object>{},
  Map<String, Future<dynamic> Function(MethodCall call)>? initialHandlers,
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  CaptureService.debugIsMacOSOverride = true;
  CaptureService.debugIsWindowsOverride = false;
  // Gene - Dec, 29, 2026: keep Linux override off so mock channel handlers run on Ubuntu CI
  CaptureService.debugIsLinuxOverride = false;
  CaptureService.clearCallbacks();
  CaptureService.resetScreenCapturePromptForTesting();

  final dir = Directory.systemTemp.createTempSync('snipsnap_phase3a_wiring');
  final captureCalls = <MethodCall>[];
  final channelHandlers = <String, Future<dynamic> Function(MethodCall call)>{
    'screenCaptureAuthorized': (_) async => true,
    'hasMicrophonePermission': (_) async => true,
    'isMainWindowFrontmost': (_) async => true,
    'setMainWindowVisible': (_) async => true,
    'listAudioInputDevices': (_) async => <dynamic>[],
    'createVideoPlayer': (call) async {
      final args = call.arguments as Map<dynamic, dynamic>;
      final path = args['videoPath'] as String? ?? '';
      return <String, dynamic>{
        'textureId': path.hashCode & 0x7FFF,
        'durationMs': 10000,
        'width': 1280,
        'height': 720,
        'hasAudio': true,
      };
    },
    'disposeVideoPlayer': (_) async => null,
    'seekVideo': (_) async => null,
    'playVideo': (_) async => null,
    'pauseVideo': (_) async => null,
    'setVideoSpeed': (_) async => null,
    'setVideoMuted': (_) async => null,
    'setVideoVolume': (_) async => null,
    'extractVideoFrame': (_) async => null,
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
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (_) async => null,
  );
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

  final captures = <CaptureItem>[];
  for (final spec in specs) {
    // final path = '${capturesDir.path}/${spec.id}.mp4';
    final path = p.join(capturesDir.path, '${spec.id}.mp4');
    File(path).writeAsBytesSync(const <int>[0, 0, 0, 24, 102, 116, 121, 112]);
    if (spec.studioConfig != null) {
      await tester.runAsync(
        () => VideoStudioStorage.save(path, spec.studioConfig!),
      );
    }
    captures.add(
      CaptureItem(
        id: spec.id,
        filePath: path,
        title: spec.title,
        createdAt: spec.createdAt,
        width: 1280,
        height: 720,
        mediaType: CaptureMediaType.video,
        durationMs: spec.durationMs,
        hasAudio: true,
        framing: spec.framing,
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

    await tester.pumpWidget(const MainScreen());
    await Future<void>.delayed(const Duration(milliseconds: 900));
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await tester.pump();
  });
  await _settle(tester, capturedErrors, allowStylePickerBootOverflow: true);

  return _Harness(
    dir: dir,
    capturesDir: capturesDir,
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
    StorageService.debugSaveFileOverride = null;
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
    'keystroke toggle forwards to startScreenRecording and completion generates zoom sidecar',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final app = await _bootMainScreenWithVideos(tester, capturedErrors);
        try {
          app.channelHandlers['startScreenRecording'] = (_) async => true;

          // 1. Keystroke toggle defaults OFF in Capture Modes menu.
          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(
            find.text('Show Keystrokes (Shortcuts Only): OFF'),
            findsOneWidget,
          );
          await tester.tap(find.text('Show Keystrokes (Shortcuts Only): OFF'));
          await _settle(tester, capturedErrors);

          // Re-open menu to confirm ON state and start full screen recording.
          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(
            find.text('Show Keystrokes (Shortcuts Only): ON'),
            findsOneWidget,
          );
          await tester.tap(find.text('Record Full Screen'));
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 200));
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'startScreenRecording',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump(const Duration(milliseconds: 50));
            }
          });
          await _settle(tester, capturedErrors);

          final startCall = app.captureCalls.firstWhere(
            (c) => c.method == 'startScreenRecording',
          );
          final startArgs = Map<String, dynamic>.from(
            startCall.arguments as Map<dynamic, dynamic>,
          );
          expect(startArgs['recordKeystrokes'], isTrue);

          // 2. Native recording stops with clickEvents + keystrokeEvents.
          // final recordedPath = '${app.capturesDir.path}/rec_studio_done.mp4';
          final recordedPath = p.join(
            app.capturesDir.path,
            'rec_studio_done.mp4',
          );
          File(
            recordedPath,
          ).writeAsBytesSync(const <int>[0, 0, 0, 24, 102, 116, 121, 112]);

          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onRecordingStopped',
              <String, dynamic>{
                'filePath': recordedPath,
                'durationMs': 8000,
                'width': 1280,
                'height': 720,
                'hasAudio': false,
                'clickEvents': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'timestampMs': 1500,
                    'x': 0.25,
                    'y': 0.4,
                    'button': 'left',
                  },
                  <String, dynamic>{
                    'timestampMs': 5500,
                    'x': 0.75,
                    'y': 0.6,
                    'button': 'left',
                  },
                ],
                'keystrokeEvents': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'timestampMs': 2400,
                    'keys': <String>['Cmd', 'K'],
                    'displayLabel': 'Cmd+K',
                  },
                ],
              },
            );
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final f = File(
                VideoStudioStorage.sidecarPathForVideo(recordedPath),
              );
              if (await f.exists()) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          // Sidecar file exists with auto-generated zoom segments and keystrokes.
          final sidecar = await tester.runAsync(
            () => VideoStudioStorage.load(recordedPath),
          );
          expect(sidecar!.autoZoomEnabled, isTrue);
          expect(sidecar.keystrokeHudEnabled, isTrue);
          expect(sidecar.zoomSegments, hasLength(2));
          expect(sidecar.keystrokeEvents, hasLength(1));

          expect(find.byType(VideoStudioPanel), findsOneWidget);
          expect(find.text('Export Studio MP4'), findsOneWidget);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'VideoStudioPanel persists Backdrop framing to SQLite and Zoom/Keys edits to sidecar',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          specs: <_VideoSpec>[
            _VideoSpec(
              id: 'vid_panel_1',
              title: 'Panel Video',
              createdAt: now,
              durationMs: 10000,
              studioConfig: const VideoStudioConfig(
                autoZoomEnabled: false,
                keystrokeHudEnabled: false,
                keystrokeHudPosition: KeystrokeHudPosition.bottomCenter,
                keystrokeEvents: <VideoKeystrokeEvent>[
                  VideoKeystrokeEvent(
                    timestampMs: 2000,
                    keys: <String>['Cmd', 'S'],
                    displayLabel: 'Cmd+S',
                  ),
                ],
              ),
            ),
          ],
        );
        try {
          final videoPath = app.captures.single.filePath;
          expect(find.byType(VideoStudioPanel), findsOneWidget);
          expect(
            find.byKey(const Key('video-studio-tab-zoom')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('video-studio-tab-keys')),
            findsOneWidget,
          );

          // 1. Enable Backdrop in Backdrop tab and confirm framing_json persists to SQLite.
          await tester.tap(
            find
                .descendant(
                  of: find.byType(BackdropPanel),
                  matching: find.byType(Switch),
                )
                .first,
          );
          await tester.pump(const Duration(milliseconds: 500));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await _settle(tester, capturedErrors);

          final row = await tester.runAsync(
            () => app.db.getCaptureById('vid_panel_1'),
          );
          expect(row, isNotNull);
          expect(row!.framingJson, isNotNull);
          final parsedFraming = CanvasFraming.tryFromJsonString(
            row.framingJson,
          );
          expect(parsedFraming?.enabled, isTrue);

          // 2. Edit Zoom tab and confirm sidecar updates after 250ms debounce.
          await tester.tap(find.byKey(const Key('video-studio-tab-zoom')));
          await _settle(tester, capturedErrors);
          await tester.tap(find.byKey(const Key('video-studio-add-zoom')));
          await tester.pump(const Duration(milliseconds: 350));
          late VideoStudioConfig afterZoom;
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (DateTime.now().isBefore(deadline)) {
              afterZoom = await VideoStudioStorage.load(videoPath);
              if (afterZoom.autoZoomEnabled &&
                  afterZoom.zoomSegments.isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(afterZoom.autoZoomEnabled, isTrue);
          expect(afterZoom.zoomSegments, hasLength(1));

          // 3. Edit Keys tab and confirm sidecar updates.
          await tester.tap(find.byKey(const Key('video-studio-tab-keys')));
          await _settle(tester, capturedErrors);
          await tester.tap(find.byKey(const Key('video-studio-keys-toggle')));
          await _settle(tester, capturedErrors);
          await tester.tap(find.text('Right'));
          await tester.pump(const Duration(milliseconds: 350));
          late VideoStudioConfig afterKeys;
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (DateTime.now().isBefore(deadline)) {
              afterKeys = await VideoStudioStorage.load(videoPath);
              if (afterKeys.keystrokeHudEnabled &&
                  afterKeys.keystrokeHudPosition ==
                      KeystrokeHudPosition.bottomRight) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(afterKeys.keystrokeHudEnabled, isTrue);
          expect(
            afterKeys.keystrokeHudPosition,
            KeystrokeHudPosition.bottomRight,
          );

          // 4. Toggle studio drawer closed and re-open.
          await tester.tap(find.byKey(const Key('video-studio-drawer-toggle')));
          await _settle(tester, capturedErrors);
          expect(find.byType(VideoStudioPanel), findsNothing);

          await tester.tap(find.byKey(const Key('video-studio-drawer-toggle')));
          await _settle(tester, capturedErrors);
          expect(find.byType(VideoStudioPanel), findsOneWidget);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'trim and cut remap sidecar timestamps and Undo restores original sidecar',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        const initialStudio = VideoStudioConfig(
          autoZoomEnabled: true,
          keystrokeHudEnabled: true,
          zoomSegments: <VideoZoomSegment>[
            VideoZoomSegment(
              id: 'seg_mid',
              startMs: 3000,
              endMs: 6000,
              focusX: 0.4,
              focusY: 0.5,
              zoomScale: 1.8,
            ),
          ],
          keystrokeEvents: <VideoKeystrokeEvent>[
            VideoKeystrokeEvent(
              timestampMs: 1000,
              keys: <String>['Cmd', 'A'],
              displayLabel: 'Cmd+A',
            ),
            VideoKeystrokeEvent(
              timestampMs: 4500,
              keys: <String>['Cmd', 'B'],
              displayLabel: 'Cmd+B',
            ),
            VideoKeystrokeEvent(
              timestampMs: 8500,
              keys: <String>['Cmd', 'C'],
              displayLabel: 'Cmd+C',
            ),
          ],
        );

        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          specs: <_VideoSpec>[
            _VideoSpec(
              id: 'vid_trim_cut',
              title: 'Trim Cut Video',
              createdAt: now,
              durationMs: 10000,
              studioConfig: initialStudio,
            ),
          ],
        );
        try {
          final originalPath = app.captures.single.filePath;
          app.channelHandlers['trimVideo'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final target = args['targetPath'] as String;
            await File(target).parent.create(recursive: true);
            await File(
              target,
            ).writeAsBytes(const <int>[0, 0, 0, 24, 102, 116, 121, 112]);
            return target;
          };
          app.channelHandlers['cutVideo'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final target = args['targetPath'] as String;
            final cutStart = (args['cutStartMs'] as num).toInt();
            final cutEnd = (args['cutEndMs'] as num).toInt();
            await File(target).parent.create(recursive: true);
            await File(
              target,
            ).writeAsBytes(const <int>[0, 0, 0, 24, 102, 116, 121, 112]);
            return <String, dynamic>{
              'filePath': target,
              'durationMs': 10000 - (cutEnd - cutStart),
            };
          };

          // Open Trim controls and drag RangeSlider start/end inward (~20%..80%).
          await tester.tap(find.byKey(const ValueKey('video-toggle-trim-btn')));
          await _settle(tester, capturedErrors);

          final sliderRect = tester.getRect(find.byType(RangeSlider));
          await tester.dragFrom(
            Offset(sliderRect.left + 12, sliderRect.center.dy),
            Offset(sliderRect.width * 0.2, 0),
          );
          await _settle(tester, capturedErrors);
          await tester.dragFrom(
            Offset(sliderRect.right - 12, sliderRect.center.dy),
            Offset(-sliderRect.width * 0.2, 0),
          );
          await _settle(tester, capturedErrors);

          // Apply Trim in-place.
          await tester.tap(find.byKey(const ValueKey('video-apply-trim-btn')));
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_trim_cut');
              if (row != null && row.filePath != originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final trimCall = app.captureCalls.firstWhere(
            (c) => c.method == 'trimVideo',
          );
          final trimArgs = trimCall.arguments as Map<dynamic, dynamic>;
          final trimStart = (trimArgs['startMs'] as num).toInt();
          final trimEnd = (trimArgs['endMs'] as num).toInt();
          expect(trimStart, greaterThan(1000));
          expect(trimEnd, lessThan(8500));

          final trimmedRow = await tester.runAsync(
            () => app.db.getCaptureById('vid_trim_cut'),
          );
          final trimmedStudio = await tester.runAsync(
            () => VideoStudioStorage.load(trimmedRow!.filePath),
          );
          expect(trimmedStudio!.zoomSegments, hasLength(1));
          expect(trimmedStudio.zoomSegments.single.startMs, 3000 - trimStart);
          expect(trimmedStudio.zoomSegments.single.endMs, 6000 - trimStart);
          // 1000ms and 8500ms keystrokes were outside [trimStart, trimEnd].
          expect(trimmedStudio.keystrokeEvents, hasLength(1));
          expect(
            trimmedStudio.keystrokeEvents.single.timestampMs,
            4500 - trimStart,
          );
          expect(
            File(
              VideoStudioStorage.backupSidecarPathForVideo(originalPath),
            ).existsSync(),
            isTrue,
          );

          // Undo Edit restores original video path and original sidecar.
          await tester.tap(
            find.byKey(const ValueKey('video-restore-original-btn')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_trim_cut');
              if (row != null && row.filePath == originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final restoredStudio = await tester.runAsync(
            () => VideoStudioStorage.load(originalPath),
          );
          expect(restoredStudio, initialStudio);

          // Open Trim controls again, select middle ~20%..40% range, and Cut Selection.
          await tester.tap(find.byKey(const ValueKey('video-toggle-trim-btn')));
          await _settle(tester, capturedErrors);
          final sliderRect2 = tester.getRect(find.byType(RangeSlider));
          await tester.dragFrom(
            Offset(sliderRect2.left + 12, sliderRect2.center.dy),
            Offset(sliderRect2.width * 0.2, 0),
          );
          await _settle(tester, capturedErrors);
          await tester.dragFrom(
            Offset(sliderRect2.right - 12, sliderRect2.center.dy),
            Offset(-sliderRect2.width * 0.6, 0),
          );
          await _settle(tester, capturedErrors);

          await tester.tap(
            find.byKey(const ValueKey('video-cut-selection-btn')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_trim_cut');
              if (row != null && row.filePath != originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final cutCall = app.captureCalls.firstWhere(
            (c) => c.method == 'cutVideo',
          );
          final cutArgs = cutCall.arguments as Map<dynamic, dynamic>;
          final cutStart = (cutArgs['cutStartMs'] as num).toInt();
          final cutEnd = (cutArgs['cutEndMs'] as num).toInt();
          final cutDur = cutEnd - cutStart;

          final cutRow = await tester.runAsync(
            () => app.db.getCaptureById('vid_trim_cut'),
          );
          final cutStudio = await tester.runAsync(
            () => VideoStudioStorage.load(cutRow!.filePath),
          );
          expect(cutStudio!.keystrokeEvents.last.timestampMs, 8500 - cutDur);

          // Undo after Cut restores original sidecar again.
          await tester.tap(
            find.byKey(const ValueKey('video-restore-original-btn')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_trim_cut');
              if (row != null && row.filePath == originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final restoredAfterCut = await tester.runAsync(
            () => VideoStudioStorage.load(originalPath),
          );
          expect(restoredAfterCut, initialStudio);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets('deleting a video capture removes its sidecar file', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final capturedErrors = <String>[];
    await _withStrictFlutterErrors(capturedErrors, () async {
      final now = DateTime.now();
      final app = await _bootMainScreenWithVideos(
        tester,
        capturedErrors,
        specs: <_VideoSpec>[
          _VideoSpec(
            id: 'vid_del_1',
            title: 'Delete Video',
            createdAt: now,
            studioConfig: const VideoStudioConfig(
              autoZoomEnabled: true,
              zoomSegments: <VideoZoomSegment>[
                VideoZoomSegment(
                  id: 'z1',
                  startMs: 500,
                  endMs: 2500,
                  focusX: 0.5,
                  focusY: 0.5,
                ),
              ],
            ),
          ),
        ],
      );
      try {
        final videoPath = app.captures.single.filePath;
        final sidecarFile = File(
          VideoStudioStorage.sidecarPathForVideo(videoPath),
        );
        expect(sidecarFile.existsSync(), isTrue);

        await tester.tap(find.byTooltip('Delete Capture').first);
        await tester.pump();
        await tester.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (DateTime.now().isBefore(deadline)) {
            if (!File(videoPath).existsSync() && !sidecarFile.existsSync()) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 30));
            await tester.pump();
          }
        });
        await _settle(tester, capturedErrors);

        expect(File(videoPath).existsSync(), isFalse);
        expect(sidecarFile.existsSync(), isFalse);
      } finally {
        await _cleanUp(tester, capturedErrors, app);
      }
    });
  });

  testWidgets(
    'exporting Studio MP4 and GIF reports progress, supports cancel, and saves via StorageService',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          specs: <_VideoSpec>[
            _VideoSpec(
              id: 'vid_exp_1',
              title: 'Export Video',
              createdAt: now,
              durationMs: 10000,
              framing: CanvasFraming(enabled: true, padding: 24),
              studioConfig: const VideoStudioConfig(
                autoZoomEnabled: true,
                zoomSegments: <VideoZoomSegment>[
                  VideoZoomSegment(
                    id: 'z1',
                    startMs: 500,
                    endMs: 3000,
                    focusX: 0.5,
                    focusY: 0.5,
                  ),
                ],
              ),
            ),
          ],
        );
        try {
          final savedTargets = <String>[];
          StorageService.debugSaveFileOverride =
              ({required fileName, required bytes, dialogTitle}) async {
                // final out = '${app.dir.path}/$fileName';
                final out = p.join(app.dir.path, fileName);
                savedTargets.add(out);
                return Uri.file(out);
              };

          // 1. Studio MP4 export with live progress and completion.
          final mp4Completer = Completer<String?>();
          String? mp4RecipeTarget;
          app.channelHandlers['exportStudioVideo'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            mp4RecipeTarget = args['targetPath'] as String;
            await File(mp4RecipeTarget!).writeAsBytes(const <int>[1, 2, 3, 4]);
            return mp4Completer.future;
          };

          await tester.tap(
            find.byKey(const ValueKey('video-export-studio-mp4')),
          );
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'exportStudioVideo',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await tester.pump();

          await tester.runAsync(
            () => _dispatchNativeCaptureCall(
              'onStudioExportProgress',
              <String, dynamic>{'progress': 0.42},
            ),
          );
          await tester.pump();
          expect(find.text('Exporting 42%'), findsOneWidget);
          expect(
            find.byKey(const Key('video-studio-cancel-export')),
            findsOneWidget,
          );

          mp4Completer.complete(mp4RecipeTarget);
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (savedTargets.isNotEmpty &&
                  File(savedTargets.single).existsSync() &&
                  find.text('Export Studio MP4').evaluate().isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(savedTargets.single, endsWith('Export Video_studio.mp4'));
          expect(File(savedTargets.single).existsSync(), isTrue);
          expect(
            find.byKey(const Key('video-studio-export-progress-bar')),
            findsNothing,
          );

          // 2. Studio MP4 export cancelled mid-flight invokes cancelStudioExport.
          savedTargets.clear();
          app.captureCalls.clear();
          final cancelCompleter = Completer<String?>();
          app.channelHandlers['exportStudioVideo'] = (call) async {
            return cancelCompleter.future;
          };
          app.channelHandlers['cancelStudioExport'] = (_) async {
            if (!cancelCompleter.isCompleted) {
              cancelCompleter.complete(null);
            }
            return null;
          };

          await tester.tap(
            find.byKey(const ValueKey('video-export-studio-mp4')),
          );
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'exportStudioVideo',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await tester.pump();

          await tester.tap(find.byKey(const Key('video-studio-cancel-export')));
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                    (c) => c.method == 'cancelStudioExport',
                  ) &&
                  find
                      .byKey(const Key('video-studio-export-progress-bar'))
                      .evaluate()
                      .isEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(
            app.captureCalls.where((c) => c.method == 'cancelStudioExport'),
            hasLength(1),
          );
          expect(savedTargets, isEmpty);
          expect(
            find.byKey(const Key('video-studio-export-progress-bar')),
            findsNothing,
          );

          // 3. Studio GIF export invokes exportStudioGif and saves GIF.
          app.captureCalls.clear();
          app.channelHandlers['exportStudioGif'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final target = args['targetPath'] as String;
            await File(target).writeAsBytes(const <int>[71, 73, 70, 56]);
            return target;
          };

          await tester.tap(find.byKey(const ValueKey('video-toggle-gif-btn')));
          await _settle(tester, capturedErrors);
          final gifSaveBtn = find.byKey(
            const ValueKey('video-export-gif-save-btn'),
          );
          expect(gifSaveBtn, findsOneWidget);
          await tester.ensureVisible(gifSaveBtn);
          await tester.tap(gifSaveBtn);
          await tester.pump();
          expect(
            find.byKey(const Key('video-studio-export-progress-bar')),
            findsOneWidget,
          );
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (savedTargets.isNotEmpty &&
                  File(savedTargets.single).existsSync() &&
                  find.text('Save GIF As…').evaluate().isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(
            app.captureCalls.where((c) => c.method == 'exportStudioGif'),
            hasLength(1),
          );
          expect(savedTargets.single, endsWith('Export Video.gif'));
          expect(File(savedTargets.single).existsSync(), isTrue);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'disposing MainScreen within 250ms debounce window flushes pending studio sidecar to disk',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          specs: <_VideoSpec>[
            _VideoSpec(
              id: 'vid_dispose_flush',
              title: 'Dispose Flush Video',
              createdAt: now,
              studioConfig: const VideoStudioConfig(
                clickEvents: <VideoClickEvent>[
                  VideoClickEvent(timestampMs: 2000, x: 0.4, y: 0.5),
                ],
              ),
            ),
          ],
        );
        try {
          final videoPath = app.captures.single.filePath;
          await tester.tap(find.byKey(const Key('video-studio-tab-zoom')));
          await _settle(tester, capturedErrors);
          await tester.tap(find.byKey(const Key('video-studio-add-zoom')));
          await tester.pump();

          // Dispose immediately before the 250ms debounce timer fires.
          await tester.pumpWidget(const SizedBox());
          await tester.pump();

          late VideoStudioConfig flushed;
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (DateTime.now().isBefore(deadline)) {
              flushed = await VideoStudioStorage.load(videoPath);
              if (flushed.zoomSegments.isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);
          expect(flushed.zoomSegments, isNotEmpty);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );
}
