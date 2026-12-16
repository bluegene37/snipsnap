import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
// Gene - Nov, 27, 2026: Import path for auto-cleaned temp file path in readClipboardImageBytes.
import 'package:path/path.dart' as p;

class ClipboardService {
  // Gene - Nov, 08, 2026: Added native MethodChannel for <5ms NSPasteboard / Win32 clipboard image copy, paste, and file copy without spawning osascript or powershell.exe.
  static const MethodChannel _channel = MethodChannel('snipsnap/capture');

  // Gene - Dec, 02, 2026: Linux Wayland/X11 clipboard helpers avoiding xclip stdout/stderr pipe hang and ProcessException abort on missing binaries.
  static bool get _isLinuxWayland {
    final waylandDisplay = Platform.environment['WAYLAND_DISPLAY'];
    if (waylandDisplay != null && waylandDisplay.isNotEmpty) return true;
    final sessionType = Platform.environment['XDG_SESSION_TYPE'];
    return sessionType != null && sessionType.toLowerCase() == 'wayland';
  }

  static Future<bool> _copyLinuxPngBytesWithWlCopy(Uint8List bytes) async {
    try {
      final proc = await Process.start('wl-copy', const [
        '--type',
        'image/png',
      ]);
      proc.stdin.add(bytes);
      await proc.stdin.close();
      return await proc.exitCode == 0;
    } on ProcessException {
      return false;
    } catch (e) {
      debugPrint('SnipSnap wl-copy error: $e');
      return false;
    }
  }

  static Future<bool> _copyLinuxPngBytesWithXclip(Uint8List bytes) async {
    try {
      // Redirect xclip stdout/stderr to /dev/null so the X11 selection owner
      // child does not keep Dart's pipes open and hang forever.
      final proc = await Process.start('sh', const [
        '-c',
        'xclip -selection clipboard -t image/png -i >/dev/null 2>&1',
      ]);
      proc.stdin.add(bytes);
      await proc.stdin.close();
      return await proc.exitCode == 0;
    } on ProcessException {
      return false;
    } catch (e) {
      debugPrint('SnipSnap xclip error: $e');
      return false;
    }
  }

  static Future<bool> _copyLinuxPngBytes(Uint8List bytes) async {
    if (_isLinuxWayland) {
      if (await _copyLinuxPngBytesWithWlCopy(bytes)) return true;
      return await _copyLinuxPngBytesWithXclip(bytes);
    }
    if (await _copyLinuxPngBytesWithXclip(bytes)) return true;
    return await _copyLinuxPngBytesWithWlCopy(bytes);
  }

  static Future<Uint8List?> _readLinuxClipboardPngBytes() async {
    final commands = _isLinuxWayland
        ? <(String, List<String>)>[
            ('wl-paste', ['--no-newline', '--type', 'image/png']),
            ('xclip', ['-selection', 'clipboard', '-t', 'image/png', '-o']),
          ]
        : <(String, List<String>)>[
            ('xclip', ['-selection', 'clipboard', '-t', 'image/png', '-o']),
            ('wl-paste', ['--no-newline', '--type', 'image/png']),
          ];

    for (final (cmd, args) in commands) {
      try {
        final result = await Process.run(cmd, args, stdoutEncoding: null);
        if (result.exitCode == 0 && result.stdout is List<int>) {
          final bytes = Uint8List.fromList(result.stdout as List<int>);
          if (bytes.isNotEmpty) return bytes;
        }
      } on ProcessException {
        continue;
      } catch (e) {
        debugPrint('SnipSnap Linux clipboard read ($cmd) error: $e');
      }
    }
    return null;
  }

  // Gene - Dec, 16, 2026: test override so marquee copy tests work on Linux without xclip or wl-copy
  @visibleForTesting
  static Future<bool> Function(Uint8List bytes)? debugCopyImageBytesOverride;

  /// Copies in-memory PNG [bytes] directly to the system clipboard.
  // Gene - Dec, 02, 2026: Added Linux wl-copy / hang-safe xclip support to copyImageBytesToClipboard.
  // Old implementation:
  // static Future<bool> copyImageBytesToClipboard(Uint8List bytes) async {
  //   try {
  //     if (Platform.isMacOS || Platform.isWindows) {
  //       final ok = await _channel.invokeMethod<bool>('copyImageToClipboard', {
  //         'bytes': bytes,
  //       });
  //       if (ok == true) return true;
  //     } else if (Platform.isLinux) {
  //       return await _copyLinuxPngBytes(bytes);
  //     }
  //   } on MissingPluginException catch (_) {
  //     // Fallback handled by file-based path when needed
  //   } catch (e) {
  //     debugPrint('SnipSnap native copyImageBytesToClipboard error: $e');
  //   }
  //   return false;
  // }
  // Gene - Dec, 16, 2026: check debugCopyImageBytesOverride before platform clipboard paths
  static Future<bool> copyImageBytesToClipboard(Uint8List bytes) async {
    final override = debugCopyImageBytesOverride;
    if (override != null) {
      return await override(bytes);
    }
    try {
      if (Platform.isMacOS || Platform.isWindows) {
        final ok = await _channel.invokeMethod<bool>('copyImageToClipboard', {
          'bytes': bytes,
        });
        if (ok == true) return true;
      } else if (Platform.isLinux) {
        return await _copyLinuxPngBytes(bytes);
      }
    } on MissingPluginException catch (_) {
      // Fallback handled by file-based path when needed
    } catch (e) {
      debugPrint('SnipSnap native copyImageBytesToClipboard error: $e');
    }
    return false;
  }

  /// Copies a PNG file at [filePath] to the system clipboard across macOS, Windows, and Linux
  static Future<bool> copyImageToClipboard(String filePath) async {
    try {
      // Gene - Nov, 08, 2026: Try native channel first on macOS and Windows for instant clipboard copy; fall back to subprocess only on MissingPluginException.
      // Old implementation:
      // if (Platform.isMacOS) {
      //   final escapedPath = filePath.replaceAll('"', '\\"');
      //   final script =
      //       'set the clipboard to (read (POSIX file "$escapedPath") as «class PNGf»)';
      //   final result = await Process.run('osascript', ['-e', script]);
      //   return result.exitCode == 0;
      // } else if (Platform.isWindows) {
      //   final winPath = filePath.replaceAll('/', '\\').replaceAll('"', '\\"');
      //   final script =
      //       'Add-Type -AssemblyName System.Windows.Forms,System.Drawing; [System.Windows.Forms.Clipboard]::SetImage([System.Drawing.Image]::FromFile("$winPath"))';
      //   final result = await Process.run('powershell', [
      //     '-NoProfile',
      //     '-Sta',
      //     '-Command',
      //     script,
      //   ]);
      //   return result.exitCode == 0;
      // }
      if (Platform.isMacOS) {
        try {
          final ok = await _channel.invokeMethod<bool>('copyImageToClipboard', {
            'filePath': filePath,
          });
          if (ok != null) return ok;
        } on MissingPluginException catch (_) {}
        final escapedPath = filePath.replaceAll('"', '\\"');
        final script =
            'set the clipboard to (read (POSIX file "$escapedPath") as «class PNGf»)';
        final result = await Process.run('osascript', ['-e', script]);
        return result.exitCode == 0;
      } else if (Platform.isWindows) {
        try {
          final ok = await _channel.invokeMethod<bool>('copyImageToClipboard', {
            'filePath': filePath,
          });
          if (ok != null) return ok;
        } on MissingPluginException catch (_) {}
        final winPath = filePath.replaceAll('/', '\\').replaceAll('"', '\\"');
        final script =
            'Add-Type -AssemblyName System.Windows.Forms,System.Drawing; [System.Windows.Forms.Clipboard]::SetImage([System.Drawing.Image]::FromFile("$winPath"))';
        // `-Sta`: the clipboard APIs need a single-threaded apartment, and
        // without it the copy throws instead of copying.
        final result = await Process.run('powershell', [
          '-NoProfile',
          '-Sta',
          '-Command',
          script,
        ]);
        return result.exitCode == 0;
      } else if (Platform.isLinux) {
        // Gene - Dec, 02, 2026: Use Wayland-first + hang-safe xclip helper so missing xclip falls back cleanly to wl-copy without throwing ProcessException or blocking on inherited pipes.
        // Old implementation:
        // final result = await Process.run('xclip', [
        //   '-selection',
        //   'clipboard',
        //   '-t',
        //   'image/png',
        //   '-i',
        //   filePath,
        // ]);
        // if (result.exitCode == 0) return true;
        // try {
        //   final proc = await Process.start('wl-copy', ['--type', 'image/png']);
        //   proc.stdin.add(await File(filePath).readAsBytes());
        //   await proc.stdin.close();
        //   return await proc.exitCode == 0;
        // } catch (e) {
        //   debugPrint('SnipSnap wl-copy error: $e');
        //   return false;
        // }
        final bytes = await File(filePath).readAsBytes();
        return await _copyLinuxPngBytes(bytes);
      } else {
        await Clipboard.setData(ClipboardData(text: filePath));
        return true;
      }
    } catch (e) {
      debugPrint('SnipSnap clipboard error: $e');
      return false;
    }
  }

  /// Copy text to clipboard
  static Future<void> copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }

  // Gene - Nov, 08, 2026: Added pasteImageFromClipboard and copyFileToClipboard for Cmd/Ctrl+V image paste and MP4 video file copy.
  /// Reads an image from the system clipboard and writes it as a PNG to [targetPath].
  /// Returns [targetPath] if an image was found and saved, or null otherwise.
  static Future<String?> pasteImageFromClipboard(String targetPath) async {
    try {
      if (Platform.isMacOS || Platform.isWindows) {
        final savedPath = await _channel.invokeMethod<String?>(
          'pasteImageFromClipboard',
          {'targetPath': targetPath},
        );
        if (savedPath != null &&
            await File(savedPath).exists() &&
            await File(savedPath).length() > 0) {
          return savedPath;
        }
      } else if (Platform.isLinux) {
        // Gene - Dec, 02, 2026: Support Cmd/Ctrl+V image paste on Linux via wl-paste / xclip.
        final bytes = await _readLinuxClipboardPngBytes();
        if (bytes != null && bytes.isNotEmpty) {
          await File(targetPath).writeAsBytes(bytes, flush: true);
          return targetPath;
        }
      }
    } on MissingPluginException catch (_) {
      // Fallback below
    } catch (e) {
      debugPrint('SnipSnap pasteImageFromClipboard error: $e');
    }
    return null;
  }

  // Gene - Nov, 27, 2026: Added readClipboardImageBytes using an auto-cleaned system temp file so pasting onto the active canvas never creates orphan files in Captures.
  /// Reads an image from the system clipboard as PNG bytes without leaving any
  /// capture file behind in the library directory.
  static Future<Uint8List?> readClipboardImageBytes() async {
    final tempPath = p.join(
      Directory.systemTemp.path,
      'snipsnap_clip_${DateTime.now().microsecondsSinceEpoch}.png',
    );
    String? savedPath;
    try {
      savedPath = await pasteImageFromClipboard(tempPath);
      if (savedPath == null) return null;
      final file = File(savedPath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (e) {
      debugPrint('SnipSnap readClipboardImageBytes error: $e');
      return null;
    } finally {
      for (final path in <String?>{tempPath, savedPath}) {
        if (path == null) continue;
        try {
          final file = File(path);
          if (await file.exists()) {
            await file.delete();
          }
        } catch (_) {}
      }
    }
  }

  /// Copies a file URL (such as an `.mp4` screen recording) to the system clipboard.
  static Future<bool> copyFileToClipboard(String filePath) async {
    try {
      if (Platform.isMacOS || Platform.isWindows) {
        final ok = await _channel.invokeMethod<bool>('copyFileToClipboard', {
          'filePath': filePath,
        });
        if (ok == true) return true;
      }
      await Clipboard.setData(ClipboardData(text: filePath));
      return true;
    } catch (e) {
      debugPrint('SnipSnap copyFileToClipboard error: $e');
      return false;
    }
  }
}
