import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../../models/annotation.dart';
import '../../models/canvas_framing.dart';
import '../../services/render_service.dart';
import '../../utils/constants.dart';
import '../../utils/framing_layout.dart';
import '../../utils/snap_guide_engine.dart';
import '../../utils/snip_theme.dart';
import '../components/annotation_renderer.dart';
import '../components/framing_renderer.dart';

// Gene - Dec, 26, 2026: extracted canvas painters, clippers, and quick chip from editor_canvas.dart

class SteadyCheckerboardPainter extends CustomPainter {
  final SnipTheme theme;

  SteadyCheckerboardPainter({required this.theme});

  @override
  void paint(Canvas canvas, Size size) {
    const squareSize = 14.0;
    // Neutral, low-contrast panel-on-panel pair in both modes -- the
    // checkerboard just needs to read as "transparent," not draw attention.
    final paint1 = Paint()..color = theme.surface;
    final paint2 = Paint()..color = theme.surfaceRaised;

    int row = 0;
    for (double y = 0; y < size.height; y += squareSize) {
      int col = 0;
      for (double x = 0; x < size.width; x += squareSize) {
        canvas.drawRect(
          Rect.fromLTWH(
            x,
            y,
            math.min(squareSize, size.width - x),
            math.min(squareSize, size.height - y),
          ),
          ((row + col) % 2 == 0) ? paint1 : paint2,
        );
        col++;
      }
      row++;
    }
  }

  @override
  bool shouldRepaint(covariant SteadyCheckerboardPainter oldDelegate) =>
      oldDelegate.theme != theme;
}

class CropOverlayPainter extends CustomPainter {
  final Rect cropRect;
  final Rect imageRect;
  final Size? nativeImageSize;
  final SnipTheme theme;
  // Gene - Nov, 20, 2026: Repaint directly from transformationController so crop borders, handles, and pill badge stay 1x screen size when zoomed.
  final TransformationController transformationController;

  CropOverlayPainter({
    required this.theme,
    required this.transformationController,
    required this.cropRect,
    required this.imageRect,
    this.nativeImageSize,
  }) : super(repaint: transformationController);

  @override
  void paint(Canvas canvas, Size size) {
    final rawS = transformationController.value.getMaxScaleOnAxis();
    final s = rawS > 1e-4 ? rawS : 1.0;
    if (cropRect.width * s <= 10 || cropRect.height * s <= 10) return;
    // 1. Dimming mask on outside of cropRect. `SnipTheme.scrim` is
    // deliberately mode-invariant -- see its own doc comment -- so the mask
    // never flips polarity in dark mode.
    final fullRect = (Offset.zero & size)
        .expandToInclude(cropRect)
        .inflate(200.0);
    final path = Path()
      ..addRect(fullRect)
      ..addRect(cropRect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, Paint()..color = SnipTheme.scrim);

    // 2. If cropRect extends outside imageRect, render transparent checkerboard grid like Snagit!
    if (cropRect.left < imageRect.left ||
        cropRect.top < imageRect.top ||
        cropRect.right > imageRect.right ||
        cropRect.bottom > imageRect.bottom) {
      // Checkerboard everywhere the crop extends beyond the bitmap. The
      // overlap is only subtracted when it exists -- a crop dragged entirely
      // off the image produces a negative-size intersection, and adding that
      // degenerate rect to the even-odd path corrupts the whole preview.
      final overlap = imageRect.intersect(cropRect);
      final expandedPath = Path()..addRect(cropRect);
      if (overlap.width > 0 && overlap.height > 0) {
        expandedPath.addRect(overlap);
      }
      expandedPath.fillType = PathFillType.evenOdd;

      canvas.save();
      canvas.clipPath(expandedPath);
      _drawCheckerboardGrid(canvas, cropRect, theme);
      canvas.restore();
    }

    // 3. Draw original image boundary if cropRect is adjusted -- this is the
    // only indicator of where the real image ends and the transparent
    // expansion padding begins, so it is load-bearing, not decorative. It
    // draws whenever cropRect != imageRect, which in practice is mostly the
    // *expansion* case (the crop action bar even labels it "Apply
    // Expansion") -- meaning this line typically sits on the checkerboard
    // (`theme.surface`/`theme.surfaceRaised`, near-white in light mode),
    // not on the scrim. A fixed light stroke tuned for the scrim would
    // nearly disappear there. Paired ink/onActive, like the crop border
    // below, so it stays visible against both the checkerboard and the
    // scrim it may also partly cross when only some edges are expanded.
    if (cropRect != imageRect && imageRect.width > 0 && imageRect.height > 0) {
      canvas.drawRect(
        imageRect,
        Paint()
          ..color = theme.onActive
          ..strokeWidth = 2.2 / s
          ..style = PaintingStyle.stroke,
      );
      canvas.drawRect(
        imageRect,
        Paint()
          ..color = theme.ink
          ..strokeWidth = 1.0 / s
          ..style = PaintingStyle.stroke,
      );
    }

    // 4. Crop border.
    canvas.drawRect(
      cropRect,
      Paint()
        ..color = theme.onActive
        ..strokeWidth = 3.4 / s
        ..style = PaintingStyle.stroke,
    );
    canvas.drawRect(
      cropRect,
      Paint()
        ..color = theme.ink
        ..strokeWidth = 1.8 / s
        ..style = PaintingStyle.stroke,
    );

    // 5. Rule-of-thirds guides
    final guidePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..strokeWidth = 1.0 / s;
    for (int i = 1; i < 3; i++) {
      final dx = cropRect.left + cropRect.width * i / 3;
      final dy = cropRect.top + cropRect.height * i / 3;
      canvas.drawLine(
        Offset(dx, cropRect.top),
        Offset(dx, cropRect.bottom),
        guidePaint,
      );
      canvas.drawLine(
        Offset(cropRect.left, dy),
        Offset(cropRect.right, dy),
        guidePaint,
      );
    }

    // 6. 8 Square handles scaled inversely with live zoom.
    final handleSize = 9.0 / s;
    void drawSquareHandle(Offset center) {
      final rect = Rect.fromCenter(
        center: center,
        width: handleSize,
        height: handleSize,
      );
      canvas.drawRect(
        rect.shift(Offset(0, 1.0 / s)),
        Paint()..color = Colors.black45,
      );
      canvas.drawRect(rect, Paint()..color = theme.ink);
      canvas.drawRect(
        rect,
        Paint()
          ..color = theme.onActive
          ..strokeWidth = 1.2 / s
          ..style = PaintingStyle.stroke,
      );
    }

    for (final c in [
      cropRect.topLeft,
      cropRect.topRight,
      cropRect.bottomLeft,
      cropRect.bottomRight,
      cropRect.topCenter,
      cropRect.bottomCenter,
      cropRect.centerLeft,
      cropRect.centerRight,
    ]) {
      drawSquareHandle(c);
    }

    // 7. Dimensions badge kept constant 1:1 size in screen pixels.
    int pixelW = cropRect.width.round();
    int pixelH = cropRect.height.round();
    if (nativeImageSize != null && imageRect.width > 0) {
      final scale = nativeImageSize!.width / imageRect.width;
      pixelW = (cropRect.width * scale).round();
      pixelH = (cropRect.height * scale).round();
    }

    final tp = TextPainter(
      text: TextSpan(
        text: '$pixelW × $pixelH px',
        style: TextStyle(
          color: theme.onActive,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final badgeCenter = Offset(
      cropRect.center.dx,
      math.max(16.0 / s, cropRect.top - 16.0 / s),
    );
    canvas.save();
    canvas.translate(badgeCenter.dx, badgeCenter.dy);
    if ((s - 1.0).abs() > 1e-4) canvas.scale(1.0 / s);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: tp.width + 12,
          height: tp.height + 6,
        ),
        const Radius.circular(10),
      ),
      Paint()..color = theme.ink,
    );
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  static void _drawCheckerboardGrid(Canvas canvas, Rect rect, SnipTheme theme) {
    const squareSize = 14.0;
    final p1 = Paint()..color = theme.surface;
    final p2 = Paint()..color = theme.surfaceRaised;

    final startX = (rect.left / squareSize).floor() * squareSize;
    final startY = (rect.top / squareSize).floor() * squareSize;

    for (double y = startY; y < rect.bottom; y += squareSize) {
      for (double x = startX; x < rect.right; x += squareSize) {
        final r = Rect.fromLTWH(
          math.max(x, rect.left),
          math.max(y, rect.top),
          math.min(squareSize, rect.right - math.max(x, rect.left)),
          math.min(squareSize, rect.bottom - math.max(y, rect.top)),
        );
        if (r.width > 0 && r.height > 0) {
          final colIdx = (x / squareSize).round();
          final rowIdx = (y / squareSize).round();
          canvas.drawRect(r, (colIdx + rowIdx) % 2 == 0 ? p1 : p2);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CropOverlayPainter oldDelegate) =>
      oldDelegate.cropRect != cropRect ||
      oldDelegate.imageRect != imageRect ||
      oldDelegate.theme != theme ||
      oldDelegate.transformationController != transformationController;
}

class FloatingSelectionPainter extends CustomPainter {
  final SnipTheme theme;
  final TransformationController transformationController;
  final Rect? marqueeRect;
  final Rect? floatingRect;
  final ui.Image? floatingImage;
  final Size? nativeImageSize;
  final Rect? imageRect;

  // Gene - Nov, 20, 2026: Listen to transformationController so marquee/floating selection borders, dashes, handles, and pill badge stay constant screen size.
  FloatingSelectionPainter({
    required this.theme,
    required this.transformationController,
    this.marqueeRect,
    this.floatingRect,
    this.floatingImage,
    this.nativeImageSize,
    this.imageRect,
  }) : super(repaint: transformationController);

  @override
  void paint(Canvas canvas, Size size) {
    final rawS = transformationController.value.getMaxScaleOnAxis();
    final s = rawS > 1e-4 ? rawS : 1.0;
    final rect = floatingRect ?? marqueeRect;
    if (rect == null || rect.width < 1.0 / s || rect.height < 1.0 / s) return;

    // 1. If we have a floating extracted bitmap, render it
    if (floatingImage != null && floatingRect != null) {
      canvas.save();
      final srcRect = Rect.fromLTWH(
        0,
        0,
        floatingImage!.width.toDouble(),
        floatingImage!.height.toDouble(),
      );
      canvas.drawImageRect(
        floatingImage!,
        srcRect,
        floatingRect!,
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
    } else if (marqueeRect != null) {
      canvas.drawRect(
        marqueeRect!,
        Paint()..color = theme.ink.withValues(alpha: 0.12),
      );
    }

    // 2. Dashed Marquee / Selection Boundary Border.
    final borderPaint = Paint()
      ..color = theme.ink
      ..strokeWidth = 1.6 / s
      ..style = PaintingStyle.stroke;

    final echoBorderPaint = Paint()
      ..color = theme.onActive
      ..strokeWidth = 1.6 / s
      ..style = PaintingStyle.stroke;

    _drawDashedRect(canvas, rect, borderPaint, echoBorderPaint, s);

    // 3. 8 Resize Handles
    if (floatingRect != null) {
      final handleSize = 9.0 / s;
      void drawSquareHandle(Offset center) {
        final hRect = Rect.fromCenter(
          center: center,
          width: handleSize,
          height: handleSize,
        );
        canvas.drawRect(
          hRect.shift(Offset(0, 1.0 / s)),
          Paint()..color = Colors.black38,
        );
        canvas.drawRect(hRect, Paint()..color = theme.ink);
        canvas.drawRect(
          hRect,
          Paint()
            ..color = theme.onActive
            ..strokeWidth = 1.4 / s
            ..style = PaintingStyle.stroke,
        );
      }

      for (final c in [
        rect.topLeft,
        rect.topRight,
        rect.bottomLeft,
        rect.bottomRight,
        rect.topCenter,
        rect.bottomCenter,
        rect.centerLeft,
        rect.centerRight,
      ]) {
        drawSquareHandle(c);
      }
    }

    // 4. Dimensions Pill Badge
    int pixelW = rect.width.round();
    int pixelH = rect.height.round();
    if (nativeImageSize != null && imageRect != null && imageRect!.width > 0) {
      final scale = nativeImageSize!.width / imageRect!.width;
      pixelW = (rect.width * scale).round();
      pixelH = (rect.height * scale).round();
    }

    final tp = TextPainter(
      text: TextSpan(
        text: '$pixelW × $pixelH px',
        style: TextStyle(
          color: theme.onActive,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final badgeCenter = Offset(rect.center.dx, rect.top - 16.0 / s);
    canvas.save();
    canvas.translate(badgeCenter.dx, badgeCenter.dy);
    if ((s - 1.0).abs() > 1e-4) canvas.scale(1.0 / s);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: tp.width + 12,
          height: tp.height + 6,
        ),
        const Radius.circular(10),
      ),
      Paint()..color = theme.ink,
    );
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  void _drawDashedRect(
    Canvas canvas,
    Rect rect,
    Paint paint,
    Paint shadowPaint,
    double scale,
  ) {
    final dashWidth = 5.0 / scale;
    final dashSpace = 4.0 / scale;
    final shift = Offset(0.5 / scale, 0.5 / scale);

    void drawDashedLine(Offset start, Offset end) {
      final dx = end.dx - start.dx;
      final dy = end.dy - start.dy;
      final distance = math.sqrt(dx * dx + dy * dy);
      if (distance <= 0) return;
      final ux = dx / distance;
      final uy = dy / distance;

      double current = 0.0;
      bool draw = true;
      while (current < distance) {
        final length = math.min(
          draw ? dashWidth : dashSpace,
          distance - current,
        );
        if (draw) {
          final p1 = Offset(start.dx + ux * current, start.dy + uy * current);
          final p2 = Offset(p1.dx + ux * length, p1.dy + uy * length);
          canvas.drawLine(p1 + shift, p2 + shift, shadowPaint);
          canvas.drawLine(p1, p2, paint);
        }
        current += length;
        draw = !draw;
      }
    }

    drawDashedLine(rect.topLeft, rect.topRight);
    drawDashedLine(rect.topRight, rect.bottomRight);
    drawDashedLine(rect.bottomRight, rect.bottomLeft);
    drawDashedLine(rect.bottomLeft, rect.topLeft);
  }

  @override
  bool shouldRepaint(covariant FloatingSelectionPainter oldDelegate) =>
      oldDelegate.marqueeRect != marqueeRect ||
      oldDelegate.floatingRect != floatingRect ||
      oldDelegate.floatingImage != floatingImage ||
      oldDelegate.nativeImageSize != nativeImageSize ||
      oldDelegate.imageRect != imageRect ||
      oldDelegate.theme != theme ||
      oldDelegate.transformationController != transformationController;
}

class CommittedAnnotationsPainter extends CustomPainter {
  final List<Annotation> annotations;
  final String? editingAnnotationId;
  final ui.Image? baseImage;
  final Map<String, ui.Image> patchImages;
  final double pixelScale;
  // Gene - Dec, 26, 2026: accept optional framed imageRect so blur/pixelate annotations sample accurately
  final Rect? imageRect;

  CommittedAnnotationsPainter({
    required this.annotations,
    required this.pixelScale,
    required this.patchImages,
    this.editingAnnotationId,
    this.baseImage,
    this.imageRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final image = baseImage;
    final resolvedImageRect =
        imageRect ??
        (image == null
            ? null
            : RenderService.imageRectInCanvas(
                imageSize: Size(
                  image.width.toDouble(),
                  image.height.toDouble(),
                ),
                canvasSize: size,
              ));

    final visibleAnnotations = editingAnnotationId != null
        ? annotations.where((a) => a.id != editingAnnotationId).toList()
        : annotations;

    AnnotationRenderer.paintAll(
      canvas,
      visibleAnnotations,
      baseImage: image,
      imageRect: resolvedImageRect,
      pixelScale: pixelScale,
      patchImages: patchImages,
    );
  }

  @override
  bool shouldRepaint(covariant CommittedAnnotationsPainter oldDelegate) {
    return !listEquals(oldDelegate.annotations, annotations) ||
        oldDelegate.pixelScale != pixelScale ||
        oldDelegate.editingAnnotationId != editingAnnotationId ||
        oldDelegate.baseImage != baseImage ||
        oldDelegate.imageRect != imageRect ||
        !identical(oldDelegate.patchImages, patchImages);
  }
}

class ActiveOverlayPainter extends CustomPainter {
  // Gene - Nov, 23, 2026: Pass SnipTheme and hideRotationHandle to selection chrome & measurement HUD painters.
  final SnipTheme theme;
  final Annotation? currentAnnotation;
  final Annotation? selectedAnnotation;
  // Gene - Dec, 26, 2026: add multi-select, marquee, and snap guide fields
  final List<Annotation> multiSelectedAnnotations;
  final Rect? multiSelectMarquee;
  final List<SnapGuideLine> snapGuides;
  final ui.Image? baseImage;
  final Map<String, ui.Image> patchImages;
  final double pixelScale;
  // Gene - Dec, 26, 2026: accept optional framed imageRect for active blur/pixelate preview
  final Rect? imageRect;
  final bool showHud;
  final bool hideRotationHandle;
  // Gene - Nov, 20, 2026: Repaint on pan/zoom without rebuilding canvas so selection chrome & HUD stay constant screen pixels at 120fps.
  final TransformationController transformationController;

  ActiveOverlayPainter({
    required this.theme,
    required this.pixelScale,
    required this.patchImages,
    required this.transformationController,
    this.currentAnnotation,
    this.selectedAnnotation,
    this.multiSelectedAnnotations = const [],
    this.multiSelectMarquee,
    this.snapGuides = const [],
    this.baseImage,
    this.imageRect,
    this.showHud = false,
    this.hideRotationHandle = false,
  }) : super(repaint: transformationController);

  @override
  void paint(Canvas canvas, Size size) {
    if (currentAnnotation == null &&
        selectedAnnotation == null &&
        multiSelectedAnnotations.length < 2 &&
        multiSelectMarquee == null &&
        snapGuides.isEmpty) {
      return;
    }
    final rawS = transformationController.value.getMaxScaleOnAxis();
    final viewScale = rawS > 1e-4 ? rawS : 1.0;

    if (currentAnnotation != null) {
      final image = baseImage;
      final resolvedImageRect =
          imageRect ??
          (image == null
              ? null
              : RenderService.imageRectInCanvas(
                  imageSize: Size(
                    image.width.toDouble(),
                    image.height.toDouble(),
                  ),
                  canvasSize: size,
                ));
      AnnotationRenderer.paint(
        canvas,
        currentAnnotation!,
        baseImage: image,
        imageRect: resolvedImageRect,
        pixelScale: pixelScale,
        patchImages: patchImages,
        paintStandaloneSpotlightScrim:
            currentAnnotation!.tool == CanvasTool.spotlight,
      );
    }

    if (multiSelectedAnnotations.length >= 2) {
      Rect? groupBounds;
      final itemPaint = Paint()
        ..color = theme.borderStrong.withValues(alpha: 0.7)
        ..strokeWidth = 1.0 / viewScale
        ..style = PaintingStyle.stroke;
      for (final ann in multiSelectedAnnotations) {
        final b = AnnotationRenderer.rotatedSelectionBounds(
          ann,
          viewScale: viewScale,
        );
        if (b == Rect.zero || b.isEmpty) continue;
        canvas.drawRect(b, itemPaint);
        groupBounds = groupBounds == null ? b : groupBounds.expandToInclude(b);
      }
      if (groupBounds != null && !groupBounds.isEmpty) {
        _drawDashedRect(
          canvas,
          groupBounds.inflate(4.0 / viewScale),
          Paint()
            ..color = theme.borderStrong
            ..strokeWidth = 1.4 / viewScale
            ..style = PaintingStyle.stroke,
          dashWidth: 5.0 / viewScale,
          dashSpace: 4.0 / viewScale,
        );
      }
    } else if (selectedAnnotation != null) {
      AnnotationRenderer.paintSelection(
        canvas,
        selectedAnnotation!,
        viewScale: viewScale,
        theme: theme,
        hideRotationHandle: hideRotationHandle,
      );
      if (selectedAnnotation!.tool == CanvasTool.magnifier) {
        final targetPos = AnnotationRenderer.magnifierTargetPosition(
          selectedAnnotation!,
        );
        final r =
            (selectedAnnotation!.controlPoint == null ? 6.0 : 7.0) / viewScale;
        canvas.drawCircle(
          targetPos + Offset(0, 1.0 / viewScale),
          r,
          Paint()..color = Colors.black.withValues(alpha: 0.28),
        );
        canvas.drawCircle(
          targetPos,
          r,
          Paint()
            ..color = theme.onActive
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          targetPos,
          r,
          Paint()
            ..color = theme.ink
            ..strokeWidth = 1.8 / viewScale
            ..style = PaintingStyle.stroke,
        );
        canvas.drawCircle(
          targetPos,
          2.0 / viewScale,
          Paint()..color = theme.ink,
        );
      }
      if (showHud) {
        AnnotationRenderer.paintMeasurementHud(
          canvas,
          selectedAnnotation!,
          viewScale: viewScale,
          pixelScale: pixelScale,
          theme: theme,
        );
      }
    }

    if (multiSelectMarquee != null && !multiSelectMarquee!.isEmpty) {
      canvas.drawRect(
        multiSelectMarquee!,
        Paint()
          ..color = theme.activeFill.withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      _drawDashedRect(
        canvas,
        multiSelectMarquee!,
        Paint()
          ..color = theme.borderStrong
          ..strokeWidth = 1.2 / viewScale
          ..style = PaintingStyle.stroke,
        dashWidth: 5.0 / viewScale,
        dashSpace: 4.0 / viewScale,
      );
    }

    if (snapGuides.isNotEmpty) {
      for (final guide in snapGuides) {
        if (guide.isCanvasCenter) {
          canvas.drawLine(
            guide.start,
            guide.end,
            Paint()
              ..color = theme.emphasis
              ..strokeWidth = 1.0 / viewScale
              ..style = PaintingStyle.stroke,
          );
        } else {
          _drawDashedLine(
            canvas,
            guide.start,
            guide.end,
            Paint()
              ..color = theme.inkMuted
              ..strokeWidth = 1.0 / viewScale
              ..style = PaintingStyle.stroke,
            dashWidth: 4.0 / viewScale,
            dashSpace: 3.0 / viewScale,
          );
        }
      }
    }

    if (showHud && currentAnnotation != null) {
      AnnotationRenderer.paintMeasurementHud(
        canvas,
        currentAnnotation!,
        viewScale: viewScale,
        pixelScale: pixelScale,
        theme: theme,
      );
    }
  }

  void _drawDashedRect(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    required double dashWidth,
    required double dashSpace,
  }) {
    _drawDashedLine(
      canvas,
      rect.topLeft,
      rect.topRight,
      paint,
      dashWidth: dashWidth,
      dashSpace: dashSpace,
    );
    _drawDashedLine(
      canvas,
      rect.topRight,
      rect.bottomRight,
      paint,
      dashWidth: dashWidth,
      dashSpace: dashSpace,
    );
    _drawDashedLine(
      canvas,
      rect.bottomRight,
      rect.bottomLeft,
      paint,
      dashWidth: dashWidth,
      dashSpace: dashSpace,
    );
    _drawDashedLine(
      canvas,
      rect.bottomLeft,
      rect.topLeft,
      paint,
      dashWidth: dashWidth,
      dashSpace: dashSpace,
    );
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    required double dashWidth,
    required double dashSpace,
  }) {
    final delta = end - start;
    final distance = delta.distance;
    if (distance <= 0) return;
    final dir = delta / distance;
    var current = 0.0;
    var draw = true;
    while (current < distance) {
      final len = math.min(draw ? dashWidth : dashSpace, distance - current);
      if (draw) {
        canvas.drawLine(
          start + dir * current,
          start + dir * (current + len),
          paint,
        );
      }
      current += len;
      draw = !draw;
    }
  }

  @override
  bool shouldRepaint(covariant ActiveOverlayPainter oldDelegate) {
    return oldDelegate.theme != theme ||
        oldDelegate.currentAnnotation != currentAnnotation ||
        oldDelegate.selectedAnnotation != selectedAnnotation ||
        !listEquals(
          oldDelegate.multiSelectedAnnotations,
          multiSelectedAnnotations,
        ) ||
        oldDelegate.multiSelectMarquee != multiSelectMarquee ||
        !listEquals(oldDelegate.snapGuides, snapGuides) ||
        oldDelegate.pixelScale != pixelScale ||
        oldDelegate.imageRect != imageRect ||
        oldDelegate.showHud != showHud ||
        oldDelegate.hideRotationHandle != hideRotationHandle ||
        oldDelegate.baseImage != baseImage ||
        oldDelegate.transformationController != transformationController ||
        !identical(oldDelegate.patchImages, patchImages);
  }
}

class ContentRRectClipper extends CustomClipper<RRect> {
  final RRect rrect;

  const ContentRRectClipper(this.rrect);

  @override
  RRect getClip(Size size) => rrect;

  @override
  bool shouldReclip(covariant ContentRRectClipper oldClipper) =>
      oldClipper.rrect != rrect;
}

class FramedBackdropUnderlayPainter extends CustomPainter {
  final SnipTheme theme;
  final FramingLayout layout;
  final CanvasFraming framing;
  final Rect outerRect;
  final double displayScale;
  final ui.Image? backdropImage;
  final Color? autoEdgeColor;

  FramedBackdropUnderlayPainter({
    required this.theme,
    required this.layout,
    required this.framing,
    required this.outerRect,
    required this.displayScale,
    required this.backdropImage,
    required this.autoEdgeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (outerRect.isEmpty || displayScale <= 0) return;
    canvas.save();
    canvas.translate(outerRect.left, outerRect.top);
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
  bool shouldRepaint(covariant FramedBackdropUnderlayPainter oldDelegate) {
    return oldDelegate.theme != theme ||
        oldDelegate.framing != framing ||
        oldDelegate.outerRect != outerRect ||
        oldDelegate.displayScale != displayScale ||
        oldDelegate.backdropImage != backdropImage ||
        oldDelegate.autoEdgeColor != autoEdgeColor ||
        oldDelegate.layout.outputSize != layout.outputSize ||
        oldDelegate.layout.cardRect != layout.cardRect;
  }
}

class FramedCardRimPainter extends CustomPainter {
  final FramingLayout layout;
  final CanvasFraming framing;
  final Rect outerRect;
  final double displayScale;

  FramedCardRimPainter({
    required this.layout,
    required this.framing,
    required this.outerRect,
    required this.displayScale,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (outerRect.isEmpty || displayScale <= 0) return;
    canvas.save();
    canvas.translate(outerRect.left, outerRect.top);
    canvas.scale(displayScale);
    FramingRenderer.paintCardRim(canvas, layout, framing);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant FramedCardRimPainter oldDelegate) {
    return oldDelegate.framing != framing ||
        oldDelegate.outerRect != outerRect ||
        oldDelegate.displayScale != displayScale ||
        oldDelegate.layout.cardRect != layout.cardRect ||
        oldDelegate.layout.scaledRim != layout.scaledRim ||
        oldDelegate.layout.scaledRadius != layout.scaledRadius;
  }
}

class LoupeGridPainter extends CustomPainter {
  final SnipTheme theme;
  final img.Image sourceImage;
  final ({int x, int y}) centerPixel;

  LoupeGridPainter({
    required this.theme,
    required this.sourceImage,
    required this.centerPixel,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const gridCount = 9; // 9x9 zoomed pixel grid
    final cellSize = size.width / gridCount;
    const halfGrid = gridCount ~/ 2;

    for (int dy = -halfGrid; dy <= halfGrid; dy++) {
      for (int dx = -halfGrid; dx <= halfGrid; dx++) {
        final sampleX = (centerPixel.x + dx).clamp(0, sourceImage.width - 1);
        final sampleY = (centerPixel.y + dy).clamp(0, sourceImage.height - 1);
        final pixel = sourceImage.getPixel(sampleX, sampleY);

        final cellColor = Color.fromARGB(
          pixel.a.toInt(),
          pixel.r.toInt(),
          pixel.g.toInt(),
          pixel.b.toInt(),
        );

        final cellRect = Rect.fromLTWH(
          (dx + halfGrid) * cellSize,
          (dy + halfGrid) * cellSize,
          cellSize + 0.5,
          cellSize + 0.5,
        );

        canvas.drawRect(cellRect, Paint()..color = cellColor);

        canvas.drawRect(
          cellRect,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.12)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5,
        );
      }
    }

    final centerRect = Rect.fromLTWH(
      halfGrid * cellSize,
      halfGrid * cellSize,
      cellSize,
      cellSize,
    );
    canvas.drawRect(
      centerRect,
      Paint()
        ..color = theme.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    canvas.drawRect(
      centerRect,
      Paint()
        ..color = theme.onActive
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant LoupeGridPainter oldDelegate) =>
      oldDelegate.centerPixel.x != centerPixel.x ||
      oldDelegate.centerPixel.y != centerPixel.y ||
      oldDelegate.theme != theme;
}

class CanvasQuickChip extends StatelessWidget {
  final String label;
  final bool active;
  final SnipTheme theme;
  final VoidCallback onTap;

  const CanvasQuickChip({
    super.key,
    required this.label,
    required this.active,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label == 'Fit'
          ? 'Fit to window (Cmd/Ctrl+0)'
          : 'Actual pixel size 1:1 (Cmd/Ctrl+1)',
      waitDuration: const Duration(milliseconds: 500),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          hoverColor: theme.hoverFill,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: active ? theme.activeFill : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: active ? theme.activeFill : theme.borderStrong,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: active ? theme.onActive : theme.ink,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
