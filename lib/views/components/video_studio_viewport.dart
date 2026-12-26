import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../models/canvas_framing.dart';
import '../../models/video_studio_config.dart';
import '../../services/video_zoom_engine.dart';
import '../../utils/framing_layout.dart';
import '../../utils/snip_theme.dart';
import 'framing_renderer.dart';

/// Live preview viewport for Video Studio framing, zoom camera, and keystroke HUD.
class VideoStudioViewport extends StatelessWidget {
  final Widget videoChild;
  final Size videoSize;
  final CanvasFraming framing;
  final ui.Image? backdropImage;
  final Color? autoEdgeColor;
  final VideoStudioConfig studioConfig;
  final int positionMs;
  final String? selectedZoomSegmentId;
  final ValueChanged<Offset>? onRefocusSelectedZoom;
  // Gene - Dec, 26, 2026: add optional webcam texture widget and aspect ratio hint
  final Widget? webcamChild;
  final Size? webcamSize;

  // Gene - Dec, 26, 2026: keep previous constructor commented while adding webcam props
  // const VideoStudioViewport({
  //   super.key,
  //   required this.videoChild,
  //   required this.videoSize,
  //   required this.framing,
  //   this.backdropImage,
  //   this.autoEdgeColor,
  //   required this.studioConfig,
  //   required this.positionMs,
  //   this.selectedZoomSegmentId,
  //   this.onRefocusSelectedZoom,
  // });
  const VideoStudioViewport({
    super.key,
    required this.videoChild,
    required this.videoSize,
    required this.framing,
    this.backdropImage,
    this.autoEdgeColor,
    required this.studioConfig,
    required this.positionMs,
    this.selectedZoomSegmentId,
    this.onRefocusSelectedZoom,
    this.webcamChild,
    this.webcamSize,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final safeVideoSize =
        (videoSize.width.isFinite &&
            videoSize.height.isFinite &&
            videoSize.width > 0 &&
            videoSize.height > 0)
        ? videoSize
        : const Size(1280, 720);

    final layout = framing.enabled
        ? FramingLayout.compute(imageSize: safeVideoSize, framing: framing)
        : null;
    final stageSize = layout?.outputSize ?? safeVideoSize;

    return LayoutBuilder(
      builder: (context, constraints) {
        final fittedStageSize = _fitStageSize(stageSize, constraints);
        if (fittedStageSize.isEmpty) {
          return const SizedBox.shrink();
        }

        final displayScale = fittedStageSize.width / stageSize.width;
        final videoRect = layout != null
            ? Rect.fromLTWH(
                layout.contentRect.left * displayScale,
                layout.contentRect.top * displayScale,
                layout.contentRect.width * displayScale,
                layout.contentRect.height * displayScale,
              )
            : Offset.zero & fittedStageSize;

        final clipRadius = layout != null
            ? _contentBorderRadius(layout, displayScale)
            : BorderRadius.zero;

        final camera = VideoZoomEngine.evaluateCamera(studioConfig, positionMs);
        final crop = camera.normalizedCropRect;
        final badges = VideoZoomEngine.activeKeystrokes(
          studioConfig,
          positionMs,
        );
        final selectedSeg = _findSelectedSegment();

        final vw = videoRect.width;
        final vh = videoRect.height;
        final zoomScaleX = crop.width > 0 ? (1.0 / crop.width) : 1.0;
        final zoomScaleY = crop.height > 0 ? (1.0 / crop.height) : 1.0;
        final zoomMatrix = Matrix4.identity()
          ..setEntry(0, 0, zoomScaleX)
          ..setEntry(1, 1, zoomScaleY)
          ..setEntry(0, 3, -crop.left * vw * zoomScaleX)
          ..setEntry(1, 3, -crop.top * vh * zoomScaleY);

        Widget videoContent = ClipRect(
          child: Transform(
            alignment: Alignment.topLeft,
            transform: zoomMatrix,
            child: SizedBox(width: vw, height: vh, child: videoChild),
          ),
        );

        if (selectedSeg != null && onRefocusSelectedZoom != null) {
          videoContent = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              if (vw <= 0 || vh <= 0) return;
              final vx = (details.localPosition.dx / vw).clamp(0.0, 1.0);
              final vy = (details.localPosition.dy / vh).clamp(0.0, 1.0);
              final nx = (crop.left + vx * crop.width).clamp(0.0, 1.0);
              final ny = (crop.top + vy * crop.height).clamp(0.0, 1.0);
              onRefocusSelectedZoom!(Offset(nx, ny));
            },
            child: videoContent,
          );
        }

        final hudAlignment = switch (studioConfig.keystrokeHudPosition) {
          KeystrokeHudPosition.bottomLeft => Alignment.bottomLeft,
          KeystrokeHudPosition.bottomRight => Alignment.bottomRight,
          KeystrokeHudPosition.bottomCenter => Alignment.bottomCenter,
        };

        return Center(
          child: SizedBox(
            width: fittedStageSize.width,
            height: fittedStageSize.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (layout != null)
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _StudioBackdropPainter(
                        theme: t,
                        layout: layout,
                        framing: framing,
                        displayScale: displayScale,
                        backdropImage: backdropImage,
                        autoEdgeColor: autoEdgeColor,
                      ),
                    ),
                  ),
                Positioned(
                  left: videoRect.left,
                  top: videoRect.top,
                  width: vw,
                  height: vh,
                  child: ClipRRect(
                    borderRadius: clipRadius,
                    child: Stack(
                      children: [
                        Positioned.fill(child: videoContent),
                        if (selectedSeg != null &&
                            onRefocusSelectedZoom != null &&
                            crop.width > 0 &&
                            crop.height > 0)
                          _buildFocusReticle(
                            t: t,
                            x:
                                ((selectedSeg.focusX - crop.left) /
                                    crop.width) *
                                vw,
                            y:
                                ((selectedSeg.focusY - crop.top) /
                                    crop.height) *
                                vh,
                          ),
                        // Gene - Dec, 26, 2026: render webcam pip bubble above zoomed video and reticle, below keystroke pills
                        if (webcamChild != null && studioConfig.webcam.enabled)
                          _buildWebcamBubble(
                            t: t,
                            frameSize: Size(vw, vh),
                            zoomScale: camera.scale,
                          ),
                        if (badges.isNotEmpty)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Align(
                                  alignment: hudAlignment,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (
                                          var i = 0;
                                          i < badges.length;
                                          i++
                                        ) ...[
                                          if (i > 0) const SizedBox(width: 6),
                                          Opacity(
                                            opacity: badges[i].opacity,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 9,
                                                    vertical: 5,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: t.surfaceRaised,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      t.radius,
                                                    ),
                                                border: Border.all(
                                                  color: t.border,
                                                  width: t.hairline,
                                                ),
                                              ),
                                              child: Text(
                                                badges[i].event.displayLabel,
                                                style: TextStyle(
                                                  color: t.ink,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (layout != null && layout.scaledRim > 0)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _StudioCardRimPainter(
                          layout: layout,
                          framing: framing,
                          displayScale: displayScale,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  VideoZoomSegment? _findSelectedSegment() {
    final targetId = selectedZoomSegmentId;
    if (targetId == null) return null;
    for (final seg in studioConfig.zoomSegments) {
      if (seg.id == targetId) return seg;
    }
    return null;
  }

  // Gene - Dec, 26, 2026: position and clip companion webcam bubble with mirror, border, and shadow
  Widget _buildWebcamBubble({
    required SnipTheme t,
    required Size frameSize,
    required double zoomScale,
  }) {
    final webcam = studioConfig.webcam;
    final bubble = VideoZoomEngine.computeWebcamRect(
      frameSize,
      webcam,
      zoomScale: zoomScale,
    );
    final borderRadius = BorderRadius.circular(bubble.cornerRadius);
    final rawW = webcamSize?.width ?? 16.0;
    final rawH = webcamSize?.height ?? 9.0;
    final camW = (rawW.isFinite && rawW > 0) ? rawW : 16.0;
    final camH = (rawH.isFinite && rawH > 0) ? rawH : 9.0;

    return Positioned(
      key: const ValueKey('video-studio-webcam-bubble'),
      left: bubble.rect.left,
      top: bubble.rect.top,
      width: bubble.rect.width,
      height: bubble.rect.height,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            border: webcam.showBorder
                ? Border.all(
                    color: t.surfaceRaised.withValues(alpha: 0.9),
                    width: 2.0,
                  )
                : null,
            boxShadow: [
              BoxShadow(
                color: SnipTheme.scrim.withValues(alpha: 0.45),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: borderRadius,
            child: Transform.flip(
              flipX: webcam.mirrored,
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(width: camW, height: camH, child: webcamChild!),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFocusReticle({
    required SnipTheme t,
    required double x,
    required double y,
  }) {
    const size = 22.0;
    return Positioned(
      left: x - size / 2,
      top: y - size / 2,
      width: size,
      height: size,
      child: IgnorePointer(
        child: Container(
          key: const Key('video-studio-focus-reticle'),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: t.surfaceRaised, width: 2.0),
          ),
          child: Center(
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: t.ink, width: 1.5),
              ),
              child: Center(
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: t.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Size _fitStageSize(Size stageSize, BoxConstraints constraints) {
    if (stageSize.isEmpty) return Size.zero;
    if (constraints.hasBoundedWidth && constraints.hasBoundedHeight) {
      if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
        return Size.zero;
      }
      return applyBoxFit(
        BoxFit.contain,
        stageSize,
        constraints.biggest,
      ).destination;
    }
    final aspect = stageSize.width / stageSize.height;
    if (constraints.hasBoundedWidth) {
      final w = constraints.maxWidth;
      return w > 0 ? Size(w, w / aspect) : Size.zero;
    }
    if (constraints.hasBoundedHeight) {
      final h = constraints.maxHeight;
      return h > 0 ? Size(h * aspect, h) : Size.zero;
    }
    return stageSize;
  }

  static BorderRadius _contentBorderRadius(
    FramingLayout layout,
    double displayScale,
  ) {
    if (layout.scaledInset > 0) {
      return BorderRadius.zero;
    }
    final r = Radius.circular(layout.scaledRadius * displayScale);
    if (layout.titlebarRect != null) {
      return BorderRadius.only(bottomLeft: r, bottomRight: r);
    }
    return BorderRadius.all(r);
  }
}

class _StudioBackdropPainter extends CustomPainter {
  final SnipTheme theme;
  final FramingLayout layout;
  final CanvasFraming framing;
  final double displayScale;
  final ui.Image? backdropImage;
  final Color? autoEdgeColor;

  _StudioBackdropPainter({
    required this.theme,
    required this.layout,
    required this.framing,
    required this.displayScale,
    required this.backdropImage,
    required this.autoEdgeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || displayScale <= 0) return;
    canvas.save();
    canvas.scale(displayScale);
    final outRect = Offset.zero & layout.outputSize;
    FramingRenderer.paintBackdrop(
      canvas,
      outRect,
      framing,
      backdropImage: backdropImage,
      autoEdgeColor: autoEdgeColor,
      drawTransparencyGrid: true,
      gridTheme: theme,
      transparencyGridTileSize: displayScale > 1e-4
          ? (12.0 / displayScale)
          : 12.0,
    );
    FramingRenderer.paintCardUnderlay(
      canvas,
      layout,
      framing,
      autoEdgeColor: autoEdgeColor,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StudioBackdropPainter oldDelegate) {
    return oldDelegate.theme != theme ||
        oldDelegate.framing != framing ||
        oldDelegate.displayScale != displayScale ||
        oldDelegate.backdropImage != backdropImage ||
        oldDelegate.autoEdgeColor != autoEdgeColor ||
        oldDelegate.layout.outputSize != layout.outputSize ||
        oldDelegate.layout.cardRect != layout.cardRect;
  }
}

class _StudioCardRimPainter extends CustomPainter {
  final FramingLayout layout;
  final CanvasFraming framing;
  final double displayScale;

  _StudioCardRimPainter({
    required this.layout,
    required this.framing,
    required this.displayScale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || displayScale <= 0) return;
    canvas.save();
    canvas.scale(displayScale);
    FramingRenderer.paintCardRim(canvas, layout, framing);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StudioCardRimPainter oldDelegate) {
    return oldDelegate.framing != framing ||
        oldDelegate.displayScale != displayScale ||
        oldDelegate.layout.cardRect != layout.cardRect ||
        oldDelegate.layout.scaledRim != layout.scaledRim ||
        oldDelegate.layout.scaledRadius != layout.scaledRadius;
  }
}
