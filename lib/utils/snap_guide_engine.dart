import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A single alignment guide line in image pixel coordinates.
@immutable
class SnapGuideLine {
  final Offset start;
  final Offset end;
  final bool isCanvasCenter;

  const SnapGuideLine({
    required this.start,
    required this.end,
    this.isCanvasCenter = false,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SnapGuideLine &&
          other.start == start &&
          other.end == end &&
          other.isCanvasCenter == isCanvasCenter;

  @override
  int get hashCode => Object.hash(start, end, isCanvasCenter);

  @override
  String toString() =>
      'SnapGuideLine($start -> $end, isCanvasCenter: $isCanvasCenter)';
}

/// Output of a snap pass: the delta to apply and the guide lines to draw.
@immutable
class SnapResult {
  final Offset delta;
  final List<SnapGuideLine> guides;

  const SnapResult({required this.delta, required this.guides});

  static const SnapResult zero = SnapResult(delta: Offset.zero, guides: []);

  bool get hasSnap => delta != Offset.zero || guides.isNotEmpty;
}

class _AxisTarget {
  final double pos;
  final bool isCanvasCenter;
  final Rect? sibling;

  const _AxisTarget(this.pos, {this.isCanvasCenter = false, this.sibling});
}

class _AxisMatch {
  final double delta;
  final double targetPos;
  final bool isCanvasCenter;
  final Rect? sibling;

  const _AxisMatch({
    required this.delta,
    required this.targetPos,
    required this.isCanvasCenter,
    required this.sibling,
  });
}

/// Computes magnetic drag snap offsets and guide lines against canvas and
/// sibling annotation bounds.
class SnapGuideEngine {
  const SnapGuideEngine._();

  static const double baseThresholdPx = 6.0;

  static SnapResult computeDragSnap({
    required Rect movingBounds,
    required Rect imageRect,
    required List<Rect> siblingBounds,
    required double viewScale,
    bool bypass = false,
  }) {
    if (bypass || movingBounds.isEmpty || imageRect.isEmpty) {
      return SnapResult.zero;
    }

    final effectiveScale = viewScale.isFinite && viewScale > 1e-4
        ? viewScale
        : 1.0;
    final threshold = baseThresholdPx / effectiveScale;

    final xTargets = <_AxisTarget>[
      _AxisTarget(imageRect.center.dx, isCanvasCenter: true),
      _AxisTarget(imageRect.left),
      _AxisTarget(imageRect.right),
    ];
    final yTargets = <_AxisTarget>[
      _AxisTarget(imageRect.center.dy, isCanvasCenter: true),
      _AxisTarget(imageRect.top),
      _AxisTarget(imageRect.bottom),
    ];

    for (final sib in siblingBounds) {
      if (sib.isEmpty) continue;
      xTargets.add(_AxisTarget(sib.left, sibling: sib));
      xTargets.add(_AxisTarget(sib.center.dx, sibling: sib));
      xTargets.add(_AxisTarget(sib.right, sibling: sib));
      yTargets.add(_AxisTarget(sib.top, sibling: sib));
      yTargets.add(_AxisTarget(sib.center.dy, sibling: sib));
      yTargets.add(_AxisTarget(sib.bottom, sibling: sib));
    }

    final bestX = _findBestAxisMatch(
      movingCoords: [
        movingBounds.left,
        movingBounds.center.dx,
        movingBounds.right,
      ],
      targets: xTargets,
      threshold: threshold,
    );
    final bestY = _findBestAxisMatch(
      movingCoords: [
        movingBounds.top,
        movingBounds.center.dy,
        movingBounds.bottom,
      ],
      targets: yTargets,
      threshold: threshold,
    );

    if (bestX == null && bestY == null) {
      return SnapResult.zero;
    }

    final delta = Offset(bestX?.delta ?? 0.0, bestY?.delta ?? 0.0);
    // Use shifted bounds so each guide spans the snapped final footprint.
    final shifted = movingBounds.shift(delta);
    final guides = <SnapGuideLine>[];

    if (bestX != null) {
      final sib = bestX.sibling;
      final spanTop = sib == null
          ? imageRect.top
          : math.min(shifted.top, sib.top);
      final spanBottom = sib == null
          ? imageRect.bottom
          : math.max(shifted.bottom, sib.bottom);
      guides.add(
        SnapGuideLine(
          start: Offset(bestX.targetPos, spanTop),
          end: Offset(bestX.targetPos, spanBottom),
          isCanvasCenter: bestX.isCanvasCenter,
        ),
      );
    }

    if (bestY != null) {
      final sib = bestY.sibling;
      final spanLeft = sib == null
          ? imageRect.left
          : math.min(shifted.left, sib.left);
      final spanRight = sib == null
          ? imageRect.right
          : math.max(shifted.right, sib.right);
      guides.add(
        SnapGuideLine(
          start: Offset(spanLeft, bestY.targetPos),
          end: Offset(spanRight, bestY.targetPos),
          isCanvasCenter: bestY.isCanvasCenter,
        ),
      );
    }

    return SnapResult(delta: delta, guides: guides);
  }

  static _AxisMatch? _findBestAxisMatch({
    required List<double> movingCoords,
    required List<_AxisTarget> targets,
    required double threshold,
  }) {
    _AxisMatch? best;
    var bestDist = double.infinity;

    for (final target in targets) {
      for (final movingCoord in movingCoords) {
        final rawDelta = target.pos - movingCoord;
        final dist = rawDelta.abs();
        // Strict < keeps earlier canvas center/edge targets ahead of siblings on ties.
        if (dist <= threshold && dist < bestDist) {
          bestDist = dist;
          best = _AxisMatch(
            delta: rawDelta,
            targetPos: target.pos,
            isCanvasCenter: target.isCanvasCenter,
            sibling: target.sibling,
          );
        }
      }
    }

    return best;
  }
}
