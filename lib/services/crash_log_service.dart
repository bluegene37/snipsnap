// Gene - Dec, 01, 2026: Zero-overhead Dart/Flutter error logger and native breadcrumb forwarder for Windows/cross-platform crash diagnostics.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'storage_service.dart';

class CrashLogService {
  CrashLogService._();

  static const MethodChannel _channel = MethodChannel('snipsnap/capture');
  static const String _logFileName = 'dart_errors.log';
  static const String _prevLogFileName = 'dart_errors.prev.log';
  static const int _maxBreadcrumbs = 64;

  @visibleForTesting
  static Directory? debugLogsDirectoryOverride;

  @visibleForTesting
  static bool? debugIsWindowsOverride;

  @visibleForTesting
  static int debugMaxLogBytes = 512 * 1024;

  static bool get _isWindows => debugIsWindowsOverride ?? Platform.isWindows;

  static Directory? _cachedLogsDir;
  static bool _handlersInstalled = false;
  static final List<String> _breadcrumbs = <String>[];
  static Future<void> _writeChain = Future<void>.value();

  @visibleForTesting
  static List<String> get debugBreadcrumbs =>
      List<String>.unmodifiable(_breadcrumbs);

  @visibleForTesting
  static Future<void> resetForTesting() async {
    await _writeChain;
    debugLogsDirectoryOverride = null;
    debugIsWindowsOverride = null;
    debugMaxLogBytes = 512 * 1024;
    _cachedLogsDir = null;
    _handlersInstalled = false;
    _breadcrumbs.clear();
    _writeChain = Future<void>.value();
  }

  static Future<Directory> getLogsDirectory() async {
    final override = debugLogsDirectoryOverride;
    if (override != null) {
      if (!await override.exists()) {
        await override.create(recursive: true);
      }
      return override;
    }

    final cached = _cachedLogsDir;
    if (cached != null) {
      return cached;
    }

    Directory? resolved;
    if (_isWindows) {
      try {
        final nativeDir = await _channel.invokeMethod<String?>(
          'getCrashLogsDirectory',
        );
        if (nativeDir != null && nativeDir.trim().isNotEmpty) {
          resolved = Directory(nativeDir.trim());
        }
      } catch (_) {}

      if (resolved == null) {
        final localAppData = Platform.environment['LOCALAPPDATA'];
        if (localAppData != null && localAppData.trim().isNotEmpty) {
          resolved = Directory(p.join(localAppData.trim(), 'SnipSnap', 'logs'));
        }
      }
    }

    if (resolved == null) {
      try {
        final supportDir = await getApplicationSupportDirectory();
        resolved = Directory(p.join(supportDir.path, 'logs'));
      } catch (_) {}
    }

    resolved ??= Directory(
      p.join(Directory.systemTemp.path, 'SnipSnap', 'logs'),
    );

    try {
      if (!await resolved.exists()) {
        await resolved.create(recursive: true);
      }
    } catch (_) {}

    _cachedLogsDir = resolved;
    return resolved;
  }

  static void installHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;

    final previousFlutterOnError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      unawaited(
        recordError(
          details.exception,
          details.stack,
          source: 'flutter',
          context: details.context?.toDescription(),
        ),
      );
      if (previousFlutterOnError != null) {
        previousFlutterOnError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    final previousPlatformOnError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(recordError(error, stack, source: 'platform_dispatcher'));
      if (previousPlatformOnError != null) {
        return previousPlatformOnError(error, stack);
      }
      return false;
    };
  }

  static void recordBreadcrumb(String event) {
    final sanitized = event.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (sanitized.isEmpty) return;

    final entry = '${DateTime.now().toIso8601String()} $sanitized';
    if (_breadcrumbs.length >= _maxBreadcrumbs) {
      _breadcrumbs.removeAt(0);
    }
    _breadcrumbs.add(entry);

    if (_isWindows) {
      try {
        unawaited(
          _channel
              .invokeMethod<void>('recordNativeBreadcrumb', {
                'message': 'dart:$sanitized',
              })
              .catchError((Object _) {}),
        );
      } catch (_) {}
    }
  }

  static Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String source = 'dart',
    String? context,
  }) {
    final breadcrumbSnapshot = List<String>.from(_breadcrumbs);
    final timestamp = DateTime.now().toIso8601String();
    _writeChain = _writeChain
        .then(
          (_) => _writeErrorInternal(
            timestamp: timestamp,
            error: error,
            stack: stack,
            source: source,
            context: context,
            breadcrumbs: breadcrumbSnapshot,
          ),
        )
        .catchError((Object _) {});
    return _writeChain;
  }

  static Future<void> _writeErrorInternal({
    required String timestamp,
    required Object error,
    required StackTrace? stack,
    required String source,
    required String? context,
    required List<String> breadcrumbs,
  }) async {
    try {
      final dir = await getLogsDirectory();
      final logFile = File(p.join(dir.path, _logFileName));
      if (await logFile.exists() &&
          await logFile.length() >= debugMaxLogBytes) {
        final prevFile = File(p.join(dir.path, _prevLogFileName));
        if (await prevFile.exists()) {
          await prevFile.delete();
        }
        await logFile.rename(prevFile.path);
      }

      final buf = StringBuffer()
        ..writeln('=== SnipSnap Dart Error ===')
        ..writeln('Timestamp: $timestamp')
        ..writeln('Source:    $source');
      if (context != null && context.isNotEmpty) {
        buf.writeln('Context:   $context');
      }
      buf
        ..writeln('Error:     $error')
        ..writeln('Stack:')
        ..writeln((stack ?? StackTrace.current).toString().trimRight());
      if (breadcrumbs.isNotEmpty) {
        buf.writeln('Recent Breadcrumbs (${breadcrumbs.length}):');
        for (final crumb in breadcrumbs) {
          buf.writeln('  $crumb');
        }
      }
      buf.writeln();

      await logFile.writeAsString(
        buf.toString(),
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  static Future<bool> openLogsFolder() async {
    try {
      final dir = await getLogsDirectory();
      return await StorageService.openFolder(dir.path);
    } catch (_) {
      return false;
    }
  }
}
