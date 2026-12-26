import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/models/video_studio_config.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/video_studio_viewport.dart';
import 'package:snipsnap/views/components/video_zoom_track.dart';
import 'package:snipsnap/views/video_capture_player_view.dart';

class _FakeStudioVideoCaptureService extends CaptureService {
  int? lastSeekMs;
  int playCalls = 0;

  @override
  Future<NativeVideoPlayerInfo?> createVideoPlayer(String videoPath) async {
    return const NativeVideoPlayerInfo(
      textureId: 11,
      durationMs: 12000,
      width: 1280,
      height: 720,
      hasAudio: true,
    );
  }

  @override
  Future<void> playVideo(int textureId) async {
    playCalls++;
  }

  @override
  Future<void> pauseVideo(int textureId) async {}

  @override
  Future<void> setVideoSpeed(int textureId, double speed) async {}

  @override
  Future<void> setVideoMuted(int textureId, bool muted) async {}

  @override
  Future<void> setVideoVolume(int textureId, double volume) async {}

  @override
  Future<void> seekVideo(int textureId, int positionMs) async {
    lastSeekMs = positionMs;
  }

  @override
  Future<void> disposeVideoPlayer(int textureId) async {}

  @override
  Future<String?> extractVideoFrame({
    required String videoPath,
    required int timestampMs,
    required String targetPath,
  }) async {
    return null;
  }
}

Future<void> _guardFlutterErrors(Future<void> Function() body) async {
  final prev = FlutterError.onError;
  final captured = <FlutterErrorDetails>[];
  FlutterError.onError = captured.add;
  try {
    await body();
  } finally {
    FlutterError.onError = prev;
  }
  expect(
    captured,
    isEmpty,
    reason: captured.map((e) => e.exceptionAsString()).join('\n'),
  );
}

CaptureItem _sampleVideoCapture() {
  return CaptureItem(
    id: 'vid_studio_1',
    filePath: '/nonexistent/studio_demo.mp4',
    title: 'Studio Demo',
    createdAt: DateTime(2026, 12, 26, 10, 0),
    width: 1280,
    height: 720,
    mediaType: CaptureMediaType.video,
    durationMs: 12000,
    hasAudio: true,
  );
}

VideoStudioConfig _sampleStudioConfig() {
  return const VideoStudioConfig(
    autoZoomEnabled: true,
    keystrokeHudEnabled: true,
    zoomSegments: <VideoZoomSegment>[
      VideoZoomSegment(
        id: 'seg_1',
        startMs: 1000,
        endMs: 5000,
        focusX: 0.5,
        focusY: 0.5,
        zoomScale: 2.0,
      ),
    ],
    keystrokeEvents: <VideoKeystrokeEvent>[
      VideoKeystrokeEvent(
        timestampMs: 2500,
        keys: <String>['Cmd', 'K'],
        displayLabel: 'Cmd+K',
      ),
    ],
  );
}

void main() {
  for (final mode in SnipThemeMode.values) {
    for (final viewportSize in const <Size>[Size(1200, 820), Size(400, 720)]) {
      testWidgets(
        '[${mode.name}] renders VideoStudioViewport and VideoZoomTrack without overflow at ${viewportSize.width.toInt()}x${viewportSize.height.toInt()}',
        (tester) async {
          await _guardFlutterErrors(() async {
            final service = _FakeStudioVideoCaptureService();
            var studioConfig = _sampleStudioConfig();
            String? selectedId = 'seg_1';
            int toggleCalls = 0;

            await tester.pumpWidget(
              SnipThemeScope(
                theme: SnipTheme.forMode(mode),
                child: MaterialApp(
                  home: Scaffold(
                    body: SizedBox(
                      width: viewportSize.width,
                      height: viewportSize.height,
                      child: VideoCapturePlayerView(
                        capture: _sampleVideoCapture(),
                        captureService: service,
                        framing: CanvasFraming(enabled: true, padding: 32),
                        studioConfig: studioConfig,
                        selectedZoomSegmentId: selectedId,
                        onSelectZoomSegment: (id) => selectedId = id,
                        onStudioConfigChanged: (next) => studioConfig = next,
                        isStudioPanelOpen: false,
                        onToggleStudioPanel: () => toggleCalls++,
                        onGrabFrameAsScreenshot: (_) async {},
                        onTrimVideo: (_, _) async {},
                        onCopyVideo: () {},
                        onSaveVideoAs: () {},
                        onRevealInFolder: () {},
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();

            expect(find.byType(VideoStudioViewport), findsOneWidget);
            expect(find.byType(VideoZoomTrack), findsOneWidget);
            expect(find.byType(Texture), findsOneWidget);
            expect(
              find.byKey(const Key('video-studio-drawer-toggle')),
              findsOneWidget,
            );

            await tester.tap(
              find.byKey(const Key('video-studio-drawer-toggle')),
            );
            await tester.pump();
            expect(toggleCalls, 1);
          });
        },
      );
    }
  }

  testWidgets(
    'fires Export Studio MP4, Raw MP4, Studio GIF, and refocuses selected zoom segment',
    (tester) async {
      await _guardFlutterErrors(() async {
        final service = _FakeStudioVideoCaptureService();
        var studioConfig = _sampleStudioConfig();
        final savedCalls = <(int, int, bool)>[];
        final gifCalls = <(int, int, int, int, bool)>[];
        int? lastPosition;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.light(),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 820,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      return VideoCapturePlayerView(
                        capture: _sampleVideoCapture(),
                        captureService: service,
                        framing: CanvasFraming(enabled: true, padding: 32),
                        studioConfig: studioConfig,
                        selectedZoomSegmentId: 'seg_1',
                        onSelectZoomSegment: (_) {},
                        onStudioConfigChanged: (next) {
                          setState(() => studioConfig = next);
                        },
                        onPositionChanged: (ms) => lastPosition = ms,
                        onSaveStudioCopy:
                            (start, end, {required bakeStudio}) async {
                              savedCalls.add((start, end, bakeStudio));
                            },
                        onExportStudioGif:
                            (
                              start,
                              end,
                              fps,
                              maxWidth, {
                              required bakeStudio,
                            }) async {
                              gifCalls.add((
                                start,
                                end,
                                fps,
                                maxWidth,
                                bakeStudio,
                              ));
                            },
                        onGrabFrameAsScreenshot: (_) async {},
                        onTrimVideo: (_, _) async {},
                        onCopyVideo: () {},
                        onSaveVideoAs: () {},
                        onRevealInFolder: () {},
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Export Studio MP4'), findsOneWidget);
        expect(find.byKey(const Key('video-export-raw-mp4')), findsOneWidget);

        await tester.tap(find.text('Export Studio MP4'));
        await tester.pump();
        await tester.tap(find.byKey(const Key('video-export-raw-mp4')));
        await tester.pump();

        expect(savedCalls, <(int, int, bool)>[
          (0, 12000, true),
          (0, 12000, false),
        ]);

        // Tapping zoom segment seeks to midpoint (3000ms) and notifies parent.
        await tester.tap(find.byKey(const Key('zoom-segment-seg_1')));
        await tester.pump();
        expect(service.lastSeekMs, 3000);
        expect(lastPosition, 3000);

        // Tapping viewport refocuses selected zoom segment.
        final viewportRect = tester.getRect(find.byType(VideoStudioViewport));
        await tester.tapAt(
          Offset(
            viewportRect.left + viewportRect.width * 0.25,
            viewportRect.top + viewportRect.height * 0.25,
          ),
        );
        await tester.pump();
        expect(
          studioConfig.zoomSegments.first.focusX,
          isNot(closeTo(0.5, 0.05)),
        );

        // Studio GIF export invokes onExportStudioGif with bakeStudio: true.
        await tester.tap(find.byKey(const ValueKey('video-toggle-gif-btn')));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('video-export-gif-save-btn')),
        );
        await tester.pump();
        expect(gifCalls, <(int, int, int, int, bool)>[
          (0, 12000, 15, 720, true),
        ]);
      });
    },
  );

  testWidgets(
    'shows inline export progress bar, fires Cancel, and disables export buttons while exporting',
    (tester) async {
      await _guardFlutterErrors(() async {
        final service = _FakeStudioVideoCaptureService();
        int cancelCalls = 0;
        int saveCalls = 0;
        int copyCalls = 0;
        int saveAsCalls = 0;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.dark(),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 400,
                  height: 760,
                  child: VideoCapturePlayerView(
                    capture: _sampleVideoCapture(),
                    captureService: service,
                    framing: CanvasFraming(enabled: true, padding: 24),
                    studioConfig: _sampleStudioConfig(),
                    exportProgress: 0.48,
                    onCancelExport: () => cancelCalls++,
                    onSaveStudioCopy: (_, _, {required bakeStudio}) async {
                      saveCalls++;
                    },
                    onGrabFrameAsScreenshot: (_) async {},
                    onTrimVideo: (_, _) async {},
                    onCopyVideo: () => copyCalls++,
                    onSaveVideoAs: () => saveAsCalls++,
                    onRevealInFolder: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Exporting 48%'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(
          find.byKey(const Key('video-studio-cancel-export')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('video-studio-cancel-export')));
        await tester.pump();
        expect(cancelCalls, 1);

        // Export buttons must be disabled while exportProgress != null.
        await tester.tap(find.text('Export Studio MP4'));
        await tester.tap(find.byKey(const Key('video-export-raw-mp4')));
        await tester.tap(find.byKey(const ValueKey('video-copy-btn')));
        await tester.tap(find.byKey(const ValueKey('video-save-as-btn')));
        await tester.pump();

        expect(saveCalls, 0);
        expect(copyCalls, 0);
        expect(saveAsCalls, 0);
      });
    },
  );

  testWidgets(
    'guards NaN exportProgress as 0% and keeps viewport tap playback active for stale selectedZoomSegmentId',
    (tester) async {
      await _guardFlutterErrors(() async {
        final service = _FakeStudioVideoCaptureService();
        var studioConfig = _sampleStudioConfig();

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.light(),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 820,
                  child: VideoCapturePlayerView(
                    capture: _sampleVideoCapture(),
                    captureService: service,
                    framing: CanvasFraming(enabled: true, padding: 24),
                    studioConfig: studioConfig,
                    selectedZoomSegmentId: 'seg_stale',
                    exportProgress: double.nan,
                    onStudioConfigChanged: (next) => studioConfig = next,
                    onGrabFrameAsScreenshot: (_) async {},
                    onTrimVideo: (_, _) async {},
                    onCopyVideo: () {},
                    onSaveVideoAs: () {},
                    onRevealInFolder: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Exporting 0%'), findsOneWidget);
        expect(
          find.byKey(const Key('video-studio-focus-reticle')),
          findsNothing,
        );

        final viewportRect = tester.getRect(find.byType(VideoStudioViewport));
        await tester.tapAt(viewportRect.center);
        await tester.pump();
        expect(service.playCalls, 1);
      });
    },
  );
}
