// Gene - Nov, 27, 2026: Pure placement, image byte preparation, and imagePatch annotation builder for inserting external images onto the active canvas.
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../models/annotation.dart';
import '../services/render_service.dart';
import '../utils/constants.dart';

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
  /// Small/medium overlays keep their exact 1:1 native pixel dimensions and are
  /// centered on the canvas. Larger overlays scale down proportionally to fit
  /// within [maxFitFraction] of [baseSize]. Consecutive overlays cascade
  /// diagonally so newly inserted images do not stack invisibly on top of one
  /// another.
  static Rect computePlacementRect({
    required Size baseSize,
    required Size overlaySize,
    List<Annotation> existingAnnotations = const [],
    double maxFitFraction = defaultMaxFitFraction,
  }) {
    if (baseSize.width <= 0 ||
        baseSize.height <= 0 ||
        overlaySize.width <= 0 ||
        overlaySize.height <= 0) {
      return Rect.zero;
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

    if (existingOrigins.isNotEmpty) {
      final step = (math.min(baseSize.width, baseSize.height) * 0.03).clamp(
        16.0,
        48.0,
      );
      final maxLeft = math.max(0.0, baseSize.width - targetW);
      final maxTop = math.max(0.0, baseSize.height - targetH);

      bool collides(double x, double y) {
        for (final origin in existingOrigins) {
          if ((origin.dx - x).abs() <= 4.0 && (origin.dy - y).abs() <= 4.0) {
            return true;
          }
        }
        return false;
      }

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
  static Annotation buildPatchAnnotation({
    required String id,
    required Uint8List imageBytes,
    required Size baseSize,
    required Size overlaySize,
    List<Annotation> existingAnnotations = const [],
  }) {
    final rect = computePlacementRect(
      baseSize: baseSize,
      overlaySize: overlaySize,
      existingAnnotations: existingAnnotations,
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
}
