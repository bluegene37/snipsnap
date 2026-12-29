// Gene - Nov, 24, 2026: Tests covering Windows hotkey registration, reserved chord checks, storage dir cache, desktop known folder resolution, save-dialog cancel behavior, and recording restart/cancel restoreWindow flags.
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/app_shortcut.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/screen_recording_controller.dart';
import 'package:snipsnap/services/shortcut_service.dart';
import 'package:snipsnap/services/storage_service.dart';

class _TrackingCaptureService extends CaptureService {
  final List<bool> cancelRestoreFlags = <bool>[];
  bool startResult = true;

  @override
  Future<String> generateNewMediaPath({
    String prefix = 'snip',
    String extension = 'png',
  }) async {
    return '/tmp/${prefix}_win_test.$extension';
  }

  @override
  Future<String> generateNewThumbnailPath({String prefix = 'rec_thumb'}) async {
    return '/tmp/.thumbnails/${prefix}_win_test.png';
  }

  // Gene - Dec, 26, 2026: match CaptureService.startScreenRecording recordKeystrokes parameter
  // Old implementation:
  // @override
  // Future<bool> startScreenRecording({
  //   required String targetPath,
  //   required String thumbnailPath,
  //   required bool fullScreen,
  //   Rect? region,
  //   int fps = 60,
  //   bool recordAudio = false,
  //   String? microphoneDeviceId,
  //   bool recordSystemAudio = true,
  //   bool recordCursor = true,
  //   bool highlightClicks = true,
  //   int countdownSeconds = 0,
  // }) async {
  //   return startResult;
  // }
  // Gene - Dec, 26, 2026: match CaptureService.startScreenRecording webcam parameters
  // @override
  // Future<bool> startScreenRecording({
  //   required String targetPath,
  //   required String thumbnailPath,
  //   required bool fullScreen,
  //   Rect? region,
  //   int fps = 60,
  //   bool recordAudio = false,
  //   String? microphoneDeviceId,
  //   bool recordSystemAudio = true,
  //   bool recordCursor = true,
  //   bool highlightClicks = true,
  //   int countdownSeconds = 0,
  //   bool recordKeystrokes = false,
  // }) async {
  //   return startResult;
  // }
  @override
  Future<bool> startScreenRecording({
    required String targetPath,
    required String thumbnailPath,
    required bool fullScreen,
    Rect? region,
    int fps = 60,
    bool recordAudio = false,
    String? microphoneDeviceId,
    bool recordSystemAudio = true,
    bool recordCursor = true,
    bool highlightClicks = true,
    int countdownSeconds = 0,
    bool recordKeystrokes = false,
    bool recordWebcam = false,
    String? webcamDeviceId,
    String? webcamTargetPath,
    bool webcamMirrored = true,
  }) async {
    return startResult;
  }

  @override
  Future<void> cancelScreenRecording({bool restoreWindow = true}) async {
    cancelRestoreFlags.add(restoreWindow);
  }
}

CustomShortcut _winShortcut(
  LogicalKeyboardKey key, {
  bool meta = false,
  bool ctrl = false,
  bool shift = false,
  bool alt = false,
  AppShortcutAction action = AppShortcutAction.interactiveSnip,
}) {
  return CustomShortcut(
    action: action,
    keyId: key.keyId,
    keyLabel: key.keyLabel,
    meta: meta,
    ctrl: ctrl,
    shift: shift,
    alt: alt,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const captureChannel = MethodChannel('snipsnap/capture');
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;
  late List<MethodCall> captureCalls;

  setUp(() async {
    captureCalls = <MethodCall>[];
    tempDir = await Directory.systemTemp.createTemp('snipsnap_win_enh_test');
  });

  tearDown(() async {
    ShortcutService.debugIsWindowsOverride = null;
    ShortcutService.debugIsMacOSOverride = null;
    CaptureService.debugIsWindowsOverride = null;
    // Gene - Dec, 20, 2026: reset macOS platform override between tests
    CaptureService.debugIsMacOSOverride = null;
    // Gene - Dec, 29, 2026: reset Linux platform override between tests
    CaptureService.debugIsLinuxOverride = null;
    CaptureService.resetNativeCallbacksForTesting();
    StorageService.debugSaveFileOverride = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(captureChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);

    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('ShortcutService Windows helpers & native hotkeys', () {
    test('isReservedBySystem blocks Windows OS-reserved chords only', () {
      ShortcutService.debugIsWindowsOverride = true;
      ShortcutService.debugIsMacOSOverride = false;

      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.keyS, meta: true, shift: true),
        ),
        isTrue,
      );
      for (final key in [
        LogicalKeyboardKey.keyL,
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.keyE,
        LogicalKeyboardKey.keyR,
        LogicalKeyboardKey.keyV,
        LogicalKeyboardKey.keyG,
        LogicalKeyboardKey.tab,
      ]) {
        expect(
          ShortcutService.isReservedBySystem(_winShortcut(key, meta: true)),
          isTrue,
          reason: 'Win+${key.keyLabel} is reserved by Windows',
        );
      }
      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.f4, alt: true),
        ),
        isTrue,
      );
      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.delete, ctrl: true, alt: true),
        ),
        isTrue,
      );
      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.escape, ctrl: true, shift: true),
        ),
        isTrue,
      );

      // Safe user chords must be allowed.
      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.keyX, ctrl: true, shift: true),
        ),
        isFalse,
      );
      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.digit2, ctrl: true, shift: true),
        ),
        isFalse,
      );
      expect(
        ShortcutService.isReservedBySystem(
          _winShortcut(LogicalKeyboardKey.keyS, ctrl: true, alt: true),
        ),
        isFalse,
      );
    });

    test(
      'logicalKeyToWindowsVk & modifiersToWindowsMask translate accurately',
      () {
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.keyA),
          0x41,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.keyX),
          0x58,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.digit0),
          0x30,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.digit9),
          0x39,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.f1),
          0x70,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.f12),
          0x7B,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.printScreen),
          0x2C,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.space),
          0x20,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.escape),
          0x1B,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.delete),
          0x2E,
        );
        expect(
          ShortcutService.logicalKeyToWindowsVk(LogicalKeyboardKey.numpad5),
          0x65,
        );

        expect(
          ShortcutService.modifiersToWindowsMask(
            _winShortcut(LogicalKeyboardKey.keyA, alt: true),
          ),
          0x0001,
        );
        expect(
          ShortcutService.modifiersToWindowsMask(
            _winShortcut(LogicalKeyboardKey.keyA, ctrl: true),
          ),
          0x0002,
        );
        expect(
          ShortcutService.modifiersToWindowsMask(
            _winShortcut(LogicalKeyboardKey.keyA, shift: true),
          ),
          0x0004,
        );
        expect(
          ShortcutService.modifiersToWindowsMask(
            _winShortcut(LogicalKeyboardKey.keyA, meta: true),
          ),
          0x0008,
        );
        expect(
          ShortcutService.modifiersToWindowsMask(
            _winShortcut(LogicalKeyboardKey.keyA, ctrl: true, shift: true),
          ),
          0x0006,
        );
      },
    );

    test(
      'registerGlobalHotKeys on Windows uses native snipsnap/capture and handles callbacks',
      () async {
        ShortcutService.debugIsWindowsOverride = true;
        ShortcutService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = true;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (MethodCall call) async {
              captureCalls.add(call);
              if (call.method == 'registerWindowsHotKeys') {
                return <String>['fullScreenSnip'];
              }
              return true;
            });

        final triggered = <AppShortcutAction>[];
        final failed = await ShortcutService.registerGlobalHotKeys(
          shortcuts: ShortcutService.getDefaultShortcuts(),
          onHotKeyTriggered: triggered.add,
        );

        expect(failed, {AppShortcutAction.fullScreenSnip});
        expect(captureCalls.length, 1);
        expect(captureCalls.first.method, 'registerWindowsHotKeys');
        final entries =
            (captureCalls.first.arguments as Map<dynamic, dynamic>)['entries']
                as List<dynamic>;
        // Gene - Dec, 26, 2026: bump expected Windows global hotkey count to 7 for repeatLastRegion
        // expect(entries.length, 6);
        expect(entries.length, 7);

        final encoded = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onGlobalHotKey', {'action': 'interactiveSnip'}),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage('snipsnap/capture', encoded, (_) {});
        expect(triggered, [AppShortcutAction.interactiveSnip]);

        await ShortcutService.unregisterGlobalHotKeys();
        expect(
          captureCalls.any((c) => c.method == 'unregisterWindowsHotKeys'),
          isTrue,
        );
      },
    );
  });

  group('CaptureService Windows methods & storage cache', () {
    test(
      'getStorageDirectory returns cached dir without repeated disk checks',
      () async {
        var pathProviderCalls = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, (
              MethodCall call,
            ) async {
              pathProviderCalls++;
              return tempDir.path;
            });

        final service = CaptureService();
        final first = await service.getStorageDirectory();
        expect(pathProviderCalls, 1);
        expect(first.existsSync(), isTrue);

        await first.delete(recursive: true);
        expect(first.existsSync(), isFalse);

        // Cached Directory returns directly with zero extra path_provider calls.
        final second = await service.getStorageDirectory();
        expect(second.path, first.path);
        expect(pathProviderCalls, 1);

        service.invalidateStorageDirCache();
        final third = await service.getStorageDirectory();
        expect(pathProviderCalls, 2);
        expect(third.existsSync(), isTrue);
      },
    );

    test('Windows helper methods invoke expected channel calls', () async {
      CaptureService.debugIsWindowsOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(captureChannel, (MethodCall call) async {
            captureCalls.add(call);
            if (call.method == 'getKnownDesktopPath') {
              return r'C:\Users\Demo\OneDrive\Desktop';
            }
            return true;
          });

      final service = CaptureService();
      await service.cancelScreenRecording(restoreWindow: false);
      await service.releaseVideoPlayersForPath(r'C:\Videos\clip.mp4');
      await service.setWindowTheme(darkMode: true);
      final desktop = await service.getKnownDesktopPath();
      await service.setCloseToTray(false);

      expect(desktop, r'C:\Users\Demo\OneDrive\Desktop');
      expect(captureCalls[0].method, 'cancelScreenRecording');
      expect(captureCalls[0].arguments, {'restoreWindow': false});
      expect(captureCalls[1].method, 'releaseVideoPlayersForPath');
      expect(captureCalls[1].arguments, {'filePath': r'C:\Videos\clip.mp4'});
      expect(captureCalls[2].method, 'setWindowTheme');
      expect(captureCalls[2].arguments, {'darkMode': true});
      expect(captureCalls[3].method, 'getKnownDesktopPath');
      expect(captureCalls[4].method, 'setCloseToTray');
      expect(captureCalls[4].arguments, {'enabled': false});
    });

    // Gene - Dec, 20, 2026: verify macOS forwards setCloseToTray and receives menu bar actions through ShortcutService
    test('setCloseToTray invokes native channel on macOS', () async {
      CaptureService.debugIsWindowsOverride = false;
      CaptureService.debugIsMacOSOverride = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(captureChannel, (MethodCall call) async {
            captureCalls.add(call);
            return true;
          });

      await CaptureService().setCloseToTray(false);

      expect(captureCalls, hasLength(1));
      expect(captureCalls.single.method, 'setCloseToTray');
      expect(captureCalls.single.arguments, {'enabled': false});
    });

    test(
      'ShortcutService wires and clears onGlobalHotKey callback on macOS',
      () async {
        ShortcutService.debugIsWindowsOverride = false;
        ShortcutService.debugIsMacOSOverride = true;

        final triggered = <AppShortcutAction>[];
        await ShortcutService.registerGlobalHotKeys(
          shortcuts: ShortcutService.getDefaultShortcuts(),
          onHotKeyTriggered: triggered.add,
        );

        const codec = StandardMethodCodec();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'snipsnap/capture',
              codec.encodeMethodCall(
                const MethodCall('onGlobalHotKey', {'action': 'scrollingSnip'}),
              ),
              (_) {},
            );
        expect(triggered, [AppShortcutAction.scrollingSnip]);

        await ShortcutService.unregisterGlobalHotKeys();
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'snipsnap/capture',
              codec.encodeMethodCall(
                const MethodCall('onGlobalHotKey', {'action': 'recordArea'}),
              ),
              (_) {},
            );
        expect(triggered, [AppShortcutAction.scrollingSnip]);
      },
    );
  });

  group('ScreenRecordingController restart vs cancel restoreWindow', () {
    test(
      'restartRecording passes restoreWindow=false while cancelRecording passes true',
      () async {
        final fakeService = _TrackingCaptureService();
        final controller = ScreenRecordingController(
          captureService: fakeService,
        );
        addTearDown(controller.dispose);

        expect(
          await controller.startAreaRecording(
            const Rect.fromLTWH(0, 0, 200, 120),
          ),
          isTrue,
        );
        expect(await controller.restartRecording(countdownSeconds: 0), isTrue);
        await controller.cancelRecording();

        expect(fakeService.cancelRestoreFlags, [false, true]);
      },
    );
  });

  group('StorageService Save As cancel & Windows Desktop preset', () {
    test(
      'exportImageDialogWithFormat returns null on user cancel without falling back',
      () async {
        StorageService.debugSaveFileOverride =
            ({
              required String fileName,
              required Uint8List bytes,
              String? dialogTitle,
            }) async => null;

        final saved = await StorageService.exportImageDialogWithFormat(
          bytes: [1, 2, 3, 4],
          fileName: 'cancelled_export',
          isJpg: false,
        );
        expect(saved, isNull);
      },
    );

    test(
      'desktop preset uses Windows Known Folder Desktop path when present',
      () async {
        CaptureService.debugIsWindowsOverride = true;
        final fakeDesktop = Directory(p.join(tempDir.path, 'OneDriveDesktop'));
        await fakeDesktop.create(recursive: true);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (MethodCall call) async {
              if (call.method == 'getKnownDesktopPath') {
                return fakeDesktop.path;
              }
              return null;
            });

        final saved = await StorageService.exportImageDialogWithFormat(
          bytes: [137, 80, 78, 71],
          fileName: 'desktop_snap',
          isJpg: false,
          customFolderPath: 'desktop',
        );

        expect(saved, isNotNull);
        expect(p.dirname(saved!), fakeDesktop.path);
        expect(File(saved).existsSync(), isTrue);
      },
    );

    // Gene - Dec, 02, 2026: Regression test for case-insensitive capture extension adoption (.PNG / .JPG).
    test(
      'adoptOrphanedFilesInDirectory adopts uppercase .PNG and .JPG files',
      () async {
        // Gene - Dec, 2, 2026: use an in-memory DB so SQLite doesn't lock a file inside tempDir on Windows tearDown
        final testDb = AppDatabase(NativeDatabase.memory());
        DatabaseService.db = testDb;
        addTearDown(() async {
          await testDb.close();
        });

        final docsRoot = Directory(p.join(tempDir.path, 'docs'));
        final snapDir = Directory(
          p.join(docsRoot.path, 'SnipSnap', 'Captures'),
        );
        await snapDir.create(recursive: true);

        final upperPng = File(p.join(snapDir.path, 'SHOT_01.PNG'));
        final upperJpg = File(p.join(snapDir.path, 'SHOT_02.JPG'));
        await upperPng.writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10]);
        await upperJpg.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, (
              MethodCall call,
            ) async {
              if (call.method == 'getApplicationDocumentsDirectory') {
                return docsRoot.path;
              }
              return null;
            });

        final adopted = await StorageService.adoptOrphanedFilesInDirectory(
          knownPaths: <String>{},
          knownThumbnails: <String>{},
        );
        final paths = adopted.map((e) => e.filePath).toSet();
        expect(paths, contains(upperPng.path));
        expect(paths, contains(upperJpg.path));
      },
    );
  });

  // Gene - Dec, 02, 2026: Regression test ensuring separate CaptureService instances share the native MethodChannel callback registry without clobbering each other (Windows hotkeys + recording HUD + scrolling + video player).
  group('CaptureService shared MethodChannel callback registry', () {
    test(
      'registering global hotkeys on a second CaptureService does not clobber recording, scrolling, or video callbacks',
      () async {
        final mainScreenService = CaptureService();
        final shortcutServiceInstance = CaptureService();

        final events = <String>[];
        mainScreenService.setRecordingCallbacks(
          onStopped: (payload) =>
              events.add('recStopped:${payload['filePath']}'),
          onCancelled: () => events.add('recCancelled'),
        );
        mainScreenService.setScrollingCallbacks(
          onCompleted: (payload) =>
              events.add('scrollCompleted:${payload['filePath']}'),
        );
        mainScreenService.registerVideoPlayerListener(
          7,
          VideoPlayerListener(
            onProgress: (pos, playing) => events.add('video:$pos:$playing'),
          ),
        );

        // Mirrors ShortcutService.registerGlobalHotKeys creating a new CaptureService().
        shortcutServiceInstance.setGlobalHotKeyCallback(
          (action) => events.add('hotkey:$action'),
        );

        const codec = StandardMethodCodec();
        Future<void> simulateNative(String method, [dynamic args]) async {
          final encoded = codec.encodeMethodCall(MethodCall(method, args));
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(captureChannel.name, encoded, (_) {});
        }

        await simulateNative('onRecordingStopped', {'filePath': '/tmp/a.mp4'});
        await simulateNative('onRecordingCancelled');
        await simulateNative('onGlobalHotKey', {'action': 'interactiveSnip'});
        await simulateNative('onScrollingCompleted', {
          'filePath': '/tmp/s.png',
        });
        await simulateNative('onVideoPlayerProgress', {
          'textureId': 7,
          'positionMs': 250,
          'isPlaying': true,
        });

        expect(events, [
          'recStopped:/tmp/a.mp4',
          'recCancelled',
          'hotkey:interactiveSnip',
          'scrollCompleted:/tmp/s.png',
          'video:250:true',
        ]);

        // Clearing hotkey from a third instance clears only the hotkey callback.
        CaptureService().setGlobalHotKeyCallback(null);
        events.clear();
        await simulateNative('onGlobalHotKey', {'action': 'fullScreen'});
        await simulateNative('onRecordingCancelled');
        expect(events, ['recCancelled']);
      },
    );
  });

  // Gene - Dec, 2, 2026: guard Win32 platform task queue, shutdown order, MSIX log path, and COM/MF cleanup invariants
  group('Windows native platform task queue and crash-safety invariants', () {
    Directory findRepoRoot() {
      var dir = Directory.current.absolute;
      while (true) {
        if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
            Directory(p.join(dir.path, 'windows', 'runner')).existsSync()) {
          return dir;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) {
          return Directory.current;
        }
        dir = parent;
      }
    }

    String stripCppComments(String source) {
      final out = StringBuffer();
      var inString = false;
      var inChar = false;
      var escaped = false;
      var i = 0;
      while (i < source.length) {
        final c = source[i];
        final next = i + 1 < source.length ? source[i + 1] : '';
        if (inString || inChar) {
          out.write(c);
          if (escaped) {
            escaped = false;
          } else if (c == r'\') {
            escaped = true;
          } else if ((inString && c == '"') || (inChar && c == "'")) {
            inString = false;
            inChar = false;
          }
          i++;
          continue;
        }
        if (c == '/' && next == '/') {
          while (i < source.length && source[i] != '\n') {
            i++;
          }
          continue;
        }
        if (c == '/' && next == '*') {
          i += 2;
          while (i + 1 < source.length &&
              !(source[i] == '*' && source[i + 1] == '/')) {
            if (source[i] == '\n') out.write('\n');
            i++;
          }
          i += 2;
          continue;
        }
        if (c == '"') {
          inString = true;
        } else if (c == "'") {
          inChar = true;
        }
        out.write(c);
        i++;
      }
      return out.toString();
    }

    String readActiveRunnerSource(String fileName) {
      final root = findRepoRoot();
      final file = File(p.join(root.path, 'windows', 'runner', fileName));
      expect(file.existsSync(), isTrue, reason: 'Missing ${file.path}');
      return stripCppComments(file.readAsStringSync());
    }

    // Gene - Dec, 26, 2026: read all split Windows capture files together
    String readWindowsCaptureSources() {
      const files = <String>[
        'capture_handler.cpp',
        'win_capture_internal.h',
        'win_platform_clipboard.cpp',
        'win_interactive_overlay.cpp',
        'win_screen_recorder.cpp',
        'win_video_player.cpp',
      ];
      return files.map(readActiveRunnerSource).join('\n');
    }

    // Gene - Dec, 26, 2026: read CapturePlugin.swift and all SnipSnapNative Swift sources
    String readMacCaptureSources() {
      final root = findRepoRoot();
      final sources = <String>[];
      final pluginFile = File(
        p.join(root.path, 'macos', 'Runner', 'CapturePlugin.swift'),
      );
      expect(
        pluginFile.existsSync(),
        isTrue,
        reason: 'Missing ${pluginFile.path}',
      );
      sources.add(stripCppComments(pluginFile.readAsStringSync()));

      final nativeDir = Directory(
        p.join(root.path, 'macos', 'NativeModules', 'Sources'),
      );
      expect(
        nativeDir.existsSync(),
        isTrue,
        reason: 'Missing ${nativeDir.path}',
      );
      final swiftFiles =
          nativeDir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.swift'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(swiftFiles, isNotEmpty);
      for (final file in swiftFiles) {
        sources.add(stripCppComments(file.readAsStringSync()));
      }
      return sources.join('\n');
    }

    String sliceBetween(String text, String startMarker, String endMarker) {
      final start = text.indexOf(startMarker);
      expect(start, greaterThanOrEqualTo(0), reason: 'Missing $startMarker');
      final end = text.indexOf(endMarker, start + startMarker.length);
      expect(end, greaterThan(start), reason: 'Missing $endMarker');
      return text.substring(start, end);
    }

    test('never calls Flutter PostPlatformThreadTask in active runner code', () {
      final captureHeader = readActiveRunnerSource('capture_handler.h');
      // Gene - Dec, 26, 2026: check all split Windows capture files, not only capture_handler.cpp
      // final captureCpp = readActiveRunnerSource('capture_handler.cpp');
      final windowsCapture = readWindowsCaptureSources();
      final ocrCpp = readActiveRunnerSource('ocr_handler.cpp');

      // expect(
      //   captureCpp.contains('PostPlatformThreadTask('),
      //   isFalse,
      //   reason: 'Flutter 3.47.1 PostPlatformThreadTask triggers #193411 UAF',
      // );
      expect(
        windowsCapture.contains('PostPlatformThreadTask('),
        isFalse,
        reason: 'Flutter 3.47.1 PostPlatformThreadTask triggers #193411 UAF',
      );
      expect(
        ocrCpp.contains('PostPlatformThreadTask('),
        isFalse,
        reason: 'OCR replies must not use Flutter PostPlatformThreadTask',
      );
      expect(captureHeader.contains('bool PostToPlatformThread('), isTrue);
      expect(ocrCpp.contains('#include "capture_handler.h"'), isTrue);
      expect(ocrCpp.contains('PostToPlatformThread('), isTrue);
    });

    test('dispatches platform tasks through HWND_MESSAGE window lifecycle', () {
      final captureCpp = readActiveRunnerSource('capture_handler.cpp');
      // Gene - Dec, 26, 2026: check platform task queue usage across all Windows capture files
      final windowsCapture = readWindowsCaptureSources();

      // expect(captureCpp.contains('HWND_MESSAGE'), isTrue);
      // expect(captureCpp.contains('kMsgRunPlatformTasks'), isTrue);
      // expect(captureCpp.contains('::PostMessageW('), isTrue);
      // expect(captureCpp.contains('DrainPlatformTaskQueue()'), isTrue);
      expect(windowsCapture.contains('HWND_MESSAGE'), isTrue);
      expect(windowsCapture.contains('kMsgRunPlatformTasks'), isTrue);
      expect(windowsCapture.contains('::PostMessageW('), isTrue);
      expect(windowsCapture.contains('DrainPlatformTaskQueue()'), isTrue);

      final registerBody = sliceBetween(
        captureCpp,
        'void RegisterCaptureHandler(',
        'bool HandleCaptureWindowMessage(',
      );
      expect(registerBody.contains('InitPlatformTaskQueue();'), isTrue);

      final shutdownBody = captureCpp.substring(
        captureCpp.indexOf('void ShutdownCaptureHandler()'),
      );
      final stopQueueIdx = shutdownBody.indexOf('ShutdownPlatformTaskQueue();');
      final drainResultsIdx = shutdownBody.indexOf('DrainAllPendingResults();');
      expect(stopQueueIdx, greaterThanOrEqualTo(0));
      expect(drainResultsIdx, greaterThan(stopQueueIdx));
    });

    test('tears down OCR handler before capture handler in LIFO order', () {
      final windowCpp = readActiveRunnerSource('flutter_window.cpp');

      final dtorBody = sliceBetween(
        windowCpp,
        'FlutterWindow::~FlutterWindow()',
        'bool FlutterWindow::OnCreate()',
      );
      final dtorOcrIdx = dtorBody.indexOf('ShutdownOcrHandler();');
      final dtorCaptureIdx = dtorBody.indexOf('ShutdownCaptureHandler();');
      expect(dtorOcrIdx, greaterThanOrEqualTo(0));
      expect(dtorCaptureIdx, greaterThan(dtorOcrIdx));

      final destroyBody = sliceBetween(
        windowCpp,
        'void FlutterWindow::OnDestroy()',
        'FlutterWindow::MessageHandler(',
      );
      final destroyOcrIdx = destroyBody.indexOf('ShutdownOcrHandler();');
      final destroyCaptureIdx = destroyBody.indexOf(
        'ShutdownCaptureHandler();',
      );
      expect(destroyOcrIdx, greaterThanOrEqualTo(0));
      expect(destroyCaptureIdx, greaterThan(destroyOcrIdx));
    });

    test('resolves MSIX LocalCache crash logs directory when packaged', () {
      final crashCpp = readActiveRunnerSource('crash_reporter.cpp');
      final fnBody = sliceBetween(
        crashCpp,
        'void ResolveAndCreateLogsDirectory()',
        'void WriteRawBytes(',
      );

      expect(fnBody.contains('GetCurrentPackageFamilyName'), isTrue);
      expect(fnBody.contains(r'LocalCache\\Local\\SnipSnap\\logs'), isTrue);
      expect(fnBody.contains('::SHCreateDirectoryExW('), isTrue);
    });

    test(
      'releases COM and MF objects before shutdown and guards CreateAsync',
      () {
        // Gene - Dec, 26, 2026: read split Windows runner units after extracting clipboard, recorder, and video player
        // final captureCpp = readActiveRunnerSource('capture_handler.cpp');
        //
        // final audioWorker = sliceBetween(
        //   captureCpp,
        //   'void EnumerateWindowsAudioDevicesWorker(',
        //   'void InvokeDartMethod(',
        // );
        final clipboardCpp = readActiveRunnerSource(
          'win_platform_clipboard.cpp',
        );
        final recorderCpp = readActiveRunnerSource('win_screen_recorder.cpp');
        final videoPlayerCpp = readActiveRunnerSource('win_video_player.cpp');

        final audioWorker = sliceBetween(
          clipboardCpp,
          'void EnumerateWindowsAudioDevicesWorker(',
          'void InvokeDartMethod(',
        );
        expect(
          audioWorker.indexOf('enumerator.Reset();'),
          greaterThanOrEqualTo(0),
        );
        expect(
          audioWorker.indexOf('enumerator.Reset();'),
          lessThan(audioWorker.indexOf('::CoUninitialize();')),
        );

        // final recWorker = sliceBetween(
        //   captureCpp,
        //   'bool StartWinRecordingSession(',
        //   'bool ExtractVideoFrameAtMs(',
        // );
        final recWorker = sliceBetween(
          recorderCpp,
          'bool StartWinRecordingSession(',
          'bool IsWinRecordingActive()',
        );
        final hwAttrsReset = recWorker.indexOf('hw_attrs.Reset();');
        final recMfShutdown = recWorker.lastIndexOf('::MFShutdown();');
        expect(hwAttrsReset, greaterThanOrEqualTo(0));
        expect(hwAttrsReset, lessThan(recMfShutdown));

        // final extractBody = sliceBetween(
        //   captureCpp,
        //   'bool ExtractVideoFrameAtMs(',
        //   'bool ExportVideoAsGifWic(',
        // );
        final extractBody = sliceBetween(
          videoPlayerCpp,
          'bool ExtractVideoFrameAtMs(',
          'bool ExportVideoAsGifWic(',
        );
        final doIdx = extractBody.indexOf('do {');
        final whileIdx = extractBody.indexOf('} while (false);');
        final mfShutdownIdx = extractBody.indexOf('::MFShutdown();');
        expect(doIdx, greaterThanOrEqualTo(0));
        expect(whileIdx, greaterThan(doIdx));
        expect(mfShutdownIdx, greaterThan(whileIdx));
        expect(
          extractBody.indexOf('::MFShutdown();', mfShutdownIdx + 1),
          equals(-1),
        );

        // final createAsyncBody = sliceBetween(
        //   captureCpp,
        //   'static void CreateAsync(',
        //   'AcquireDecodeBuffer(',
        // );
        final createAsyncBody = sliceBetween(
          videoPlayerCpp,
          'static void CreateAsync(',
          'AcquireDecodeBuffer(',
        );
        expect(createAsyncBody.contains('cur_gate->texture_registrar'), isTrue);
        final acceptedIdx = createAsyncBody.indexOf('bool accepted =');
        final workerIdx = createAsyncBody.indexOf(
          'player->worker = std::thread(',
        );
        expect(acceptedIdx, greaterThanOrEqualTo(0));
        expect(workerIdx, greaterThan(acceptedIdx));

        // final runLoopBody = sliceBetween(
        //   captureCpp,
        //   'void RunLoop()',
        //   'void Play()',
        // );
        final runLoopBody = sliceBetween(
          videoPlayerCpp,
          'void RunLoop()',
          'void Play()',
        );
        final runMfIdx = runLoopBody.indexOf('::MFShutdown();');
        expect(runMfIdx, greaterThan(0));
        expect(runLoopBody.indexOf('render_dev.Reset();'), lessThan(runMfIdx));
        expect(runLoopBody.indexOf('enumerator.Reset();'), lessThan(runMfIdx));
        expect(runLoopBody.indexOf('attrs.Reset();'), lessThan(runMfIdx));
      },
    );

    // Gene - Dec, 20, 2026: guard Windows native OCR crop and macOS persistent menu bar invariants
    test('Windows OCR handler crops regions natively via WIC safely', () {
      final ocrCpp = readActiveRunnerSource('ocr_handler.cpp');

      expect(ocrCpp.contains('std::get<'), isFalse);
      expect(ocrCpp.contains('std::get_if<EncodableMap>'), isTrue);
      expect(ocrCpp.contains('std::isfinite('), isTrue);
      expect(ocrCpp.contains('BitmapTransform'), isTrue);
      expect(ocrCpp.contains('BitmapBounds'), isTrue);
      expect(ocrCpp.contains('GetSoftwareBitmapAsync('), isTrue);
      expect(ocrCpp.contains('box.X += offset_x;'), isTrue);
      expect(ocrCpp.contains('box.Y += offset_y;'), isTrue);
      expect(ocrCpp.contains('EncodableValue(full_width)'), isTrue);
      expect(ocrCpp.contains('EncodableValue(full_height)'), isTrue);
    });

    test(
      'macOS runner mounts persistent menu bar item and hides main window on close',
      () {
        final root = findRepoRoot();
        String readMac(String name) {
          final file = File(p.join(root.path, 'macos', 'Runner', name));
          expect(file.existsSync(), isTrue, reason: 'Missing ${file.path}');
          return stripCppComments(file.readAsStringSync());
        }

        // Gene - Dec, 26, 2026: scan CapturePlugin.swift and SnipSnapNative Swift sources
        // final captureSwift = readMac('CapturePlugin.swift');
        final captureSwift = readMacCaptureSources();
        final windowSwift = readMac('MainFlutterWindow.swift');
        final appDelegateSwift = readMac('AppDelegate.swift');

        expect(captureSwift.contains('trayStatusItem'), isTrue);
        expect(captureSwift.contains('case "setCloseToTray":'), isTrue);
        expect(
          captureSwift.contains('private func resolveMainWindow()'),
          isTrue,
        );
        expect(captureSwift.contains('"onGlobalHotKey"'), isTrue);
        expect(captureSwift.contains('Keep in Menu Bar on Close'), isTrue);

        final withoutResolve = captureSwift.replaceFirst(
          sliceBetween(
            captureSwift,
            'private func resolveMainWindow()',
            'private func restoreMainWindowIfHidden()',
          ),
          '',
        );
        expect(
          withoutResolve.contains('NSApp.windows.first'),
          isFalse,
          reason:
              'Main window lookups must go through resolveMainWindow() once NSStatusBarWindow exists',
        );

        expect(windowSwift.contains('NSWindowDelegate'), isTrue);
        expect(
          windowSwift.contains('CapturePlugin.attachMainWindow(self)'),
          isTrue,
        );
        expect(windowSwift.contains('func windowShouldClose('), isTrue);
        expect(windowSwift.contains('CapturePlugin.shouldHideOnClose'), isTrue);

        expect(
          appDelegateSwift.contains('applicationShouldHandleReopen('),
          isTrue,
        );
        expect(appDelegateSwift.contains('applicationWillTerminate('), isTrue);
        expect(
          appDelegateSwift.contains(
            'CapturePlugin.shouldKeepAliveWithoutWindows',
          ),
          isTrue,
        );
      },
    );

    // Gene - Dec, 20, 2026: verify Floating Screen Pin channel calls and native source guards
    test('CaptureService.pinImageToScreen and closeAllPins gate by OS', () async {
      const channel = MethodChannel('snipsnap/capture');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'pinImage') return 'pin_1';
            if (call.method == 'closeAllPins') return 2;
            return null;
          });
      addTearDown(() {
        CaptureService.debugIsWindowsOverride = null;
        CaptureService.debugIsMacOSOverride = null;
        // Gene - Dec, 29, 2026: reset Linux override after pin gate test
        CaptureService.debugIsLinuxOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = CaptureService();
      final bytes = Uint8List.fromList(<int>[137, 80, 78, 71]);

      CaptureService.debugIsWindowsOverride = true;
      CaptureService.debugIsMacOSOverride = false;
      CaptureService.debugIsLinuxOverride = false;
      expect(
        await service.pinImageToScreen(pngBytes: bytes, title: 'Ref'),
        'pin_1',
      );
      expect(await service.closeAllPins(), 2);
      expect(calls.length, 2);
      expect(calls[0].method, 'pinImage');
      final args = calls[0].arguments as Map<Object?, Object?>;
      expect(args['title'], 'Ref');
      expect(args['bytes'], bytes);
      expect(calls[1].method, 'closeAllPins');

      calls.clear();
      CaptureService.debugIsWindowsOverride = false;
      CaptureService.debugIsMacOSOverride = true;
      CaptureService.debugIsLinuxOverride = false;
      expect(await service.pinImageToScreen(pngBytes: bytes), 'pin_1');
      expect(await service.closeAllPins(), 2);
      expect(calls.length, 2);

      calls.clear();
      CaptureService.debugIsWindowsOverride = false;
      CaptureService.debugIsMacOSOverride = false;
      // Gene - Dec, 29, 2026: Linux now supports native pinImage/closeAllPins, so disable all three OS overrides for the unsupported check
      CaptureService.debugIsLinuxOverride = false;
      expect(await service.pinImageToScreen(pngBytes: bytes), isNull);
      expect(await service.closeAllPins(), 0);
      expect(calls, isEmpty);
    });

    test('Windows and macOS runners wire floating pin window implementations', () {
      final root = findRepoRoot();
      final pinHeader = readActiveRunnerSource('pin_window.h');
      final pinCpp = readActiveRunnerSource('pin_window.cpp');
      final captureCpp = readActiveRunnerSource('capture_handler.cpp');
      final cmake = File(
        p.join(root.path, 'windows', 'runner', 'CMakeLists.txt'),
      ).readAsStringSync();
      // Gene - Dec, 26, 2026: scan CapturePlugin.swift and SnipSnapNative Swift sources
      // final captureSwift = stripCppComments(
      //   File(
      //     p.join(root.path, 'macos', 'Runner', 'CapturePlugin.swift'),
      //   ).readAsStringSync(),
      // );
      final captureSwift = readMacCaptureSources();

      expect(pinHeader.contains('CreateFloatingPinWindow('), isTrue);
      expect(pinHeader.contains('CloseAllFloatingPinWindows()'), isTrue);
      expect(pinCpp.contains('std::get<'), isFalse);
      expect(pinCpp.contains('SnipSnapPinWindow'), isTrue);
      expect(pinCpp.contains('WS_EX_TOPMOST'), isTrue);
      expect(pinCpp.contains('WS_EX_LAYERED'), isTrue);
      expect(pinCpp.contains('WM_NCHITTEST'), isTrue);
      expect(pinCpp.contains('WM_SIZING'), isTrue);
      expect(pinCpp.contains('WM_NCDESTROY'), isTrue);

      expect(captureCpp.contains('#include "pin_window.h"'), isTrue);
      expect(captureCpp.contains('method == "pinImage"'), isTrue);
      expect(captureCpp.contains('method == "closeAllPins"'), isTrue);
      expect(captureCpp.contains('CloseAllFloatingPinWindows();'), isTrue);
      expect(cmake.contains('"pin_window.cpp"'), isTrue);

      expect(captureSwift.contains('case "pinImage":'), isTrue);
      expect(captureSwift.contains('case "closeAllPins":'), isTrue);
      // Gene - Dec, 26, 2026: PinnedImagePanel is public inside SnipSnapNative
      // expect(
      //   captureSwift.contains(
      //     'private final class PinnedImagePanel: NSPanel',
      //   ),
      //   isTrue,
      // );
      expect(
        captureSwift.contains('final class PinnedImagePanel: NSPanel'),
        isTrue,
      );
      expect(captureSwift.contains('!inst.pinnedPanels.isEmpty'), isTrue);
      expect(captureSwift.contains('panel.closeWithoutCallback()'), isTrue);
    });

    // Gene - Dec, 26, 2026: guard macOS SnipSnapNative podspec/Podfile and Windows CMake module layout
    test(
      'native macOS podspec/Podfile and Windows CMakeLists register split modules',
      () {
        final root = findRepoRoot();
        String activeHashLines(String content) => content
            .split('\n')
            .where((line) => !line.trimLeft().startsWith('#'))
            .join('\n');

        final podspecFile = File(
          p.join(root.path, 'macos', 'NativeModules', 'SnipSnapNative.podspec'),
        );
        expect(
          podspecFile.existsSync(),
          isTrue,
          reason: 'Missing ${podspecFile.path}',
        );
        final podspec = activeHashLines(podspecFile.readAsStringSync());
        expect(podspec.contains('SnipSnapNative'), isTrue);
        expect(podspec.contains('13.0'), isTrue);
        expect(podspec.contains('FlutterMacOS'), isTrue);

        const expectedSwiftFiles = <String>[
          'SnipSnapNativeShared.swift',
          'ScrollingCaptureHud.swift',
          'VideoTexturePlayer.swift',
          'PinnedImageOverlay.swift',
          'QuickAccessOverlay.swift',
          'CaptureOverlay.swift',
          'ScreenRecordingEngine.swift',
          'WebcamRecorder.swift',
          'VideoStudioExporter.swift',
        ];
        final sourcesDir = Directory(
          p.join(root.path, 'macos', 'NativeModules', 'Sources'),
        );
        expect(
          sourcesDir.existsSync(),
          isTrue,
          reason: 'Missing ${sourcesDir.path}',
        );
        for (final swiftName in expectedSwiftFiles) {
          final swiftFile = File(p.join(sourcesDir.path, swiftName));
          expect(
            swiftFile.existsSync(),
            isTrue,
            reason: 'Missing ${swiftFile.path}',
          );
        }

        final podfileFile = File(p.join(root.path, 'macos', 'Podfile'));
        expect(
          podfileFile.existsSync(),
          isTrue,
          reason: 'Missing ${podfileFile.path}',
        );
        final podfile = activeHashLines(podfileFile.readAsStringSync());
        expect(podfile.contains("pod 'SnipSnapNative'"), isTrue);
        expect(
          podfile.contains("next if target.name == 'SnipSnapNative'"),
          isTrue,
        );

        final cmakeFile = File(
          p.join(root.path, 'windows', 'runner', 'CMakeLists.txt'),
        );
        expect(
          cmakeFile.existsSync(),
          isTrue,
          reason: 'Missing ${cmakeFile.path}',
        );
        final cmake = activeHashLines(cmakeFile.readAsStringSync());
        for (final cppName in const <String>[
          '"win_platform_clipboard.cpp"',
          '"win_interactive_overlay.cpp"',
          '"win_screen_recorder.cpp"',
          '"win_video_player.cpp"',
        ]) {
          expect(cmake.contains(cppName), isTrue, reason: 'Missing $cppName');
        }
        expect(cmake.toLowerCase().contains('gdiplus'), isFalse);
      },
    );
  });
}
