// Gene - Dec, 26, 2026: import dart:async for Completer in stale webcam async init test
import 'dart:async';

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
  // Gene - Dec, 26, 2026: track per-texture calls for dual-texture webcam player tests
  int _nextTextureId = 11;
  final Map<int, String> createdPaths = <int, String>{};
  final Map<int, VideoPlayerListener> listeners = <int, VideoPlayerListener>{};
  final List<int> disposedTextureIds = <int>[];
  final Map<int, bool> mutedByTexture = <int, bool>{};
  final Map<int, double> speedByTexture = <int, double>{};
  final List<(int, int)> seekLog = <(int, int)>[];
  final List<int> playLog = <int>[];
  final List<int> pauseLog = <int>[];
  Completer<NativeVideoPlayerInfo?>? pendingWebcamCompleter;

  @override
  void registerVideoPlayerListener(
    int textureId,
    VideoPlayerListener listener,
  ) {
    listeners[textureId] = listener;
  }

  @override
  void unregisterVideoPlayerListener(int textureId) {
    listeners.remove(textureId);
  }

  // Gene - Dec, 26, 2026: support per-texture IDs and optional async completer for webcam path
  // @override
  // Future<NativeVideoPlayerInfo?> createVideoPlayer(String videoPath) async {
  //   return const NativeVideoPlayerInfo(
  //     textureId: 11,
  //     durationMs: 12000,
  //     width: 1280,
  //     height: 720,
  //     hasAudio: true,
  //   );
  // }
  //
  // @override
  // Future<void> playVideo(int textureId) async {
  //   playCalls++;
  // }
  //
  // @override
  // Future<void> pauseVideo(int textureId) async {}
  //
  // @override
  // Future<void> setVideoSpeed(int textureId, double speed) async {}
  //
  // @override
  // Future<void> setVideoMuted(int textureId, bool muted) async {}
  //
  // @override
  // Future<void> setVideoVolume(int textureId, double volume) async {}
  //
  // @override
  // Future<void> seekVideo(int textureId, int positionMs) async {
  //   lastSeekMs = positionMs;
  // }
  //
  // @override
  // Future<void> disposeVideoPlayer(int textureId) async {}
  @override
  Future<NativeVideoPlayerInfo?> createVideoPlayer(String videoPath) async {
    if (videoPath.contains('.cam.') && pendingWebcamCompleter != null) {
      return pendingWebcamCompleter!.future;
    }
    final tid = _nextTextureId++;
    createdPaths[tid] = videoPath;
    if (videoPath.contains('.cam.')) {
      return NativeVideoPlayerInfo(
        textureId: tid,
        durationMs: 12000,
        width: 640,
        height: 480,
        hasAudio: true,
      );
    }
    return NativeVideoPlayerInfo(
      textureId: tid,
      durationMs: 12000,
      width: 1280,
      height: 720,
      hasAudio: true,
    );
  }

  @override
  Future<void> playVideo(int textureId) async {
    playCalls++;
    playLog.add(textureId);
  }

  @override
  Future<void> pauseVideo(int textureId) async {
    pauseLog.add(textureId);
  }

  @override
  Future<void> setVideoSpeed(int textureId, double speed) async {
    speedByTexture[textureId] = speed;
  }

  @override
  Future<void> setVideoMuted(int textureId, bool muted) async {
    mutedByTexture[textureId] = muted;
  }

  @override
  Future<void> setVideoVolume(int textureId, double volume) async {}

  @override
  Future<void> seekVideo(int textureId, int positionMs) async {
    lastSeekMs = positionMs;
    seekLog.add((textureId, positionMs));
  }

  @override
  Future<void> disposeVideoPlayer(int textureId) async {
    unregisterVideoPlayerListener(textureId);
    disposedTextureIds.add(textureId);
  }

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

  // Gene - Dec, 26, 2026: dual-texture webcam init, mute, playback sync, toggle disposal, reload, and stale async guard
  testWidgets(
    'syncs muted webcam Texture with play, pause, seek, speed, and activates Studio MP4',
    (tester) async {
      await _guardFlutterErrors(() async {
        final service = _FakeStudioVideoCaptureService();
        const camPath = '/nonexistent/studio_demo.snipsnap.cam.mp4';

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
                    webcamFilePath: camPath,
                    framing: CanvasFraming(enabled: false),
                    studioConfig: VideoStudioConfig.empty,
                    onSaveStudioCopy: (_, _, {required bakeStudio}) async {},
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

        final mainEntry = service.createdPaths.entries.firstWhere(
          (e) => e.value == '/nonexistent/studio_demo.mp4',
        );
        final camEntry = service.createdPaths.entries.firstWhere(
          (e) => e.value == camPath,
        );
        final mainTexId = mainEntry.key;
        final camTexId = camEntry.key;

        expect(service.mutedByTexture[camTexId], isTrue);
        expect(find.byType(Texture), findsNWidgets(2));
        expect(
          find.byKey(const ValueKey('video-studio-webcam-bubble')),
          findsOneWidget,
        );
        // Webcam alone activates Export Studio MP4 / Raw MP4.
        expect(
          find.byKey(const ValueKey('video-export-studio-mp4')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('video-export-raw-mp4')), findsOneWidget);

        // Play syncs both textures and keeps webcam muted even if main is muted/unmuted.
        await tester.tap(find.byKey(const ValueKey('video-play-pause-btn')));
        await tester.pump();
        expect(service.playLog, containsAll(<int>[mainTexId, camTexId]));
        expect(service.mutedByTexture[camTexId], isTrue);

        // Speed change syncs to both textures.
        await tester.tap(find.text('1.5x'));
        await tester.pump();
        expect(service.speedByTexture[mainTexId], 1.5);
        expect(service.speedByTexture[camTexId], 1.5);

        // Pause syncs to both textures.
        await tester.tap(find.byKey(const ValueKey('video-play-pause-btn')));
        await tester.pump();
        expect(service.pauseLog, containsAll(<int>[mainTexId, camTexId]));

        // Step forward seeks both textures.
        service.seekLog.clear();
        await tester.tap(find.byKey(const ValueKey('video-step-forward-btn')));
        await tester.pump();
        expect(
          service.seekLog.where((e) => e.$1 == mainTexId).isNotEmpty,
          isTrue,
        );
        expect(
          service.seekLog.where((e) => e.$1 == camTexId).isNotEmpty,
          isTrue,
        );

        // Main mute toggle does not unmute webcam.
        await tester.tap(find.byKey(const ValueKey('video-mute-btn')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('video-mute-btn')));
        await tester.pump();
        expect(service.mutedByTexture[camTexId], isTrue);

        // Restart from end re-seeks both textures to trim start (0).
        service.listeners[mainTexId]?.onCompleted?.call();
        await tester.pump();
        expect(service.pauseLog, contains(camTexId));
        service.seekLog.clear();
        await tester.tap(find.byKey(const ValueKey('video-play-pause-btn')));
        await tester.pump();
        expect(service.seekLog, contains((mainTexId, 0)));
        expect(service.seekLog, contains((camTexId, 0)));
      });
    },
  );

  testWidgets(
    'disposes webcam player on toggle off, re-opens at current pos/speed, and reloads on capture update',
    (tester) async {
      await _guardFlutterErrors(() async {
        final service = _FakeStudioVideoCaptureService();
        const camPath = '/nonexistent/studio_demo.snipsnap.cam.mp4';
        var capture = _sampleVideoCapture();
        var studioConfig = VideoStudioConfig.empty;
        late StateSetter hostSetState;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.dark(),
            child: MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 1200,
                  height: 820,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      hostSetState = setState;
                      return VideoCapturePlayerView(
                        capture: capture,
                        captureService: service,
                        webcamFilePath: camPath,
                        framing: CanvasFraming(enabled: false),
                        studioConfig: studioConfig,
                        onSaveStudioCopy:
                            (_, _, {required bakeStudio}) async {},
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

        final firstCamTexId = service.createdPaths.entries
            .firstWhere((e) => e.value == camPath)
            .key;
        expect(find.byType(Texture), findsNWidgets(2));

        // Move playhead to 33ms and change speed to 2.0x before disabling webcam.
        await tester.tap(find.byKey(const ValueKey('video-step-forward-btn')));
        await tester.tap(find.text('2.0x'));
        await tester.pump();

        hostSetState(() {
          studioConfig = studioConfig.copyWith(
            webcam: studioConfig.webcam.copyWith(enabled: false),
          );
        });
        await tester.pump();

        expect(service.disposedTextureIds, contains(firstCamTexId));
        expect(find.byType(Texture), findsOneWidget);
        expect(
          find.byKey(const ValueKey('video-studio-webcam-bubble')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('video-export-studio-mp4')),
          findsNothing,
        );

        // Re-enable webcam: opens new texture and applies mute + speed + seek.
        service.seekLog.clear();
        hostSetState(() {
          studioConfig = studioConfig.copyWith(
            webcam: studioConfig.webcam.copyWith(enabled: true),
          );
        });
        // Pump once to run didUpdateWidget -> _initWebcamPlayer, then again to build setState's Texture.
        await tester.pump();
        await tester.pump();

        final secondCamTexId = service.createdPaths.keys
            .where((id) => service.createdPaths[id] == camPath)
            .last;
        expect(secondCamTexId, isNot(firstCamTexId));
        expect(service.mutedByTexture[secondCamTexId], isTrue);
        expect(service.speedByTexture[secondCamTexId], 2.0);
        expect(service.seekLog, contains((secondCamTexId, 33)));
        expect(find.byType(Texture), findsNWidgets(2));

        // Simulate in-place trim/cut reload (new filePath + durationMs).
        hostSetState(() {
          capture = CaptureItem(
            id: capture.id,
            filePath: '/nonexistent/studio_demo_trimmed.mp4',
            title: capture.title,
            createdAt: capture.createdAt,
            width: capture.width,
            height: capture.height,
            mediaType: capture.mediaType,
            durationMs: 8000,
            hasAudio: capture.hasAudio,
          );
        });
        await tester.pump();
        await tester.pump();

        expect(service.disposedTextureIds, contains(secondCamTexId));
        final reloadedCamTexId = service.createdPaths.keys
            .where((id) => service.createdPaths[id] == camPath)
            .last;
        expect(reloadedCamTexId, isNot(secondCamTexId));
        expect(find.byType(Texture), findsNWidgets(2));

        // Unmount disposes the active webcam texture.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(service.disposedTextureIds, contains(reloadedCamTexId));
      });
    },
  );

  testWidgets(
    'disposes stale async webcam player when toggled off before createVideoPlayer resolves',
    (tester) async {
      await _guardFlutterErrors(() async {
        final service = _FakeStudioVideoCaptureService();
        final completer = Completer<NativeVideoPlayerInfo?>();
        service.pendingWebcamCompleter = completer;
        var studioConfig = VideoStudioConfig.empty;
        late StateSetter hostSetState;

        await tester.pumpWidget(
          SnipThemeScope(
            theme: SnipTheme.light(),
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    hostSetState = setState;
                    return VideoCapturePlayerView(
                      capture: _sampleVideoCapture(),
                      captureService: service,
                      webcamFilePath: '/nonexistent/late.cam.mp4',
                      studioConfig: studioConfig,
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
        );
        await tester.pump();

        // Disable webcam before the async createVideoPlayer completes.
        hostSetState(() {
          studioConfig = studioConfig.copyWith(
            webcam: studioConfig.webcam.copyWith(enabled: false),
          );
        });
        await tester.pump();

        completer.complete(
          const NativeVideoPlayerInfo(
            textureId: 99,
            durationMs: 12000,
            width: 640,
            height: 480,
            hasAudio: true,
          ),
        );
        await tester.pump();

        expect(service.disposedTextureIds, contains(99));
        expect(find.byType(Texture), findsOneWidget);
      });
    },
  );
}
