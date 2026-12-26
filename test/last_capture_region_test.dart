import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snipsnap/models/app_shortcut.dart';
import 'package:snipsnap/models/last_capture_region.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/last_capture_region_service.dart';
import 'package:snipsnap/services/shortcut_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LastCaptureRegion', () {
    test('serializes and deserializes quartzPoints round-trip', () {
      final capturedAt = DateTime.fromMillisecondsSinceEpoch(1700000123456);
      final region = LastCaptureRegion(
        x: 120.5,
        y: 84.0,
        width: 640.4,
        height: 480.6,
        coordinateSpace: CaptureCoordinateSpace.quartzPoints,
        capturedAt: capturedAt,
      );

      expect(region.isValid, isTrue);
      expect(region.dimensionsLabel, '640 x 481');
      expect(region.toRect(), const Rect.fromLTWH(120.5, 84.0, 640.4, 480.6));

      final json = region.toJson();
      expect(json['coordinateSpace'], 'quartzPoints');
      expect(json['capturedAtMs'], 1700000123456);

      final restored = LastCaptureRegion.fromJson(json);
      expect(restored, equals(region));
      expect(restored.hashCode, equals(region.hashCode));
      expect(restored.toString(), contains('quartzPoints'));
    });

    test('serializes and deserializes virtualPixels round-trip', () {
      final capturedAt = DateTime.fromMillisecondsSinceEpoch(1700000500000);
      final region = LastCaptureRegion(
        x: -1920,
        y: 0,
        width: 1280,
        height: 720,
        coordinateSpace: CaptureCoordinateSpace.virtualPixels,
        capturedAt: capturedAt,
      );

      final restored = LastCaptureRegion.fromJson(region.toJson());
      expect(restored, equals(region));
      expect(restored?.coordinateSpace, CaptureCoordinateSpace.virtualPixels);
    });

    test('fromJson defaults capturedAtMs when omitted', () {
      final restored = LastCaptureRegion.fromJson(<String, dynamic>{
        'x': 10,
        'y': 20,
        'width': 100,
        'height': 80,
        'coordinateSpace': 'virtualPixels',
      });

      expect(restored, isNotNull);
      expect(restored!.capturedAt, DateTime.fromMillisecondsSinceEpoch(0));
    });

    test('fromJson handles non-finite capturedAtMs without throwing', () {
      final nanRegion = LastCaptureRegion.fromJson(<String, dynamic>{
        'x': 10,
        'y': 20,
        'width': 100,
        'height': 80,
        'coordinateSpace': 'virtualPixels',
        'capturedAtMs': double.nan,
      });
      final infRegion = LastCaptureRegion.fromJson(<String, dynamic>{
        'x': 10,
        'y': 20,
        'width': 100,
        'height': 80,
        'coordinateSpace': 'quartzPoints',
        'capturedAtMs': double.infinity,
      });

      expect(nanRegion, isNotNull);
      expect(nanRegion!.capturedAt, DateTime.fromMillisecondsSinceEpoch(0));
      expect(infRegion, isNotNull);
      expect(infRegion!.capturedAt, DateTime.fromMillisecondsSinceEpoch(0));
    });

    test('fromJson rejects invalid, NaN, small, or unknown-space data', () {
      expect(
        LastCaptureRegion.fromJson(<String, dynamic>{
          'x': 0,
          'y': 0,
          'width': 7.9,
          'height': 100,
          'coordinateSpace': 'quartzPoints',
        }),
        isNull,
      );
      expect(
        LastCaptureRegion.fromJson(<String, dynamic>{
          'x': 0,
          'y': 0,
          'width': 100,
          'height': 7,
          'coordinateSpace': 'virtualPixels',
        }),
        isNull,
      );
      expect(
        LastCaptureRegion.fromJson(<String, dynamic>{
          'x': double.nan,
          'y': 0,
          'width': 100,
          'height': 100,
          'coordinateSpace': 'quartzPoints',
        }),
        isNull,
      );
      expect(
        LastCaptureRegion.fromJson(<String, dynamic>{
          'x': 0,
          'y': 0,
          'width': double.infinity,
          'height': 100,
          'coordinateSpace': 'quartzPoints',
        }),
        isNull,
      );
      expect(
        LastCaptureRegion.fromJson(<String, dynamic>{
          'x': 0,
          'y': 0,
          'width': 100,
          'height': 100,
          'coordinateSpace': 'unknownSpace',
        }),
        isNull,
      );
      expect(
        LastCaptureRegion.fromJson(<String, dynamic>{
          'x': 0,
          'width': 100,
          'height': 100,
          'coordinateSpace': 'quartzPoints',
        }),
        isNull,
      );
    });

    test('fromChannelMap parses valid maps and rejects invalid ones', () {
      final quartz = LastCaptureRegion.fromChannelMap(<dynamic, dynamic>{
        'x': 10,
        'y': 20,
        'width': 300,
        'height': 200,
        'coordinateSpace': 'quartzPoints',
      });
      expect(quartz, isNotNull);
      expect(quartz!.coordinateSpace, CaptureCoordinateSpace.quartzPoints);
      expect(quartz.toRect(), const Rect.fromLTWH(10, 20, 300, 200));

      final defaulted = LastCaptureRegion.fromChannelMap(<dynamic, dynamic>{
        'x': 0,
        'y': 0,
        'width': 50,
        'height': 50,
      });
      expect(defaulted, isNotNull);
      expect(defaulted!.coordinateSpace, CaptureCoordinateSpace.virtualPixels);

      expect(
        LastCaptureRegion.fromChannelMap(<dynamic, dynamic>{
          'x': 0,
          'y': 0,
          'width': 4,
          'height': 50,
        }),
        isNull,
      );
      expect(
        LastCaptureRegion.fromChannelMap(<dynamic, dynamic>{
          'x': 'bad',
          'y': 0,
          'width': 50,
          'height': 50,
        }),
        isNull,
      );
    });
  });

  group('LastCaptureRegionService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('load returns null when empty or corrupt JSON', () async {
      final service = LastCaptureRegionService();
      expect(await service.load(), isNull);
      expect(service.current, isNull);

      SharedPreferences.setMockInitialValues(<String, Object>{
        LastCaptureRegionService.prefsKey: '{not valid json',
      });
      expect(await service.load(), isNull);
      expect(service.current, isNull);

      SharedPreferences.setMockInitialValues(<String, Object>{
        LastCaptureRegionService.prefsKey: jsonEncode(<String, dynamic>{
          'x': 0,
          'y': 0,
          'width': 2,
          'height': 2,
          'coordinateSpace': 'quartzPoints',
        }),
      });
      expect(await service.load(), isNull);
      expect(service.current, isNull);
    });

    test('record persists region and fresh instance loads it back', () async {
      final region = LastCaptureRegion(
        x: 40,
        y: 60,
        width: 500,
        height: 320,
        coordinateSpace: CaptureCoordinateSpace.quartzPoints,
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1700001000000),
      );

      final writer = LastCaptureRegionService();
      expect(await writer.record(region), isTrue);
      expect(writer.current, equals(region));

      final reader = LastCaptureRegionService();
      final loaded = await reader.load();
      expect(loaded, equals(region));
      expect(reader.current, equals(region));
    });

    test('record rejects invalid region without overwriting current', () async {
      final valid = LastCaptureRegion(
        x: 10,
        y: 20,
        width: 200,
        height: 150,
        coordinateSpace: CaptureCoordinateSpace.virtualPixels,
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1700002000000),
      );
      final invalid = LastCaptureRegion(
        x: 10,
        y: 20,
        width: 5,
        height: 150,
        coordinateSpace: CaptureCoordinateSpace.virtualPixels,
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1700003000000),
      );

      final service = LastCaptureRegionService();
      expect(await service.record(valid), isTrue);
      expect(await service.record(invalid), isFalse);
      expect(service.current, equals(valid));
    });

    test('clear wipes in-memory cache and SharedPreferences', () async {
      final region = LastCaptureRegion(
        x: 10,
        y: 20,
        width: 200,
        height: 150,
        coordinateSpace: CaptureCoordinateSpace.quartzPoints,
        capturedAt: DateTime.fromMillisecondsSinceEpoch(1700002000000),
      );

      final service = LastCaptureRegionService();
      await service.record(region);
      await service.clear();

      expect(service.current, isNull);
      final fresh = LastCaptureRegionService();
      expect(await fresh.load(), isNull);
    });
  });

  group('ShortcutService repeatLastRegion', () {
    const hotkeyChannel = MethodChannel(
      'dev.leanflutter.plugins/hotkey_manager',
    );
    const captureChannel = MethodChannel('snipsnap/capture');

    tearDown(() {
      ShortcutService.debugIsWindowsOverride = null;
      ShortcutService.debugIsMacOSOverride = null;
      CaptureService.debugIsWindowsOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(hotkeyChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(captureChannel, null);
    });

    test('default shortcut is L + Shift + Meta/Ctrl', () {
      final defaults = ShortcutService.getDefaultShortcuts();
      final shortcut = defaults[AppShortcutAction.repeatLastRegion];

      expect(shortcut, isNotNull);
      expect(shortcut!.action, AppShortcutAction.repeatLastRegion);
      expect(shortcut.keyId, LogicalKeyboardKey.keyL.keyId);
      expect(shortcut.keyLabel, 'L');
      expect(shortcut.shift, isTrue);
      expect(shortcut.meta, Platform.isMacOS);
      expect(shortcut.ctrl, !Platform.isMacOS);
      expect(shortcut.alt, isFalse);
    });

    test(
      'registers as a global hotkey via hotkey_manager and Windows native',
      () async {
        final registeredMethods = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(hotkeyChannel, (call) async {
              registeredMethods.add(call.method);
              return null;
            });

        ShortcutService.debugIsWindowsOverride = false;
        ShortcutService.debugIsMacOSOverride = true;

        await ShortcutService.registerGlobalHotKeys(
          shortcuts: <AppShortcutAction, CustomShortcut>{
            AppShortcutAction.repeatLastRegion:
                ShortcutService.getDefaultShortcuts()[AppShortcutAction
                    .repeatLastRegion]!,
          },
          onHotKeyTriggered: (_) {},
        );
        expect(registeredMethods.where((m) => m == 'register'), hasLength(1));

        List<dynamic>? nativeEntries;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              if (call.method == 'registerWindowsHotKeys') {
                nativeEntries =
                    (call.arguments as Map<dynamic, dynamic>)['entries']
                        as List<dynamic>;
                return <String>[];
              }
              return true;
            });

        ShortcutService.debugIsWindowsOverride = true;
        ShortcutService.debugIsMacOSOverride = false;

        await ShortcutService.registerGlobalHotKeys(
          shortcuts: <AppShortcutAction, CustomShortcut>{
            AppShortcutAction.repeatLastRegion:
                ShortcutService.getDefaultShortcuts()[AppShortcutAction
                    .repeatLastRegion]!,
          },
          onHotKeyTriggered: (_) {},
        );
        expect(nativeEntries, hasLength(1));
        expect(
          (nativeEntries!.single as Map<dynamic, dynamic>)['action'],
          'repeatLastRegion',
        );
      },
    );
  });
}
