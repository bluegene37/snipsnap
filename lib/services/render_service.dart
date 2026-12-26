import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
// Gene - Dec, 8, 2026: import image/canvas insert/image operations for base canvas expansion and CPU fallback
import 'package:image/image.dart' as img;

import '../models/annotation.dart';
// Gene - Dec, 26, 2026: wire CanvasFraming, FramingLayout, and FramingRenderer into RenderService
import '../models/canvas_framing.dart';
import '../utils/canvas_image_insert.dart';
import '../utils/canvas_projection.dart';
import '../utils/constants.dart';
import '../utils/framing_layout.dart';
import '../utils/image_operations.dart';
import '../views/components/annotation_renderer.dart';
import '../views/components/framing_renderer.dart';

Uint8List? _expandBaseImageCpu(
  ({Uint8List bytes, int targetLeft, int targetTop, int width, int height}) req,
) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) return null;
  final expanded = ImageOperations.expandOrCropCanvas(
    sourceImage: decoded,
    targetLeft: req.targetLeft,
    targetTop: req.targetTop,
    targetWidth: req.width,
    targetHeight: req.height,
  );
  return Uint8List.fromList(img.encodePng(expanded, level: 1));
}

/// Flattens a capture plus its vector annotations into a PNG at the source
/// image's **native** resolution.
///
/// Annotations arrive in **image pixels**. They are mapped back into the
/// editor's canvas coordinates and replayed through the same `BoxFit.contain`
/// transform the on-screen `Image` widget uses, so the exported file is
/// pixel-for-pixel what the editor was showing — one painting path, not two.
/// Rendering offscreen also guarantees no editor chrome — selection handles,
/// crop dimming, HUD badges — ever reaches an exported file.
class RenderService {
  const RenderService._();

  /// Rectangle occupied by the image inside a [canvasSize] viewport when drawn
  /// with `BoxFit.contain`.
  static Rect imageRectInCanvas({
    required Size imageSize,
    required Size canvasSize,
  }) {
    if (imageSize.isEmpty || canvasSize.isEmpty) return Rect.zero;
    final fitted = applyBoxFit(BoxFit.contain, imageSize, canvasSize);
    final dest = fitted.destination;
    return Rect.fromLTWH(
      (canvasSize.width - dest.width) / 2.0,
      (canvasSize.height - dest.height) / 2.0,
      dest.width,
      dest.height,
    );
  }

  /// Decodes [imagePath] into a `ui.Image`. Callers own the result and must
  /// call `dispose()` on it.
  static Future<ui.Image?> decodeImageFile(String imagePath) async {
    try {
      final file = File(imagePath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (e) {
      debugPrint('SnipSnap decode error: $e');
      return null;
    }
  }

  /// Decodes PNG [bytes] into a `ui.Image`. Callers own the result and must
  /// call `dispose()` on it.
  static Future<ui.Image?> decodeImageBytes(Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (e) {
      debugPrint('SnipSnap decode error: $e');
      return null;
    }
  }

  /// Decodes every [CanvasTool.imagePatch] annotation's pixels, keyed by
  /// annotation id, for handing to [AnnotationRenderer.paintAll].
  ///
  /// The renderer paints synchronously, so a patch whose bytes have not been
  /// decoded by the time it runs is skipped — which on the export path would
  /// mean silently dropping a moved region out of the saved file. Hence
  /// decoding up front, before any recording starts.
  static Future<Map<String, ui.Image>> decodePatchImages(
    List<Annotation> annotations,
  ) async {
    final out = <String, ui.Image>{};
    for (final ann in annotations) {
      if (ann.tool != CanvasTool.imagePatch) continue;
      final bytes = ann.patchBytes;
      if (bytes == null) continue;
      final image = await decodeImageBytes(bytes);
      if (image != null) out[ann.id] = image;
    }
    return out;
  }

  /// Renders [imagePath] with [annotations] burned in, at native resolution,
  /// with optional social canvas framing, padding, rounded corners, drop shadow, and gradient.
  ///
  /// [annotations] are in image pixels. [canvasSize] must be the size of the
  /// live editor canvas: it defines the projection the annotations are mapped
  /// back through, and a degenerate one therefore throws a [StateError] rather
  /// than writing a file whose markup is silently misplaced or missing.
  /// Returns null when the image cannot be read.
  // Gene - Dec, 26, 2026: add optional CanvasFraming and autoEdgeColor to renderFlattenedPng while keeping legacy params
  // Old signature:
  // static Future<Uint8List?> renderFlattenedPng({
  //   required String imagePath,
  //   required List<Annotation> annotations,
  //   required Size canvasSize,
  //   double framingPadding = 0.0,
  //   double cornerRadius = 0.0,
  //   double shadowBlur = 0.0,
  //   Gradient? framingGradient,
  // }) async {
  static Future<Uint8List?> renderFlattenedPng({
    required String imagePath,
    required List<Annotation> annotations,
    required Size canvasSize,
    double framingPadding = 0.0,
    double cornerRadius = 0.0,
    double shadowBlur = 0.0,
    Gradient? framingGradient,
    CanvasFraming? framing,
    Color? autoEdgeColor,
  }) async {
    final baseImage = await decodeImageFile(imagePath);
    if (baseImage == null) return null;

    try {
      final imageSize = Size(
        baseImage.width.toDouble(),
        baseImage.height.toDouble(),
      );
      // Gene - Dec, 26, 2026: include live CanvasFraming in hasFraming so raw-file early return is skipped
      // Old implementation:
      // final hasFraming =
      //     framingPadding > 0 ||
      //     cornerRadius > 0 ||
      //     shadowBlur > 0 ||
      //     framingGradient != null;
      final useLiveFraming = framing != null && framing.enabled;
      final hasFraming =
          useLiveFraming ||
          framingPadding > 0 ||
          cornerRadius > 0 ||
          shadowBlur > 0 ||
          framingGradient != null;

      if (annotations.isEmpty && !hasFraming) {
        // Nothing to composite — hand back the original bytes untouched so a
        // plain save is always lossless.
        return await File(imagePath).readAsBytes();
      }

      final imageRect = imageRectInCanvas(
        imageSize: imageSize,
        canvasSize: canvasSize,
      );

      // An empty rect means the editor canvas was never laid out. Rendering
      // through it would place nothing correctly, so fail loudly instead of
      // returning a file that looks saved but has lost its markup.
      if (imageRect.isEmpty && annotations.isNotEmpty) {
        throw StateError(
          'Cannot flatten ${annotations.length} annotation(s): the editor canvas '
          'has no size (canvasSize=$canvasSize). The capture was not exported.',
        );
      }
      if (imageRect.isEmpty && !hasFraming) {
        return await File(imagePath).readAsBytes();
      }

      final expansion = CanvasImageInsert.computeRequiredExpansion(
        baseSize: imageSize,
        annotations: annotations,
      );
      final effWidth = expansion?.width ?? baseImage.width;
      final effHeight = expansion?.height ?? baseImage.height;
      final baseShift = expansion?.shift ?? Offset.zero;

      // Gene - Dec, 26, 2026: decode patch and backdrop images up front and dispose both in finally
      // Old implementation:
      // final pad = framingPadding;
      // final outWidth = (effWidth + pad * 2).round();
      // final outHeight = (effHeight + pad * 2).round();
      // final outRect = Rect.fromLTWH(
      //   0,
      //   0,
      //   outWidth.toDouble(),
      //   outHeight.toDouble(),
      // );
      // final innerImageRect = Rect.fromLTWH(
      //   pad,
      //   pad,
      //   effWidth.toDouble(),
      //   effHeight.toDouble(),
      // );
      //
      // final recorder = ui.PictureRecorder();
      // final canvas = Canvas(recorder, outRect);
      //
      // if (hasFraming && framingGradient != null) {
      //   final bgPaint = Paint()..shader = framingGradient.createShader(outRect);
      //   canvas.drawRect(outRect, bgPaint);
      // } else if (hasFraming && pad > 0) {
      //   canvas.drawRect(outRect, Paint()..color = const Color(0xFF18181B));
      // }
      //
      // if (hasFraming && shadowBlur > 0) {
      //   final shadowRRect = RRect.fromRectAndRadius(
      //     innerImageRect,
      //     Radius.circular(cornerRadius),
      //   );
      //   final shadowPaint = Paint()
      //     ..color = const Color(0x66000000)
      //     ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowBlur);
      //   canvas.drawRRect(
      //     shadowRRect.shift(Offset(0, shadowBlur * 0.3)),
      //     shadowPaint,
      //   );
      // }
      //
      // canvas.save();
      // if (cornerRadius > 0) {
      //   canvas.clipRRect(
      //     RRect.fromRectAndRadius(
      //       innerImageRect,
      //       Radius.circular(cornerRadius),
      //     ),
      //   );
      // }
      // canvas.translate(pad, pad);
      //
      // canvas.drawImage(
      //   baseImage,
      //   baseShift,
      //   Paint()..filterQuality = FilterQuality.high,
      // );
      //
      // final patchImages = annotations.isEmpty
      //     ? const <String, ui.Image>{}
      //     : await decodePatchImages(annotations);
      //
      // if (annotations.isNotEmpty) {
      //   final projection = CanvasProjection(
      //     imageSize: imageSize,
      //     canvasSize: canvasSize,
      //   );
      //   final scale = projection.scale;
      //   canvas.save();
      //   if (baseShift != Offset.zero) {
      //     canvas.translate(baseShift.dx, baseShift.dy);
      //   }
      //   canvas.scale(scale);
      //   canvas.translate(-imageRect.left, -imageRect.top);
      //   final clipInCanvas = expansion == null
      //       ? imageRect
      //       : projection.toCanvasRect(
      //           Rect.fromLTWH(
      //             -baseShift.dx,
      //             -baseShift.dy,
      //             effWidth.toDouble(),
      //             effHeight.toDouble(),
      //           ),
      //         );
      //   canvas.clipRect(clipInCanvas);
      //   AnnotationRenderer.paintAll(
      //     canvas,
      //     annotations.map((a) => a.mappedToCanvasSpace(projection)).toList(),
      //     baseImage: baseImage,
      //     imageRect: imageRect,
      //     pixelScale: scale,
      //     patchImages: patchImages,
      //   );
      //   canvas.restore();
      // }
      //
      // for (final image in patchImages.values) {
      //   image.dispose();
      // }
      //
      // canvas.restore();
      //
      // final picture = recorder.endRecording();
      // // `finally`, not a trailing call: a very large framed export can throw
      // // out of `toImage`, and the Picture's native handle would leak with it.
      // final ui.Image rendered;
      // try {
      //   rendered = await picture.toImage(outWidth, outHeight);
      // } finally {
      //   picture.dispose();
      // }
      //
      // try {
      //   final byteData = await rendered.toByteData(
      //     format: ui.ImageByteFormat.png,
      //   );
      //   return byteData?.buffer.asUint8List();
      // } finally {
      //   rendered.dispose();
      // }
      final patchImages = annotations.isEmpty
          ? const <String, ui.Image>{}
          : await decodePatchImages(annotations);

      ui.Image? backdropImage;
      if (useLiveFraming &&
          framing.backdropKind == FramingBackdropKind.image &&
          framing.backgroundImagePath != null) {
        backdropImage = await decodeImageFile(framing.backgroundImagePath!);
      }

      try {
        final int outWidth;
        final int outHeight;
        final ui.PictureRecorder recorder;

        if (useLiveFraming) {
          final layout = FramingLayout.compute(
            imageSize: Size(effWidth.toDouble(), effHeight.toDouble()),
            framing: framing,
          );
          outWidth = layout.outputSize.width.round();
          outHeight = layout.outputSize.height.round();
          final outRect = Rect.fromLTWH(
            0,
            0,
            outWidth.toDouble(),
            outHeight.toDouble(),
          );
          recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, outRect);

          FramingRenderer.paintBackdrop(
            canvas,
            outRect,
            framing,
            backdropImage: backdropImage,
            autoEdgeColor: autoEdgeColor,
            drawTransparencyGrid: false,
          );
          FramingRenderer.paintCardUnderlay(
            canvas,
            layout,
            framing,
            autoEdgeColor: autoEdgeColor,
          );

          canvas.save();
          canvas.clipRRect(FramingRenderer.contentClipRRect(layout, framing));
          canvas.translate(layout.contentRect.left, layout.contentRect.top);
          _paintBaseAndAnnotations(
            canvas: canvas,
            baseImage: baseImage,
            imageSize: imageSize,
            canvasSize: canvasSize,
            imageRect: imageRect,
            annotations: annotations,
            patchImages: patchImages,
            baseShift: baseShift,
            effWidth: effWidth,
            effHeight: effHeight,
            hasExpansion: expansion != null,
          );
          canvas.restore();

          FramingRenderer.paintCardRim(canvas, layout, framing);
        } else {
          final pad = framingPadding;
          outWidth = (effWidth + pad * 2).round();
          outHeight = (effHeight + pad * 2).round();
          final outRect = Rect.fromLTWH(
            0,
            0,
            outWidth.toDouble(),
            outHeight.toDouble(),
          );
          final innerImageRect = Rect.fromLTWH(
            pad,
            pad,
            effWidth.toDouble(),
            effHeight.toDouble(),
          );

          recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder, outRect);

          if (hasFraming && framingGradient != null) {
            final bgPaint = Paint()
              ..shader = framingGradient.createShader(outRect);
            canvas.drawRect(outRect, bgPaint);
          } else if (hasFraming && pad > 0) {
            canvas.drawRect(outRect, Paint()..color = const Color(0xFF18181B));
          }

          if (hasFraming && shadowBlur > 0) {
            final shadowRRect = RRect.fromRectAndRadius(
              innerImageRect,
              Radius.circular(cornerRadius),
            );
            final shadowPaint = Paint()
              ..color = const Color(0x66000000)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadowBlur);
            canvas.drawRRect(
              shadowRRect.shift(Offset(0, shadowBlur * 0.3)),
              shadowPaint,
            );
          }

          canvas.save();
          if (cornerRadius > 0) {
            canvas.clipRRect(
              RRect.fromRectAndRadius(
                innerImageRect,
                Radius.circular(cornerRadius),
              ),
            );
          }
          canvas.translate(pad, pad);
          _paintBaseAndAnnotations(
            canvas: canvas,
            baseImage: baseImage,
            imageSize: imageSize,
            canvasSize: canvasSize,
            imageRect: imageRect,
            annotations: annotations,
            patchImages: patchImages,
            baseShift: baseShift,
            effWidth: effWidth,
            effHeight: effHeight,
            hasExpansion: expansion != null,
          );
          canvas.restore();
        }

        final picture = recorder.endRecording();
        // `finally`, not a trailing call: a very large framed export can throw
        // out of `toImage`, and the Picture's native handle would leak with it.
        final ui.Image rendered;
        try {
          rendered = await picture.toImage(outWidth, outHeight);
        } finally {
          picture.dispose();
        }

        try {
          final byteData = await rendered.toByteData(
            format: ui.ImageByteFormat.png,
          );
          return byteData?.buffer.asUint8List();
        } finally {
          rendered.dispose();
        }
      } finally {
        backdropImage?.dispose();
        for (final image in patchImages.values) {
          image.dispose();
        }
      }
    } on StateError {
      // The invalid-canvas failure above is the whole point of this method's
      // contract — it must not be folded into the silent null that means
      // "the image could not be rendered".
      rethrow;
    } catch (e) {
      debugPrint('SnipSnap render error: $e');
      return null;
    } finally {
      baseImage.dispose();
    }
  }

  // Gene - Dec, 26, 2026: share base image + annotation painting between framed and legacy exports
  static void _paintBaseAndAnnotations({
    required Canvas canvas,
    required ui.Image baseImage,
    required Size imageSize,
    required Size canvasSize,
    required Rect imageRect,
    required List<Annotation> annotations,
    required Map<String, ui.Image> patchImages,
    required Offset baseShift,
    required int effWidth,
    required int effHeight,
    required bool hasExpansion,
  }) {
    canvas.drawImage(
      baseImage,
      baseShift,
      Paint()..filterQuality = FilterQuality.high,
    );

    if (annotations.isEmpty) return;

    final projection = CanvasProjection(
      imageSize: imageSize,
      canvasSize: canvasSize,
    );
    final scale = projection.scale;
    canvas.save();
    if (baseShift != Offset.zero) {
      canvas.translate(baseShift.dx, baseShift.dy);
    }
    canvas.scale(scale);
    canvas.translate(-imageRect.left, -imageRect.top);
    final clipInCanvas = !hasExpansion
        ? imageRect
        : projection.toCanvasRect(
            Rect.fromLTWH(
              -baseShift.dx,
              -baseShift.dy,
              effWidth.toDouble(),
              effHeight.toDouble(),
            ),
          );
    canvas.clipRect(clipInCanvas);
    AnnotationRenderer.paintAll(
      canvas,
      annotations.map((a) => a.mappedToCanvasSpace(projection)).toList(),
      baseImage: baseImage,
      imageRect: imageRect,
      pixelScale: scale,
      patchImages: patchImages,
    );
    canvas.restore();
  }

  // Gene - Nov, 08, 2026: Added GPU-direct crop and canvas-expansion renderer to eliminate pure-Dart img.decodeImage + img.encodePng round-trips during crop.
  /// Composites [annotations] onto [imagePath] and crops/expands the canvas to
  /// `[targetLeft, targetTop, targetWidth, targetHeight]` (in native image
  /// pixels) directly on a GPU-backed `ui.Canvas`.
  static Future<({Uint8List bytes, int width, int height})?>
  renderCroppedOrExpandedPng({
    required String imagePath,
    required List<Annotation> annotations,
    required Size canvasSize,
    required Rect cropRectInCanvas,
  }) async {
    final baseImage = await decodeImageFile(imagePath);
    if (baseImage == null) return null;

    try {
      final imageSize = Size(
        baseImage.width.toDouble(),
        baseImage.height.toDouble(),
      );
      final imageRect = imageRectInCanvas(
        imageSize: imageSize,
        canvasSize: canvasSize,
      );
      if (imageRect.isEmpty) return null;

      final scaleX = baseImage.width / imageRect.width;
      final scaleY = baseImage.height / imageRect.height;

      final relLeft = cropRectInCanvas.left - imageRect.left;
      final relTop = cropRectInCanvas.top - imageRect.top;
      final relRight = cropRectInCanvas.right - imageRect.left;
      final relBottom = cropRectInCanvas.bottom - imageRect.top;
      if (relRight - relLeft <= 5 || relBottom - relTop <= 5) return null;

      final targetLeft = (relLeft * scaleX).round();
      final targetTop = (relTop * scaleY).round();
      final outWidth = ((relRight - relLeft) * scaleX).round().clamp(1, 16384);
      final outHeight = ((relBottom - relTop) * scaleY).round().clamp(1, 16384);

      final outRect = Rect.fromLTWH(
        0,
        0,
        outWidth.toDouble(),
        outHeight.toDouble(),
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, outRect);

      // Translate so that native pixel (targetLeft, targetTop) lands at (0, 0)
      canvas.save();
      canvas.translate(-targetLeft.toDouble(), -targetTop.toDouble());

      canvas.drawImage(
        baseImage,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.high,
      );

      final patchImages = annotations.isEmpty
          ? const <String, ui.Image>{}
          : await decodePatchImages(annotations);

      if (annotations.isNotEmpty) {
        final projection = CanvasProjection(
          imageSize: imageSize,
          canvasSize: canvasSize,
        );
        final scale = projection.scale;
        canvas.save();
        canvas.scale(scale);
        canvas.translate(-imageRect.left, -imageRect.top);
        canvas.clipRect(imageRect);
        AnnotationRenderer.paintAll(
          canvas,
          annotations.map((a) => a.mappedToCanvasSpace(projection)).toList(),
          baseImage: baseImage,
          imageRect: imageRect,
          pixelScale: scale,
          patchImages: patchImages,
        );
        canvas.restore();
      }

      for (final image in patchImages.values) {
        image.dispose();
      }

      canvas.restore();

      final picture = recorder.endRecording();
      final ui.Image rendered;
      try {
        rendered = await picture.toImage(outWidth, outHeight);
      } finally {
        picture.dispose();
      }

      try {
        final byteData = await rendered.toByteData(
          format: ui.ImageByteFormat.png,
        );
        final pngBytes = byteData?.buffer.asUint8List();
        if (pngBytes == null) return null;
        return (bytes: pngBytes, width: outWidth, height: outHeight);
      } finally {
        rendered.dispose();
      }
    } catch (e) {
      debugPrint('SnipSnap GPU crop render error: $e');
      return null;
    } finally {
      baseImage.dispose();
    }
  }

  // Gene - Dec, 8, 2026: expand base image canvas onto transparent background while keeping annotations editable
  static Future<Uint8List?> expandBaseImagePng({
    required Uint8List imageBytes,
    required int targetLeft,
    required int targetTop,
    required int width,
    required int height,
  }) async {
    final outW = width.clamp(1, 16384);
    final outH = height.clamp(1, 16384);

    final baseImage = await decodeImageBytes(imageBytes);
    if (baseImage != null) {
      try {
        final outRect = Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble());
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, outRect);
        canvas.drawImage(
          baseImage,
          Offset(-targetLeft.toDouble(), -targetTop.toDouble()),
          Paint()..filterQuality = FilterQuality.high,
        );
        final picture = recorder.endRecording();
        final ui.Image rendered;
        try {
          rendered = await picture.toImage(outW, outH);
        } finally {
          picture.dispose();
        }
        try {
          final byteData = await rendered.toByteData(
            format: ui.ImageByteFormat.png,
          );
          final pngBytes = byteData?.buffer.asUint8List();
          if (pngBytes != null && pngBytes.isNotEmpty) {
            return pngBytes;
          }
        } finally {
          rendered.dispose();
        }
      } catch (e) {
        debugPrint('SnipSnap GPU expand base error: $e');
      } finally {
        baseImage.dispose();
      }
    }

    try {
      return await compute(_expandBaseImageCpu, (
        bytes: imageBytes,
        targetLeft: targetLeft,
        targetTop: targetTop,
        width: outW,
        height: outH,
      ));
    } catch (e) {
      debugPrint('SnipSnap CPU expand base error: $e');
      return null;
    }
  }
}
