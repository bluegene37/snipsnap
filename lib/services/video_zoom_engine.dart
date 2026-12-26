import 'dart:math' as math;
import 'dart:ui';

import '../models/video_studio_config.dart';

/// Evaluated camera crop and zoom state at a specific video timestamp.
class VideoCameraState {
  final double scale;
  final double focusX;
  final double focusY;
  final Rect normalizedCropRect;

  const VideoCameraState({
    required this.scale,
    required this.focusX,
    required this.focusY,
    required this.normalizedCropRect,
  });

  static const VideoCameraState identity = VideoCameraState(
    scale: 1.0,
    focusX: 0.5,
    focusY: 0.5,
    normalizedCropRect: Rect.fromLTWH(0, 0, 1, 1),
  );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoCameraState &&
        other.scale == scale &&
        other.focusX == focusX &&
        other.focusY == focusY &&
        other.normalizedCropRect == normalizedCropRect;
  }

  @override
  int get hashCode => Object.hash(scale, focusX, focusY, normalizedCropRect);
}

/// Active keystroke badge with computed fade-in/fade-out opacity.
class ActiveKeystrokeBadge {
  final VideoKeystrokeEvent event;
  final double opacity;

  const ActiveKeystrokeBadge({required this.event, required this.opacity});

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ActiveKeystrokeBadge &&
        other.event == event &&
        other.opacity == opacity;
  }

  @override
  int get hashCode => Object.hash(event, opacity);
}

// Gene - Dec, 26, 2026: add webcam pip bubble layout model
/// Computed pixel layout for the webcam picture-in-picture overlay.
class WebcamBubbleLayout {
  final Rect rect;
  final double cornerRadius;
  final bool isCircle;

  const WebcamBubbleLayout({
    required this.rect,
    required this.cornerRadius,
    required this.isCircle,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is WebcamBubbleLayout &&
        other.rect == rect &&
        other.cornerRadius == cornerRadius &&
        other.isCircle == isCircle;
  }

  @override
  int get hashCode => Object.hash(rect, cornerRadius, isCircle);
}

/// Computes auto-zoom segments, smooth camera interpolation, and active keystrokes.
class VideoZoomEngine {
  static const int clusterGapMs = 1400;
  static const int leadInMs = 250;
  static const int tailHoldMs = 1100;
  static const int minAutoDurationMs = 900;
  static const int easeInMs = 380;
  static const int easeOutMs = 460;
  static const int panDurationMs = 300;
  static const int keystrokeHoldMs = 1200;
  static const int keystrokeFadeInMs = 120;
  static const int keystrokeFadeOutMs = 220;

  static Rect computeClampedCropRect({
    required double scale,
    required double focusX,
    required double focusY,
  }) {
    if (!scale.isFinite || scale <= 1.0001) {
      return const Rect.fromLTWH(0, 0, 1, 1);
    }
    final safeFocusX = focusX.isFinite ? focusX.clamp(0.0, 1.0) : 0.5;
    final safeFocusY = focusY.isFinite ? focusY.clamp(0.0, 1.0) : 0.5;
    final cropW = (1.0 / scale).clamp(0.05, 1.0);
    final cropH = cropW;
    final left = (safeFocusX - cropW / 2.0).clamp(0.0, 1.0 - cropW);
    final top = (safeFocusY - cropH / 2.0).clamp(0.0, 1.0 - cropH);
    return Rect.fromLTWH(left, top, cropW, cropH);
  }

  static double smoothstep(double t) {
    if (!t.isFinite) {
      if (t.isNaN) return 0.0;
      return t.isNegative ? 0.0 : 1.0;
    }
    final x = t.clamp(0.0, 1.0);
    return x * x * (3.0 - 2.0 * x);
  }

  static List<VideoZoomSegment> generateAutoZoomSegments(
    List<VideoClickEvent> clicks, {
    required int durationMs,
    double defaultZoom = VideoZoomSegment.defaultZoomScale,
  }) {
    if (clicks.isEmpty || durationMs <= 0) {
      return const <VideoZoomSegment>[];
    }

    final safeZoom = defaultZoom.isFinite
        ? defaultZoom.clamp(
            VideoZoomSegment.minZoomScale,
            VideoZoomSegment.maxZoomScale,
          )
        : VideoZoomSegment.defaultZoomScale;

    final sorted = List<VideoClickEvent>.from(clicks)
      ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));

    final clusters = <List<VideoClickEvent>>[
      <VideoClickEvent>[sorted.first],
    ];
    for (var i = 1; i < sorted.length; i++) {
      final prev = sorted[i - 1];
      final next = sorted[i];
      if (next.timestampMs - prev.timestampMs <= clusterGapMs) {
        clusters.last.add(next);
      } else {
        clusters.add(<VideoClickEvent>[next]);
      }
    }

    final rawIntervals = <({int startMs, int endMs, double fx, double fy})>[];
    for (final cluster in clusters) {
      final first = cluster.first;
      final last = cluster.last;
      var startMs = (first.timestampMs - leadInMs).clamp(0, durationMs);
      final endMs = math
          .max(last.timestampMs + tailHoldMs, startMs + minAutoDurationMs)
          .clamp(0, durationMs);
      if (endMs - startMs < minAutoDurationMs) {
        startMs = math.max(0, endMs - minAutoDurationMs);
      }
      if (endMs <= startMs) continue;
      rawIntervals.add((
        startMs: startMs,
        endMs: endMs,
        fx: first.x,
        fy: first.y,
      ));
    }

    if (rawIntervals.isEmpty) {
      return const <VideoZoomSegment>[];
    }

    final merged = <({int startMs, int endMs, double fx, double fy})>[
      rawIntervals.first,
    ];
    for (var i = 1; i < rawIntervals.length; i++) {
      final current = merged.last;
      final next = rawIntervals[i];
      if (next.startMs <= current.endMs) {
        merged[merged.length - 1] = (
          startMs: current.startMs,
          endMs: math.max(current.endMs, next.endMs),
          fx: current.fx,
          fy: current.fy,
        );
      } else {
        merged.add(next);
      }
    }

    return List<VideoZoomSegment>.generate(merged.length, (index) {
      final item = merged[index];
      return VideoZoomSegment(
        id: 'auto_zoom_$index',
        startMs: item.startMs,
        endMs: item.endMs,
        focusX: item.fx,
        focusY: item.fy,
        zoomScale: safeZoom,
        isAutoGenerated: true,
      );
    }, growable: false);
  }

  static VideoCameraState evaluateCamera(
    VideoStudioConfig config,
    int positionMs,
  ) {
    if (!config.autoZoomEnabled || config.zoomSegments.isEmpty) {
      return VideoCameraState.identity;
    }

    VideoZoomSegment? active;
    for (final seg in config.zoomSegments) {
      if (positionMs >= seg.startMs && positionMs <= seg.endMs) {
        active = seg;
        break;
      }
    }
    if (active == null || active.durationMs <= 0) {
      return VideoCameraState.identity;
    }

    final half = active.durationMs / 2.0;
    final eIn = math.min(easeInMs.toDouble(), half);
    final eOut = math.min(easeOutMs.toDouble(), half);

    double factor = 1.0;
    if (eIn > 0 && positionMs < active.startMs + eIn) {
      factor = smoothstep((positionMs - active.startMs) / eIn);
    } else if (eOut > 0 && positionMs > active.endMs - eOut) {
      factor = smoothstep((active.endMs - positionMs) / eOut);
    }

    final scale = 1.0 + (active.zoomScale - 1.0) * factor;
    final focus = _evaluateFocus(active, config.clickEvents, positionMs);

    return VideoCameraState(
      scale: scale,
      focusX: focus.$1,
      focusY: focus.$2,
      normalizedCropRect: computeClampedCropRect(
        scale: scale,
        focusX: focus.$1,
        focusY: focus.$2,
      ),
    );
  }

  static (double, double) _evaluateFocus(
    VideoZoomSegment seg,
    List<VideoClickEvent> clickEvents,
    int positionMs,
  ) {
    if (!seg.isAutoGenerated || clickEvents.isEmpty) {
      return (seg.focusX, seg.focusY);
    }

    final segClicks =
        clickEvents
            .where(
              (c) => c.timestampMs >= seg.startMs && c.timestampMs <= seg.endMs,
            )
            .toList()
          ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));

    if (segClicks.length <= 1) {
      return (seg.focusX, seg.focusY);
    }

    var fx = segClicks.first.x;
    var fy = segClicks.first.y;
    for (var i = 1; i < segClicks.length; i++) {
      final click = segClicks[i];
      if (positionMs < click.timestampMs) {
        break;
      }
      if (positionMs >= click.timestampMs + panDurationMs) {
        fx = click.x;
        fy = click.y;
      } else {
        final t = smoothstep((positionMs - click.timestampMs) / panDurationMs);
        fx = fx + (click.x - fx) * t;
        fy = fy + (click.y - fy) * t;
      }
    }
    return (fx, fy);
  }

  static List<ActiveKeystrokeBadge> activeKeystrokes(
    VideoStudioConfig config,
    int positionMs, {
    int holdMs = keystrokeHoldMs,
    int maxVisible = 2,
  }) {
    if (!config.keystrokeHudEnabled ||
        config.keystrokeEvents.isEmpty ||
        holdMs <= 0 ||
        maxVisible <= 0) {
      return const <ActiveKeystrokeBadge>[];
    }

    final sorted = List<VideoKeystrokeEvent>.from(config.keystrokeEvents)
      ..sort((a, b) => a.timestampMs.compareTo(b.timestampMs));

    final matching = <VideoKeystrokeEvent>[];
    for (final event in sorted) {
      final elapsed = positionMs - event.timestampMs;
      if (elapsed >= 0 && elapsed <= holdMs) {
        matching.add(event);
      }
    }

    if (matching.isEmpty) {
      return const <ActiveKeystrokeBadge>[];
    }

    final visible = matching.length > maxVisible
        ? matching.sublist(matching.length - maxVisible)
        : matching;

    final fadeIn = math.min(keystrokeFadeInMs.toDouble(), holdMs / 2.0);
    final fadeOut = math.min(keystrokeFadeOutMs.toDouble(), holdMs / 2.0);

    return visible
        .map((event) {
          final elapsed = (positionMs - event.timestampMs).toDouble();
          double opacity = 1.0;
          if (fadeIn > 0 && elapsed < fadeIn) {
            opacity = (elapsed / fadeIn).clamp(0.0, 1.0);
          } else if (fadeOut > 0 && elapsed > holdMs - fadeOut) {
            opacity = ((holdMs - elapsed) / fadeOut).clamp(0.0, 1.0);
          }
          return ActiveKeystrokeBadge(event: event, opacity: opacity);
        })
        .toList(growable: false);
  }

  // Gene - Dec, 26, 2026: add webcam pip rect layout calculation
  static WebcamBubbleLayout computeWebcamRect(
    Size videoFrameSize,
    WebcamPipConfig config, {
    double zoomScale = 1.0,
  }) {
    final vw = (!videoFrameSize.width.isFinite || videoFrameSize.width <= 0)
        ? 1.0
        : videoFrameSize.width;
    final vh = (!videoFrameSize.height.isFinite || videoFrameSize.height <= 0)
        ? 1.0
        : videoFrameSize.height;

    final double shrink;
    if (config.shrinkDuringZoom && zoomScale.isFinite && zoomScale > 1.0) {
      final t = ((zoomScale - 1.0) / 0.35).clamp(0.0, 1.0);
      shrink = 1.0 - 0.30 * smoothstep(t);
    } else {
      shrink = 1.0;
    }

    final maxH = math.max(1.0, vh * 0.6);
    final minH = math.min(24.0, maxH);
    final h = (vh * config.sizeRatio * shrink).clamp(minH, maxH);

    final double w;
    switch (config.shape) {
      case WebcamShape.circle:
      case WebcamShape.square:
        w = math.min(h, vw * 0.6);
      case WebcamShape.roundedRect:
        w = (h * (16.0 / 9.0)).clamp(minH, math.max(minH, vw * 0.42));
    }

    final double radius = config.shape == WebcamShape.circle
        ? (math.min(w, h) / 2.0)
        : (math.min(w, h) * 0.16);
    final double m = math.min(vw, vh) * config.marginRatio;

    final maxLeft = math.max(0.0, vw - w);
    final maxTop = math.max(0.0, vh - h);

    final double left;
    final double top;
    switch (config.corner) {
      case WebcamCorner.bottomLeft:
        left = m.clamp(0.0, maxLeft);
        top = (vh - h - m).clamp(0.0, maxTop);
      case WebcamCorner.bottomRight:
        left = (vw - w - m).clamp(0.0, maxLeft);
        top = (vh - h - m).clamp(0.0, maxTop);
      case WebcamCorner.topLeft:
        left = m.clamp(0.0, maxLeft);
        top = m.clamp(0.0, maxTop);
      case WebcamCorner.topRight:
        left = (vw - w - m).clamp(0.0, maxLeft);
        top = m.clamp(0.0, maxTop);
    }

    return WebcamBubbleLayout(
      rect: Rect.fromLTWH(left, top, w, h),
      cornerRadius: radius,
      isCircle: config.shape == WebcamShape.circle,
    );
  }
}
