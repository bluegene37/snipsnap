import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/video_studio_config.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/video_studio_export_service.dart';
import 'package:snipsnap/utils/framing_layout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const captureChannel = MethodChannel('snipsnap/capture');
  late List<MethodCall> methodCalls;
  late Directory tempDir;

  setUp(() async {
    methodCalls = <MethodCall>[];
    tempDir = await Directory.systemTemp.createTemp('snipsnap_studio_export_');
    CaptureService.debugIsMacOSOverride = true;
    CaptureService.debugIsWindowsOverride = false;
    CaptureService.clearCallbacks();
  });

  tearDown(() async {
    CaptureService.debugIsMacOSOverride = null;
    CaptureService.debugIsWindowsOverride = null;
    CaptureService.clearCallbacks();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(captureChannel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('VideoStudioExportService.hasStudioEffects', () {
    test('returns false when framing and studio features are inactive', () {
      expect(
        VideoStudioExportService.hasStudioEffects(
          CanvasFraming.defaults,
          VideoStudioConfig.empty,
        ),
        isFalse,
      );

      const inactiveConfig = VideoStudioConfig(
        autoZoomEnabled: true,
        keystrokeHudEnabled: true,
        clickEvents: <VideoClickEvent>[
          VideoClickEvent(timestampMs: 500, x: 0.5, y: 0.5),
        ],
      );
      expect(
        VideoStudioExportService.hasStudioEffects(
          CanvasFraming.defaults,
          inactiveConfig,
        ),
        isFalse,
      );
    });

    test('returns true when framing, zoom, or keystrokes are active', () {
      expect(
        VideoStudioExportService.hasStudioEffects(
          CanvasFraming(enabled: true),
          VideoStudioConfig.empty,
        ),
        isTrue,
      );

      expect(
        VideoStudioExportService.hasStudioEffects(
          CanvasFraming.defaults,
          const VideoStudioConfig(
            autoZoomEnabled: true,
            zoomSegments: <VideoZoomSegment>[
              VideoZoomSegment(
                id: 'z1',
                startMs: 100,
                endMs: 1200,
                focusX: 0.4,
                focusY: 0.6,
              ),
            ],
          ),
        ),
        isTrue,
      );

      expect(
        VideoStudioExportService.hasStudioEffects(
          CanvasFraming.defaults,
          const VideoStudioConfig(
            keystrokeHudEnabled: true,
            keystrokeEvents: <VideoKeystrokeEvent>[
              VideoKeystrokeEvent(
                timestampMs: 300,
                keys: <String>['Cmd', 'K'],
                displayLabel: 'Cmd+K',
              ),
            ],
          ),
        ),
        isTrue,
      );
    });
  });

  group('VideoStudioExportService.alignEvenH264Size', () {
    test('keeps valid even dimensions unchanged', () {
      expect(
        VideoStudioExportService.alignEvenH264Size(const Size(1920, 1080)),
        const Size(1920, 1080),
      );
    });

    test('clamps tiny and non-finite inputs to at least 16x16', () {
      expect(
        VideoStudioExportService.alignEvenH264Size(const Size(5, 11)),
        const Size(16, 16),
      );
      expect(
        VideoStudioExportService.alignEvenH264Size(Size.zero),
        const Size(16, 16),
      );
      expect(
        VideoStudioExportService.alignEvenH264Size(
          const Size(double.nan, double.infinity),
        ),
        const Size(16, 16),
      );
    });

    test('rounds odd dimensions to even numbers within maxDimension', () {
      final aligned = VideoStudioExportService.alignEvenH264Size(
        const Size(1921, 1081),
      );
      expect(aligned.width % 2, 0);
      expect(aligned.height % 2, 0);
      expect(aligned.width, greaterThanOrEqualTo(16));
      expect(aligned.height, greaterThanOrEqualTo(16));
    });

    test('scales down proportionally when exceeding maxDimension', () {
      final aligned = VideoStudioExportService.alignEvenH264Size(
        const Size(5120, 2880),
        maxDimension: 3840,
      );
      expect(aligned, const Size(3840, 2160));
      expect(aligned.width % 2, 0);
      expect(aligned.height % 2, 0);
    });
  });

  group('VideoStudioExportService.renderBackdropPlatePng', () {
    test('renders valid PNG bytes matching requested outputSize', () async {
      final service = VideoStudioExportService(
        captureService: CaptureService(),
      );
      final framing = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.gradient,
        presetBackdropId: 'sky_indigo',
        padding: 32,
        inset: 8,
        cornerRadius: 16,
        shadowPreset: FramingShadowPreset.soft,
        windowChrome: FramingWindowChrome.macOsDark,
        windowTitle: 'Demo',
      );
      final layout = FramingLayout.compute(
        imageSize: const Size(640, 360),
        framing: framing,
      );
      final outSize = VideoStudioExportService.alignEvenH264Size(
        layout.outputSize,
      );

      final pngBytes = await service.renderBackdropPlatePng(
        outputSize: outSize,
        framing: framing,
        layout: layout,
      );

      expect(pngBytes, isNotNull);
      expect(pngBytes!.length, greaterThan(8));
      expect(pngBytes.sublist(0, 4), <int>[0x89, 0x50, 0x4E, 0x47]);

      final codec = await ui.instantiateImageCodec(pngBytes);
      final frame = await codec.getNextFrame();
      try {
        expect(frame.image.width, outSize.width.round());
        expect(frame.image.height, outSize.height.round());
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    });

    test('returns null when outputSize or layout is empty', () async {
      final service = VideoStudioExportService(
        captureService: CaptureService(),
      );
      final framing = CanvasFraming(enabled: true);
      final layout = FramingLayout.compute(
        imageSize: const Size(640, 360),
        framing: framing,
      );

      final emptyOut = await service.renderBackdropPlatePng(
        outputSize: Size.zero,
        framing: framing,
        layout: layout,
      );
      expect(emptyOut, isNull);
    });
  });

  group('VideoStudioExportService.buildExportRecipe', () {
    test(
      'builds full recipe with backdrop plate and scaled videoRect',
      () async {
        final service = VideoStudioExportService(
          captureService: CaptureService(),
        );
        final framing = CanvasFraming(
          enabled: true,
          padding: 160,
          cornerRadius: 20,
          windowChrome: FramingWindowChrome.macOsLight,
        );
        const studioConfig = VideoStudioConfig(
          autoZoomEnabled: true,
          keystrokeHudEnabled: true,
          keystrokeHudPosition: KeystrokeHudPosition.bottomLeft,
          clickEvents: <VideoClickEvent>[
            VideoClickEvent(timestampMs: 400, x: 0.2, y: 0.8),
          ],
          keystrokeEvents: <VideoKeystrokeEvent>[
            VideoKeystrokeEvent(
              timestampMs: 500,
              keys: <String>['Cmd', 'S'],
              displayLabel: 'Cmd+S',
            ),
          ],
          zoomSegments: <VideoZoomSegment>[
            VideoZoomSegment(
              id: 'z1',
              startMs: 200,
              endMs: 1400,
              focusX: 0.2,
              focusY: 0.8,
              zoomScale: 1.8,
              isAutoGenerated: true,
            ),
          ],
        );

        final recipe = await service.buildExportRecipe(
          videoPath: '/tmp/in.mp4',
          targetPath: '/tmp/out.mp4',
          startMs: 100,
          endMs: 5000,
          sourceVideoSize: const Size(3840, 2160),
          framing: framing,
          studioConfig: studioConfig,
          isDark: true,
        );

        expect(recipe['videoPath'], '/tmp/in.mp4');
        expect(recipe['targetPath'], '/tmp/out.mp4');
        expect(recipe['startMs'], 100);
        expect(recipe['endMs'], 5000);
        expect(recipe['outputWidth'], 3840);
        expect((recipe['outputWidth'] as int) % 2, 0);
        expect((recipe['outputHeight'] as int) % 2, 0);
        expect(recipe['outputHeight'], lessThanOrEqualTo(3840));

        final videoRect = recipe['videoRect'] as Map<String, dynamic>;
        expect(videoRect['x'], greaterThan(0.0));
        expect(videoRect['y'], greaterThan(0.0));
        expect(videoRect['width'], lessThan(3840.0));
        expect(videoRect['cornerRadius'], greaterThan(0.0));

        expect(recipe['backdropPngBytes'], isA<Uint8List>());
        expect((recipe['backdropPngBytes'] as Uint8List).isNotEmpty, isTrue);
        expect(recipe['zoomEnabled'], isTrue);
        expect(recipe['zoomSegments'], hasLength(1));
        expect(recipe['clickEvents'], hasLength(1));
        expect(recipe['keystrokesEnabled'], isTrue);
        expect(recipe['keystrokePosition'], 'bottomLeft');
        expect(recipe['keystrokeEvents'], hasLength(1));
        expect(recipe['isDark'], isTrue);
      },
    );

    test(
      'omits backdropPngBytes and framing padding when framing is disabled',
      () async {
        final service = VideoStudioExportService(
          captureService: CaptureService(),
        );
        final recipe = await service.buildExportRecipe(
          videoPath: '/tmp/in.mp4',
          targetPath: '/tmp/out.mp4',
          startMs: 0,
          endMs: 3000,
          sourceVideoSize: const Size(1280, 720),
          framing: CanvasFraming.defaults,
          studioConfig: const VideoStudioConfig(
            autoZoomEnabled: true,
            zoomSegments: <VideoZoomSegment>[
              VideoZoomSegment(
                id: 'z1',
                startMs: 0,
                endMs: 1200,
                focusX: 0.5,
                focusY: 0.5,
              ),
            ],
          ),
          isDark: false,
        );

        expect(recipe.containsKey('backdropPngBytes'), isFalse);
        expect(recipe['outputWidth'], 1280);
        expect(recipe['outputHeight'], 720);
        expect(recipe['videoRect'], <String, dynamic>{
          'x': 0.0,
          'y': 0.0,
          'width': 1280.0,
          'height': 720.0,
          'cornerRadius': 0.0,
        });
      },
    );
  });

  group('VideoStudioExportService export & CaptureService channel routing', () {
    test(
      'exportMp4 uses trimVideo fast passthrough when bakeStudio is false or no effects',
      () async {
        final outPath = '${tempDir.path}/trimmed.mp4';
        await File(outPath).writeAsBytes(const <int>[1, 2, 3]);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              methodCalls.add(call);
              if (call.method == 'trimVideo') return outPath;
              return null;
            });

        final service = VideoStudioExportService(
          captureService: CaptureService(),
        );

        final res1 = await service.exportMp4(
          videoPath: '/tmp/in.mp4',
          targetPath: outPath,
          startMs: 0,
          endMs: 2000,
          sourceVideoSize: const Size(1280, 720),
          framing: CanvasFraming.defaults,
          studioConfig: VideoStudioConfig.empty,
        );
        expect(res1, outPath);
        expect(methodCalls.map((c) => c.method), <String>['trimVideo']);

        methodCalls.clear();
        final res2 = await service.exportMp4(
          videoPath: '/tmp/in.mp4',
          targetPath: outPath,
          startMs: 0,
          endMs: 2000,
          sourceVideoSize: const Size(1280, 720),
          framing: CanvasFraming(enabled: true),
          studioConfig: VideoStudioConfig.empty,
          bakeStudio: false,
        );
        expect(res2, outPath);
        expect(methodCalls.map((c) => c.method), <String>['trimVideo']);
      },
    );

    test(
      'exportMp4 routes studio effects to exportStudioVideo, clamps progress, and clears callback',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              methodCalls.add(call);
              if (call.method == 'exportStudioVideo') {
                final codec = const StandardMethodCodec();
                for (final raw in <num>[-0.25, 0.5, 1.5]) {
                  await TestDefaultBinaryMessengerBinding
                      .instance
                      .defaultBinaryMessenger
                      .handlePlatformMessage(
                        captureChannel.name,
                        codec.encodeMethodCall(
                          MethodCall(
                            'onStudioExportProgress',
                            <String, dynamic>{'progress': raw},
                          ),
                        ),
                        (_) {},
                      );
                }
                return '${tempDir.path}/studio.mp4';
              }
              return null;
            });

        final service = VideoStudioExportService(
          captureService: CaptureService(),
        );
        final progressValues = <double>[];

        final result = await service.exportMp4(
          videoPath: '/tmp/in.mp4',
          targetPath: '${tempDir.path}/studio.mp4',
          startMs: 0,
          endMs: 2000,
          sourceVideoSize: const Size(1280, 720),
          framing: CanvasFraming(enabled: true),
          studioConfig: VideoStudioConfig.empty,
          onProgress: progressValues.add,
        );

        expect(result, '${tempDir.path}/studio.mp4');
        expect(methodCalls.map((c) => c.method), <String>['exportStudioVideo']);
        expect(progressValues, <double>[0.0, 0.5, 1.0]);

        // Verify progress callback was cleared in finally.
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              captureChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('onStudioExportProgress', <String, dynamic>{
                  'progress': 0.25,
                }),
              ),
              (_) {},
            );
        expect(progressValues, <double>[0.0, 0.5, 1.0]);
      },
    );

    test(
      'exportGif uses passthrough when inactive and exportStudioGif when active',
      () async {
        final gifPath = '${tempDir.path}/out.gif';
        await File(gifPath).writeAsBytes(const <int>[1, 2, 3]);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              methodCalls.add(call);
              if (call.method == 'exportVideoAsGif') return gifPath;
              if (call.method == 'exportStudioGif') return gifPath;
              return null;
            });

        final service = VideoStudioExportService(
          captureService: CaptureService(),
        );

        final fastRes = await service.exportGif(
          videoPath: '/tmp/in.mp4',
          targetPath: gifPath,
          startMs: 0,
          endMs: 2000,
          sourceVideoSize: const Size(1280, 720),
          framing: CanvasFraming.defaults,
          studioConfig: VideoStudioConfig.empty,
        );
        expect(fastRes, gifPath);
        expect(methodCalls.map((c) => c.method), <String>['exportVideoAsGif']);

        methodCalls.clear();
        final studioRes = await service.exportGif(
          videoPath: '/tmp/in.mp4',
          targetPath: gifPath,
          startMs: 0,
          endMs: 2000,
          sourceVideoSize: const Size(1280, 720),
          framing: CanvasFraming(enabled: true),
          studioConfig: VideoStudioConfig.empty,
          fps: 12,
          maxWidth: 640,
        );
        expect(studioRes, gifPath);
        expect(methodCalls.map((c) => c.method), <String>['exportStudioGif']);
        final recipe = Map<String, dynamic>.from(
          methodCalls.single.arguments as Map<dynamic, dynamic>,
        );
        expect(recipe['fps'], 12);
        expect(recipe['maxWidth'], 640);
      },
    );

    test(
      'cancelExport invokes cancelStudioExport and gates on macOS/Windows',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              methodCalls.add(call);
              return null;
            });

        final service = VideoStudioExportService(
          captureService: CaptureService(),
        );
        await service.cancelExport();
        expect(methodCalls.map((c) => c.method), <String>[
          'cancelStudioExport',
        ]);

        methodCalls.clear();
        CaptureService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = false;
        await service.cancelExport();
        expect(methodCalls, isEmpty);

        final captureService = CaptureService();
        expect(
          await captureService.exportStudioVideo(<String, dynamic>{}),
          isNull,
        );
        expect(
          await captureService.exportStudioGif(<String, dynamic>{}),
          isNull,
        );
        expect(methodCalls, isEmpty);
      },
    );

    test(
      'CaptureService.startScreenRecording forwards recordKeystrokes flag',
      () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              methodCalls.add(call);
              if (call.method == 'startScreenRecording') return true;
              return null;
            });

        final captureService = CaptureService();
        final ok = await captureService.startScreenRecording(
          targetPath: '/tmp/rec.mp4',
          thumbnailPath: '/tmp/thumb.png',
          fullScreen: true,
          recordKeystrokes: true,
        );

        expect(ok, isTrue);
        expect(methodCalls.single.method, 'startScreenRecording');
        final args = Map<String, dynamic>.from(
          methodCalls.single.arguments as Map<dynamic, dynamic>,
        );
        expect(args['recordKeystrokes'], isTrue);
      },
    );
  });
}
