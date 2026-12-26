import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/video_studio_config.dart';
// Gene - Dec, 26, 2026: import VideoZoomEngine to assert webcam bubble layout in tests
import 'package:snipsnap/services/video_zoom_engine.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/components/backdrop_panel.dart';
import 'package:snipsnap/views/components/video_studio_panel.dart';
import 'package:snipsnap/views/components/video_studio_viewport.dart';
import 'package:snipsnap/views/components/video_zoom_track.dart';

Widget _wrapTheme(SnipThemeMode mode, Widget child) {
  return SnipThemeScope(
    theme: SnipTheme.forMode(mode),
    child: MaterialApp(home: Scaffold(body: child)),
  );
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

void main() {
  group('VideoStudioViewport', () {
    for (final mode in SnipThemeMode.values) {
      for (final viewportSize in const <Size>[Size(800, 500), Size(320, 220)]) {
        testWidgets(
          '[${mode.name}] renders framed and unframed without overflow at ${viewportSize.width.toInt()}x${viewportSize.height.toInt()}',
          (tester) async {
            await _guardFlutterErrors(() async {
              const config = VideoStudioConfig(
                autoZoomEnabled: true,
                keystrokeHudEnabled: true,
                keystrokeHudPosition: KeystrokeHudPosition.bottomLeft,
                zoomSegments: <VideoZoomSegment>[
                  VideoZoomSegment(
                    id: 'seg_1',
                    startMs: 1000,
                    endMs: 4000,
                    focusX: 0.25,
                    focusY: 0.75,
                    zoomScale: 2.0,
                  ),
                ],
                keystrokeEvents: <VideoKeystrokeEvent>[
                  VideoKeystrokeEvent(
                    timestampMs: 2000,
                    keys: <String>['Cmd', 'K'],
                    displayLabel: 'Cmd+K',
                  ),
                  VideoKeystrokeEvent(
                    timestampMs: 2300,
                    keys: <String>['Enter'],
                    displayLabel: 'Enter',
                  ),
                  VideoKeystrokeEvent(
                    timestampMs: 2400,
                    keys: <String>['Esc'],
                    displayLabel: 'Esc',
                  ),
                ],
              );

              await tester.pumpWidget(
                _wrapTheme(
                  mode,
                  Center(
                    child: SizedBox(
                      width: viewportSize.width,
                      height: viewportSize.height,
                      child: VideoStudioViewport(
                        videoChild: const SizedBox.expand(
                          key: ValueKey('video-child-placeholder'),
                        ),
                        videoSize: const Size(1280, 720),
                        framing: CanvasFraming(
                          enabled: true,
                          backdropKind: FramingBackdropKind.gradient,
                          windowChrome: FramingWindowChrome.macOsDark,
                          windowTitle: 'Demo',
                          padding: 48,
                          cornerRadius: 16,
                        ),
                        studioConfig: config,
                        positionMs: 2500,
                        selectedZoomSegmentId: 'seg_1',
                        onRefocusSelectedZoom: (_) {},
                      ),
                    ),
                  ),
                ),
              );

              expect(
                find.byKey(const ValueKey('video-child-placeholder')),
                findsOneWidget,
              );
              expect(
                find.byKey(const Key('video-studio-focus-reticle')),
                findsOneWidget,
              );
              // Max 2 keystroke pills visible at once.
              expect(find.text('Cmd+K'), findsNothing);
              expect(find.text('Enter'), findsOneWidget);
              expect(find.text('Esc'), findsOneWidget);

              final hudAlign = tester.widget<Align>(
                find
                    .ancestor(
                      of: find.text('Enter'),
                      matching: find.byType(Align),
                    )
                    .first,
              );
              expect(hudAlign.alignment, Alignment.bottomLeft);

              // Unframed with non-positive size fallback.
              await tester.pumpWidget(
                _wrapTheme(
                  mode,
                  Center(
                    child: SizedBox(
                      width: viewportSize.width,
                      height: viewportSize.height,
                      child: VideoStudioViewport(
                        videoChild: const SizedBox.expand(
                          key: ValueKey('video-child-placeholder'),
                        ),
                        videoSize: Size.zero,
                        framing: CanvasFraming(enabled: false),
                        studioConfig: config.copyWith(
                          keystrokeHudEnabled: false,
                        ),
                        positionMs: 2500,
                      ),
                    ),
                  ),
                ),
              );

              expect(
                find.byKey(const ValueKey('video-child-placeholder')),
                findsOneWidget,
              );
              expect(
                find.byKey(const Key('video-studio-focus-reticle')),
                findsNothing,
              );
              expect(find.text('Enter'), findsNothing);
            });
          },
        );
      }
    }

    testWidgets('maps tap coordinates through active zoomed crop rect for refocus', (
      tester,
    ) async {
      Offset? refocused;
      const config = VideoStudioConfig(
        autoZoomEnabled: true,
        zoomSegments: <VideoZoomSegment>[
          VideoZoomSegment(
            id: 'seg_1',
            startMs: 0,
            endMs: 5000,
            focusX: 0.5,
            focusY: 0.5,
            zoomScale: 2.0,
          ),
        ],
      );

      await _guardFlutterErrors(() async {
        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: VideoStudioViewport(
                  videoChild: const ColoredBox(
                    key: ValueKey('video-surface'),
                    color: Color(0xFF202020),
                  ),
                  videoSize: const Size(1280, 720),
                  framing: CanvasFraming(enabled: false),
                  studioConfig: config,
                  positionMs: 2500,
                  selectedZoomSegmentId: 'seg_1',
                  onRefocusSelectedZoom: (pt) => refocused = pt,
                ),
              ),
            ),
          ),
        );

        // At t=2500, scale=2.0 centered at (0.5, 0.5) => crop is [0.25..0.75, 0.25..0.75].
        // Tapping the top-left quarter of the viewport (offset 0.25, 0.25 in viewport)
        // corresponds to source (0.25 + 0.25 * 0.5, 0.25 + 0.25 * 0.5) = (0.375, 0.375).
        final rect = tester.getRect(find.byType(VideoStudioViewport));
        await tester.tapAt(
          Offset(rect.left + rect.width * 0.25, rect.top + rect.height * 0.25),
        );
        await tester.pump();

        expect(refocused, isNotNull);
        expect(refocused!.dx, closeTo(0.375, 0.02));
        expect(refocused!.dy, closeTo(0.375, 0.02));
      });
    });

    testWidgets('ignores tap refocus when selectedZoomSegmentId is stale', (
      tester,
    ) async {
      Offset? refocused;
      const config = VideoStudioConfig(
        autoZoomEnabled: true,
        zoomSegments: <VideoZoomSegment>[
          VideoZoomSegment(
            id: 'seg_1',
            startMs: 0,
            endMs: 5000,
            focusX: 0.5,
            focusY: 0.5,
            zoomScale: 2.0,
          ),
        ],
      );

      await _guardFlutterErrors(() async {
        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            Center(
              child: SizedBox(
                width: 640,
                height: 360,
                child: VideoStudioViewport(
                  videoChild: const ColoredBox(
                    key: ValueKey('video-surface'),
                    color: Color(0xFF202020),
                  ),
                  videoSize: const Size(1280, 720),
                  framing: CanvasFraming(enabled: false),
                  studioConfig: config,
                  positionMs: 2500,
                  selectedZoomSegmentId: 'seg_stale',
                  onRefocusSelectedZoom: (pt) => refocused = pt,
                ),
              ),
            ),
          ),
        );

        expect(
          find.byKey(const Key('video-studio-focus-reticle')),
          findsNothing,
        );
        final rect = tester.getRect(find.byType(VideoStudioViewport));
        await tester.tapAt(rect.center);
        await tester.pump();
        expect(refocused, isNull);
      });
    });

    // Gene - Dec, 26, 2026: test webcam bubble geometry, mirror transform, zoom shrink, and toggle visibility
    testWidgets(
      'renders webcam bubble with corner geometry, mirror transform, zoom shrink, and hides when disabled',
      (tester) async {
        await _guardFlutterErrors(() async {
          const baseConfig = VideoStudioConfig(
            autoZoomEnabled: true,
            zoomSegments: <VideoZoomSegment>[
              VideoZoomSegment(
                id: 'seg_1',
                startMs: 1000,
                endMs: 4000,
                focusX: 0.5,
                focusY: 0.5,
                zoomScale: 2.0,
              ),
            ],
            webcam: WebcamPipConfig(
              enabled: true,
              shape: WebcamShape.circle,
              corner: WebcamCorner.bottomLeft,
              sizeRatio: 0.22,
              mirrored: true,
              showBorder: true,
              shrinkDuringZoom: true,
            ),
          );

          Future<void> pumpViewport(
            VideoStudioConfig config,
            int positionMs, {
            Widget? webcamChild = const ColoredBox(
              key: ValueKey('webcam-child-placeholder'),
              color: Color(0xFF2E7D32),
            ),
          }) async {
            await tester.pumpWidget(
              _wrapTheme(
                SnipThemeMode.light,
                Center(
                  child: SizedBox(
                    width: 800,
                    height: 450,
                    child: VideoStudioViewport(
                      videoChild: const ColoredBox(
                        key: ValueKey('video-child-placeholder'),
                        color: Color(0xFF101010),
                      ),
                      videoSize: const Size(1280, 720),
                      webcamChild: webcamChild,
                      webcamSize: const Size(1280, 720),
                      framing: CanvasFraming(enabled: false),
                      studioConfig: config,
                      positionMs: positionMs,
                    ),
                  ),
                ),
              ),
            );
          }

          await pumpViewport(baseConfig, 0);
          final bubbleFinder = find.byKey(
            const ValueKey('video-studio-webcam-bubble'),
          );
          expect(bubbleFinder, findsOneWidget);
          expect(
            find.byKey(const ValueKey('webcam-child-placeholder')),
            findsOneWidget,
          );

          final expectedUnzoomed = VideoZoomEngine.computeWebcamRect(
            const Size(800, 450),
            baseConfig.webcam,
            zoomScale: 1.0,
          );
          final viewportRect = tester.getRect(find.byType(VideoStudioViewport));
          final unzoomedRect = tester.getRect(bubbleFinder);
          expect(
            unzoomedRect.left - viewportRect.left,
            closeTo(expectedUnzoomed.rect.left, 0.5),
          );
          expect(
            unzoomedRect.top - viewportRect.top,
            closeTo(expectedUnzoomed.rect.top, 0.5),
          );
          expect(unzoomedRect.width, closeTo(expectedUnzoomed.rect.width, 0.5));
          expect(
            unzoomedRect.height,
            closeTo(expectedUnzoomed.rect.height, 0.5),
          );

          final flipTransforms = tester.widgetList<Transform>(
            find.descendant(of: bubbleFinder, matching: find.byType(Transform)),
          );
          expect(
            flipTransforms.any((tr) => tr.transform.storage[0] < 0),
            isTrue,
          );

          // At t=2500 (inside zoom segment), bubble shrinks.
          await pumpViewport(baseConfig, 2500);
          final zoomedRect = tester.getRect(bubbleFinder);
          expect(zoomedRect.height, lessThan(unzoomedRect.height));

          // Unmirrored keeps positive x scale.
          await pumpViewport(
            baseConfig.copyWith(
              webcam: baseConfig.webcam.copyWith(mirrored: false),
            ),
            0,
          );
          final unmirroredTransforms = tester.widgetList<Transform>(
            find.descendant(of: bubbleFinder, matching: find.byType(Transform)),
          );
          expect(
            unmirroredTransforms.any((tr) => tr.transform.storage[0] < 0),
            isFalse,
          );

          // Disabled webcam hides bubble.
          await pumpViewport(
            baseConfig.copyWith(
              webcam: baseConfig.webcam.copyWith(enabled: false),
            ),
            0,
          );
          expect(bubbleFinder, findsNothing);

          // Null webcamChild hides bubble.
          await pumpViewport(baseConfig, 0, webcamChild: null);
          expect(bubbleFinder, findsNothing);
        });
      },
    );
  });

  group('VideoZoomTrack', () {
    for (final mode in SnipThemeMode.values) {
      for (final width in const <double>[700, 280]) {
        testWidgets(
          '[${mode.name}] renders controls and segments without overflow at width $width',
          (tester) async {
            await _guardFlutterErrors(() async {
              const config = VideoStudioConfig(
                autoZoomEnabled: true,
                clickEvents: <VideoClickEvent>[
                  VideoClickEvent(timestampMs: 2000, x: 0.4, y: 0.6),
                ],
                zoomSegments: <VideoZoomSegment>[
                  VideoZoomSegment(
                    id: 'seg_a',
                    startMs: 1000,
                    endMs: 3500,
                    focusX: 0.4,
                    focusY: 0.6,
                    zoomScale: 1.75,
                  ),
                ],
              );

              await tester.pumpWidget(
                _wrapTheme(
                  mode,
                  Center(
                    child: SizedBox(
                      width: width,
                      child: VideoZoomTrack(
                        durationMs: 10000,
                        positionMs: 2000,
                        studioConfig: config,
                        selectedSegmentId: 'seg_a',
                        onSelectSegment: (_) {},
                        onConfigChanged: (_) {},
                        onSeek: (_) {},
                      ),
                    ),
                  ),
                ),
              );

              expect(find.byKey(const Key('zoom-track-add')), findsOneWidget);
              expect(find.byKey(const Key('zoom-track-auto')), findsOneWidget);
              expect(
                find.byKey(const Key('zoom-segment-seg_a')),
                findsOneWidget,
              );
            });
          },
        );
      }
    }

    testWidgets(
      'supports adding manual segment, auto-generating, selecting, sliding, and resizing',
      (tester) async {
        var config = const VideoStudioConfig(
          autoZoomEnabled: false,
          defaultZoomScale: 1.8,
          clickEvents: <VideoClickEvent>[
            VideoClickEvent(timestampMs: 1500, x: 0.3, y: 0.3),
            VideoClickEvent(timestampMs: 7500, x: 0.8, y: 0.7),
          ],
        );
        String? selectedId;
        int? soughtMs;

        await _guardFlutterErrors(() async {
          await tester.pumpWidget(
            _wrapTheme(
              SnipThemeMode.light,
              Center(
                child: SizedBox(
                  width: 680,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      return VideoZoomTrack(
                        durationMs: 10000,
                        positionMs: 5000,
                        studioConfig: config,
                        selectedSegmentId: selectedId,
                        onSelectSegment: (id) =>
                            setState(() => selectedId = id),
                        onConfigChanged: (next) =>
                            setState(() => config = next),
                        onSeek: (ms) => soughtMs = ms,
                      );
                    },
                  ),
                ),
              ),
            ),
          );

          // Add manual segment centered at 5000ms (4000..6000).
          await tester.tap(find.byKey(const Key('zoom-track-add')));
          await tester.pump();
          expect(config.autoZoomEnabled, isTrue);
          expect(config.zoomSegments.length, 1);
          expect(config.zoomSegments.first.startMs, 4000);
          expect(config.zoomSegments.first.endMs, 6000);
          expect(selectedId, config.zoomSegments.first.id);

          // Tap segment to select and seek to midpoint.
          await tester.tap(
            find.byKey(Key('zoom-segment-${config.zoomSegments.first.id}')),
          );
          await tester.pump();
          expect(soughtMs, 5000);

          // Slide segment right.
          final segFinder = find.byKey(
            Key('zoom-segment-${config.zoomSegments.first.id}'),
          );
          await tester.drag(segFinder, const Offset(60, 0));
          await tester.pump();
          expect(config.zoomSegments.first.startMs, greaterThan(4000));
          expect(config.zoomSegments.first.durationMs, 2000);

          // Resize right edge handle.
          final beforeEnd = config.zoomSegments.first.endMs;
          final barRect = tester.getRect(segFinder);
          await tester.dragFrom(
            Offset(barRect.right - 2, barRect.center.dy),
            const Offset(40, 0),
          );
          await tester.pump();
          expect(config.zoomSegments.first.endMs, greaterThan(beforeEnd));

          // Auto-generate from click events.
          await tester.tap(find.byKey(const Key('zoom-track-auto')));
          await tester.pump();
          expect(config.autoZoomEnabled, isTrue);
          expect(config.zoomSegments.length, 2);
          expect(config.zoomSegments.every((s) => s.isAutoGenerated), isTrue);

          // Left-edge resize and neighbor clamping on auto_zoom_0.
          final firstFinder = find.byKey(const Key('zoom-segment-auto_zoom_0'));
          final firstRect = tester.getRect(firstFinder);
          final origStart = config.zoomSegments[0].startMs;
          await tester.dragFrom(
            Offset(firstRect.left + 2, firstRect.center.dy),
            const Offset(-25, 0),
          );
          await tester.pump();
          expect(config.zoomSegments[0].startMs, lessThan(origStart));

          // Dragging first segment far right clamps before second segment's start.
          await tester.drag(firstFinder, const Offset(600, 0));
          await tester.pump();
          expect(
            config.zoomSegments[0].endMs,
            lessThanOrEqualTo(config.zoomSegments[1].startMs),
          );
        });
      },
    );

    testWidgets('hides Auto button when clickEvents is empty', (tester) async {
      await _guardFlutterErrors(() async {
        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.light,
            SizedBox(
              width: 500,
              child: VideoZoomTrack(
                durationMs: 10000,
                positionMs: 1000,
                studioConfig: VideoStudioConfig.empty,
                selectedSegmentId: null,
                onSelectSegment: (_) {},
                onConfigChanged: (_) {},
              ),
            ),
          ),
        );
        expect(find.byKey(const Key('zoom-track-add')), findsOneWidget);
        expect(find.byKey(const Key('zoom-track-auto')), findsNothing);
      });
    });
  });

  group('VideoStudioPanel', () {
    for (final mode in SnipThemeMode.values) {
      for (final panelSize in const <Size>[Size(250, 700), Size(250, 360)]) {
        testWidgets(
          '[${mode.name}] renders all 3 tabs without overflow at ${panelSize.width.toInt()}x${panelSize.height.toInt()}',
          (tester) async {
            await _guardFlutterErrors(() async {
              var framing = CanvasFraming(enabled: true);
              var config = const VideoStudioConfig(
                autoZoomEnabled: true,
                keystrokeHudEnabled: true,
                clickEvents: <VideoClickEvent>[
                  VideoClickEvent(timestampMs: 1200, x: 0.4, y: 0.4),
                ],
                zoomSegments: <VideoZoomSegment>[
                  VideoZoomSegment(
                    id: 'seg_1',
                    startMs: 1000,
                    endMs: 3200,
                    focusX: 0.4,
                    focusY: 0.4,
                    zoomScale: 1.75,
                  ),
                ],
                keystrokeEvents: <VideoKeystrokeEvent>[
                  VideoKeystrokeEvent(
                    timestampMs: 4000,
                    keys: <String>['Cmd', 'Shift', 'S'],
                    displayLabel: 'Cmd+Shift+S',
                  ),
                ],
              );
              String? selectedId = 'seg_1';

              await tester.pumpWidget(
                _wrapTheme(
                  mode,
                  SizedBox(
                    width: panelSize.width,
                    height: panelSize.height,
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        return VideoStudioPanel(
                          width: panelSize.width,
                          framing: framing,
                          onFramingChanged: (next) =>
                              setState(() => framing = next),
                          studioConfig: config,
                          onStudioConfigChanged: (next) =>
                              setState(() => config = next),
                          durationMs: 10000,
                          positionMs: 2000,
                          selectedZoomSegmentId: selectedId,
                          onSelectZoomSegment: (id) =>
                              setState(() => selectedId = id),
                          onClose: () {},
                        );
                      },
                    ),
                  ),
                ),
              );

              expect(find.byType(BackdropPanel), findsOneWidget);

              await tester.tap(find.byKey(const Key('video-studio-tab-zoom')));
              await tester.pump();
              expect(find.text('Auto-Zoom'), findsOneWidget);
              expect(find.text('Click video to move focus'), findsOneWidget);

              await tester.tap(find.byKey(const Key('video-studio-tab-keys')));
              await tester.pump();
              expect(find.text('Keystroke HUD'), findsOneWidget);
              expect(find.text('1 shortcuts recorded'), findsOneWidget);
              expect(find.text('0:04'), findsOneWidget);
              expect(find.text('Cmd+Shift+S'), findsOneWidget);
            });
          },
        );
      }
    }

    testWidgets(
      'Zoom and Keys tabs mutate studioConfig and manage segment selection',
      (tester) async {
        var config = const VideoStudioConfig(
          autoZoomEnabled: false,
          defaultZoomScale: 1.75,
          keystrokeHudEnabled: false,
          keystrokeHudPosition: KeystrokeHudPosition.bottomCenter,
          clickEvents: <VideoClickEvent>[
            VideoClickEvent(timestampMs: 1000, x: 0.2, y: 0.3),
          ],
          zoomSegments: <VideoZoomSegment>[
            VideoZoomSegment(
              id: 'seg_1',
              startMs: 500,
              endMs: 2500,
              focusX: 0.2,
              focusY: 0.3,
              zoomScale: 1.6,
            ),
          ],
          keystrokeEvents: <VideoKeystrokeEvent>[
            VideoKeystrokeEvent(
              timestampMs: 4000,
              keys: <String>['Cmd', 'K'],
              displayLabel: 'Cmd+K',
            ),
            VideoKeystrokeEvent(
              timestampMs: 6500,
              keys: <String>['Cmd', 'C'],
              displayLabel: 'Cmd+C',
            ),
          ],
        );
        String? selectedId = 'seg_1';
        var closed = false;

        await _guardFlutterErrors(() async {
          await tester.pumpWidget(
            _wrapTheme(
              SnipThemeMode.dark,
              SizedBox(
                width: 250,
                height: 700,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    return VideoStudioPanel(
                      framing: CanvasFraming(enabled: false),
                      onFramingChanged: (_) {},
                      studioConfig: config,
                      onStudioConfigChanged: (next) =>
                          setState(() => config = next),
                      durationMs: 10000,
                      positionMs: 5000,
                      selectedZoomSegmentId: selectedId,
                      onSelectZoomSegment: (id) =>
                          setState(() => selectedId = id),
                      onClose: () => closed = true,
                    );
                  },
                ),
              ),
            ),
          );

          await tester.tap(find.byKey(const Key('video-studio-tab-zoom')));
          await tester.pump();

          await tester.tap(
            find.byKey(const Key('video-studio-auto-zoom-toggle')),
          );
          await tester.pump();
          expect(config.autoZoomEnabled, isTrue);

          await tester.tap(find.text('Center Focus'));
          await tester.pump();
          expect(config.zoomSegments.first.focusX, 0.5);
          expect(config.zoomSegments.first.focusY, 0.5);

          await tester.tap(
            find.byKey(const Key('video-studio-delete-segment')),
          );
          await tester.pump();
          expect(config.zoomSegments, isEmpty);
          expect(selectedId, isNull);

          await tester.tap(find.byKey(const Key('video-studio-add-zoom')));
          await tester.pump();
          expect(config.zoomSegments.length, 1);
          expect(selectedId, config.zoomSegments.first.id);

          await tester.tap(find.text('Clear All'));
          await tester.pump();
          expect(config.zoomSegments, isEmpty);
          expect(selectedId, isNull);

          await tester.tap(find.text('Regenerate'));
          await tester.pump();
          expect(config.zoomSegments.length, 1);

          await tester.tap(find.byKey(const Key('video-studio-tab-keys')));
          await tester.pump();

          await tester.tap(find.byKey(const Key('video-studio-keys-toggle')));
          await tester.pump();
          expect(config.keystrokeHudEnabled, isTrue);

          await tester.tap(find.text('Right'));
          await tester.pump();
          expect(config.keystrokeHudPosition, KeystrokeHudPosition.bottomRight);

          expect(find.text('2 shortcuts recorded'), findsOneWidget);
          await tester.tap(find.byKey(const Key('video-studio-delete-key-0')));
          await tester.pump();
          expect(config.keystrokeEvents.length, 1);
          expect(config.keystrokeEvents.first.displayLabel, 'Cmd+C');
          expect(find.text('1 shortcuts recorded'), findsOneWidget);

          await tester.tap(find.byTooltip('Hide Video Studio'));
          await tester.pump();
          expect(closed, isTrue);
        });
      },
    );

    // Gene - Dec, 26, 2026: test 4-tab layout with Cam tab in 250px light/dark modes and Cam controls
    for (final mode in SnipThemeMode.values) {
      for (final hasCam in const <bool>[false, true]) {
        testWidgets(
          '[${mode.name}] renders 4 tabs and Cam tab (hasWebcamTrack=$hasCam) without overflow at 250x420',
          (tester) async {
            await _guardFlutterErrors(() async {
              var config = VideoStudioConfig.empty;
              await tester.pumpWidget(
                _wrapTheme(
                  mode,
                  SizedBox(
                    width: 250,
                    height: 420,
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        return VideoStudioPanel(
                          width: 250,
                          framing: CanvasFraming(enabled: false),
                          onFramingChanged: (_) {},
                          hasWebcamTrack: hasCam,
                          studioConfig: config,
                          onStudioConfigChanged: (next) =>
                              setState(() => config = next),
                          durationMs: 10000,
                          positionMs: 0,
                          selectedZoomSegmentId: null,
                          onSelectZoomSegment: (_) {},
                          onClose: () {},
                        );
                      },
                    ),
                  ),
                ),
              );

              expect(
                find.byKey(const Key('video-studio-tab-backdrop')),
                findsOneWidget,
              );
              expect(
                find.byKey(const Key('video-studio-tab-zoom')),
                findsOneWidget,
              );
              expect(
                find.byKey(const Key('video-studio-tab-keys')),
                findsOneWidget,
              );
              expect(
                find.byKey(const Key('video-studio-tab-cam')),
                findsOneWidget,
              );

              await tester.tap(find.byKey(const Key('video-studio-tab-cam')));
              await tester.pump();

              if (!hasCam) {
                expect(
                  find.text(
                    'No webcam track on this recording. Enable Webcam PiP before recording to add one.',
                  ),
                  findsOneWidget,
                );
                expect(
                  find.byKey(const Key('video-studio-cam-toggle')),
                  findsNothing,
                );
              } else {
                expect(
                  find.byKey(const Key('video-studio-cam-toggle')),
                  findsOneWidget,
                );
                expect(find.text('Show Webcam'), findsOneWidget);
                expect(find.text('22%'), findsOneWidget);
              }
            });
          },
        );
      }
    }

    testWidgets('Cam tab mutates webcam config controls', (tester) async {
      var config = VideoStudioConfig.empty;
      await _guardFlutterErrors(() async {
        await tester.pumpWidget(
          _wrapTheme(
            SnipThemeMode.dark,
            SizedBox(
              width: 250,
              height: 700,
              child: StatefulBuilder(
                builder: (context, setState) {
                  return VideoStudioPanel(
                    framing: CanvasFraming(enabled: false),
                    onFramingChanged: (_) {},
                    hasWebcamTrack: true,
                    studioConfig: config,
                    onStudioConfigChanged: (next) =>
                        setState(() => config = next),
                    durationMs: 10000,
                    positionMs: 0,
                    selectedZoomSegmentId: null,
                    onSelectZoomSegment: (_) {},
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('video-studio-tab-cam')));
        await tester.pump();

        await tester.tap(find.byKey(const Key('video-studio-cam-toggle')));
        await tester.pump();
        expect(config.webcam.enabled, isFalse);

        await tester.tap(find.byKey(const Key('video-studio-cam-toggle')));
        await tester.pump();
        expect(config.webcam.enabled, isTrue);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-shape-roundedRect')),
        );
        await tester.pump();
        expect(config.webcam.shape, WebcamShape.roundedRect);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-shape-square')),
        );
        await tester.pump();
        expect(config.webcam.shape, WebcamShape.square);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-shape-circle')),
        );
        await tester.pump();
        expect(config.webcam.shape, WebcamShape.circle);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-corner-topRight')),
        );
        await tester.pump();
        expect(config.webcam.corner, WebcamCorner.topRight);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-corner-topLeft')),
        );
        await tester.pump();
        expect(config.webcam.corner, WebcamCorner.topLeft);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-corner-bottomRight')),
        );
        await tester.pump();
        expect(config.webcam.corner, WebcamCorner.bottomRight);

        await tester.tap(
          find.byKey(const Key('video-studio-cam-corner-bottomLeft')),
        );
        await tester.pump();
        expect(config.webcam.corner, WebcamCorner.bottomLeft);

        final sliderFinder = find.byKey(
          const Key('video-studio-cam-size-slider'),
        );
        expect(sliderFinder, findsOneWidget);
        await tester.drag(sliderFinder, const Offset(80, 0));
        await tester.pump();
        expect(config.webcam.sizeRatio, greaterThan(0.22));
        expect(config.webcam.sizeRatio, lessThanOrEqualTo(0.34));

        await tester.tap(find.byKey(const Key('video-studio-cam-mirror')));
        await tester.pump();
        expect(config.webcam.mirrored, isFalse);

        await tester.tap(find.byKey(const Key('video-studio-cam-border')));
        await tester.pump();
        expect(config.webcam.showBorder, isFalse);

        await tester.tap(find.byKey(const Key('video-studio-cam-shrink')));
        await tester.pump();
        expect(config.webcam.shrinkDuringZoom, isFalse);
      });
    });
  });
}
