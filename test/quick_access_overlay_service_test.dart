import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snipsnap/models/last_capture_region.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/quick_access_overlay_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const captureChannel = MethodChannel('snipsnap/capture');
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;
  late List<MethodCall> methodCalls;
  late Map<String, Future<dynamic> Function(MethodCall call)> channelHandlers;

  setUp(() async {
    methodCalls = <MethodCall>[];
    channelHandlers = <String, Future<dynamic> Function(MethodCall call)>{};
    tempDir = await Directory.systemTemp.createTemp('snipsnap_qa_overlay_test');
    SharedPreferences.setMockInitialValues(<String, Object>{});

    CaptureService.debugIsMacOSOverride = true;
    CaptureService.debugIsWindowsOverride = false;
    // Gene - Dec, 29, 2026: force Linux override off in mock channel tests on Ubuntu runners
    CaptureService.debugIsLinuxOverride = false;
    CaptureService.clearCallbacks();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return tempDir.path;
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(captureChannel, (call) async {
          methodCalls.add(call);
          final handler = channelHandlers[call.method];
          if (handler != null) {
            return await handler(call);
          }
          return null;
        });
  });

  tearDown(() async {
    CaptureService.debugIsMacOSOverride = null;
    CaptureService.debugIsWindowsOverride = null;
    // Gene - Dec, 29, 2026: reset Linux override between tests
    CaptureService.debugIsLinuxOverride = null;
    CaptureService.clearCallbacks();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(captureChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);

    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('CaptureService Phase 2B channel bridge', () {
    test(
      'captureInteractive sends keepMainWindowHidden on macOS and Windows',
      () async {
        channelHandlers['captureInteractive'] = (call) async {
          final args = call.arguments as Map<dynamic, dynamic>;
          final path = args['targetPath'] as String;
          final file = File(path);
          await file.parent.create(recursive: true);
          await file.writeAsBytes(const <int>[1, 2, 3, 4]);
          return path;
        };

        final service = CaptureService();
        final macDefault = await service.captureInteractive();
        expect(macDefault, isNotNull);
        expect(
          (methodCalls.last.arguments as Map)['keepMainWindowHidden'],
          isFalse,
        );

        final macHidden = await service.captureInteractive(
          keepMainWindowHidden: true,
        );
        expect(macHidden, isNotNull);
        expect(
          (methodCalls.last.arguments as Map)['keepMainWindowHidden'],
          isTrue,
        );

        CaptureService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = true;

        final winHidden = await service.captureInteractive(
          keepMainWindowHidden: true,
        );
        expect(winHidden, isNotNull);
        expect(
          (methodCalls.last.arguments as Map)['keepMainWindowHidden'],
          isTrue,
        );
      },
    );

    test(
      'captureRectBytes preserves DPR scaling when logicalPoints is false and sends raw coordinates when true',
      () async {
        channelHandlers['captureRect'] = (call) async =>
            Uint8List.fromList(const <int>[137, 80, 78, 71]);

        final service = CaptureService();
        await service.captureRectBytes(
          const Rect.fromLTWH(10, 20, 100, 80),
          devicePixelRatio: 2.0,
        );
        final scaledArgs = methodCalls.last.arguments as Map;
        expect(scaledArgs['x'], 20.0);
        expect(scaledArgs['y'], 40.0);
        expect(scaledArgs['width'], 200.0);
        expect(scaledArgs['height'], 160.0);
        expect(scaledArgs.containsKey('logicalPoints'), isFalse);

        await service.captureRectBytes(
          const Rect.fromLTWH(10, 20, 100, 80),
          devicePixelRatio: 2.0,
          logicalPoints: true,
        );
        final logicalArgs = methodCalls.last.arguments as Map;
        expect(logicalArgs['x'], 10.0);
        expect(logicalArgs['y'], 20.0);
        expect(logicalArgs['width'], 100.0);
        expect(logicalArgs['height'], 80.0);
        expect(logicalArgs['logicalPoints'], isTrue);
      },
    );

    test('captureRegionToFile validates region and writes PNG bytes', () async {
      final service = CaptureService();
      final invalid = LastCaptureRegion(
        x: 0,
        y: 0,
        width: 4,
        height: 40,
        coordinateSpace: CaptureCoordinateSpace.quartzPoints,
        capturedAt: DateTime(2026, 12, 26),
      );
      expect(await service.captureRegionToFile(invalid), isNull);
      expect(methodCalls, isEmpty);

      channelHandlers['captureRect'] = (call) async => Uint8List(0);
      final validQuartz = LastCaptureRegion(
        x: 50,
        y: 60,
        width: 300,
        height: 200,
        coordinateSpace: CaptureCoordinateSpace.quartzPoints,
        capturedAt: DateTime(2026, 12, 26),
      );
      expect(await service.captureRegionToFile(validQuartz), isNull);

      channelHandlers['captureRect'] = (call) async =>
          Uint8List.fromList(const <int>[137, 80, 78, 71, 13, 10]);
      final path = await service.captureRegionToFile(validQuartz);
      expect(path, isNotNull);
      expect(File(path!).existsSync(), isTrue);
      expect(await File(path).readAsBytes(), const <int>[
        137,
        80,
        78,
        71,
        13,
        10,
      ]);
      expect((methodCalls.last.arguments as Map)['logicalPoints'], isTrue);

      final validVirtual = LastCaptureRegion(
        x: 100,
        y: 120,
        width: 400,
        height: 300,
        coordinateSpace: CaptureCoordinateSpace.virtualPixels,
        capturedAt: DateTime(2026, 12, 26),
      );
      final winPath = await service.captureRegionToFile(validVirtual);
      expect(winPath, isNotNull);
      expect(
        (methodCalls.last.arguments as Map).containsKey('logicalPoints'),
        isFalse,
      );
    });

    test(
      'isMainWindowFrontmost queries macOS/Windows and falls back safely to true',
      () async {
        final service = CaptureService();

        channelHandlers['isMainWindowFrontmost'] = (call) async => false;
        expect(await service.isMainWindowFrontmost(), isFalse);

        channelHandlers['isMainWindowFrontmost'] = (call) async =>
            throw MissingPluginException('not implemented');
        expect(await service.isMainWindowFrontmost(), isTrue);

        CaptureService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = false;
        // Gene - Dec, 29, 2026: gate off Linux too when testing unsupported OS fallback
        CaptureService.debugIsLinuxOverride = false;
        methodCalls.clear();
        expect(await service.isMainWindowFrontmost(), isTrue);
        expect(methodCalls, isEmpty);
      },
    );

    test(
      'quick access overlay channel methods validate args, gate by OS, and handle errors',
      () async {
        final service = CaptureService();
        channelHandlers['showQuickAccessOverlay'] = (call) async => true;

        expect(
          await service.showQuickAccessOverlay(
            id: '',
            imagePath: '/tmp/a.png',
            title: 'Snap',
            isDark: true,
            autoDismissSeconds: 8,
          ),
          isFalse,
        );
        expect(
          await service.showQuickAccessOverlay(
            id: 'card-1',
            imagePath: '',
            title: 'Snap',
            isDark: true,
            autoDismissSeconds: 8,
          ),
          isFalse,
        );
        expect(methodCalls, isEmpty);

        final shown = await service.showQuickAccessOverlay(
          id: 'card-1',
          imagePath: '/tmp/a.png',
          title: 'Capture 1',
          isDark: true,
          autoDismissSeconds: 8,
          maxVisibleCards: 3,
          initialBadge: 'Copied',
        );
        expect(shown, isTrue);
        expect(methodCalls.last.method, 'showQuickAccessOverlay');
        expect(methodCalls.last.arguments, <String, dynamic>{
          'id': 'card-1',
          'imagePath': '/tmp/a.png',
          'title': 'Capture 1',
          'isDark': true,
          'autoDismissSeconds': 8,
          'maxVisibleCards': 3,
          'initialBadge': 'Copied',
        });

        await service.dismissQuickAccessOverlay('card-1');
        expect(methodCalls.last.method, 'dismissQuickAccessOverlay');
        expect(methodCalls.last.arguments, <String, dynamic>{'id': 'card-1'});

        await service.dismissAllQuickAccessOverlays();
        expect(methodCalls.last.method, 'dismissAllQuickAccessOverlays');

        await service.showQuickAccessFeedback('card-1', 'Saved');
        expect(methodCalls.last.method, 'showQuickAccessFeedback');
        expect(methodCalls.last.arguments, <String, dynamic>{
          'id': 'card-1',
          'message': 'Saved',
        });

        CaptureService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = false;
        // Gene - Dec, 29, 2026: gate off Linux too when testing unsupported OS behavior
        CaptureService.debugIsLinuxOverride = false;
        methodCalls.clear();
        expect(
          await service.showQuickAccessOverlay(
            id: 'card-2',
            imagePath: '/tmp/b.png',
            title: 'Capture 2',
            isDark: false,
            autoDismissSeconds: 5,
          ),
          isFalse,
        );
        await service.dismissQuickAccessOverlay('card-2');
        await service.dismissAllQuickAccessOverlays();
        await service.showQuickAccessFeedback('card-2', 'Copied');
        expect(methodCalls, isEmpty);
      },
    );

    test(
      'quick access overlay channel methods recover from PlatformException',
      () async {
        final captureService = CaptureService();
        final service = QuickAccessOverlayService(
          captureService: captureService,
        );
        channelHandlers['showQuickAccessOverlay'] = (_) async =>
            throw PlatformException(code: 'ERR', message: 'boom');
        channelHandlers['dismissQuickAccessOverlay'] = (_) async =>
            throw PlatformException(code: 'ERR', message: 'boom');
        channelHandlers['dismissAllQuickAccessOverlays'] = (_) async =>
            throw PlatformException(code: 'ERR', message: 'boom');
        channelHandlers['showQuickAccessFeedback'] = (_) async =>
            throw PlatformException(code: 'ERR', message: 'boom');

        expect(
          await captureService.showQuickAccessOverlay(
            id: 'card-err',
            imagePath: '/tmp/err.png',
            title: 'Err',
            isDark: false,
            autoDismissSeconds: 8,
          ),
          isFalse,
        );
        await captureService.dismissQuickAccessOverlay('card-err');
        await captureService.dismissAllQuickAccessOverlays();
        await captureService.showQuickAccessFeedback('card-err', 'Saved');
        expect(
          await service.showCard(
            id: 'card-err',
            imagePath: '/tmp/err.png',
            title: 'Err',
            isDark: false,
          ),
          isFalse,
        );
        expect(service.activeIds, isEmpty);
      },
    );

    test(
      'native callbacks dispatch onLastCaptureRegion and onQuickAccessAction until clearCallbacks',
      () async {
        final service = CaptureService();
        final regions = <LastCaptureRegion>[];
        final actions = <(String, String)>[];

        service.setLastCaptureRegionCallback(regions.add);
        service.setQuickAccessActionCallback(
          (id, action) => actions.add((id, action)),
        );

        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const codec = StandardMethodCodec();

        await messenger.handlePlatformMessage(
          'snipsnap/capture',
          codec.encodeMethodCall(
            const MethodCall('onLastCaptureRegion', <String, dynamic>{
              'x': 12.0,
              'y': 34.0,
              'width': 320.0,
              'height': 180.0,
              'coordinateSpace': 'quartzPoints',
            }),
          ),
          (_) {},
        );
        await messenger.handlePlatformMessage(
          'snipsnap/capture',
          codec.encodeMethodCall(
            const MethodCall('onQuickAccessAction', <String, dynamic>{
              'id': 'card-1',
              'action': 'copy',
            }),
          ),
          (_) {},
        );

        expect(regions, hasLength(1));
        expect(regions.single.width, 320.0);
        expect(
          regions.single.coordinateSpace,
          CaptureCoordinateSpace.quartzPoints,
        );
        expect(actions, equals(<(String, String)>[('card-1', 'copy')]));

        CaptureService.clearCallbacks();

        await messenger.handlePlatformMessage(
          'snipsnap/capture',
          codec.encodeMethodCall(
            const MethodCall('onLastCaptureRegion', <String, dynamic>{
              'x': 10.0,
              'y': 10.0,
              'width': 100.0,
              'height': 100.0,
              'coordinateSpace': 'quartzPoints',
            }),
          ),
          (_) {},
        );
        await messenger.handlePlatformMessage(
          'snipsnap/capture',
          codec.encodeMethodCall(
            const MethodCall('onQuickAccessAction', <String, dynamic>{
              'id': 'card-1',
              'action': 'pin',
            }),
          ),
          (_) {},
        );

        expect(regions, hasLength(1));
        expect(actions, hasLength(1));
      },
    );
  });

  group('QuickAccessAction', () {
    test('parse maps all valid actions and returns null for unknown', () {
      expect(QuickAccessAction.parse('copy'), QuickAccessAction.copy);
      expect(QuickAccessAction.parse('edit'), QuickAccessAction.edit);
      expect(QuickAccessAction.parse('pin'), QuickAccessAction.pin);
      expect(QuickAccessAction.parse('ocr'), QuickAccessAction.ocr);
      expect(QuickAccessAction.parse('save'), QuickAccessAction.save);
      expect(QuickAccessAction.parse('dismissed'), QuickAccessAction.dismissed);
      expect(QuickAccessAction.parse('unknown'), isNull);
      expect(QuickAccessAction.parse(''), isNull);
    });
  });

  group('QuickAccessOverlayService', () {
    test('defaults, cycle order, and label formatting', () {
      final service = QuickAccessOverlayService(
        captureService: CaptureService(),
      );

      expect(service.enabled, isTrue);
      expect(service.autoDismissSeconds, 8);
      expect(service.autoDismissLabel, '8s');
      expect(service.activeIds, isEmpty);
      expect(() => service.activeIds.add('x'), throwsUnsupportedError);
      expect(service.nextAutoDismissSeconds(), 15);
    });

    test('nextAutoDismissSeconds cycles 8 -> 15 -> 0 -> 5 -> 8', () async {
      final service = QuickAccessOverlayService(
        captureService: CaptureService(),
      );

      expect(service.nextAutoDismissSeconds(), 15);
      await service.setAutoDismissSeconds(15);
      expect(service.autoDismissLabel, '15s');

      expect(service.nextAutoDismissSeconds(), 0);
      await service.setAutoDismissSeconds(0);
      expect(service.autoDismissLabel, 'Off');

      expect(service.nextAutoDismissSeconds(), 5);
      await service.setAutoDismissSeconds(5);
      expect(service.autoDismissLabel, '5s');

      expect(service.nextAutoDismissSeconds(), 8);
      await service.setAutoDismissSeconds(8);
      expect(service.autoDismissLabel, '8s');
    });

    test(
      'loadPreferences restores saved values and sanitizes invalid choices',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          QuickAccessOverlayService.enabledPrefsKey: false,
          QuickAccessOverlayService.autoDismissPrefsKey: 15,
        });

        final service = QuickAccessOverlayService(
          captureService: CaptureService(),
        );
        await service.loadPreferences();
        expect(service.enabled, isFalse);
        expect(service.autoDismissSeconds, 15);

        SharedPreferences.setMockInitialValues(<String, Object>{
          QuickAccessOverlayService.enabledPrefsKey: true,
          QuickAccessOverlayService.autoDismissPrefsKey: 99,
        });
        await service.loadPreferences();
        expect(service.enabled, isTrue);
        expect(service.autoDismissSeconds, 8);

        await service.setAutoDismissSeconds(42);
        expect(service.autoDismissSeconds, 8);
      },
    );

    test(
      'showCard tracks activeIds, caps at maxVisibleCards, and dismisses cleanly',
      () async {
        channelHandlers['showQuickAccessOverlay'] = (call) async => true;

        final service = QuickAccessOverlayService(
          captureService: CaptureService(),
          maxVisibleCards: 3,
        );

        expect(
          await service.showCard(
            id: 'c1',
            imagePath: '/tmp/1.png',
            title: 'One',
            isDark: true,
            initialBadge: 'Copied',
          ),
          isTrue,
        );
        expect(
          await service.showCard(
            id: 'c2',
            imagePath: '/tmp/2.png',
            title: 'Two',
            isDark: true,
          ),
          isTrue,
        );
        expect(
          await service.showCard(
            id: 'c3',
            imagePath: '/tmp/3.png',
            title: 'Three',
            isDark: false,
          ),
          isTrue,
        );
        expect(service.activeIds, equals(<String>{'c1', 'c2', 'c3'}));

        expect(
          await service.showCard(
            id: 'c4',
            imagePath: '/tmp/4.png',
            title: 'Four',
            isDark: false,
          ),
          isTrue,
        );
        expect(service.activeIds, equals(<String>{'c2', 'c3', 'c4'}));

        await service.dismissCard('c3');
        expect(service.activeIds, equals(<String>{'c2', 'c4'}));

        await service.showFeedback('c2', 'Pinned');
        expect(methodCalls.last.method, 'showQuickAccessFeedback');

        await service.setEnabled(false);
        expect(service.enabled, isFalse);
        expect(service.activeIds, isEmpty);
        expect(methodCalls.last.method, 'dismissAllQuickAccessOverlays');

        expect(
          await service.showCard(
            id: 'c5',
            imagePath: '/tmp/5.png',
            title: 'Five',
            isDark: true,
          ),
          isFalse,
        );
      },
    );

    test(
      'handleNativeAction parses actions, removes dismissed id, and ignores unknown',
      () async {
        channelHandlers['showQuickAccessOverlay'] = (call) async => true;
        final service = QuickAccessOverlayService(
          captureService: CaptureService(),
        );
        final received = <(String, QuickAccessAction)>[];
        service.onAction = (id, action) => received.add((id, action));

        await service.showCard(
          id: 'c1',
          imagePath: '/tmp/1.png',
          title: 'One',
          isDark: true,
        );

        service.handleNativeAction('c1', 'copy');
        expect(service.activeIds, contains('c1'));
        expect(
          received,
          equals(<(String, QuickAccessAction)>[('c1', QuickAccessAction.copy)]),
        );

        service.handleNativeAction('c1', 'bogus');
        expect(received, hasLength(1));

        service.handleNativeAction('c1', 'dismissed');
        expect(service.activeIds, isEmpty);
        expect(received.last, equals(('c1', QuickAccessAction.dismissed)));
      },
    );

    test(
      'showCard returns false and leaves activeIds empty when native returns false',
      () async {
        channelHandlers['showQuickAccessOverlay'] = (_) async => false;
        final service = QuickAccessOverlayService(
          captureService: CaptureService(),
        );

        final shown = await service.showCard(
          id: 'c-fail',
          imagePath: '/tmp/fail.png',
          title: 'Fail',
          isDark: true,
        );

        expect(shown, isFalse);
        expect(service.activeIds, isEmpty);
      },
    );

    test(
      'showCard clamps maxVisibleCards: 0 to 1 in channel payload and activeIds',
      () async {
        channelHandlers['showQuickAccessOverlay'] = (_) async => true;
        final service = QuickAccessOverlayService(
          captureService: CaptureService(),
          maxVisibleCards: 0,
        );

        expect(
          await service.showCard(
            id: 'c1',
            imagePath: '/tmp/1.png',
            title: 'One',
            isDark: false,
          ),
          isTrue,
        );
        expect(
          (methodCalls.last.arguments as Map)['maxVisibleCards'],
          equals(1),
        );

        expect(
          await service.showCard(
            id: 'c2',
            imagePath: '/tmp/2.png',
            title: 'Two',
            isDark: false,
          ),
          isTrue,
        );
        expect(service.activeIds, equals(<String>{'c2'}));
      },
    );

    test(
      'setEnabled(false) while showCard is in-flight dismisses card and returns false',
      () async {
        final service = QuickAccessOverlayService(
          captureService: CaptureService(),
        );
        channelHandlers['showQuickAccessOverlay'] = (_) async {
          await service.setEnabled(false);
          return true;
        };

        final shown = await service.showCard(
          id: 'c-race',
          imagePath: '/tmp/race.png',
          title: 'Race',
          isDark: true,
        );

        expect(shown, isFalse);
        expect(service.activeIds, isEmpty);
        expect(
          methodCalls.any(
            (c) =>
                c.method == 'dismissQuickAccessOverlay' &&
                (c.arguments as Map)['id'] == 'c-race',
          ),
          isTrue,
        );
      },
    );
  });
}
