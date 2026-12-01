// Gene - Dec, 01, 2026: Unit tests for CrashLogService logging, rotation, breadcrumbs, and Windows channel lookup.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/services/crash_log_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('snipsnap/capture');
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_crash_log_test_');
    await CrashLogService.resetForTesting();
    CrashLogService.debugIsWindowsOverride = false;
    CrashLogService.debugLogsDirectoryOverride = tempDir;
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await CrashLogService.resetForTesting();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'recordError writes timestamp, source, context, stack trace, and breadcrumbs',
    () async {
      CrashLogService.recordBreadcrumb('capture:start');
      CrashLogService.recordBreadcrumb('capture:done');

      await CrashLogService.recordError(
        StateError('simulated capture failure'),
        StackTrace.current,
        source: 'unitTest',
        context: 'after-capture',
      );

      final logFile = File(
        '${tempDir.path}${Platform.pathSeparator}dart_errors.log',
      );
      expect(logFile.existsSync(), isTrue);

      final contents = await logFile.readAsString();
      expect(contents, contains('unitTest'));
      expect(contents, contains('after-capture'));
      expect(contents, contains('simulated capture failure'));
      expect(contents, contains('capture:start'));
      expect(contents, contains('capture:done'));
      expect(contents, contains('crash_log_service_test.dart'));
      expect(contents, matches(RegExp(r'\d{4}-\d{2}-\d{2}')));
    },
  );

  test('recordError rotates log to dart_errors.prev.log at size cap', () async {
    CrashLogService.debugMaxLogBytes = 200;

    final padding = 'x' * 220;
    await CrashLogService.recordError(
      Exception('first-error-entry-$padding'),
      StackTrace.current,
      source: 'unitTest',
    );

    final logFile = File(
      '${tempDir.path}${Platform.pathSeparator}dart_errors.log',
    );
    expect(logFile.existsSync(), isTrue);
    expect(logFile.lengthSync(), greaterThan(200));

    await CrashLogService.recordError(
      Exception('second-error-entry-after-rotation'),
      StackTrace.current,
      source: 'unitTest',
    );

    final prevFile = File(
      '${tempDir.path}${Platform.pathSeparator}dart_errors.prev.log',
    );
    expect(prevFile.existsSync(), isTrue);

    final prevContents = await prevFile.readAsString();
    final activeContents = await logFile.readAsString();

    expect(prevContents, contains('first-error-entry-'));
    expect(activeContents, contains('second-error-entry-after-rotation'));
    expect(activeContents, isNot(contains('first-error-entry-')));
  });

  test(
    'recordBreadcrumb caps at 64 entries and forwards safely on Windows',
    () async {
      for (var i = 0; i < 70; i++) {
        CrashLogService.recordBreadcrumb('step-$i');
      }

      final breadcrumbs = CrashLogService.debugBreadcrumbs;
      expect(breadcrumbs.length, equals(64));
      expect(breadcrumbs.first, contains('step-6'));
      expect(
        breadcrumbs.any((e) => RegExp(r'step-[0-5]\b').hasMatch(e)),
        isFalse,
      );
      expect(breadcrumbs.last, contains('step-69'));

      await CrashLogService.resetForTesting();
      CrashLogService.debugLogsDirectoryOverride = tempDir;
      CrashLogService.debugIsWindowsOverride = true;

      final forwardedEvents = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'recordNativeBreadcrumb') {
              forwardedEvents.add(call.arguments);
            }
            return null;
          });

      CrashLogService.recordBreadcrumb('native-sync-event');
      await pumpEventQueue();
      expect(forwardedEvents, isNotEmpty);

      // Must not throw when the native channel fails or is unavailable.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            throw PlatformException(code: 'UNAVAILABLE', message: 'stub error');
          });

      expect(
        () => CrashLogService.recordBreadcrumb('native-channel-error-safe'),
        returnsNormally,
      );
      await pumpEventQueue();
      expect(
        CrashLogService.debugBreadcrumbs.last,
        contains('native-channel-error-safe'),
      );
    },
  );

  test(
    'getLogsDirectory resolves native Windows path via capture channel',
    () async {
      final nativeLogsDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}win_native_logs',
      );
      await nativeLogsDir.create(recursive: true);

      CrashLogService.debugLogsDirectoryOverride = null;
      CrashLogService.debugIsWindowsOverride = true;

      var queriedNative = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            if (call.method == 'getCrashLogsDirectory') {
              queriedNative = true;
              return nativeLogsDir.path;
            }
            return null;
          });

      final resolved = await CrashLogService.getLogsDirectory();
      expect(queriedNative, isTrue);
      expect(resolved.path, equals(nativeLogsDir.path));
      expect(resolved.existsSync(), isTrue);
    },
  );

  test(
    'installHandlers wires FlutterError and PlatformDispatcher error hooks',
    () {
      final prevFlutterOnError = FlutterError.onError;
      final prevPlatformOnError = PlatformDispatcher.instance.onError;
      addTearDown(() {
        FlutterError.onError = prevFlutterOnError;
        PlatformDispatcher.instance.onError = prevPlatformOnError;
      });

      CrashLogService.installHandlers();
      expect(FlutterError.onError, isNotNull);
      expect(PlatformDispatcher.instance.onError, isNotNull);
    },
  );
}
