import 'dart:math' as math;
import 'dart:ui';

import '../../models/annotation.dart';
import '../../utils/constants.dart';
import '../components/annotation_renderer.dart';

// Gene - Dec, 26, 2026: extracted handle enums and pure geometry helpers from editor_canvas.dart

enum AnnHandle {
  none,
  body,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  rotate,
  curve,
  startPoint,
  endPoint,
  stepScale,
  magnifierTarget,
}

enum CropHandle {
  none,
  move,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
}

const Set<CanvasTool> freehandCanvasTools = {
  CanvasTool.pen,
  CanvasTool.highlight,
};

const Set<CanvasTool> fixedWeightStrokeTools = {CanvasTool.pen};

const Set<CanvasTool> strokeResizeTools = {
  CanvasTool.pen,
  CanvasTool.highlight,
};

const double _minStrokeWidth = 1.0;
const double _maxStrokeWidth = 30.0;
const double _maxDragStrokeWidth = 240.0;

Offset constrainCropEndPoint(
  Offset start,
  Offset end, {
  required bool shiftDown,
}) {
  if (!shiftDown) return end;
  final dx = end.dx - start.dx;
  final dy = end.dy - start.dy;
  final size = math.max(dx.abs(), dy.abs());
  return Offset(
    start.dx + (dx.isNegative ? -size : size),
    start.dy + (dy.isNegative ? -size : size),
  );
}

AnnHandle hitTestAnnotationHandles(
  Offset pos,
  Annotation ann, {
  required double viewScale,
}) {
  if (ann.isHidden || ann.isLocked) return AnnHandle.none;
  final s = viewScale;
  final local = AnnotationRenderer.toLocalSpace(ann, pos);
  final r = AnnotationRenderer.handleHitRadius / s;

  if (AnnotationRenderer.isLinearEndpointTool(ann.tool)) {
    final start = ann.startPoint;
    final end = ann.endPoint;
    if (start == null || end == null) return AnnHandle.none;
    if ((local - end).distance <= r) return AnnHandle.endPoint;
    if ((local - start).distance <= r) return AnnHandle.startPoint;
    if (ann.tool == CanvasTool.arrow) {
      final apex = AnnotationRenderer.arrowCurveApex(ann);
      if ((local - apex).distance <= r + 2.0 / s) return AnnHandle.curve;
    }
    if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
      return AnnHandle.body;
    }
    return AnnHandle.none;
  }

  if (ann.tool == CanvasTool.stepMarker) {
    if (ann.startPoint == null) return AnnHandle.none;
    final scalePos = AnnotationRenderer.stepScaleHandlePosition(
      ann,
      viewScale: s,
    );
    if ((local - scalePos).distance <= r) return AnnHandle.stepScale;
    if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
      return AnnHandle.body;
    }
    return AnnHandle.none;
  }

  if (ann.tool == CanvasTool.magnifier && ann.controlPoint != null) {
    final targetPos = AnnotationRenderer.magnifierTargetPosition(ann);
    if ((pos - targetPos).distance <= r) {
      return AnnHandle.magnifierTarget;
    }
  }

  final bounds = AnnotationRenderer.selectionRect(ann, viewScale: s);
  if (bounds == Rect.zero) return AnnHandle.none;

  if (AnnotationRenderer.supportsRotation(ann.tool)) {
    final rotPos =
        bounds.topCenter - Offset(0, AnnotationRenderer.rotationHandleGap / s);
    if ((local - rotPos).distance <= r) {
      return AnnHandle.rotate;
    }
  }
  if ((local - bounds.topLeft).distance <= r) {
    return AnnHandle.topLeft;
  }
  if ((local - bounds.topRight).distance <= r) {
    return AnnHandle.topRight;
  }
  if ((local - bounds.bottomLeft).distance <= r) {
    return AnnHandle.bottomLeft;
  }
  if ((local - bounds.bottomRight).distance <= r) {
    return AnnHandle.bottomRight;
  }

  if (ann.tool == CanvasTool.magnifier) {
    final targetPos = AnnotationRenderer.magnifierTargetPosition(ann);
    if ((pos - targetPos).distance <= 10.0 / s) {
      return AnnHandle.magnifierTarget;
    }
  }

  if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
    return AnnHandle.body;
  }
  return AnnHandle.none;
}

CropHandle hitTestCropRect(
  Offset pos,
  Rect cropRect, {
  required double viewScale,
}) {
  final maxHandleRadius = 18.0 / viewScale;
  final bandX = math.min(maxHandleRadius, cropRect.width / 4);
  final bandY = math.min(maxHandleRadius, cropRect.height / 4);
  final cornerRadius = math.min(bandX, bandY);

  if ((pos - cropRect.topLeft).distance <= cornerRadius) {
    return CropHandle.topLeft;
  }
  if ((pos - cropRect.topRight).distance <= cornerRadius) {
    return CropHandle.topRight;
  }
  if ((pos - cropRect.bottomLeft).distance <= cornerRadius) {
    return CropHandle.bottomLeft;
  }
  if ((pos - cropRect.bottomRight).distance <= cornerRadius) {
    return CropHandle.bottomRight;
  }

  final withinX =
      pos.dx >= cropRect.left - bandX && pos.dx <= cropRect.right + bandX;
  final withinY =
      pos.dy >= cropRect.top - bandY && pos.dy <= cropRect.bottom + bandY;

  if ((pos.dy - cropRect.top).abs() <= bandY && withinX) {
    return CropHandle.top;
  }
  if ((pos.dy - cropRect.bottom).abs() <= bandY && withinX) {
    return CropHandle.bottom;
  }
  if ((pos.dx - cropRect.left).abs() <= bandX && withinY) {
    return CropHandle.left;
  }
  if ((pos.dx - cropRect.right).abs() <= bandX && withinY) {
    return CropHandle.right;
  }

  if (cropRect.contains(pos)) {
    return CropHandle.move;
  }
  return CropHandle.none;
}

Rect computeUpdatedCropRect({
  required Rect startRect,
  required CropHandle handle,
  required Offset totalDelta,
  required double viewScale,
}) {
  double left = startRect.left;
  double top = startRect.top;
  double right = startRect.right;
  double bottom = startRect.bottom;

  switch (handle) {
    case CropHandle.move:
      left += totalDelta.dx;
      top += totalDelta.dy;
      right += totalDelta.dx;
      bottom += totalDelta.dy;
      return Rect.fromLTRB(left, top, right, bottom);
    case CropHandle.topLeft:
      left += totalDelta.dx;
      top += totalDelta.dy;
    case CropHandle.topRight:
      right += totalDelta.dx;
      top += totalDelta.dy;
    case CropHandle.bottomLeft:
      left += totalDelta.dx;
      bottom += totalDelta.dy;
    case CropHandle.bottomRight:
      right += totalDelta.dx;
      bottom += totalDelta.dy;
    case CropHandle.top:
      top += totalDelta.dy;
    case CropHandle.bottom:
      bottom += totalDelta.dy;
    case CropHandle.left:
      left += totalDelta.dx;
    case CropHandle.right:
      right += totalDelta.dx;
    case CropHandle.none:
      return startRect;
  }

  final minSize = 20.0 / viewScale;
  if (right - left < minSize) {
    if (handle == CropHandle.left ||
        handle == CropHandle.topLeft ||
        handle == CropHandle.bottomLeft) {
      left = right - minSize;
    } else {
      right = left + minSize;
    }
  }
  if (bottom - top < minSize) {
    if (handle == CropHandle.top ||
        handle == CropHandle.topLeft ||
        handle == CropHandle.topRight) {
      top = bottom - minSize;
    } else {
      bottom = top + minSize;
    }
  }

  return Rect.fromLTRB(left, top, right, bottom);
}

Offset oppositeCorner(Rect bounds, AnnHandle handle) => switch (handle) {
  AnnHandle.topLeft => bounds.bottomRight,
  AnnHandle.topRight => bounds.bottomLeft,
  AnnHandle.bottomLeft => bounds.topRight,
  _ => bounds.topLeft,
};

Offset resizeAnchor(Annotation origin, Rect bounds, AnnHandle handle) {
  final corner = switch (handle) {
    AnnHandle.topLeft => bounds.bottomRight,
    AnnHandle.topRight => bounds.bottomLeft,
    AnnHandle.bottomLeft => bounds.topRight,
    _ => bounds.topLeft,
  };
  final start = origin.startPoint;
  final end = origin.endPoint;
  if (start == null || end == null) return corner;
  return (start - corner).distanceSquared <= (end - corner).distanceSquared
      ? start
      : end;
}

Offset strokeAxis(Annotation origin, Rect bounds) {
  final start = origin.startPoint;
  final end = origin.endPoint;
  if (start != null && end != null) {
    final span = end - start;
    if (span.distance > 1.0) return span / span.distance;
  }
  return bounds.width >= bounds.height
      ? const Offset(1, 0)
      : const Offset(0, 1);
}

Annotation resizeStroke(
  Annotation origin,
  AnnHandle handle,
  Offset totalDelta, {
  required double viewScale,
}) {
  final bounds = AnnotationRenderer.boundingRect(origin);
  if (bounds == Rect.zero) return origin;

  double left = bounds.left;
  double top = bounds.top;
  double right = bounds.right;
  double bottom = bounds.bottom;
  switch (handle) {
    case AnnHandle.topLeft:
      left += totalDelta.dx;
      top += totalDelta.dy;
    case AnnHandle.topRight:
      right += totalDelta.dx;
      top += totalDelta.dy;
    case AnnHandle.bottomLeft:
      left += totalDelta.dx;
      bottom += totalDelta.dy;
    case AnnHandle.bottomRight:
      right += totalDelta.dx;
      bottom += totalDelta.dy;
    default:
      return origin;
  }
  final grown = Rect.fromLTRB(
    math.min(left, right),
    math.min(top, bottom),
    math.max(left, right),
    math.max(top, bottom),
  );

  final axis = strokeAxis(origin, bounds);
  final runsHorizontally = axis.dx.abs() >= axis.dy.abs();
  double along(Rect r) => runsHorizontally ? r.width : r.height;
  double across(Rect r) => runsHorizontally ? r.height : r.width;

  final fixedWeight = fixedWeightStrokeTools.contains(origin.tool);
  final ceiling = dragSizedStrokeTools.contains(origin.tool)
      ? _maxDragStrokeWidth
      : _maxStrokeWidth;

  double diagonal(Rect r) => math.sqrt(r.width * r.width + r.height * r.height);
  final wasDiagonal = diagonal(bounds);
  final uniformFactor = wasDiagonal < 1.0
      ? 1.0
      : (diagonal(grown) / wasDiagonal).clamp(0.05, 20.0);

  final s = viewScale;
  final oldRun = math.max(1.0 / s, along(bounds) - origin.strokeWidth);
  final newRun = math.max(1.0 / s, oldRun + along(grown) - along(bounds));
  final alongFactor = (newRun / oldRun).clamp(0.05, 20.0);
  final perUnit = AnnotationRenderer.acrossExtentPerStrokeWidth(origin.tool);
  final baseWeight = origin.strokeWidth;
  final width = fixedWeight
      ? origin.strokeWidth
      : (baseWeight + (across(grown) - across(bounds)) / perUnit).clamp(
          _minStrokeWidth / s,
          ceiling / s,
        );

  final factor = fixedWeight ? uniformFactor : alongFactor;

  final acrossAxis = runsHorizontally ? const Offset(0, 1) : const Offset(1, 0);
  final growsPositive = runsHorizontally
      ? handle == AnnHandle.bottomLeft || handle == AnnHandle.bottomRight
      : handle == AnnHandle.topRight || handle == AnnHandle.bottomRight;
  final grownAcross = (width - baseWeight) * perUnit;
  final shift = fixedWeight
      ? Offset.zero
      : acrossAxis * (grownAcross / 2) * (growsPositive ? 1.0 : -1.0);

  final anchor = resizeAnchor(origin, bounds, handle);
  Offset scaled(Offset p) => anchor + (p - anchor) * factor + shift;

  return origin.copyWith(
    strokeWidth: width,
    points: origin.points.isEmpty ? null : origin.points.map(scaled).toList(),
    startPoint: origin.startPoint == null ? null : scaled(origin.startPoint!),
    endPoint: origin.endPoint == null ? null : scaled(origin.endPoint!),
    controlPoint: origin.controlPoint == null
        ? null
        : scaled(origin.controlPoint!),
  );
}

Annotation resizeAnnotation(
  Annotation origin,
  AnnHandle handle,
  Offset totalDelta, {
  required double viewScale,
  required bool shiftDown,
}) {
  var localDelta = totalDelta;
  if (origin.rotation != 0.0) {
    final cos = math.cos(-origin.rotation);
    final sin = math.sin(-origin.rotation);
    localDelta = Offset(
      totalDelta.dx * cos - totalDelta.dy * sin,
      totalDelta.dx * sin + totalDelta.dy * cos,
    );
  }

  Annotation anchorRotatedResize(Annotation resized) {
    if (origin.rotation == 0.0) return resized;
    final oldBounds = AnnotationRenderer.boundingRect(origin);
    final newBounds = AnnotationRenderer.boundingRect(resized);
    if (oldBounds == Rect.zero || newBounds == Rect.zero) return resized;
    final anchorBefore = AnnotationRenderer.toCanvasSpace(
      origin,
      oppositeCorner(oldBounds, handle),
    );
    final anchorAfter = AnnotationRenderer.toCanvasSpace(
      resized,
      oppositeCorner(newBounds, handle),
    );
    return resized.translated(anchorBefore - anchorAfter);
  }

  if (origin.tool == CanvasTool.text || origin.tool == CanvasTool.stepMarker) {
    final grow =
        (handle == AnnHandle.bottomRight || handle == AnnHandle.topRight)
        ? localDelta.dx
        : -localDelta.dx;
    final s = viewScale;
    return anchorRotatedResize(
      origin.copyWith(
        fontSize: (origin.fontSize + grow * 0.4).clamp(8.0 / s, 120.0 / s),
      ),
    );
  }

  if (strokeResizeTools.contains(origin.tool)) {
    return anchorRotatedResize(
      resizeStroke(origin, handle, localDelta, viewScale: viewScale),
    );
  }

  final bounds = AnnotationRenderer.boundingRect(origin);
  if (bounds == Rect.zero) return origin;

  double left = bounds.left;
  double top = bounds.top;
  double right = bounds.right;
  double bottom = bounds.bottom;

  switch (handle) {
    case AnnHandle.topLeft:
      left += localDelta.dx;
      top += localDelta.dy;
    case AnnHandle.topRight:
      right += localDelta.dx;
      top += localDelta.dy;
    case AnnHandle.bottomLeft:
      left += localDelta.dx;
      bottom += localDelta.dy;
    case AnnHandle.bottomRight:
      right += localDelta.dx;
      bottom += localDelta.dy;
    default:
      return origin;
  }

  if (shiftDown && bounds.width > 0 && bounds.height > 0) {
    final ratio = bounds.height / bounds.width;
    final anchorLeft =
        handle == AnnHandle.topRight || handle == AnnHandle.bottomRight;
    final anchorTop =
        handle == AnnHandle.bottomLeft || handle == AnnHandle.bottomRight;
    final width = (right - left).abs();
    final height = width * ratio;
    if (anchorLeft) {
      right = left + width;
    } else {
      left = right - width;
    }
    if (anchorTop) {
      bottom = top + height;
    } else {
      top = bottom - height;
    }
  }

  final newBounds = Rect.fromLTRB(
    math.min(left, right),
    math.min(top, bottom),
    math.max(left, right),
    math.max(top, bottom),
  );

  final origStart = origin.startPoint;
  final origEnd = origin.endPoint;
  if (origStart == null || origEnd == null) return origin;

  Offset remap(Offset p) => Offset(
    bounds.width == 0
        ? newBounds.left
        : newBounds.left +
              (p.dx - bounds.left) / bounds.width * newBounds.width,
    bounds.height == 0
        ? newBounds.top
        : newBounds.top +
              (p.dy - bounds.top) / bounds.height * newBounds.height,
  );

  return anchorRotatedResize(
    origin.copyWith(startPoint: remap(origStart), endPoint: remap(origEnd)),
  );
}
