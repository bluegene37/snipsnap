import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

// Gene - Dec, 26, 2026: import LastCaptureRegion for Phase 2B capture bridge
import '../models/last_capture_region.dart';
// Gene - Dec, 26, 2026: import LinuxMediaService for Linux media and export routing
import 'linux_media_service.dart';

// Gene - Nov, 13, 2026: Added AudioInputDevice, OverlayRecordRequest, and NativeVideoPlayerInfo models for Snagit-grade screen recording and native 60fps video playback.
class AudioInputDevice {
  final String id;
  final String name;
  final bool isDefault;

  const AudioInputDevice({
    required this.id,
    required this.name,
    this.isDefault = false,
  });

  factory AudioInputDevice.fromMap(Map<dynamic, dynamic> map) {
    return AudioInputDevice(
      id: (map['id'] as String?) ?? '',
      name: (map['name'] as String?) ?? 'Microphone',
      isDefault: map['isDefault'] == true,
    );
  }
}

// Gene - Dec, 26, 2026: add VideoInputDevice model for webcam selection
class VideoInputDevice {
  final String id;
  final String name;
  final bool isDefault;

  const VideoInputDevice({
    required this.id,
    required this.name,
    this.isDefault = false,
  });

  factory VideoInputDevice.fromMap(Map<dynamic, dynamic> map) {
    return VideoInputDevice(
      id: (map['id'] as String?) ?? '',
      name: (map['name'] as String?) ?? 'Camera',
      isDefault: map['isDefault'] == true,
    );
  }
}

class OverlayRecordRequest {
  final double x;
  final double y;
  final double width;
  final double height;
  final int? fps;
  final bool? recordMicrophone;
  final bool? recordSystemAudio;
  final bool? recordCursor;
  final bool? highlightClicks;
  final bool fullScreen;
  final String? microphoneDeviceId;

  const OverlayRecordRequest({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.fps,
    this.recordMicrophone,
    this.recordSystemAudio,
    this.recordCursor,
    this.highlightClicks,
    this.fullScreen = false,
    this.microphoneDeviceId,
  });

  static OverlayRecordRequest? tryParse(String raw) {
    if (!raw.startsWith('record:')) return null;
    final parts = raw.substring('record:'.length).split(':');
    if (parts.length < 4) return null;
    final x = double.tryParse(parts[0]) ?? 0.0;
    final y = double.tryParse(parts[1]) ?? 0.0;
    final w = double.tryParse(parts[2]) ?? 0.0;
    final h = double.tryParse(parts[3]) ?? 0.0;
    int? fps;
    bool? mic;
    bool? sysAudio;
    bool? cursor;
    bool? clicks;
    var fullScreen = w <= 4 || h <= 4;
    String? micId;
    if (parts.length >= 10) {
      fps = int.tryParse(parts[4]);
      mic = parts[5] == '1';
      sysAudio = parts[6] == '1';
      cursor = parts[7] == '1';
      clicks = parts[8] == '1';
      fullScreen = parts[9] == '1' || w <= 4 || h <= 4;
      if (parts.length >= 11 && parts[10].isNotEmpty) {
        micId = Uri.decodeComponent(parts[10]);
      }
    }
    return OverlayRecordRequest(
      x: x,
      y: y,
      width: w,
      height: h,
      fps: fps,
      recordMicrophone: mic,
      recordSystemAudio: sysAudio,
      recordCursor: cursor,
      highlightClicks: clicks,
      fullScreen: fullScreen,
      microphoneDeviceId: micId,
    );
  }
}

class NativeVideoPlayerInfo {
  final int textureId;
  final int durationMs;
  final int width;
  final int height;
  final bool hasAudio;

  const NativeVideoPlayerInfo({
    required this.textureId,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
  });

  factory NativeVideoPlayerInfo.fromMap(Map<dynamic, dynamic> map) {
    return NativeVideoPlayerInfo(
      textureId: (map['textureId'] as num).toInt(),
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      width: (map['width'] as num?)?.toInt() ?? 0,
      height: (map['height'] as num?)?.toInt() ?? 0,
      hasAudio: map['hasAudio'] == true,
    );
  }
}

class VideoPlayerListener {
  final void Function(int positionMs, bool isPlaying)? onProgress;
  final VoidCallback? onCompleted;

  const VideoPlayerListener({this.onProgress, this.onCompleted});
}

Future<Uint8List?> _encodePngFramesToGif(Map<String, dynamic> params) async {
  final framePaths = (params['framePaths'] as List<dynamic>).cast<String>();
  final fps = params['fps'] as int;
  final maxWidth = params['maxWidth'] as int;
  if (framePaths.isEmpty) return null;

  final encoder = img.GifEncoder(
    repeat: 0,
    delay: (100 / fps.clamp(1, 30)).round().clamp(3, 100),
  );
  for (final framePath in framePaths) {
    final f = File(framePath);
    if (!await f.exists()) continue;
    final bytes = await f.readAsBytes();
    var decoded = img.decodePng(bytes);
    if (decoded == null) continue;
    if (maxWidth > 0 && decoded.width > maxWidth) {
      decoded = img.copyResize(decoded, width: maxWidth);
    }
    encoder.addFrame(decoded);
  }
  return encoder.finish();
}

class CaptureService {
  static const MethodChannel _channel = MethodChannel('snipsnap/capture');

  /// Gets the directory where captures are stored
  // Gene - Nov, 13, 2026: Cache resolved Captures storage directory per service instance to avoid repeated path_provider + disk stat latency before launching interactive capture overlay.
  // Old implementation:
  // Future<Directory> getStorageDirectory() async {
  //   final docsDir = await getApplicationDocumentsDirectory();
  //   final snapDir = Directory(p.join(docsDir.path, 'SnipSnap', 'Captures'));
  //   if (!await snapDir.exists()) {
  //     await snapDir.create(recursive: true);
  //   }
  //   return snapDir;
  // }
  // Gene - Nov, 24, 2026: Cached storage path and test override hook for Windows-specific native channel paths.
  @visibleForTesting
  static bool? debugIsWindowsOverride;

  // Gene - Dec, 20, 2026: test override for macOS-specific native channel paths
  @visibleForTesting
  static bool? debugIsMacOSOverride;

  // Gene - Dec, 26, 2026: test overrides and lazy singleton for Linux media backend
  @visibleForTesting
  static bool? debugIsLinuxOverride;

  @visibleForTesting
  static LinuxMediaService? debugLinuxMediaServiceOverride;

  static bool get _isWindows => debugIsWindowsOverride ?? Platform.isWindows;
  static bool get _isMacOS => debugIsMacOSOverride ?? Platform.isMacOS;
  static bool get _isLinux =>
      debugIsLinuxOverride ?? (Platform.isLinux && !_isMacOS && !_isWindows);

  // Gene - Dec, 29, 2026: expose OS checks so UI handlers respect test overrides
  static bool get isWindowsPlatform => _isWindows;
  static bool get isMacOSPlatform => _isMacOS;
  static bool get isLinuxPlatform => _isLinux;

  static final LinuxMediaService _defaultLinuxMediaService = LinuxMediaService(
    onRecordingStopped: (info) => _onRecordingStopped?.call(info),
    onRecordingCancelled: () => _onRecordingCancelled?.call(),
    onRecordingStateChanged: (isPaused) =>
        _onRecordingStateChanged?.call(isPaused),
    onStudioExportProgress: (progress) =>
        _onStudioExportProgress?.call(progress),
  );

  @visibleForTesting
  static LinuxMediaService get debugDefaultLinuxMediaService =>
      _defaultLinuxMediaService;

  LinuxMediaService get _linuxMedia =>
      debugLinuxMediaServiceOverride ?? _defaultLinuxMediaService;

  Directory? _cachedStorageDir;

  void invalidateStorageDirCache() {
    _cachedStorageDir = null;
  }

  // Gene - Nov, 24, 2026: Return cached storage directory without a synchronous existence disk stat on hotkey capture.
  // Old implementation:
  // Future<Directory> getStorageDirectory() async {
  //   final cached = _cachedStorageDir;
  //   if (cached != null && await cached.exists()) {
  //     return cached;
  //   }
  Future<Directory> getStorageDirectory() async {
    final cached = _cachedStorageDir;
    if (cached != null) {
      return cached;
    }
    final docsDir = await getApplicationDocumentsDirectory();
    final snapDir = Directory(p.join(docsDir.path, 'SnipSnap', 'Captures'));
    if (!await snapDir.exists()) {
      await snapDir.create(recursive: true);
    }
    _cachedStorageDir = snapDir;
    return snapDir;
  }

  // Gene - Nov, 20, 2026: Shared output file path generator for scrolling and still captures.
  Future<String> createCaptureOutputPath({String prefix = 'snipsnap'}) async {
    final dir = await getStorageDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    return p.join(dir.path, '${prefix}_$ts.png');
  }

  /// Whether this launch has already shown the macOS Screen Recording prompt.
  ///
  /// Static on purpose: the grant is per app, not per service instance, and
  /// macOS only applies it after a relaunch anyway, so asking a second time in
  /// the same launch can never succeed — it just puts the dialog back on
  /// screen. Before this flag, every capture re-requested, which for an
  /// ad-hoc signed build after a rebuild (TCC keys the grant to the binary's
  /// cdhash) meant a prompt on every screenshot while System Settings showed
  /// the toggle already on.
  static bool _screenCapturePromptShownThisLaunch = false;
  // Gene - Dec, 01, 2026: Track whether the user opened Screen Recording Settings in this launch so we can re-probe live grants and offer non-destructive Relaunch instead of repeating modals.
  static bool _settingsOpenedThisLaunch = false;

  bool get hasOpenedScreenRecordingSettingsThisLaunch =>
      _settingsOpenedThisLaunch;

  @visibleForTesting
  static void resetScreenCapturePromptForTesting() {
    _screenCapturePromptShownThisLaunch = false;
    _settingsOpenedThisLaunch = false;
  }

  /// Whether the OS will actually let this app see the screen.
  ///
  /// macOS grants Screen Recording per app, and a missing grant does not fail
  /// loudly: the capture succeeds and comes back showing only the desktop
  /// wallpaper. Asking first is the only way to tell the difference between
  /// "the user captured an empty desktop" and "the system refused us".
  ///
  /// When the grant is missing, the system prompt is requested at most once
  /// per launch; later calls return false silently so the caller can explain
  /// instead of the OS nagging.
  ///
  /// True on platforms with no such gate, and true when the plugin is absent,
  /// so the `screencapture` fallback path is never blocked by this check.
  // Gene - Dec, 01, 2026: Honor a live `true` return from `requestScreenCaptureAccess` so users who already enabled or just toggled Screen Recording never see a spurious permission dialog.
  // Old implementation:
  // Future<bool> hasScreenCapturePermission() async {
  //   if (!Platform.isMacOS) return true;
  //   try {
  //     final granted =
  //         await _channel.invokeMethod<bool>('screenCaptureAuthorized') ?? true;
  //     if (granted) return true;
  //     if (!_screenCapturePromptShownThisLaunch) {
  //       _screenCapturePromptShownThisLaunch = true;
  //       await _channel.invokeMethod<bool>('requestScreenCaptureAccess');
  //     }
  //     return false;
  //   } on MissingPluginException catch (_) {
  //     return true;
  //   } catch (e) {
  //     debugPrint('SnipSnap permission check error: $e');
  //     return true;
  //   }
  // }
  Future<bool> hasScreenCapturePermission() async {
    if (!Platform.isMacOS) return true;
    try {
      final granted =
          await _channel.invokeMethod<bool>('screenCaptureAuthorized') ?? true;
      if (granted) return true;
      if (!_screenCapturePromptShownThisLaunch) {
        _screenCapturePromptShownThisLaunch = true;
        final grantedAfterRequest =
            await _channel.invokeMethod<bool>('requestScreenCaptureAccess') ??
            false;
        if (grantedAfterRequest) return true;
      }
      return false;
    } on MissingPluginException catch (_) {
      return true;
    } catch (e) {
      debugPrint('SnipSnap permission check error: $e');
      return true;
    }
  }

  // Gene - Nov, 03, 2026: Added hasAccessibilityPermission to check whether global hotkeys can receive events on macOS.
  Future<bool> hasAccessibilityPermission() async {
    if (!Platform.isMacOS) return true;
    try {
      final granted =
          await _channel.invokeMethod<bool>('accessibilityAuthorized') ?? true;
      return granted;
    } on MissingPluginException catch (_) {
      return true;
    } catch (e) {
      debugPrint('SnipSnap accessibility check error: $e');
      return true;
    }
  }

  // Gene - Dec, 01, 2026: Shared macOS System Settings opener and boolean channel helper, resetting the launch prompt guard when opening Screen Recording settings and adding non-destructive relaunchApp.
  // Old implementation:
  // Future<void> openAccessibilitySettings() async {
  //   if (!Platform.isMacOS) return;
  //   try {
  //     final opened =
  //         await _channel.invokeMethod<bool>('openAccessibilitySettings') ??
  //         false;
  //     if (!opened) {
  //       await Process.run('open', [
  //         'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility',
  //       ]);
  //     }
  //   } catch (e) {
  //     try {
  //       await Process.run('open', [
  //         'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility',
  //       ]);
  //     } catch (e2) {
  //       debugPrint('SnipSnap could not open Accessibility settings: $e2');
  //     }
  //   }
  // }
  //
  // Future<void> openScreenRecordingSettings() async {
  //   if (!Platform.isMacOS) return;
  //   try {
  //     await Process.run('open', [
  //       'x-apple.systempreferences:com.apple.preference.security'
  //           '?Privacy_ScreenCapture',
  //     ]);
  //   } catch (e) {
  //     debugPrint('SnipSnap could not open Screen Recording settings: $e');
  //   }
  // }
  //
  // Future<bool> resetScreenCapturePermissionAndRelaunch() async {
  //   if (!Platform.isMacOS) return false;
  //   try {
  //     return await _channel.invokeMethod<bool>(
  //           'resetScreenCapturePermissionAndRelaunch',
  //         ) ??
  //         false;
  //   } on MissingPluginException catch (_) {
  //     return false;
  //   } catch (e) {
  //     debugPrint('SnipSnap could not reset Screen Recording permission: $e');
  //     return false;
  //   }
  // }
  Future<void> _openMacPrivacySettings({
    required String channelMethod,
    required String settingsUrl,
    required String errorLabel,
  }) async {
    if (!Platform.isMacOS) return;
    try {
      final opened = await _channel.invokeMethod<bool>(channelMethod) ?? false;
      if (!opened) {
        await Process.run('open', [settingsUrl]);
      }
    } catch (_) {
      try {
        await Process.run('open', [settingsUrl]);
      } catch (e2) {
        debugPrint('SnipSnap could not open $errorLabel settings: $e2');
      }
    }
  }

  Future<bool> _invokeBoolChannelAction(
    String method,
    String errorLabel,
  ) async {
    if (!Platform.isMacOS) return false;
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on MissingPluginException catch (_) {
      return false;
    } catch (e) {
      debugPrint('SnipSnap $errorLabel error: $e');
      return false;
    }
  }

  // Gene - Nov, 03, 2026: Added openAccessibilitySettings to deep-link users directly to Privacy & Security > Accessibility.
  Future<void> openAccessibilitySettings() => _openMacPrivacySettings(
    channelMethod: 'openAccessibilitySettings',
    settingsUrl:
        'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility',
    errorLabel: 'Accessibility',
  );

  /// Opens System Settings on the Screen Recording pane (macOS only).
  ///
  /// Deep link rather than the generic Privacy pane so the user lands on the
  /// one toggle that matters; a no-op elsewhere.
  Future<void> openScreenRecordingSettings() async {
    if (!Platform.isMacOS) return;
    _settingsOpenedThisLaunch = true;
    // Allow the next capture click to re-probe live Screen Recording access
    // once the user returns from System Settings.
    _screenCapturePromptShownThisLaunch = false;
    await _openMacPrivacySettings(
      channelMethod: 'openScreenRecordingSettings',
      settingsUrl:
          'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture',
      errorLabel: 'Screen Recording',
    );
  }

  // Gene - Nov, 25, 2026: Reset stale macOS TCC ScreenCapture entry (e.g. after upgrading from an ad-hoc build to a Developer ID signed release) and relaunch SnipSnap cleanly.
  Future<bool> resetScreenCapturePermissionAndRelaunch() =>
      _invokeBoolChannelAction(
        'resetScreenCapturePermissionAndRelaunch',
        'could not reset Screen Recording permission',
      );

  // Gene - Dec, 01, 2026: Non-destructive relaunch helper when macOS Screen Recording was toggled ON for a running process.
  Future<bool> relaunchApp() =>
      _invokeBoolChannelAction('relaunchApp', 'could not relaunch app');

  /// Returns [path] when it names a file with actual pixels in it, deleting it
  /// and returning null otherwise.
  ///
  /// A cancelled or refused capture routinely leaves a zero-byte file behind
  /// while the tool still exits 0, and `StorageService.loadHistory` adopts any
  /// image file it finds in the Captures folder — so an unchecked empty file
  /// becomes a permanent phantom capture. The interactive path always guarded
  /// this; full-screen and timer did not.
  static Future<String?> _acceptIfNonEmpty(String path) async {
    final file = File(path);
    if (await file.exists() && await file.length() > 0) return path;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
    return null;
  }

  /// Generates a new file path for a screenshot
  Future<String> _generateNewPath() async {
    final dir = await getStorageDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return p.join(dir.path, 'snap_$timestamp.png');
  }

  // Gene - Nov, 08, 2026: Added public helper to generate capture/recording file paths with custom prefix & extension.
  Future<String> generateNewMediaPath({
    String prefix = 'snap',
    String extension = 'png',
  }) async {
    final dir = await getStorageDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return p.join(dir.path, '${prefix}_$timestamp.$extension');
  }

  // Gene - Nov, 13, 2026: Isolate video thumbnails (.thumbnails/) and original backups (.originals/) from the main Captures library folder so StorageService never adopts them as separate captures.
  Future<Directory> getThumbnailsDirectory() async {
    final base = await getStorageDirectory();
    final thumbDir = Directory(p.join(base.path, '.thumbnails'));
    if (!await thumbDir.exists()) {
      await thumbDir.create(recursive: true);
    }
    return thumbDir;
  }

  Future<String> generateNewThumbnailPath({String prefix = 'rec_thumb'}) async {
    final dir = await getThumbnailsDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return p.join(dir.path, '${prefix}_$timestamp.png');
  }

  Future<Directory> getOriginalsDirectory() async {
    final base = await getStorageDirectory();
    final origDir = Directory(p.join(base.path, '.originals'));
    if (!await origDir.exists()) {
      await origDir.create(recursive: true);
    }
    return origDir;
  }

  Future<String> getOriginalBackupPath(String captureId) async {
    final dir = await getOriginalsDirectory();
    final safeId = captureId.replaceAll(RegExp(r'[^\w\-]'), '_');
    return p.join(dir.path, '$safeId.mp4');
  }

  /// Perform interactive area capture across macOS, Windows, and Linux
  // Gene - Nov, 13, 2026: Added Snagit pre-recording overlay configuration options (fps, mic, micDeviceId, systemAudio, cursor, clicks).
  // Old implementation:
  // Future<String?> captureInteractive({String initialMode = 'capture'}) async {
  //   final targetPath = await _generateNewPath();
  //   try {
  //     if (Platform.isMacOS) {
  //       try {
  //         final result = await _channel.invokeMethod<String?>(
  //           'captureInteractive',
  //           {
  //             'targetPath': targetPath,
  //             'initialMode': initialMode,
  //           },
  //         );
  // Gene - Dec, 26, 2026: pass keepMainWindowHidden and honor debug OS overrides in captureInteractive
  // Old implementation:
  // Future<String?> captureInteractive({
  //   String initialMode = 'capture',
  //   int initialFps = 60,
  //   bool initialRecordMic = false,
  //   String? initialMicDeviceId,
  //   bool initialRecordSystemAudio = true,
  //   bool initialRecordCursor = true,
  //   bool initialHighlightClicks = true,
  // }) async {
  //   final targetPath = await _generateNewPath();
  //   final invokeArgs = <String, dynamic>{
  //     'targetPath': targetPath,
  //     'initialMode': initialMode,
  //     if (initialMode == 'record') ...{
  //       'initialFps': initialFps,
  //       'initialRecordMic': initialRecordMic,
  //       'initialMicDeviceId': ?initialMicDeviceId,
  //       'initialRecordSystemAudio': initialRecordSystemAudio,
  //       'initialRecordCursor': initialRecordCursor,
  //       'initialHighlightClicks': initialHighlightClicks,
  //     },
  //   };
  //   try {
  //     if (Platform.isMacOS) {
  Future<String?> captureInteractive({
    String initialMode = 'capture',
    int initialFps = 60,
    bool initialRecordMic = false,
    String? initialMicDeviceId,
    bool initialRecordSystemAudio = true,
    bool initialRecordCursor = true,
    bool initialHighlightClicks = true,
    bool keepMainWindowHidden = false,
  }) async {
    final targetPath = await _generateNewPath();
    final invokeArgs = <String, dynamic>{
      'targetPath': targetPath,
      'initialMode': initialMode,
      'keepMainWindowHidden': keepMainWindowHidden,
      if (initialMode == 'record') ...{
        'initialFps': initialFps,
        'initialRecordMic': initialRecordMic,
        // Gene - Nov, 13, 2026: Use null-aware map element syntax per Dart 3.8 lint rule.
        // Old implementation:
        // if (initialMicDeviceId != null)
        //   'initialMicDeviceId': initialMicDeviceId,
        'initialMicDeviceId': ?initialMicDeviceId,
        'initialRecordSystemAudio': initialRecordSystemAudio,
        'initialRecordCursor': initialRecordCursor,
        'initialHighlightClicks': initialHighlightClicks,
      },
    };
    try {
      if (_isMacOS) {
        try {
          final result = await _channel.invokeMethod<String?>(
            'captureInteractive',
            invokeArgs,
          );
          // Gene - Oct, 27, 2026: If the user clicked Panoramic in the overlay, result is formatted as "scrolling:x:y:w:h".
          // Old implementation:
          // if (result != null &&
          //     await File(result).exists() &&
          //     (await File(result).length()) > 0) {
          //   return result;
          // }
          if (result != null &&
              (result.startsWith('scrolling:') ||
                  result.startsWith('record:'))) {
            return result;
          }
          if (result != null &&
              await File(result).exists() &&
              (await File(result).length()) > 0) {
            return result;
          }
          if (result == null) {
            // User pressed any key to escape or cancelled capture
            return null;
          }
        } on MissingPluginException catch (_) {
          final result = await Process.run('/usr/sbin/screencapture', [
            '-i',
            targetPath,
          ]);
          final file = File(targetPath);
          if (result.exitCode == 0 && await file.exists()) {
            final len = await file.length();
            if (len > 0) {
              return targetPath;
            } else {
              try {
                await file.delete();
              } catch (_) {}
            }
          }
          return null;
        }
        // Gene - Dec, 26, 2026: use _isWindows override in captureFullScreen
        // } else if (Platform.isWindows) {
      } else if (_isWindows) {
        // Gene - Nov, 08, 2026: Use native C++ Win32 captureInteractive overlay first (<15ms GDI/WIC); fall back to PowerShell ms-screenclip only on MissingPluginException.
        // Gene - Nov, 13, 2026: Pass Snagit pre-recording options to native Windows interactive overlay as well.
        // Old implementation:
        //   final result = await _channel.invokeMethod<String?>(
        //     'captureInteractive',
        //     {
        //       'targetPath': targetPath,
        //       'initialMode': initialMode,
        //     },
        //   );
        try {
          final result = await _channel.invokeMethod<String?>(
            'captureInteractive',
            invokeArgs,
          );
          if (result != null &&
              (result.startsWith('scrolling:') ||
                  result.startsWith('record:'))) {
            return result;
          }
          if (result != null &&
              await File(result).exists() &&
              (await File(result).length()) > 0) {
            return result;
          }
          return null;
        } on MissingPluginException catch (_) {}
        // `ms-screenclip:` is the modern overlay; `snippingtool /clip` is the
        // Windows 10 spelling and was *removed* in Windows 11, so it is the
        // fallback rather than the first choice.
        //
        // The clipboard is cleared first and then polled, because the capture
        // is not finished when the launcher returns — it is finished when the
        // user lets go of the selection. Sleeping a fixed 600ms and reading
        // once, as this did, meant every interactive capture on Windows read
        // an empty clipboard and reported failure.
        final winPath = targetPath.replaceAll('/', '\\').replaceAll('"', '\\"');
        final script =
            '''
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[System.Windows.Forms.Clipboard]::Clear()
try { Start-Process "ms-screenclip:" | Out-Null }
catch { Start-Process "snippingtool" -ArgumentList "/clip" | Out-Null }
\$deadline = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt \$deadline) {
  Start-Sleep -Milliseconds 200
  if ([System.Windows.Forms.Clipboard]::ContainsImage()) {
    \$img = [System.Windows.Forms.Clipboard]::GetImage()
    if (\$img -ne \$null) {
      \$img.Save("$winPath", [System.Drawing.Imaging.ImageFormat]::Png)
      break
    }
  }
}
''';
        // `-Sta`: the clipboard APIs require a single-threaded apartment, and
        // a capture that silently threw here would look like a cancelled snip.
        final result = await Process.run('powershell', [
          '-NoProfile',
          '-Sta',
          '-Command',
          script,
        ]);
        if (result.exitCode != 0) return null;
        // Nothing on the clipboard within the window means the user cancelled.
        return await _acceptIfNonEmpty(targetPath);
        // Gene - Dec, 26, 2026: skip Linux branch when OS overrides force macOS or Windows
        // } else if (Platform.isLinux) {
      } else if (Platform.isLinux && !_isMacOS && !_isWindows) {
        // Gene - Dec, 02, 2026: Handle missing Linux screenshot binaries per tool without aborting fallback chain, and support Wayland (slurp+grim, spectacle) alongside X11 (gnome-screenshot, maim, scrot, xfce4-screenshooter).
        // Old implementation:
        // var result = await Process.run('gnome-screenshot', [
        //   '-a',
        //   '-f',
        //   targetPath,
        // ]);
        // if (result.exitCode != 0) {
        //   result = await Process.run('maim', ['-s', targetPath]);
        // }
        // if (result.exitCode != 0) {
        //   result = await Process.run('scrot', ['-s', targetPath]);
        // }
        // final file = File(targetPath);
        // if (await file.exists() && await file.length() > 0) {
        //   return targetPath;
        // }
        // return null;
        return await _captureLinuxInteractive(targetPath);
      }
    } catch (e) {
      debugPrint('SnipSnap capture error: $e');
    }
    return null;
  }

  /// Perform full screen capture across macOS, Windows, and Linux
  Future<String?> captureFullScreen() async {
    final targetPath = await _generateNewPath();
    try {
      // Gene - Dec, 26, 2026: use _isMacOS override in captureFullScreen
      // if (Platform.isMacOS) {
      if (_isMacOS) {
        try {
          final result = await _channel.invokeMethod<String?>(
            'captureFullScreen',
            {'targetPath': targetPath},
          );
          if (result != null &&
              await File(result).exists() &&
              (await File(result).length()) > 0) {
            return result;
          }
        } on MissingPluginException catch (_) {
          // `-m` restricts the grab to the main display. Without it a
          // multi-monitor Mac writes one file PER display: only the first is
          // returned, and the rest are adopted as phantom captures by the
          // library scan at next launch. `-x` suppresses the shutter sound,
          // which has already played once for the in-app trigger.
          final result = await Process.run('/usr/sbin/screencapture', [
            '-x',
            '-m',
            targetPath,
          ]);
          if (result.exitCode == 0) {
            return await _acceptIfNonEmpty(targetPath);
          }
        }
        // Gene - Dec, 26, 2026: use _isWindows override in captureFullScreen
        // } else if (Platform.isWindows) {
      } else if (_isWindows) {
        // Gene - Nov, 08, 2026: Use native C++ Win32 captureFullScreen (<15ms BitBlt + WIC PNG) first; fall back to PowerShell only on MissingPluginException.
        try {
          final result = await _channel.invokeMethod<String?>(
            'captureFullScreen',
            {'targetPath': targetPath},
          );
          if (result != null &&
              await File(result).exists() &&
              (await File(result).length()) > 0) {
            return result;
          }
        } on MissingPluginException catch (_) {}
        final winPath = targetPath.replaceAll('/', '\\').replaceAll('"', '\\"');
        // VirtualScreen, not PrimaryScreen: the latter silently drops every
        // secondary monitor. SetProcessDPIAware first, because powershell.exe
        // is not per-monitor DPI aware by default — without it Bounds comes
        // back in virtualised coordinates and the grab is stretched or clipped
        // on any mixed-scaling setup.
        final script =
            '''
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
Add-Type -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -Name U -Namespace W
[W.U]::SetProcessDPIAware() | Out-Null
\$b = [System.Windows.Forms.SystemInformation]::VirtualScreen
\$img = New-Object System.Drawing.Bitmap(\$b.Width, \$b.Height)
\$g = [System.Drawing.Graphics]::FromImage(\$img)
\$g.CopyFromScreen(\$b.Location, [System.Drawing.Point]::Empty, \$b.Size)
\$img.Save("$winPath", [System.Drawing.Imaging.ImageFormat]::Png)
''';
        final result = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          script,
        ]);
        if (result.exitCode == 0) {
          return await _acceptIfNonEmpty(targetPath);
        }
        // Gene - Dec, 26, 2026: skip Linux branch when OS overrides force macOS or Windows
        // } else if (Platform.isLinux) {
      } else if (Platform.isLinux && !_isMacOS && !_isWindows) {
        // Gene - Dec, 02, 2026: Handle missing Linux screenshot binaries gracefully per tool and support Wayland (grim, spectacle) alongside X11 (gnome-screenshot, maim, scrot, xfce4-screenshooter).
        // Old implementation:
        // var result = await Process.run('gnome-screenshot', ['-f', targetPath]);
        // if (result.exitCode != 0) {
        //   result = await Process.run('maim', [targetPath]);
        // }
        // if (result.exitCode != 0) {
        //   result = await Process.run('scrot', [targetPath]);
        // }
        // {
        //   final accepted = await _acceptIfNonEmpty(targetPath);
        //   if (accepted != null) return accepted;
        // }
        return await _captureLinuxFullScreen(targetPath);
      }
    } catch (e) {
      debugPrint('SnipSnap capture error: $e');
    }
    return null;
  }

  /// Perform delayed capture with countdown across macOS, Windows, and Linux
  Future<String?> captureTimer(int seconds) async {
    // One meaning on every platform: wait, then grab the whole screen. macOS
    // used to run `screencapture -T n -i`, which is an *interactive selection*
    // after a delay — so the same button did two different things depending on
    // the OS, and neither matched the countdown toast ("Prepare your screen!")
    // the user was reading while it ran.
    await Future<void>.delayed(Duration(seconds: seconds));
    return await captureFullScreen();
  }

  /// Copy external image file into SnipSnap capture library
  Future<String?> importImage(String sourcePath) async {
    final targetPath = await _generateNewPath();
    try {
      final sourceFile = File(sourcePath);
      if (await sourceFile.exists()) {
        await sourceFile.copy(targetPath);
        return targetPath;
      }
    } catch (e) {
      debugPrint('SnipSnap capture error: $e');
    }
    return null;
  }

  // Gene - Dec, 02, 2026: Wayland/X11-aware Linux screenshot helpers that fall back cleanly when individual CLI binaries are missing.
  static bool get _isLinuxWayland {
    final waylandDisplay = Platform.environment['WAYLAND_DISPLAY'];
    if (waylandDisplay != null && waylandDisplay.isNotEmpty) return true;
    final sessionType = Platform.environment['XDG_SESSION_TYPE'];
    return sessionType != null && sessionType.toLowerCase() == 'wayland';
  }

  static Future<ProcessResult?> _tryRunLinux(
    String executable,
    List<String> args, {
    bool binaryStdout = false,
  }) async {
    try {
      return await Process.run(
        executable,
        args,
        stdoutEncoding: binaryStdout ? null : systemEncoding,
      );
    } on ProcessException {
      return null;
    }
  }

  static bool _looksLikeLinuxUserCancel(ProcessResult result) {
    final err = (result.stderr?.toString() ?? '').trim().toLowerCase();
    if (err.isEmpty) return true;
    return err.contains('cancel') || err.contains('abort');
  }

  Future<String?> _tryCaptureLinuxSlurpGrim(String targetPath) async {
    final sel = await _tryRunLinux('slurp', const []);
    if (sel == null) return null;
    if (sel.exitCode != 0) {
      return _looksLikeLinuxUserCancel(sel) ? '' : null;
    }
    final geometry = sel.stdout.toString().trim();
    if (geometry.isEmpty) return '';
    final shot = await _tryRunLinux('grim', ['-g', geometry, targetPath]);
    if (shot != null && shot.exitCode == 0) {
      return await _acceptIfNonEmpty(targetPath);
    }
    return null;
  }

  Future<String?> _captureLinuxInteractive(String targetPath) async {
    final wayland = _isLinuxWayland;
    if (wayland) {
      final wlResult = await _tryCaptureLinuxSlurpGrim(targetPath);
      if (wlResult == '') return null;
      if (wlResult != null) return wlResult;
    }

    final commands = wayland
        ? <(String, List<String>)>[
            ('spectacle', ['-b', '-r', '-n', '-o', targetPath]),
            ('gnome-screenshot', ['-a', '-f', targetPath]),
            ('xfce4-screenshooter', ['-r', '-s', targetPath]),
            ('maim', ['-s', targetPath]),
            ('scrot', ['-s', targetPath]),
          ]
        : <(String, List<String>)>[
            ('gnome-screenshot', ['-a', '-f', targetPath]),
            ('maim', ['-s', targetPath]),
            ('scrot', ['-s', targetPath]),
            ('spectacle', ['-b', '-r', '-n', '-o', targetPath]),
            ('xfce4-screenshooter', ['-r', '-s', targetPath]),
          ];

    for (final (cmd, args) in commands) {
      final result = await _tryRunLinux(cmd, args);
      if (result == null) continue;
      if (result.exitCode == 0) {
        final accepted = await _acceptIfNonEmpty(targetPath);
        if (accepted != null) return accepted;
        // Tool succeeded cleanly without writing an image (user canceled).
        return null;
      }
      if (_looksLikeLinuxUserCancel(result)) {
        return null;
      }
    }

    if (!wayland) {
      final wlResult = await _tryCaptureLinuxSlurpGrim(targetPath);
      if (wlResult != null && wlResult.isNotEmpty) return wlResult;
    }
    return null;
  }

  Future<String?> _captureLinuxFullScreen(String targetPath) async {
    final wayland = _isLinuxWayland;
    final commands = wayland
        ? <(String, List<String>)>[
            ('grim', [targetPath]),
            ('spectacle', ['-b', '-f', '-n', '-o', targetPath]),
            ('gnome-screenshot', ['-f', targetPath]),
            ('xfce4-screenshooter', ['-f', '-s', targetPath]),
            ('maim', [targetPath]),
            ('scrot', [targetPath]),
          ]
        : <(String, List<String>)>[
            ('gnome-screenshot', ['-f', targetPath]),
            ('maim', [targetPath]),
            ('scrot', [targetPath]),
            ('spectacle', ['-b', '-f', '-n', '-o', targetPath]),
            ('xfce4-screenshooter', ['-f', '-s', targetPath]),
            ('grim', [targetPath]),
          ];

    for (final (cmd, args) in commands) {
      final result = await _tryRunLinux(cmd, args);
      if (result == null) continue;
      if (result.exitCode == 0) {
        final accepted = await _acceptIfNonEmpty(targetPath);
        if (accepted != null) return accepted;
      }
    }
    return null;
  }

  // Gene - Oct, 27, 2026: Added captureRectBytes for capturing arbitrary screen rectangles for panoramic scrolling capture.
  // Gene - Dec, 02, 2026: Added Linux grim/maim fallback for captureRectBytes when the native channel is absent.
  // Old implementation:
  // Future<Uint8List?> captureRectBytes(
  //   Rect rect, {
  //   double devicePixelRatio = 1.0,
  // }) async {
  //   final x = rect.left * devicePixelRatio;
  //   final y = rect.top * devicePixelRatio;
  //   final w = rect.width * devicePixelRatio;
  //   final h = rect.height * devicePixelRatio;
  //
  //   try {
  //     final bytes = await _channel.invokeMethod<Uint8List>('captureRect', {
  //       'x': x,
  //       'y': y,
  //       'width': w,
  //       'height': h,
  //     });
  //     return bytes;
  //   } catch (e) {
  //     debugPrint('SnipSnap captureRect error: $e');
  //     return null;
  //   }
  // }
  // Gene - Dec, 2, 2026: try the MethodChannel first so tests and future Linux handlers work, and only fall back to grim/maim on Linux when the plugin isn't registered
  // Future<Uint8List?> captureRectBytes(
  //   Rect rect, {
  //   double devicePixelRatio = 1.0,
  // }) async {
  //   final x = rect.left * devicePixelRatio;
  //   final y = rect.top * devicePixelRatio;
  //   final w = rect.width * devicePixelRatio;
  //   final h = rect.height * devicePixelRatio;
  //
  //   if (Platform.isLinux) {
  //     final rx = x.round();
  //     final ry = y.round();
  //     final rw = w.round().clamp(1, 32768);
  //     final rh = h.round().clamp(1, 32768);
  //     final commands = _isLinuxWayland
  //         ? <(String, List<String>)>[
  //             ('grim', ['-g', '$rx,$ry ${rw}x$rh', '-']),
  //             ('maim', ['-g', '${rw}x$rh+$rx+$ry']),
  //           ]
  //         : <(String, List<String>)>[
  //             ('maim', ['-g', '${rw}x$rh+$rx+$ry']),
  //             ('grim', ['-g', '$rx,$ry ${rw}x$rh', '-']),
  //           ];
  //     for (final (cmd, args) in commands) {
  //       final res = await _tryRunLinux(cmd, args, binaryStdout: true);
  //       if (res != null && res.exitCode == 0 && res.stdout is List<int>) {
  //         final bytes = Uint8List.fromList(res.stdout as List<int>);
  //         if (bytes.isNotEmpty) return bytes;
  //       }
  //     }
  //     return null;
  //   }
  //
  //   try {
  //     final bytes = await _channel.invokeMethod<Uint8List>('captureRect', {
  //       'x': x,
  //       'y': y,
  //       'width': w,
  //       'height': h,
  //     });
  //     return bytes;
  //   } catch (e) {
  //     debugPrint('SnipSnap captureRect error: $e');
  //     return null;
  //   }
  // }
  // Gene - Dec, 26, 2026: add logicalPoints option for unscaled Quartz point captures
  // Old implementation:
  // Future<Uint8List?> captureRectBytes(
  //   Rect rect, {
  //   double devicePixelRatio = 1.0,
  // }) async {
  //   final x = rect.left * devicePixelRatio;
  //   final y = rect.top * devicePixelRatio;
  //   final w = rect.width * devicePixelRatio;
  //   final h = rect.height * devicePixelRatio;
  //
  //   try {
  //     final bytes = await _channel.invokeMethod<Uint8List>('captureRect', {
  //       'x': x,
  //       'y': y,
  //       'width': w,
  //       'height': h,
  //     });
  Future<Uint8List?> captureRectBytes(
    Rect rect, {
    double devicePixelRatio = 1.0,
    bool logicalPoints = false,
  }) async {
    final x = logicalPoints ? rect.left : rect.left * devicePixelRatio;
    final y = logicalPoints ? rect.top : rect.top * devicePixelRatio;
    final w = logicalPoints ? rect.width : rect.width * devicePixelRatio;
    final h = logicalPoints ? rect.height : rect.height * devicePixelRatio;

    try {
      final bytes = await _channel.invokeMethod<Uint8List>('captureRect', {
        'x': x,
        'y': y,
        'width': w,
        'height': h,
        if (logicalPoints) 'logicalPoints': true,
      });
      return bytes;
    } on MissingPluginException {
      // Gene - Dec, 26, 2026: respect OS test overrides before Linux CLI fallback
      // if (!Platform.isLinux) return null;
      if (!Platform.isLinux || _isMacOS || _isWindows) return null;
      final rx = x.round();
      final ry = y.round();
      final rw = w.round().clamp(1, 32768);
      final rh = h.round().clamp(1, 32768);
      final commands = _isLinuxWayland
          ? <(String, List<String>)>[
              ('grim', ['-g', '$rx,$ry ${rw}x$rh', '-']),
              ('maim', ['-g', '${rw}x$rh+$rx+$ry']),
            ]
          : <(String, List<String>)>[
              ('maim', ['-g', '${rw}x$rh+$rx+$ry']),
              ('grim', ['-g', '$rx,$ry ${rw}x$rh', '-']),
            ];
      for (final (cmd, args) in commands) {
        final res = await _tryRunLinux(cmd, args, binaryStdout: true);
        if (res != null && res.exitCode == 0 && res.stdout is List<int>) {
          final bytes = Uint8List.fromList(res.stdout as List<int>);
          if (bytes.isNotEmpty) return bytes;
        }
      }
      return null;
    } catch (e) {
      debugPrint('SnipSnap captureRect error: $e');
      return null;
    }
  }

  // Gene - Dec, 26, 2026: re-capture a recorded LastCaptureRegion to a PNG file
  Future<String?> captureRegionToFile(LastCaptureRegion region) async {
    if (!region.isValid) return null;
    // Gene - Dec, 26, 2026: route Linux repeat region capture through LinuxMediaService
    if (_isLinux) {
      final path = await createCaptureOutputPath(prefix: 'snipsnap');
      return _linuxMedia.captureRegionToFile(region, path);
    }
    final bytes = await captureRectBytes(
      region.toRect(),
      logicalPoints:
          region.coordinateSpace == CaptureCoordinateSpace.quartzPoints,
    );
    if (bytes == null || bytes.isEmpty) return null;
    try {
      final path = await createCaptureOutputPath(prefix: 'snipsnap');
      await File(path).writeAsBytes(bytes, flush: true);
      return path;
    } catch (e) {
      debugPrint('SnipSnap captureRegionToFile error: $e');
      return null;
    }
  }

  // Gene - Dec, 26, 2026: query whether main app window is frontmost for quick-access routing
  Future<bool> isMainWindowFrontmost() async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on isMainWindowFrontmost
    // if (!(_isMacOS || _isWindows)) return true;
    if (!(_isMacOS || _isWindows || _isLinux)) return true;
    try {
      return await _channel.invokeMethod<bool>('isMainWindowFrontmost') ?? true;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('SnipSnap isMainWindowFrontmost error: $e');
      return true;
    }
  }

  // Gene - Oct, 27, 2026: Added scrolling capture callbacks and native HUD methods for panoramic scrolling capture.
  // Gene - Nov, 20, 2026: Extended scrolling callbacks with native Rust progress, completion payload, and error events.
  // Gene - Dec, 02, 2026: Made all native MethodChannel callback slots and dispatcher static so multiple CaptureService instances (e.g. MainScreen vs ShortcutService on Windows) share one registry instead of overwriting each other's handler.
  // Old implementation (instance-scoped fields clobbered the shared static _channel handler):
  // VoidCallback? _onScrollingDone;
  // VoidCallback? _onScrollingCancel;
  // ValueChanged<Map<String, dynamic>>? _onScrollingProgress;
  // ValueChanged<Map<String, dynamic>>? _onScrollingCompleted;
  // ValueChanged<String>? _onScrollingError;
  // ValueChanged<Map<String, dynamic>>? _onRecordingStopped;
  // VoidCallback? _onRecordingCancelled;
  // ValueChanged<bool>? _onRecordingStateChanged;
  // VoidCallback? _onRecordingRestartRequested;
  // ValueChanged<bool>? _onRecordingMicMutedChanged;
  // void Function(String action)? _onGlobalHotKey;
  // final Map<int, VideoPlayerListener> _videoPlayerListeners = {};
  static VoidCallback? _onScrollingDone;
  static VoidCallback? _onScrollingCancel;
  static ValueChanged<Map<String, dynamic>>? _onScrollingProgress;
  static ValueChanged<Map<String, dynamic>>? _onScrollingCompleted;
  static ValueChanged<String>? _onScrollingError;
  // Gene - Nov, 08, 2026: Added native screen recording HUD callbacks and screen recording / video processing channel methods.
  static ValueChanged<Map<String, dynamic>>? _onRecordingStopped;
  static VoidCallback? _onRecordingCancelled;
  static ValueChanged<bool>? _onRecordingStateChanged;
  // Gene - Nov, 13, 2026: Added native restart recording callback, audio mute state sync, and 60fps FlutterTexture video player listener registry.
  static VoidCallback? _onRecordingRestartRequested;
  static ValueChanged<bool>? _onRecordingMicMutedChanged;
  // Gene - Nov, 24, 2026: Native Win32 WM_HOTKEY and tray menu trigger callback.
  static void Function(String action)? _onGlobalHotKey;
  // Gene - Dec, 26, 2026: native callbacks for last capture region and quick-access actions
  static ValueChanged<LastCaptureRegion>? _onLastCaptureRegion;
  static void Function(String id, String action)? _onQuickAccessAction;
  // Gene - Dec, 26, 2026: add studio export progress callback slot
  static ValueChanged<double>? _onStudioExportProgress;
  static final Map<int, VideoPlayerListener> _videoPlayerListeners = {};

  // Gene - Dec, 26, 2026: clear _onStudioExportProgress alongside other callbacks
  // Old implementation:
  // static void clearCallbacks() {
  //   _onScrollingDone = null;
  //   _onScrollingCancel = null;
  //   _onScrollingProgress = null;
  //   _onScrollingCompleted = null;
  //   _onScrollingError = null;
  //   _onRecordingStopped = null;
  //   _onRecordingCancelled = null;
  //   _onRecordingStateChanged = null;
  //   _onRecordingRestartRequested = null;
  //   _onRecordingMicMutedChanged = null;
  //   _onGlobalHotKey = null;
  //   _onLastCaptureRegion = null;
  //   _onQuickAccessAction = null;
  //   _videoPlayerListeners.clear();
  // }
  static void clearCallbacks() {
    _onScrollingDone = null;
    _onScrollingCancel = null;
    _onScrollingProgress = null;
    _onScrollingCompleted = null;
    _onScrollingError = null;
    _onRecordingStopped = null;
    _onRecordingCancelled = null;
    _onRecordingStateChanged = null;
    _onRecordingRestartRequested = null;
    _onRecordingMicMutedChanged = null;
    _onGlobalHotKey = null;
    _onLastCaptureRegion = null;
    _onQuickAccessAction = null;
    _onStudioExportProgress = null;
    _videoPlayerListeners.clear();
  }

  @visibleForTesting
  static void resetNativeCallbacksForTesting() => clearCallbacks();

  void setGlobalHotKeyCallback(void Function(String action)? callback) {
    _onGlobalHotKey = callback;
    if (callback != null) {
      _channel.setMethodCallHandler(_handleNativeMethodCall);
    }
  }

  // Gene - Dec, 26, 2026: register callbacks for native last-region updates and quick-access actions
  void setLastCaptureRegionCallback(ValueChanged<LastCaptureRegion>? callback) {
    _onLastCaptureRegion = callback;
    if (callback != null) {
      _channel.setMethodCallHandler(_handleNativeMethodCall);
    }
  }

  void setQuickAccessActionCallback(
    void Function(String id, String action)? callback,
  ) {
    _onQuickAccessAction = callback;
    if (callback != null) {
      _channel.setMethodCallHandler(_handleNativeMethodCall);
    }
  }

  // Gene - Dec, 26, 2026: register callback for native studio export progress events
  void setStudioExportProgressCallback(ValueChanged<double>? callback) {
    _onStudioExportProgress = callback;
    if (callback != null) {
      _channel.setMethodCallHandler(_handleNativeMethodCall);
    }
  }

  // Old implementation:
  // void setScrollingCallbacks({VoidCallback? onDone, VoidCallback? onCancel}) {
  //   _onScrollingDone = onDone;
  //   _onScrollingCancel = onCancel;
  //   _channel.setMethodCallHandler(_handleNativeMethodCall);
  // }
  void setScrollingCallbacks({
    VoidCallback? onDone,
    VoidCallback? onCancel,
    ValueChanged<Map<String, dynamic>>? onProgress,
    ValueChanged<Map<String, dynamic>>? onCompleted,
    ValueChanged<String>? onError,
  }) {
    _onScrollingDone = onDone;
    _onScrollingCancel = onCancel;
    _onScrollingProgress = onProgress;
    _onScrollingCompleted = onCompleted;
    _onScrollingError = onError;
    _channel.setMethodCallHandler(_handleNativeMethodCall);
  }

  // Gene - Nov, 13, 2026: Extended setRecordingCallbacks with onRestartRequested and onMicMutedChanged.
  // Old implementation:
  // void setRecordingCallbacks({
  //   ValueChanged<Map<String, dynamic>>? onStopped,
  //   VoidCallback? onCancelled,
  //   ValueChanged<bool>? onStateChanged,
  // }) {
  //   _onRecordingStopped = onStopped;
  //   _onRecordingCancelled = onCancelled;
  //   _onRecordingStateChanged = onStateChanged;
  //   _channel.setMethodCallHandler(_handleNativeMethodCall);
  // }
  void setRecordingCallbacks({
    ValueChanged<Map<String, dynamic>>? onStopped,
    VoidCallback? onCancelled,
    ValueChanged<bool>? onStateChanged,
    VoidCallback? onRestartRequested,
    ValueChanged<bool>? onMicMutedChanged,
  }) {
    _onRecordingStopped = onStopped;
    _onRecordingCancelled = onCancelled;
    _onRecordingStateChanged = onStateChanged;
    _onRecordingRestartRequested = onRestartRequested;
    _onRecordingMicMutedChanged = onMicMutedChanged;
    _channel.setMethodCallHandler(_handleNativeMethodCall);
  }

  void registerVideoPlayerListener(
    int textureId,
    VideoPlayerListener listener,
  ) {
    _videoPlayerListeners[textureId] = listener;
    _channel.setMethodCallHandler(_handleNativeMethodCall);
  }

  void unregisterVideoPlayerListener(int textureId) {
    _videoPlayerListeners.remove(textureId);
  }

  static Future<dynamic> _handleNativeMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'onScrollingDone':
        _onScrollingDone?.call();
      case 'onScrollingCancel':
        _onScrollingCancel?.call();
      // Gene - Nov, 20, 2026: Dispatch Rust native scrolling capture progress, completion, and error events.
      case 'onScrollingProgress':
        if (call.arguments is Map) {
          _onScrollingProgress?.call(
            Map<String, dynamic>.from(call.arguments as Map),
          );
        }
      case 'onScrollingCompleted':
        final map = call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : <String, dynamic>{};
        _onScrollingCompleted?.call(map);
      case 'onScrollingError':
        final msg = call.arguments is Map
            ? ((call.arguments as Map)['message'] as String?) ??
                  'Scrolling capture failed'
            : 'Scrolling capture failed';
        _onScrollingError?.call(msg);
      // Gene - Nov, 13, 2026: Always forward onRecordingStopped even when arguments are null so ScreenRecordingController resets top-bar recording state on failure.
      // Old implementation:
      // case 'onRecordingStopped':
      //   if (call.arguments is Map) {
      //     final map = Map<String, dynamic>.from(call.arguments as Map);
      //     _onRecordingStopped?.call(map);
      //   }
      case 'onRecordingStopped':
        final map = call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : <String, dynamic>{};
        _onRecordingStopped?.call(map);
      case 'onRecordingCancelled':
        _onRecordingCancelled?.call();
      case 'onRecordingRestartRequested':
        _onRecordingRestartRequested?.call();
      case 'onRecordingMicMutedChanged':
        if (call.arguments is Map) {
          final muted = (call.arguments as Map)['isMuted'] == true;
          _onRecordingMicMutedChanged?.call(muted);
        }
      case 'onRecordingStateChanged':
        if (call.arguments is Map) {
          final isPaused = (call.arguments as Map)['isPaused'] == true;
          _onRecordingStateChanged?.call(isPaused);
        }
      // Gene - Nov, 24, 2026: Dispatch native Windows WM_HOTKEY / tray actions directly to ShortcutService listener.
      case 'onGlobalHotKey':
        if (call.arguments is Map) {
          final action = (call.arguments as Map)['action'] as String?;
          if (action != null && action.isNotEmpty) {
            _onGlobalHotKey?.call(action);
          }
        }
      case 'onVideoPlayerProgress':
        if (call.arguments is Map) {
          final args = call.arguments as Map;
          final textureId = (args['textureId'] as num?)?.toInt();
          final positionMs = (args['positionMs'] as num?)?.toInt() ?? 0;
          final isPlaying = args['isPlaying'] == true;
          if (textureId != null) {
            _videoPlayerListeners[textureId]?.onProgress?.call(
              positionMs,
              isPlaying,
            );
          }
        }
      case 'onVideoPlayerCompleted':
        if (call.arguments is Map) {
          final textureId = ((call.arguments as Map)['textureId'] as num?)
              ?.toInt();
          if (textureId != null) {
            _videoPlayerListeners[textureId]?.onCompleted?.call();
          }
        }
      // Gene - Dec, 26, 2026: forward native last-capture region and quick-access overlay actions
      case 'onLastCaptureRegion':
        if (call.arguments is Map) {
          final region = LastCaptureRegion.fromChannelMap(
            call.arguments as Map,
          );
          if (region != null) {
            _onLastCaptureRegion?.call(region);
          }
        }
      case 'onQuickAccessAction':
        if (call.arguments is Map) {
          final map = call.arguments as Map;
          final id = map['id'];
          final action = map['action'];
          if (id is String &&
              id.isNotEmpty &&
              action is String &&
              action.isNotEmpty) {
            _onQuickAccessAction?.call(id, action);
          }
        }
      // Gene - Dec, 26, 2026: route native video studio export progress events
      case 'onStudioExportProgress':
        if (call.arguments is Map) {
          final rawProgress = (call.arguments as Map)['progress'];
          if (rawProgress is num && rawProgress.isFinite) {
            final progress = rawProgress.toDouble().clamp(0.0, 1.0);
            _onStudioExportProgress?.call(progress);
          }
        }
    }
  }

  // Gene - Nov, 13, 2026: Added main window show/hide, audio input enumeration, microphone permissions, and live mic mute channel helpers.
  Future<void> setMainWindowVisible(bool visible) async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on setMainWindowVisible
    // if (!Platform.isMacOS && !Platform.isWindows) return;
    if (!(_isMacOS || _isWindows || _isLinux)) return;
    try {
      await _channel.invokeMethod<void>('setMainWindowVisible', {
        'visible': visible,
      });
    } catch (e) {
      debugPrint('SnipSnap setMainWindowVisible error: $e');
    }
  }

  Future<List<AudioInputDevice>> listAudioInputDevices() async {
    // Gene - Dec, 26, 2026: route Linux audio input discovery through LinuxMediaService
    // if (!Platform.isMacOS && !Platform.isWindows) return const [];
    if (_isLinux) return _linuxMedia.listAudioInputDevices();
    if (!(_isMacOS || _isWindows)) return const [];
    try {
      final res = await _channel.invokeMethod<List<dynamic>>(
        'listAudioInputDevices',
      );
      if (res == null) return const [];
      return res
          .whereType<Map<dynamic, dynamic>>()
          .map(AudioInputDevice.fromMap)
          .where((d) => d.id.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('SnipSnap listAudioInputDevices error: $e');
      return const [];
    }
  }

  Future<bool> hasMicrophonePermission() async {
    if (!Platform.isMacOS) return true;
    try {
      return await _channel.invokeMethod<bool>('microphoneAuthorized') ?? true;
    } on MissingPluginException catch (_) {
      return true;
    } catch (e) {
      debugPrint('SnipSnap microphoneAuthorized error: $e');
      return true;
    }
  }

  Future<bool> requestMicrophonePermission() async {
    if (!Platform.isMacOS) return true;
    try {
      return await _channel.invokeMethod<bool>('requestMicrophoneAccess') ??
          true;
    } on MissingPluginException catch (_) {
      return true;
    } catch (e) {
      debugPrint('SnipSnap requestMicrophoneAccess error: $e');
      return true;
    }
  }

  // Gene - Dec, 26, 2026: add camera device listing and permission channel methods
  Future<List<VideoInputDevice>> listVideoInputDevices() async {
    // Gene - Dec, 26, 2026: route Linux video input discovery through LinuxMediaService
    if (_isLinux) return _linuxMedia.listVideoInputDevices();
    if (!(_isMacOS || _isWindows)) return const [];
    try {
      final res = await _channel.invokeMethod<List<dynamic>>(
        'listVideoInputDevices',
      );
      if (res == null) return const [];
      return res
          .whereType<Map<dynamic, dynamic>>()
          .map(VideoInputDevice.fromMap)
          .where((d) => d.id.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('SnipSnap listVideoInputDevices error: $e');
      return const [];
    }
  }

  Future<bool> cameraAuthorized() async {
    if (!(_isMacOS || _isWindows)) return true;
    try {
      return await _channel.invokeMethod<bool>('cameraAuthorized') ?? true;
    } on MissingPluginException catch (_) {
      return true;
    } catch (e) {
      debugPrint('SnipSnap cameraAuthorized error: $e');
      return false;
    }
  }

  Future<bool> requestCameraAccess() async {
    if (!(_isMacOS || _isWindows)) return true;
    try {
      return await _channel.invokeMethod<bool>('requestCameraAccess') ?? false;
    } catch (e) {
      debugPrint('SnipSnap requestCameraAccess error: $e');
      return false;
    }
  }

  Future<bool> setRecordingMicrophoneMuted(bool muted) async {
    try {
      return await _channel.invokeMethod<bool>('setRecordingMicrophoneMuted', {
            'muted': muted,
          }) ??
          false;
    } catch (e) {
      debugPrint('SnipSnap setRecordingMicrophoneMuted error: $e');
      return false;
    }
  }

  // Gene - Nov, 13, 2026: Extended startScreenRecording with 60fps default, microphone device ID, system audio, cursor, click highlight, and 3-2-1 countdown.
  // Old implementation:
  // Future<bool> startScreenRecording({
  //   required String targetPath,
  //   required String thumbnailPath,
  //   required bool fullScreen,
  //   Rect? region,
  //   int fps = 30,
  //   bool recordAudio = false,
  // }) async {
  //   try {
  //     final ok = await _channel.invokeMethod<bool>('startScreenRecording', {
  //       'targetPath': targetPath,
  //       'thumbnailPath': thumbnailPath,
  //       'fullScreen': fullScreen,
  //       'x': region?.left ?? 0.0,
  //       'y': region?.top ?? 0.0,
  //       'width': region?.width ?? 0.0,
  //       'height': region?.height ?? 0.0,
  //       'fps': fps,
  //       'recordAudio': recordAudio,
  //     });
  //     return ok ?? false;
  //   } catch (e) {
  //     debugPrint('SnipSnap startScreenRecording error: $e');
  //     return false;
  //   }
  // }
  // Gene - Dec, 26, 2026: forward opt-in recordKeystrokes flag to native recording
  // Old implementation:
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
  //   try {
  //     final ok = await _channel.invokeMethod<bool>('startScreenRecording', {
  //       'targetPath': targetPath,
  //       'thumbnailPath': thumbnailPath,
  //       'fullScreen': fullScreen,
  //       'x': region?.left ?? 0.0,
  //       'y': region?.top ?? 0.0,
  //       'width': region?.width ?? 0.0,
  //       'height': region?.height ?? 0.0,
  //       'fps': fps,
  //       'recordAudio': recordAudio,
  //       'microphoneDeviceId': ?microphoneDeviceId,
  //       'recordSystemAudio': recordSystemAudio,
  //       'recordCursor': recordCursor,
  //       'highlightClicks': highlightClicks,
  //       'countdownSeconds': countdownSeconds,
  //     });
  //     return ok ?? false;
  //   } catch (e) {
  //     debugPrint('SnipSnap startScreenRecording error: $e');
  //     return false;
  //   }
  // }
  // Gene - Dec, 26, 2026: forward webcam options to native screen recording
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
  //   try {
  //     final ok = await _channel.invokeMethod<bool>('startScreenRecording', {
  //       'targetPath': targetPath,
  //       'thumbnailPath': thumbnailPath,
  //       'fullScreen': fullScreen,
  //       'x': region?.left ?? 0.0,
  //       'y': region?.top ?? 0.0,
  //       'width': region?.width ?? 0.0,
  //       'height': region?.height ?? 0.0,
  //       'fps': fps,
  //       'recordAudio': recordAudio,
  //       'microphoneDeviceId': ?microphoneDeviceId,
  //       'recordSystemAudio': recordSystemAudio,
  //       'recordCursor': recordCursor,
  //       'highlightClicks': highlightClicks,
  //       'countdownSeconds': countdownSeconds,
  //       'recordKeystrokes': recordKeystrokes,
  //     });
  //     return ok ?? false;
  //   } catch (e) {
  //     debugPrint('SnipSnap startScreenRecording error: $e');
  //     return false;
  //   }
  // }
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
    // Gene - Dec, 26, 2026: route Linux screen recording start through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.startScreenRecording(
        targetPath: targetPath,
        thumbnailPath: thumbnailPath,
        areaRect: fullScreen ? null : region,
        fps: fps,
        recordMic: recordAudio,
        micDeviceId: microphoneDeviceId,
        recordSystemAudio: recordSystemAudio,
        recordWebcam: recordWebcam,
        webcamDeviceId: webcamDeviceId,
        webcamTargetPath: webcamTargetPath,
        webcamMirrored: webcamMirrored,
      );
    }
    try {
      final ok = await _channel.invokeMethod<bool>('startScreenRecording', {
        'targetPath': targetPath,
        'thumbnailPath': thumbnailPath,
        'fullScreen': fullScreen,
        'x': region?.left ?? 0.0,
        'y': region?.top ?? 0.0,
        'width': region?.width ?? 0.0,
        'height': region?.height ?? 0.0,
        'fps': fps,
        'recordAudio': recordAudio,
        // Gene - Nov, 13, 2026: Use null-aware map element syntax per Dart 3.8 lint rule.
        // Old implementation:
        // if (microphoneDeviceId != null)
        //   'microphoneDeviceId': microphoneDeviceId,
        'microphoneDeviceId': ?microphoneDeviceId,
        'recordSystemAudio': recordSystemAudio,
        'recordCursor': recordCursor,
        'highlightClicks': highlightClicks,
        'countdownSeconds': countdownSeconds,
        'recordKeystrokes': recordKeystrokes,
        'recordWebcam': recordWebcam,
        if (webcamDeviceId != null && webcamDeviceId.isNotEmpty)
          'webcamDeviceId': webcamDeviceId,
        if (webcamTargetPath != null && webcamTargetPath.isNotEmpty)
          'webcamTargetPath': webcamTargetPath,
        'webcamMirrored': webcamMirrored,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint('SnipSnap startScreenRecording error: $e');
      return false;
    }
  }

  Future<bool> pauseScreenRecording() async {
    // Gene - Dec, 26, 2026: route Linux recording pause through LinuxMediaService
    if (_isLinux) return _linuxMedia.pauseScreenRecording();
    try {
      final ok = await _channel.invokeMethod<bool>('pauseScreenRecording');
      return ok ?? false;
    } catch (e) {
      debugPrint('SnipSnap pauseScreenRecording error: $e');
      return false;
    }
  }

  Future<bool> resumeScreenRecording() async {
    // Gene - Dec, 26, 2026: route Linux recording resume through LinuxMediaService
    if (_isLinux) return _linuxMedia.resumeScreenRecording();
    try {
      final ok = await _channel.invokeMethod<bool>('resumeScreenRecording');
      return ok ?? false;
    } catch (e) {
      debugPrint('SnipSnap resumeScreenRecording error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> stopScreenRecording() async {
    // Gene - Dec, 26, 2026: route Linux recording stop through LinuxMediaService
    if (_isLinux) return _linuxMedia.stopScreenRecording();
    try {
      final res = await _channel.invokeMethod<dynamic>('stopScreenRecording');
      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } catch (e) {
      debugPrint('SnipSnap stopScreenRecording error: $e');
    }
    return null;
  }

  // Gene - Nov, 24, 2026: Forward restoreWindow flag so restartRecording does not pop the main window open mid-restart; add Windows hotkey, theme, Desktop folder, tray, and video-handle release helpers.
  // Old implementation:
  // Future<void> cancelScreenRecording() async {
  //   try {
  //     await _channel.invokeMethod<void>('cancelScreenRecording');
  //   } catch (e) {
  //     debugPrint('SnipSnap cancelScreenRecording error: $e');
  //   }
  // }
  Future<void> cancelScreenRecording({bool restoreWindow = true}) async {
    // Gene - Dec, 26, 2026: route Linux recording cancel through LinuxMediaService
    if (_isLinux) {
      await _linuxMedia.cancelScreenRecording();
      return;
    }
    try {
      await _channel.invokeMethod<void>('cancelScreenRecording', {
        'restoreWindow': restoreWindow,
      });
    } catch (e) {
      debugPrint('SnipSnap cancelScreenRecording error: $e');
    }
  }

  Future<void> releaseVideoPlayersForPath(String filePath) async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on releaseVideoPlayersForPath
    // if (!_isWindows || filePath.isEmpty) return;
    if ((!_isWindows && !_isLinux) || filePath.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('releaseVideoPlayersForPath', {
        'filePath': filePath,
      });
    } on MissingPluginException {
      // Ignore in headless tests without platform plugin.
    } catch (e) {
      debugPrint('SnipSnap releaseVideoPlayersForPath error: $e');
    }
  }

  Future<void> setWindowTheme({required bool darkMode}) async {
    // Gene - Dec, 26, 2026: include macOS so quick-access overlay cards update theme live
    // if (!_isWindows) return;
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on setWindowTheme
    // if (!(_isMacOS || _isWindows)) return;
    if (!(_isMacOS || _isWindows || _isLinux)) return;
    try {
      await _channel.invokeMethod<void>('setWindowTheme', {
        'darkMode': darkMode,
      });
    } on MissingPluginException {
      // Ignore in headless tests without platform plugin.
    } catch (e) {
      debugPrint('SnipSnap setWindowTheme error: $e');
    }
  }

  Future<String?> getKnownDesktopPath() async {
    if (!_isWindows) return null;
    try {
      final path = await _channel.invokeMethod<String?>('getKnownDesktopPath');
      if (path != null && path.isNotEmpty) {
        return path;
      }
    } on MissingPluginException {
      return null;
    } catch (e) {
      debugPrint('SnipSnap getKnownDesktopPath error: $e');
    }
    return null;
  }

  Future<void> setCloseToTray(bool enabled) async {
    // Gene - Dec, 20, 2026: forward setCloseToTray on macOS as well as Windows
    // if (!_isWindows) return;
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on setCloseToTray
    // if (!_isWindows && !_isMacOS) return;
    if (!(_isMacOS || _isWindows || _isLinux)) return;
    try {
      await _channel.invokeMethod<void>('setCloseToTray', {'enabled': enabled});
    } on MissingPluginException {
      // Ignore in headless tests without platform plugin.
    } catch (e) {
      debugPrint('SnipSnap setCloseToTray error: $e');
    }
  }

  Future<List<String>> registerWindowsHotKeys(
    List<Map<String, Object>> entries,
  ) async {
    final res = await _channel.invokeMethod<List<dynamic>>(
      'registerWindowsHotKeys',
      {'entries': entries},
    );
    if (res == null) return const [];
    return res.whereType<String>().toList();
  }

  Future<void> unregisterWindowsHotKeys() async {
    await _channel.invokeMethod<void>('unregisterWindowsHotKeys');
  }

  Future<String?> extractVideoFrame({
    required String videoPath,
    required int timestampMs,
    required String targetPath,
  }) async {
    // Gene - Dec, 26, 2026: route Linux frame extraction through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.extractVideoFrame(
        videoPath: videoPath,
        timestampMs: timestampMs,
        outputPath: targetPath,
      );
    }
    try {
      final saved = await _channel.invokeMethod<String?>('extractVideoFrame', {
        'videoPath': videoPath,
        'timestampMs': timestampMs,
        'targetPath': targetPath,
      });
      if (saved != null &&
          await File(saved).exists() &&
          await File(saved).length() > 0) {
        return saved;
      }
    } catch (e) {
      debugPrint('SnipSnap extractVideoFrame error: $e');
    }
    return null;
  }

  Future<String?> trimVideo({
    required String videoPath,
    required int startMs,
    required int endMs,
    required String targetPath,
  }) async {
    // Gene - Dec, 26, 2026: route Linux video trim through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.trimVideo(
        videoPath: videoPath,
        startMs: startMs,
        endMs: endMs,
        outputPath: targetPath,
      );
    }
    try {
      final saved = await _channel.invokeMethod<String?>('trimVideo', {
        'videoPath': videoPath,
        'startMs': startMs,
        'endMs': endMs,
        'targetPath': targetPath,
      });
      if (saved != null &&
          await File(saved).exists() &&
          await File(saved).length() > 0) {
        return saved;
      }
    } catch (e) {
      debugPrint('SnipSnap trimVideo error: $e');
    }
    return null;
  }

  // Gene - Nov, 13, 2026: Added Snagit middle-segment cutVideo, animated GIF export (native ImageIO / isolate GifEncoder fallback), and 60fps FlutterTexture video player channel methods.
  Future<({String filePath, int durationMs})?> cutVideo({
    required String videoPath,
    required int cutStartMs,
    required int cutEndMs,
    required String targetPath,
  }) async {
    // Gene - Dec, 26, 2026: route Linux video cut through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.cutVideo(
        videoPath: videoPath,
        cutStartMs: cutStartMs,
        cutEndMs: cutEndMs,
        outputPath: targetPath,
      );
    }
    try {
      final res = await _channel.invokeMethod<dynamic>('cutVideo', {
        'videoPath': videoPath,
        'cutStartMs': cutStartMs,
        'cutEndMs': cutEndMs,
        'targetPath': targetPath,
      });
      if (res is Map) {
        final path = res['filePath'] as String?;
        final durationMs = (res['durationMs'] as num?)?.toInt() ?? 0;
        if (path != null &&
            await File(path).exists() &&
            await File(path).length() > 0) {
          return (filePath: path, durationMs: durationMs);
        }
      } else if (res is String &&
          await File(res).exists() &&
          await File(res).length() > 0) {
        return (filePath: res, durationMs: 0);
      }
    } catch (e) {
      debugPrint('SnipSnap cutVideo error: $e');
    }
    return null;
  }

  Future<String?> exportVideoAsGif({
    required String videoPath,
    required String targetPath,
    required int startMs,
    required int endMs,
    int fps = 15,
    int maxWidth = 720,
  }) async {
    // Gene - Dec, 26, 2026: route Linux GIF export through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.exportVideoAsGif(
        videoPath: videoPath,
        outputPath: targetPath,
        startMs: startMs,
        endMs: endMs,
        fps: fps,
        maxWidth: maxWidth,
      );
    }
    try {
      final saved = await _channel.invokeMethod<String?>('exportVideoAsGif', {
        'videoPath': videoPath,
        'targetPath': targetPath,
        'startMs': startMs,
        'endMs': endMs,
        'fps': fps.clamp(5, 30),
        'maxWidth': maxWidth,
      });
      if (saved != null &&
          await File(saved).exists() &&
          await File(saved).length() > 0) {
        return saved;
      }
    } on MissingPluginException catch (_) {
      return await _exportGifFallback(
        videoPath: videoPath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
        fps: fps,
        maxWidth: maxWidth,
      );
    } on PlatformException catch (_) {
      return await _exportGifFallback(
        videoPath: videoPath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
        fps: fps,
        maxWidth: maxWidth,
      );
    } catch (e) {
      debugPrint('SnipSnap exportVideoAsGif error: $e');
    }
    return await _exportGifFallback(
      videoPath: videoPath,
      targetPath: targetPath,
      startMs: startMs,
      endMs: endMs,
      fps: fps,
      maxWidth: maxWidth,
    );
  }

  Future<String?> _exportGifFallback({
    required String videoPath,
    required String targetPath,
    required int startMs,
    required int endMs,
    required int fps,
    required int maxWidth,
  }) async {
    final safeFps = fps.clamp(5, 25);
    final rangeMs = (endMs - startMs).clamp(200, 120000);
    final stepMs = (1000 / safeFps).round().clamp(40, 500);
    final tempDir = await Directory.systemTemp.createTemp('snipsnap_gif_');
    final framePaths = <String>[];
    try {
      var idx = 0;
      for (var t = startMs; t <= endMs && idx < 300; t += stepMs) {
        final frameOut = p.join(tempDir.path, 'f_${idx++}.png');
        final extracted = await extractVideoFrame(
          videoPath: videoPath,
          timestampMs: t,
          targetPath: frameOut,
        );
        if (extracted != null) {
          framePaths.add(extracted);
        }
        if (rangeMs < stepMs) break;
      }
      if (framePaths.isEmpty) return null;
      final gifBytes = await compute(_encodePngFramesToGif, {
        'framePaths': framePaths,
        'fps': safeFps,
        'maxWidth': maxWidth,
      });
      if (gifBytes == null || gifBytes.isEmpty) return null;
      await File(targetPath).writeAsBytes(gifBytes, flush: true);
      return await _acceptIfNonEmpty(targetPath);
    } catch (e) {
      debugPrint('SnipSnap GIF fallback error: $e');
      return null;
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<NativeVideoPlayerInfo?> createVideoPlayer(String videoPath) async {
    try {
      final res = await _channel.invokeMethod<dynamic>('createVideoPlayer', {
        'videoPath': videoPath,
      });
      if (res is Map && res['textureId'] != null) {
        return NativeVideoPlayerInfo.fromMap(res);
      }
    } on MissingPluginException catch (_) {
      return null;
    } catch (e) {
      debugPrint('SnipSnap createVideoPlayer error: $e');
    }
    return null;
  }

  Future<void> playVideo(int textureId) async {
    try {
      await _channel.invokeMethod<void>('playVideo', {'textureId': textureId});
    } catch (_) {}
  }

  Future<void> pauseVideo(int textureId) async {
    try {
      await _channel.invokeMethod<void>('pauseVideo', {'textureId': textureId});
    } catch (_) {}
  }

  Future<void> seekVideo(int textureId, int positionMs) async {
    try {
      await _channel.invokeMethod<void>('seekVideo', {
        'textureId': textureId,
        'positionMs': positionMs,
      });
    } catch (_) {}
  }

  Future<void> setVideoVolume(int textureId, double volume) async {
    try {
      await _channel.invokeMethod<void>('setVideoVolume', {
        'textureId': textureId,
        'volume': volume.clamp(0.0, 1.0),
      });
    } catch (_) {}
  }

  Future<void> setVideoMuted(int textureId, bool muted) async {
    try {
      await _channel.invokeMethod<void>('setVideoMuted', {
        'textureId': textureId,
        'muted': muted,
      });
    } catch (_) {}
  }

  Future<void> setVideoSpeed(int textureId, double speed) async {
    try {
      await _channel.invokeMethod<void>('setVideoSpeed', {
        'textureId': textureId,
        'speed': speed.clamp(0.25, 4.0),
      });
    } catch (_) {}
  }

  Future<void> disposeVideoPlayer(int textureId) async {
    unregisterVideoPlayerListener(textureId);
    try {
      await _channel.invokeMethod<void>('disposeVideoPlayer', {
        'textureId': textureId,
      });
    } catch (_) {}
  }

  Future<void> showScrollingHud(Rect rect) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod('showScrollingHud', {
        'x': rect.left,
        'y': rect.top,
        'width': rect.width,
        'height': rect.height,
      });
    } catch (e) {
      debugPrint('SnipSnap showScrollingHud error: $e');
    }
  }

  Future<void> updateScrollingHud(int height, int frameCount) async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod('updateScrollingHud', {
        'height': height,
        'frameCount': frameCount,
      });
    } catch (e) {
      debugPrint('SnipSnap updateScrollingHud error: $e');
    }
  }

  Future<void> closeScrollingHud() async {
    if (!Platform.isMacOS) return;
    try {
      await _channel.invokeMethod('closeScrollingHud');
    } catch (e) {
      debugPrint('SnipSnap closeScrollingHud error: $e');
    }
  }

  // Gene - Nov, 20, 2026: Native macOS/Windows Rust snipsnap_core scrolling capture session controls.
  Future<bool> startScrollingCapture(
    Rect rect, {
    required String targetPath,
    int maxDimension = 16000,
    int axisMode = 0,
  }) async {
    if (!(Platform.isMacOS || Platform.isWindows)) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('startScrollingCapture', {
        'x': rect.left,
        'y': rect.top,
        'width': rect.width,
        'height': rect.height,
        'targetPath': targetPath,
        'maxDimension': maxDimension,
        'axisMode': axisMode,
      });
      return ok == true;
    } catch (e) {
      debugPrint('SnipSnap startScrollingCapture error: $e');
      return false;
    }
  }

  Future<void> setScrollingAutoMode(bool enabled) async {
    if (!(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('setScrollingAutoMode', {
        'enabled': enabled,
      });
    } catch (e) {
      debugPrint('SnipSnap setScrollingAutoMode error: $e');
    }
  }

  Future<void> pauseScrollingCapture() async {
    if (!(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('pauseScrollingCapture');
    } catch (e) {
      debugPrint('SnipSnap pauseScrollingCapture error: $e');
    }
  }

  Future<void> resumeScrollingCapture() async {
    if (!(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('resumeScrollingCapture');
    } catch (e) {
      debugPrint('SnipSnap resumeScrollingCapture error: $e');
    }
  }

  Future<void> finishScrollingCapture() async {
    if (!(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('finishScrollingCapture');
    } catch (e) {
      debugPrint('SnipSnap finishScrollingCapture error: $e');
    }
  }

  Future<void> cancelScrollingCapture() async {
    if (!(Platform.isMacOS || Platform.isWindows)) return;
    try {
      await _channel.invokeMethod<void>('cancelScrollingCapture');
    } catch (e) {
      debugPrint('SnipSnap cancelScrollingCapture error: $e');
    }
  }

  // Gene - Nov, 20, 2026: Native OS ImageIO / WIC fast RGBA->PNG and RGBA->JPEG encoders.
  static Future<bool> saveRgbaToPng({
    required Uint8List rgba,
    required int width,
    required int height,
    required String targetPath,
  }) async {
    if (!(Platform.isMacOS || Platform.isWindows)) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('saveRgbaToPng', {
        'bytes': rgba,
        'width': width,
        'height': height,
        'targetPath': targetPath,
      });
      return ok == true;
    } catch (e) {
      debugPrint('SnipSnap saveRgbaToPng error: $e');
      return false;
    }
  }

  static Future<Uint8List?> encodeRgbaToJpg({
    required Uint8List rgba,
    required int width,
    required int height,
    int quality = 90,
  }) async {
    if (!(Platform.isMacOS || Platform.isWindows)) return null;
    try {
      return await _channel.invokeMethod<Uint8List?>('encodeRgbaToJpg', {
        'bytes': rgba,
        'width': width,
        'height': height,
        'quality': quality.clamp(10, 100),
      });
    } catch (e) {
      debugPrint('SnipSnap encodeRgbaToJpg error: $e');
      return null;
    }
  }

  // Gene - Dec, 20, 2026: float an image in an always-on-top native pin window
  Future<String?> pinImageToScreen({
    required Uint8List pngBytes,
    String? title,
  }) async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on pinImageToScreen
    // if (!(_isMacOS || _isWindows) || pngBytes.isEmpty) return null;
    if (!(_isMacOS || _isWindows || _isLinux) || pngBytes.isEmpty) return null;
    try {
      final result = await _channel.invokeMethod<String?>('pinImage', {
        'bytes': pngBytes,
        if (title != null && title.isNotEmpty) 'title': title,
      });
      return (result != null && result.isNotEmpty) ? result : null;
    } catch (e) {
      debugPrint('SnipSnap pinImageToScreen error: $e');
      return null;
    }
  }

  Future<int> closeAllPins() async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on closeAllPins
    // if (!(_isMacOS || _isWindows)) return 0;
    if (!(_isMacOS || _isWindows || _isLinux)) return 0;
    try {
      return await _channel.invokeMethod<int>('closeAllPins') ?? 0;
    } catch (e) {
      debugPrint('SnipSnap closeAllPins error: $e');
      return 0;
    }
  }

  // Gene - Dec, 26, 2026: quick-access floating overlay MethodChannel helpers
  Future<bool> showQuickAccessOverlay({
    required String id,
    required String imagePath,
    required String title,
    required bool isDark,
    required int autoDismissSeconds,
    int maxVisibleCards = 3,
    String? initialBadge,
  }) async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on showQuickAccessOverlay
    // if (!(_isMacOS || _isWindows) || id.isEmpty || imagePath.isEmpty) {
    if (!(_isMacOS || _isWindows || _isLinux) ||
        id.isEmpty ||
        imagePath.isEmpty) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('showQuickAccessOverlay', {
            'id': id,
            'imagePath': imagePath,
            'title': title,
            'isDark': isDark,
            'autoDismissSeconds': autoDismissSeconds,
            'maxVisibleCards': maxVisibleCards,
            if (initialBadge != null && initialBadge.isNotEmpty)
              'initialBadge': initialBadge,
          }) ??
          false;
    } catch (e) {
      debugPrint('SnipSnap showQuickAccessOverlay error: $e');
      return false;
    }
  }

  Future<void> dismissQuickAccessOverlay(String id) async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on dismissQuickAccessOverlay
    // if (!(_isMacOS || _isWindows) || id.isEmpty) return;
    if (!(_isMacOS || _isWindows || _isLinux) || id.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('dismissQuickAccessOverlay', {
        'id': id,
      });
    } catch (e) {
      debugPrint('SnipSnap dismissQuickAccessOverlay error: $e');
    }
  }

  Future<void> dismissAllQuickAccessOverlays() async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on dismissAllQuickAccessOverlays
    // if (!(_isMacOS || _isWindows)) return;
    if (!(_isMacOS || _isWindows || _isLinux)) return;
    try {
      await _channel.invokeMethod<void>('dismissAllQuickAccessOverlays');
    } catch (e) {
      debugPrint('SnipSnap dismissAllQuickAccessOverlays error: $e');
    }
  }

  Future<void> showQuickAccessFeedback(String id, String message) async {
    // Gene - Dec, 26, 2026: allow Linux GTK3 runner on showQuickAccessFeedback
    // if (!(_isMacOS || _isWindows) || id.isEmpty || message.isEmpty) return;
    if (!(_isMacOS || _isWindows || _isLinux) ||
        id.isEmpty ||
        message.isEmpty) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('showQuickAccessFeedback', {
        'id': id,
        'message': message,
      });
    } catch (e) {
      debugPrint('SnipSnap showQuickAccessFeedback error: $e');
    }
  }

  // Gene - Dec, 26, 2026: native video studio export and cancellation channel methods
  Future<String?> exportStudioVideo(Map<String, dynamic> recipe) async {
    // Gene - Dec, 26, 2026: route Linux studio video export through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.exportStudioVideo(recipe);
    }
    if (!(_isMacOS || _isWindows)) return null;
    try {
      final saved = await _channel.invokeMethod<String?>(
        'exportStudioVideo',
        recipe,
      );
      return (saved != null && saved.isNotEmpty) ? saved : null;
    } catch (e) {
      debugPrint('SnipSnap exportStudioVideo error: $e');
      return null;
    }
  }

  Future<String?> exportStudioGif(Map<String, dynamic> recipe) async {
    // Gene - Dec, 26, 2026: route Linux studio GIF export through LinuxMediaService
    if (_isLinux) {
      return _linuxMedia.exportStudioGif(recipe);
    }
    if (!(_isMacOS || _isWindows)) return null;
    try {
      final saved = await _channel.invokeMethod<String?>(
        'exportStudioGif',
        recipe,
      );
      return (saved != null && saved.isNotEmpty) ? saved : null;
    } catch (e) {
      debugPrint('SnipSnap exportStudioGif error: $e');
      return null;
    }
  }

  Future<void> cancelStudioExport() async {
    // Gene - Dec, 26, 2026: route Linux studio export cancel through LinuxMediaService
    if (_isLinux) {
      await _linuxMedia.cancelStudioVideoExport();
      return;
    }
    if (!(_isMacOS || _isWindows)) return;
    try {
      await _channel.invokeMethod<void>('cancelStudioExport');
    } catch (e) {
      debugPrint('SnipSnap cancelStudioExport error: $e');
    }
  }
}
