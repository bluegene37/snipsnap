// Gene - Dec, 26, 2026: End-to-end MainScreen Phase 3A-2 tests for Webcam PiP recording, Cam tab persistence, companion trim/cut/undo/delete sync, and Studio exports.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
// Gene - Dec, 29, 2026: use path.join so Windows paths match native separators
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/models/video_studio_config.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/clipboard_service.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/storage_service.dart';
import 'package:snipsnap/services/video_studio_storage.dart';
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
      reason:
          'Unexpected FlutterError during MainScreen webcam test:\n$details',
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
  final VideoStudioConfig? studioConfig;
  final List<int>? webcamBytes;

  const _VideoSpec({
    required this.id,
    required this.title,
    required this.createdAt,
    this.durationMs = 10000,
    this.studioConfig,
    this.webcamBytes,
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
  bool simulateWindows = false,
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  CaptureService.debugIsMacOSOverride = !simulateWindows;
  CaptureService.debugIsWindowsOverride = simulateWindows;
  // Gene - Dec, 29, 2026: disable Linux override so channel handlers run on Ubuntu CI
  CaptureService.debugIsLinuxOverride = false;
  CaptureService.clearCallbacks();
  CaptureService.resetScreenCapturePromptForTesting();

  final dir = Directory.systemTemp.createTempSync('snipsnap_phase3a2_webcam');
  final captureCalls = <MethodCall>[];
  var nextTextureId = 101;
  final channelHandlers = <String, Future<dynamic> Function(MethodCall call)>{
    'screenCaptureAuthorized': (_) async => true,
    'hasMicrophonePermission': (_) async => true,
    'cameraAuthorized': (_) async => true,
    'requestCameraAccess': (_) async => true,
    'isMainWindowFrontmost': (_) async => true,
    'setMainWindowVisible': (_) async => true,
    'listAudioInputDevices': (_) async => <dynamic>[],
    'listVideoInputDevices': (_) async => <dynamic>[],
    'createVideoPlayer': (call) async {
      final args = call.arguments as Map<dynamic, dynamic>;
      final path = args['videoPath'] as String? ?? '';
      final isCam = path.contains('.snipsnap.cam.');
      return <String, dynamic>{
        'textureId': nextTextureId++,
        'durationMs': 10000,
        'width': isCam ? 640 : 1280,
        'height': isCam ? 480 : 720,
        'hasAudio': !isCam,
      };
    },
    'disposeVideoPlayer': (_) async => null,
    'releaseVideoPlayersForPath': (_) async => null,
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
    if (spec.webcamBytes != null) {
      File(
        VideoStudioStorage.webcamPathForVideo(path),
      ).writeAsBytesSync(spec.webcamBytes!);
    }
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
    'Webcam PiP toggle checks camera access, handles denial, switches cameras, and forwards startScreenRecording options',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        const camAuthorized = false;
        var camRequestGranted = false;
        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          initialHandlers: <String, Future<dynamic> Function(MethodCall call)>{
            'cameraAuthorized': (_) async => camAuthorized,
            'requestCameraAccess': (_) async => camRequestGranted,
            'listVideoInputDevices': (_) async => <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'cam_builtin',
                'name': 'FaceTime HD Camera',
                'isDefault': true,
              },
              <String, dynamic>{
                'id': 'cam_usb',
                'name': 'Studio USB Cam',
                'isDefault': false,
              },
            ],
            'startScreenRecording': (_) async => true,
          },
        );
        try {
          // 1. Denied camera permission keeps Webcam PiP OFF and shows toast.
          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(find.text('Webcam PiP: OFF'), findsOneWidget);
          await tester.tap(find.text('Webcam PiP: OFF'));
          await _settle(tester, capturedErrors);

          expect(
            app.captureCalls.where((c) => c.method == 'cameraAuthorized'),
            hasLength(1),
          );
          expect(
            app.captureCalls.where((c) => c.method == 'requestCameraAccess'),
            hasLength(1),
          );
          expect(
            find.text('Camera access is required for Webcam PiP.'),
            findsOneWidget,
          );

          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(find.text('Webcam PiP: OFF'), findsOneWidget);

          // 2. Grant permission, toggle Webcam PiP ON, verify camera list and selection.
          camRequestGranted = true;
          await tester.tap(find.text('Webcam PiP: OFF'));
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (DateTime.now().isBefore(deadline)) {
              if (app.captureCalls.any(
                (c) => c.method == 'listVideoInputDevices',
              )) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 20));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          expect(find.text('Webcam PiP: ON'), findsOneWidget);
          expect(find.text('FaceTime HD Camera'), findsOneWidget);
          expect(find.text('Studio USB Cam'), findsOneWidget);

          // Switch to secondary USB camera.
          await tester.tap(find.text('Studio USB Cam'));
          await _settle(tester, capturedErrors);

          // Start Full Screen recording and verify webcam flags/paths.
          await tester.tap(find.byTooltip('Capture Modes'));
          await _settle(tester, capturedErrors);
          await tester.tap(find.text('Record Full Screen'));
          await tester.pumpAndSettle();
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
          final mainTarget = startArgs['targetPath'] as String;
          expect(startArgs['recordWebcam'], isTrue);
          expect(startArgs['webcamDeviceId'], 'cam_usb');
          expect(
            startArgs['webcamTargetPath'],
            VideoStudioStorage.webcamPathForVideo(mainTarget),
          );
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'stopping recording with webcamPath opens dual-texture player, enables Cam tab, and persists Cam edits',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final app = await _bootMainScreenWithVideos(tester, capturedErrors);
        try {
          // final recordedPath = '${app.capturesDir.path}/rec_cam_only.mp4';
          final recordedPath = p.join(app.capturesDir.path, 'rec_cam_only.mp4');
          final webcamPath = VideoStudioStorage.webcamPathForVideo(
            recordedPath,
          );
          File(
            recordedPath,
          ).writeAsBytesSync(const <int>[0, 0, 0, 24, 102, 116, 121, 112]);
          File(
            webcamPath,
          ).writeAsBytesSync(const <int>[0, 0, 0, 28, 102, 116, 121, 112]);

          // Zero click or keystroke events, only webcamPath.
          await tester.runAsync(() async {
            await _dispatchNativeCaptureCall(
              'onRecordingStopped',
              <String, dynamic>{
                'filePath': recordedPath,
                'durationMs': 6000,
                'width': 1280,
                'height': 720,
                'hasAudio': false,
                'webcamPath': webcamPath,
              },
            );
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final createdPaths = app.captureCalls
                  .where((c) => c.method == 'createVideoPlayer')
                  .map(
                    (c) =>
                        (c.arguments as Map<dynamic, dynamic>)['videoPath']
                            as String?,
                  )
                  .toList();
              if (createdPaths.contains(recordedPath) &&
                  createdPaths.contains(webcamPath) &&
                  File(
                    VideoStudioStorage.sidecarPathForVideo(recordedPath),
                  ).existsSync()) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          // Both main and companion webcam players created & rendered.
          final createdPaths = app.captureCalls
              .where((c) => c.method == 'createVideoPlayer')
              .map(
                (c) =>
                    (c.arguments as Map<dynamic, dynamic>)['videoPath']
                        as String?,
              )
              .toList();
          expect(createdPaths, containsAll(<String>[recordedPath, webcamPath]));
          expect(find.byType(Texture), findsNWidgets(2));
          expect(
            find.byKey(const ValueKey('video-studio-webcam-bubble')),
            findsOneWidget,
          );

          final initialSidecar = await tester.runAsync(
            () => VideoStudioStorage.load(recordedPath),
          );
          expect(initialSidecar!.webcam.enabled, isTrue);

          // Open Cam tab and modify shape, corner, and mirror.
          expect(find.byType(VideoStudioPanel), findsOneWidget);
          await tester.tap(find.byKey(const Key('video-studio-tab-cam')));
          await _settle(tester, capturedErrors);

          expect(
            find.byKey(const Key('video-studio-cam-toggle')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const Key('video-studio-cam-shape-roundedRect')),
          );
          await _settle(tester, capturedErrors);
          await tester.tap(
            find.byKey(const Key('video-studio-cam-corner-topLeft')),
          );
          await _settle(tester, capturedErrors);
          await tester.tap(find.byKey(const Key('video-studio-cam-mirror')));
          await tester.pump(const Duration(milliseconds: 350));

          late VideoStudioConfig updatedSidecar;
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 2));
            while (DateTime.now().isBefore(deadline)) {
              updatedSidecar = await VideoStudioStorage.load(recordedPath);
              if (updatedSidecar.webcam.shape == WebcamShape.roundedRect &&
                  updatedSidecar.webcam.corner == WebcamCorner.topLeft &&
                  !updatedSidecar.webcam.mirrored) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(updatedSidecar.webcam.enabled, isTrue);
          expect(updatedSidecar.webcam.shape, WebcamShape.roundedRect);
          expect(updatedSidecar.webcam.corner, WebcamCorner.topLeft);
          expect(updatedSidecar.webcam.mirrored, isFalse);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'trim and cut sync companion cam file, release players, Undo restores cam from .bak, and Delete cleans up',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        const origCamBytes = <int>[1, 2, 3, 4, 5, 6, 7, 8];
        const trimmedCamBytes = <int>[9, 9, 9, 9];
        const cutCamBytes = <int>[7, 7, 7, 7];

        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          simulateWindows: true,
          specs: <_VideoSpec>[
            _VideoSpec(
              id: 'vid_cam_sync',
              title: 'Cam Sync Video',
              createdAt: now,
              durationMs: 10000,
              webcamBytes: origCamBytes,
              studioConfig: VideoStudioConfig(
                webcam: WebcamPipConfig.defaults.copyWith(enabled: true),
              ),
            ),
          ],
        );
        try {
          final originalPath = app.captures.single.filePath;
          final originalCamPath = VideoStudioStorage.webcamPathForVideo(
            originalPath,
          );
          final originalCamBackupPath =
              VideoStudioStorage.webcamBackupPathForVideo(originalPath);

          app.channelHandlers['trimVideo'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final videoPath = args['videoPath'] as String;
            final target = args['targetPath'] as String;
            await File(target).parent.create(recursive: true);
            await File(target).writeAsBytes(
              videoPath.contains('.snipsnap.cam.')
                  ? trimmedCamBytes
                  : const <int>[0, 0, 0, 24, 102, 116, 121, 112],
            );
            return target;
          };
          app.channelHandlers['cutVideo'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            final videoPath = args['videoPath'] as String;
            final target = args['targetPath'] as String;
            final cutStart = (args['cutStartMs'] as num).toInt();
            final cutEnd = (args['cutEndMs'] as num).toInt();
            await File(target).parent.create(recursive: true);
            await File(target).writeAsBytes(
              videoPath.contains('.snipsnap.cam.')
                  ? cutCamBytes
                  : const <int>[0, 0, 0, 24, 102, 116, 121, 112],
            );
            return <String, dynamic>{
              'filePath': target,
              'durationMs': 10000 - (cutEnd - cutStart),
            };
          };

          // 1. Trim in-place.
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

          app.captureCalls.clear();
          await tester.tap(find.byKey(const ValueKey('video-apply-trim-btn')));
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_cam_sync');
              if (row != null && row.filePath != originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final trimmedRow = await tester.runAsync(
            () => app.db.getCaptureById('vid_cam_sync'),
          );
          final trimmedCamPath = VideoStudioStorage.webcamPathForVideo(
            trimmedRow!.filePath,
          );
          expect(File(originalCamBackupPath).existsSync(), isTrue);
          expect(File(originalCamBackupPath).readAsBytesSync(), origCamBytes);
          expect(File(originalCamPath).readAsBytesSync(), trimmedCamBytes);
          expect(File(trimmedCamPath).readAsBytesSync(), trimmedCamBytes);
          expect(File('$originalCamPath.tmp.mp4').existsSync(), isFalse);

          final trimReleases = app.captureCalls
              .where((c) => c.method == 'releaseVideoPlayersForPath')
              .map((c) => (c.arguments as Map<dynamic, dynamic>)['filePath'])
              .toList();
          expect(
            trimReleases,
            containsAll(<String>[originalPath, originalCamPath]),
          );

          // Player reloaded companion webcam texture on the trimmed path.
          expect(
            app.captureCalls
                .where((c) => c.method == 'createVideoPlayer')
                .map(
                  (c) => (c.arguments as Map<dynamic, dynamic>)['videoPath'],
                ),
            contains(trimmedCamPath),
          );

          // 2. Undo restores original video and original cam file from .bak.
          app.captureCalls.clear();
          await tester.tap(
            find.byKey(const ValueKey('video-restore-original-btn')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_cam_sync');
              if (row != null && row.filePath == originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final undoReleases = app.captureCalls
              .where((c) => c.method == 'releaseVideoPlayersForPath')
              .map((c) => (c.arguments as Map<dynamic, dynamic>)['filePath'])
              .toList();
          expect(
            undoReleases,
            containsAll(<String>[originalPath, originalCamPath]),
          );
          expect(File(originalCamPath).readAsBytesSync(), origCamBytes);
          expect(File(originalCamBackupPath).existsSync(), isFalse);

          // 3. Cut selection syncs companion cam file and Undo restores again.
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

          app.captureCalls.clear();
          await tester.tap(
            find.byKey(const ValueKey('video-cut-selection-btn')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_cam_sync');
              if (row != null && row.filePath != originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final cutRow = await tester.runAsync(
            () => app.db.getCaptureById('vid_cam_sync'),
          );
          final cutCamPath = VideoStudioStorage.webcamPathForVideo(
            cutRow!.filePath,
          );
          expect(File(originalCamPath).readAsBytesSync(), cutCamBytes);
          expect(File(cutCamPath).readAsBytesSync(), cutCamBytes);
          expect(File('$originalCamPath.tmp.mp4').existsSync(), isFalse);

          // Undo after Cut.
          await tester.tap(
            find.byKey(const ValueKey('video-restore-original-btn')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              final row = await app.db.getCaptureById('vid_cam_sync');
              if (row != null && row.filePath == originalPath) break;
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);
          expect(File(originalCamPath).readAsBytesSync(), origCamBytes);

          // 4. Delete removes main video, companion .snipsnap.cam.mp4, and .snipsnap.studio.json.
          // Let the undo toast dismiss so the bottom gallery Delete button is uncovered.
          await tester.pump(const Duration(seconds: 5));
          await _settle(tester, capturedErrors);
          app.captureCalls.clear();
          final sidecarFile = File(
            VideoStudioStorage.sidecarPathForVideo(originalPath),
          );
          expect(sidecarFile.existsSync(), isTrue);
          expect(File(originalCamPath).existsSync(), isTrue);

          await tester.tap(find.byTooltip('Delete Capture').first);
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (!File(originalPath).existsSync() &&
                  !File(originalCamPath).existsSync() &&
                  !sidecarFile.existsSync()) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          final deleteReleases = app.captureCalls
              .where((c) => c.method == 'releaseVideoPlayersForPath')
              .map((c) => (c.arguments as Map<dynamic, dynamic>)['filePath'])
              .toList();
          expect(
            deleteReleases,
            containsAll(<String>[originalPath, originalCamPath]),
          );
          expect(File(originalPath).existsSync(), isFalse);
          expect(File(originalCamPath).existsSync(), isFalse);
          expect(sidecarFile.existsSync(), isFalse);
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );

  testWidgets(
    'exporting Studio MP4 and GIF forwards webcamPath and webcamConfig in native recipe',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      await _withStrictFlutterErrors(capturedErrors, () async {
        final now = DateTime.now();
        const camConfig = WebcamPipConfig(
          enabled: true,
          shape: WebcamShape.roundedRect,
          corner: WebcamCorner.topRight,
          sizeRatio: 0.22,
          mirrored: false,
          showBorder: true,
          shrinkDuringZoom: false,
        );
        final app = await _bootMainScreenWithVideos(
          tester,
          capturedErrors,
          specs: <_VideoSpec>[
            _VideoSpec(
              id: 'vid_cam_export',
              title: 'Cam Export Video',
              createdAt: now,
              durationMs: 10000,
              webcamBytes: const <int>[1, 2, 3, 4],
              studioConfig: const VideoStudioConfig(webcam: camConfig),
            ),
          ],
        );
        try {
          final videoPath = app.captures.single.filePath;
          final webcamPath = VideoStudioStorage.webcamPathForVideo(videoPath);

          final savedTargets = <String>[];
          StorageService.debugSaveFileOverride =
              ({required fileName, required bytes, dialogTitle}) async {
                // final out = '${app.dir.path}/$fileName';
                final out = p.join(app.dir.path, fileName);
                savedTargets.add(out);
                return Uri.file(out);
              };

          Map<dynamic, dynamic>? mp4Recipe;
          app.channelHandlers['exportStudioVideo'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            mp4Recipe = args;
            final target = args['targetPath'] as String;
            await File(target).writeAsBytes(const <int>[1, 2, 3, 4]);
            return target;
          };

          Map<dynamic, dynamic>? gifRecipe;
          app.channelHandlers['exportStudioGif'] = (call) async {
            final args = call.arguments as Map<dynamic, dynamic>;
            gifRecipe = args;
            final target = args['targetPath'] as String;
            await File(target).writeAsBytes(const <int>[71, 73, 70, 56]);
            return target;
          };

          // 1. Export Studio MP4.
          await tester.tap(
            find.byKey(const ValueKey('video-export-studio-mp4')),
          );
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (savedTargets.isNotEmpty &&
                  find.text('Export Studio MP4').evaluate().isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(mp4Recipe, isNotNull);
          expect(mp4Recipe!['webcamPath'], webcamPath);
          final mp4CamCfg = Map<String, dynamic>.from(
            mp4Recipe!['webcamConfig'] as Map<dynamic, dynamic>,
          );
          expect(mp4CamCfg['enabled'], isTrue);
          expect(mp4CamCfg['shape'], 'roundedRect');
          expect(mp4CamCfg['corner'], 'topRight');
          expect(mp4CamCfg['mirrored'], isFalse);

          // 2. Export Studio GIF.
          savedTargets.clear();
          await tester.tap(find.byKey(const ValueKey('video-toggle-gif-btn')));
          await _settle(tester, capturedErrors);
          final gifSaveBtn = find.byKey(
            const ValueKey('video-export-gif-save-btn'),
          );
          await tester.ensureVisible(gifSaveBtn);
          await tester.tap(gifSaveBtn);
          await tester.pump();
          await tester.runAsync(() async {
            final deadline = DateTime.now().add(const Duration(seconds: 3));
            while (DateTime.now().isBefore(deadline)) {
              if (savedTargets.isNotEmpty &&
                  find.text('Save GIF As…').evaluate().isNotEmpty) {
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
              await tester.pump();
            }
          });
          await _settle(tester, capturedErrors);

          expect(gifRecipe, isNotNull);
          expect(gifRecipe!['webcamPath'], webcamPath);
          final gifCamCfg = Map<String, dynamic>.from(
            gifRecipe!['webcamConfig'] as Map<dynamic, dynamic>,
          );
          expect(gifCamCfg['enabled'], isTrue);
          expect(gifCamCfg['shape'], 'roundedRect');
          expect(gifCamCfg['corner'], 'topRight');
        } finally {
          await _cleanUp(tester, capturedErrors, app);
        }
      });
    },
  );
}
