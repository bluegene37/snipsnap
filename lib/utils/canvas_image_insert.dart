// Gene - Nov, 27, 2026: Pure placement, image byte preparation, and imagePatch annotation builder for inserting external images onto the active canvas.
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../models/annotation.dart';
import '../services/render_service.dart';
import '../utils/constants.dart';
// Gene - Dec, 8, 2026: import AnnotationRenderer for rotated patch bounding-box math
import '../views/components/annotation_renderer.dart';

Uint8List? _decodeAndEncodePng(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    return null;
  }
  final oriented = img.bakeOrientation(decoded);
  final png = img.encodePng(oriented, level: 1);
  return Uint8List.fromList(png);
}

/// Helpers for inserting external images (from clipboard, files, or gallery
/// captures) onto an active image canvas as movable, resizable
/// [CanvasTool.imagePatch] annotations.
class CanvasImageInsert {
  const CanvasImageInsert._();

  /// Maximum fraction of the base canvas width/height an inserted image may
  /// occupy initially before scaling down proportionally.
  static const double defaultMaxFitFraction = 0.80;

  /// Computes the initial image-pixel [Rect] for placing an overlay of
  /// [overlaySize] onto a canvas of [baseSize].
  ///
  /// When [preserveNativeSize] is true, the overlay keeps its 1:1 native
  /// pixel size (capped only at 16384 px) so the canvas can expand around it
  /// like Snagit; when it matches or exceeds the canvas, it starts offset
  /// slightly so the existing image stays visible underneath.
  // Gene - Dec, 8, 2026: add preserveNativeSize mode and expansion bounds helpers for Snagit-style canvas growth
  // Old implementation:
  // static Rect computePlacementRect({
  //   required Size baseSize,
  //   required Size overlaySize,
  //   List<Annotation> existingAnnotations = const [],
  //   double maxFitFraction = defaultMaxFitFraction,
  // }) {
  //   if (baseSize.width <= 0 ||
  //       baseSize.height <= 0 ||
  //       overlaySize.width <= 0 ||
  //       overlaySize.height <= 0) {
  //     return Rect.zero;
  //   }
  //
  //   final maxW = math.max(1.0, baseSize.width * maxFitFraction);
  //   final maxH = math.max(1.0, baseSize.height * maxFitFraction);
  //   final scale = math.min(
  //     1.0,
  //     math.min(maxW / overlaySize.width, maxH / overlaySize.height),
  //   );
  //
  //   final targetW = math.max(1.0, overlaySize.width * scale);
  //   final targetH = math.max(1.0, overlaySize.height * scale);
  //
  //   var left = (baseSize.width - targetW) / 2.0;
  //   var top = (baseSize.height - targetH) / 2.0;
  //
  //   final existingOrigins = <Offset>[];
  //   for (final ann in existingAnnotations) {
  //     if (ann.tool == CanvasTool.imagePatch &&
  //         ann.startPoint != null &&
  //         ann.endPoint != null) {
  //       existingOrigins.add(
  //         Rect.fromPoints(ann.startPoint!, ann.endPoint!).topLeft,
  //       );
  //     }
  //   }
  //
  //   if (existingOrigins.isNotEmpty) {
  //     final step = (math.min(baseSize.width, baseSize.height) * 0.03).clamp(
  //       16.0,
  //       48.0,
  //     );
  //     final maxLeft = math.max(0.0, baseSize.width - targetW);
  //     final maxTop = math.max(0.0, baseSize.height - targetH);
  //
  //     bool collides(double x, double y) {
  //       for (final origin in existingOrigins) {
  //         if ((origin.dx - x).abs() <= 4.0 && (origin.dy - y).abs() <= 4.0) {
  //           return true;
  //         }
  //       }
  //       return false;
  //     }
  //
  //     for (var attempt = 0; attempt < 20 && collides(left, top); attempt++) {
  //       final nextLeft = (left + step).clamp(0.0, maxLeft);
  //       final nextTop = (top + step).clamp(0.0, maxTop);
  //       if ((nextLeft - left).abs() < 0.5 && (nextTop - top).abs() < 0.5) {
  //         break;
  //       }
  //       left = nextLeft;
  //       top = nextTop;
  //     }
  //   }
  //
  //   return Rect.fromLTWH(left, top, targetW, targetH);
  // }
  static Rect computePlacementRect({
    required Size baseSize,
    required Size overlaySize,
    List<Annotation> existingAnnotations = const [],
    double maxFitFraction = defaultMaxFitFraction,
    bool preserveNativeSize = false,
  }) {
    if (baseSize.width <= 0 ||
        baseSize.height <= 0 ||
        overlaySize.width <= 0 ||
        overlaySize.height <= 0) {
      return Rect.zero;
    }

    final existingOrigins = <Offset>[];
    for (final ann in existingAnnotations) {
      if (ann.tool == CanvasTool.imagePatch &&
          ann.startPoint != null &&
          ann.endPoint != null) {
        existingOrigins.add(
          Rect.fromPoints(ann.startPoint!, ann.endPoint!).topLeft,
        );
      }
    }

    bool collides(double x, double y) {
      for (final origin in existingOrigins) {
        if ((origin.dx - x).abs() <= 4.0 && (origin.dy - y).abs() <= 4.0) {
          return true;
        }
      }
      return false;
    }

    if (preserveNativeSize) {
      final maxAxis = math.max(overlaySize.width, overlaySize.height);
      final scale = maxAxis > 16384.0 ? (16384.0 / maxAxis) : 1.0;
      final targetW = math.max(1.0, overlaySize.width * scale);
      final targetH = math.max(1.0, overlaySize.height * scale);
      final step = (math.min(baseSize.width, baseSize.height) * 0.04).clamp(
        16.0,
        48.0,
      );

      double left;
      double top;
      if (targetW >= baseSize.width * 0.9 && targetH >= baseSize.height * 0.9) {
        left = step;
        top = step;
      } else {
        left = targetW <= baseSize.width
            ? (baseSize.width - targetW) / 2.0
            : 0.0;
        top = targetH <= baseSize.height
            ? (baseSize.height - targetH) / 2.0
            : 0.0;
      }

      if (existingOrigins.isNotEmpty) {
        for (var attempt = 0; attempt < 20 && collides(left, top); attempt++) {
          left += step;
          top += step;
        }
      }

      return Rect.fromLTWH(left, top, targetW, targetH);
    }

    final maxW = math.max(1.0, baseSize.width * maxFitFraction);
    final maxH = math.max(1.0, baseSize.height * maxFitFraction);
    final scale = math.min(
      1.0,
      math.min(maxW / overlaySize.width, maxH / overlaySize.height),
    );

    final targetW = math.max(1.0, overlaySize.width * scale);
    final targetH = math.max(1.0, overlaySize.height * scale);

    var left = (baseSize.width - targetW) / 2.0;
    var top = (baseSize.height - targetH) / 2.0;

    if (existingOrigins.isNotEmpty) {
      final step = (math.min(baseSize.width, baseSize.height) * 0.03).clamp(
        16.0,
        48.0,
      );
      final maxLeft = math.max(0.0, baseSize.width - targetW);
      final maxTop = math.max(0.0, baseSize.height - targetH);

      for (var attempt = 0; attempt < 20 && collides(left, top); attempt++) {
        final nextLeft = (left + step).clamp(0.0, maxLeft);
        final nextTop = (top + step).clamp(0.0, maxTop);
        if ((nextLeft - left).abs() < 0.5 && (nextTop - top).abs() < 0.5) {
          break;
        }
        left = nextLeft;
        top = nextTop;
      }
    }

    return Rect.fromLTWH(left, top, targetW, targetH);
  }

  /// Validates [rawBytes] and resolves its decoded `(width, height)`.
  ///
  /// Uses Flutter's image codec first so PNG/JPEG/WebP/GIF/HEIC images keep
  /// their original bytes (preserving transparency without re-encoding). Falls
  /// back to `package:image` PNG transcoding for containers Flutter's codec
  /// cannot decode directly (e.g. TIFF/BMP/TGA).
  static Future<({Uint8List bytes, Size size})?> prepareImageBytes(
    Uint8List rawBytes,
  ) async {
    if (rawBytes.isEmpty) return null;

    var decoded = await RenderService.decodeImageBytes(rawBytes);
    try {
      if (decoded != null && decoded.width > 0 && decoded.height > 0) {
        return (
          bytes: rawBytes,
          size: Size(decoded.width.toDouble(), decoded.height.toDouble()),
        );
      }
    } finally {
      decoded?.dispose();
    }

    try {
      final pngBytes = await compute(_decodeAndEncodePng, rawBytes);
      if (pngBytes == null || pngBytes.isEmpty) return null;
      decoded = await RenderService.decodeImageBytes(pngBytes);
      try {
        if (decoded != null && decoded.width > 0 && decoded.height > 0) {
          return (
            bytes: pngBytes,
            size: Size(decoded.width.toDouble(), decoded.height.toDouble()),
          );
        }
      } finally {
        decoded?.dispose();
      }
    } catch (e) {
      debugPrint('SnipSnap prepareImageBytes fallback error: $e');
    }

    return null;
  }

  /// Builds an image-space [CanvasTool.imagePatch] annotation for [imageBytes].
  // Gene - Dec, 8, 2026: forward preserveNativeSize and expose patchBoundsInImage/computeRequiredExpansion
  // Old implementation:
  // static Annotation buildPatchAnnotation({
  //   required String id,
  //   required Uint8List imageBytes,
  //   required Size baseSize,
  //   required Size overlaySize,
  //   List<Annotation> existingAnnotations = const [],
  // }) {
  //   final rect = computePlacementRect(
  //     baseSize: baseSize,
  //     overlaySize: overlaySize,
  //     existingAnnotations: existingAnnotations,
  //   );
  //   return Annotation(
  //     id: id,
  //     tool: CanvasTool.imagePatch,
  //     color: const Color(0x00000000),
  //     startPoint: rect.topLeft,
  //     endPoint: rect.bottomRight,
  //     patchBytes: imageBytes,
  //     opacity: 1.0,
  //   );
  // }
  static Annotation buildPatchAnnotation({
    required String id,
    required Uint8List imageBytes,
    required Size baseSize,
    required Size overlaySize,
    List<Annotation> existingAnnotations = const [],
    bool preserveNativeSize = false,
  }) {
    final rect = computePlacementRect(
      baseSize: baseSize,
      overlaySize: overlaySize,
      existingAnnotations: existingAnnotations,
      preserveNativeSize: preserveNativeSize,
    );
    return Annotation(
      id: id,
      tool: CanvasTool.imagePatch,
      color: const Color(0x00000000),
      startPoint: rect.topLeft,
      endPoint: rect.bottomRight,
      patchBytes: imageBytes,
      opacity: 1.0,
    );
  }

  /// Axis-aligned image-space bounds of an [imagePatch] annotation, accounting
  /// for any rotation.
  static Rect patchBoundsInImage(Annotation ann) {
    if (ann.tool != CanvasTool.imagePatch ||
        ann.startPoint == null ||
        ann.endPoint == null) {
      return Rect.zero;
    }
    final raw = Rect.fromPoints(ann.startPoint!, ann.endPoint!);
    if (raw.isEmpty) return Rect.zero;
    if (ann.rotation == 0.0) return raw;

    final corners = [
      AnnotationRenderer.toCanvasSpace(ann, raw.topLeft),
      AnnotationRenderer.toCanvasSpace(ann, raw.topRight),
      AnnotationRenderer.toCanvasSpace(ann, raw.bottomLeft),
      AnnotationRenderer.toCanvasSpace(ann, raw.bottomRight),
    ];
    var minX = corners.first.dx;
    var maxX = corners.first.dx;
    var minY = corners.first.dy;
    var maxY = corners.first.dy;
    for (final c in corners.skip(1)) {
      if (c.dx < minX) minX = c.dx;
      if (c.dx > maxX) maxX = c.dx;
      if (c.dy < minY) minY = c.dy;
      if (c.dy > maxY) maxY = c.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Computes the integer canvas expansion needed to enclose [baseSize] and
  /// every [CanvasTool.imagePatch] in [annotations], or null if none overhang.
  static ({int targetLeft, int targetTop, int width, int height, Offset shift})?
  computeRequiredExpansion({
    required Size baseSize,
    required List<Annotation> annotations,
    int maxDimension = 16384,
  }) {
    final baseW = baseSize.width.round();
    final baseH = baseSize.height.round();
    if (baseW <= 0 || baseH <= 0) return null;

    var minX = 0;
    var minY = 0;
    var maxX = baseW;
    var maxY = baseH;

    for (final ann in annotations) {
      final bounds = patchBoundsInImage(ann);
      if (bounds.isEmpty) continue;
      minX = math.min(minX, bounds.left.floor());
      minY = math.min(minY, bounds.top.floor());
      maxX = math.max(maxX, bounds.right.ceil());
      maxY = math.max(maxY, bounds.bottom.ceil());
    }

    if (minX == 0 && minY == 0 && maxX == baseW && maxY == baseH) {
      return null;
    }

    final width = (maxX - minX).clamp(1, maxDimension);
    final height = (maxY - minY).clamp(1, maxDimension);
    return (
      targetLeft: minX,
      targetTop: minY,
      width: width,
      height: height,
      shift: Offset(-minX.toDouble(), -minY.toDouble()),
    );
  }
}
