import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/views/components/annotation_renderer.dart';
import 'package:snipsnap/views/editor_canvas/canvas_geometry_ops.dart';

void main() {
  group('constrainCropEndPoint', () {
    test('returns end unchanged when shiftDown is false', () {
      const start = Offset(100, 200);
      const end = Offset(145, 290);
      expect(constrainCropEndPoint(start, end, shiftDown: false), end);
    });

    test('constrains to square across all four quadrants when shiftDown', () {
      const start = Offset(100, 100);
      expect(
        constrainCropEndPoint(start, const Offset(130, 180), shiftDown: true),
        const Offset(180, 180),
      );
      expect(
        constrainCropEndPoint(start, const Offset(40, 130), shiftDown: true),
        const Offset(40, 160),
      );
      expect(
        constrainCropEndPoint(start, const Offset(70, 20), shiftDown: true),
        const Offset(20, 20),
      );
      expect(
        constrainCropEndPoint(start, const Offset(190, 60), shiftDown: true),
        const Offset(190, 10),
      );
    });
  });

  group('hitTestAnnotationHandles', () {
    test('returns none for hidden or locked annotations', () {
      final hidden = Annotation(
        id: 'h',
        tool: CanvasTool.shape,
        color: const Color(0xFFEF4444),
        startPoint: const Offset(10, 10),
        endPoint: const Offset(110, 110),
        isHidden: true,
      );
      final locked = hidden.copyWith(id: 'l', isHidden: false, isLocked: true);

      expect(
        hitTestAnnotationHandles(const Offset(10, 10), hidden, viewScale: 1.0),
        AnnHandle.none,
      );
      expect(
        hitTestAnnotationHandles(const Offset(60, 60), locked, viewScale: 1.0),
        AnnHandle.none,
      );
    });

    test('hits linear arrow endpoints, curve apex, and body', () {
      final arrow = Annotation(
        id: 'a',
        tool: CanvasTool.arrow,
        color: const Color(0xFFEF4444),
        strokeWidth: 4,
        startPoint: const Offset(100, 200),
        endPoint: const Offset(300, 200),
      );

      expect(
        hitTestAnnotationHandles(const Offset(100, 200), arrow, viewScale: 1.0),
        AnnHandle.startPoint,
      );
      expect(
        hitTestAnnotationHandles(const Offset(300, 200), arrow, viewScale: 1.0),
        AnnHandle.endPoint,
      );
      final apex = AnnotationRenderer.arrowCurveApex(arrow);
      expect(
        hitTestAnnotationHandles(apex, arrow, viewScale: 1.0),
        AnnHandle.curve,
      );
      expect(
        hitTestAnnotationHandles(const Offset(240, 200), arrow, viewScale: 1.0),
        AnnHandle.body,
      );
    });

    test(
      'hits rect corners, rotate handle, and body at 1x and 2x viewScale',
      () {
        final rect = Annotation(
          id: 'r',
          tool: CanvasTool.shape,
          color: const Color(0xFF0EA5E9),
          fill: true,
          startPoint: const Offset(100, 100),
          endPoint: const Offset(200, 200),
        );

        final bounds1 = AnnotationRenderer.selectionRect(rect, viewScale: 1.0);
        expect(
          hitTestAnnotationHandles(bounds1.topLeft, rect, viewScale: 1.0),
          AnnHandle.topLeft,
        );
        expect(
          hitTestAnnotationHandles(bounds1.bottomRight, rect, viewScale: 1.0),
          AnnHandle.bottomRight,
        );
        final rot1 =
            bounds1.topCenter -
            const Offset(0, AnnotationRenderer.rotationHandleGap);
        expect(
          hitTestAnnotationHandles(rot1, rect, viewScale: 1.0),
          AnnHandle.rotate,
        );
        expect(
          hitTestAnnotationHandles(
            const Offset(150, 150),
            rect,
            viewScale: 1.0,
          ),
          AnnHandle.body,
        );

        // At viewScale 2.0, a point 9px away (within 1x handleHitRadius) misses
        // the scaled corner handle because hit radius scales by 1 / viewScale.
        final bounds2 = AnnotationRenderer.selectionRect(rect, viewScale: 2.0);
        expect(
          hitTestAnnotationHandles(bounds2.topRight, rect, viewScale: 2.0),
          AnnHandle.topRight,
        );
        final tooFarAt2x = bounds2.topRight + const Offset(10, -10);
        expect(
          hitTestAnnotationHandles(tooFarAt2x, rect, viewScale: 2.0),
          AnnHandle.none,
        );
      },
    );

    test('hits stepScale on stepMarker and magnifierTarget on magnifier', () {
      final step = Annotation(
        id: 's',
        tool: CanvasTool.stepMarker,
        color: const Color(0xFFEF4444),
        startPoint: const Offset(150, 150),
        stepNumber: 1,
        fontSize: 20,
      );
      final stepScalePos = AnnotationRenderer.stepScaleHandlePosition(
        step,
        viewScale: 1.0,
      );
      expect(
        hitTestAnnotationHandles(stepScalePos, step, viewScale: 1.0),
        AnnHandle.stepScale,
      );

      final magCentered = Annotation(
        id: 'm1',
        tool: CanvasTool.magnifier,
        color: const Color(0xFF141414),
        startPoint: const Offset(100, 100),
        endPoint: const Offset(200, 200),
      );
      expect(
        hitTestAnnotationHandles(
          const Offset(150, 150),
          magCentered,
          viewScale: 1.0,
        ),
        AnnHandle.magnifierTarget,
      );

      final magOffset = magCentered.copyWith(
        controlPoint: const Offset(280, 260),
      );
      expect(
        hitTestAnnotationHandles(
          const Offset(280, 260),
          magOffset,
          viewScale: 1.0,
        ),
        AnnHandle.magnifierTarget,
      );
    });
  });

  group('hitTestCropRect', () {
    const rect = Rect.fromLTWH(100, 100, 200, 160);

    test('hits all corners, edges, interior move, and outside none', () {
      expect(
        hitTestCropRect(rect.topLeft, rect, viewScale: 1.0),
        CropHandle.topLeft,
      );
      expect(
        hitTestCropRect(rect.topRight, rect, viewScale: 1.0),
        CropHandle.topRight,
      );
      expect(
        hitTestCropRect(rect.bottomLeft, rect, viewScale: 1.0),
        CropHandle.bottomLeft,
      );
      expect(
        hitTestCropRect(rect.bottomRight, rect, viewScale: 1.0),
        CropHandle.bottomRight,
      );
      expect(
        hitTestCropRect(rect.topCenter, rect, viewScale: 1.0),
        CropHandle.top,
      );
      expect(
        hitTestCropRect(rect.bottomCenter, rect, viewScale: 1.0),
        CropHandle.bottom,
      );
      expect(
        hitTestCropRect(rect.centerLeft, rect, viewScale: 1.0),
        CropHandle.left,
      );
      expect(
        hitTestCropRect(rect.centerRight, rect, viewScale: 1.0),
        CropHandle.right,
      );
      expect(
        hitTestCropRect(rect.center, rect, viewScale: 1.0),
        CropHandle.move,
      );
      expect(
        hitTestCropRect(const Offset(50, 50), rect, viewScale: 1.0),
        CropHandle.none,
      );
    });

    test('scales band with viewScale and caps bands on tiny rects', () {
      // 14px inside right edge is hit at 1x (radius 18) but interior move at 2x (radius 9).
      const probe = Offset(286, 180);
      expect(hitTestCropRect(probe, rect, viewScale: 1.0), CropHandle.right);
      expect(hitTestCropRect(probe, rect, viewScale: 2.0), CropHandle.move);

      // Tiny 40x24 rect caps edge bands to quarter side (10x6), leaving center draggable.
      const tiny = Rect.fromLTWH(100, 100, 40, 24);
      expect(
        hitTestCropRect(tiny.center, tiny, viewScale: 1.0),
        CropHandle.move,
      );
    });
  });

  group('computeUpdatedCropRect', () {
    const startRect = Rect.fromLTWH(100, 100, 200, 150);

    test('moves rect without clamping expansion and ignores none', () {
      expect(
        computeUpdatedCropRect(
          startRect: startRect,
          handle: CropHandle.move,
          totalDelta: const Offset(-150, 40),
          viewScale: 1.0,
        ),
        const Rect.fromLTWH(-50, 140, 200, 150),
      );
      expect(
        computeUpdatedCropRect(
          startRect: startRect,
          handle: CropHandle.none,
          totalDelta: const Offset(50, 50),
          viewScale: 1.0,
        ),
        startRect,
      );
    });

    test(
      'enforces viewScale-adjusted minimum size on corner and edge drags',
      () {
        final at1x = computeUpdatedCropRect(
          startRect: startRect,
          handle: CropHandle.left,
          totalDelta: const Offset(250, 0),
          viewScale: 1.0,
        );
        expect(at1x.width, closeTo(20.0, 1e-6));
        expect(at1x.right, startRect.right);

        final at2x = computeUpdatedCropRect(
          startRect: startRect,
          handle: CropHandle.bottomRight,
          totalDelta: const Offset(-300, -300),
          viewScale: 2.0,
        );
        expect(at2x.width, closeTo(10.0, 1e-6));
        expect(at2x.height, closeTo(10.0, 1e-6));
        expect(at2x.topLeft, startRect.topLeft);
      },
    );
  });

  group('geometry helpers, resizeStroke, and resizeAnnotation', () {
    test('oppositeCorner, resizeAnchor, and strokeAxis work as expected', () {
      const bounds = Rect.fromLTWH(10, 20, 100, 40);
      expect(oppositeCorner(bounds, AnnHandle.topLeft), bounds.bottomRight);
      expect(oppositeCorner(bounds, AnnHandle.topRight), bounds.bottomLeft);
      expect(oppositeCorner(bounds, AnnHandle.bottomLeft), bounds.topRight);
      expect(oppositeCorner(bounds, AnnHandle.bottomRight), bounds.topLeft);

      final pen = Annotation(
        id: 'p',
        tool: CanvasTool.pen,
        color: const Color(0xFF000000),
        points: const [Offset(10, 20), Offset(110, 60)],
      );
      expect(resizeAnchor(pen, bounds, AnnHandle.bottomRight), bounds.topLeft);
      expect(strokeAxis(pen, bounds), const Offset(1, 0));

      final tallBounds = const Rect.fromLTWH(10, 20, 30, 90);
      expect(strokeAxis(pen, tallBounds), const Offset(0, 1));
    });

    test(
      'resizeStroke keeps pen weight fixed and scales highlight with ceiling',
      () {
        final pen = Annotation(
          id: 'p',
          tool: CanvasTool.pen,
          color: const Color(0xFF000000),
          strokeWidth: 8,
          startPoint: const Offset(100, 100),
          points: const [Offset(100, 100), Offset(200, 140), Offset(300, 120)],
        );
        final resizedPen = resizeStroke(
          pen,
          AnnHandle.bottomRight,
          const Offset(100, 50),
          viewScale: 1.0,
        );
        expect(resizedPen.strokeWidth, 8);
        expect(resizedPen.points.last.dx, greaterThan(300));

        final highlight = Annotation(
          id: 'hl',
          tool: CanvasTool.highlight,
          color: const Color(0xFFFDE047),
          strokeWidth: 10,
          startPoint: const Offset(100, 200),
          points: const [Offset(100, 200), Offset(300, 202)],
        );
        final thickened = resizeStroke(
          highlight,
          AnnHandle.bottomRight,
          const Offset(0, 50),
          viewScale: 1.0,
        );
        expect(thickened.strokeWidth, closeTo(30.0, 1e-6));
      },
    );

    test(
      'resizeAnnotation handles shift aspect ratio, rotated opposite corner, and step scale',
      () {
        final rect = Annotation(
          id: 'r',
          tool: CanvasTool.shape,
          color: const Color(0xFF0EA5E9),
          startPoint: const Offset(100, 100),
          endPoint: const Offset(300, 200),
        );
        final aspect = resizeAnnotation(
          rect,
          AnnHandle.bottomRight,
          const Offset(100, 10),
          viewScale: 1.0,
          shiftDown: true,
        );
        final w = (aspect.endPoint!.dx - aspect.startPoint!.dx).abs();
        final h = (aspect.endPoint!.dy - aspect.startPoint!.dy).abs();
        expect(h / w, closeTo(0.5, 1e-6));

        final rotated = rect.copyWith(rotation: math.pi / 2);
        final oldBounds = AnnotationRenderer.boundingRect(rotated);
        final anchorBefore = AnnotationRenderer.toCanvasSpace(
          rotated,
          oppositeCorner(oldBounds, AnnHandle.bottomRight),
        );
        final resizedRotated = resizeAnnotation(
          rotated,
          AnnHandle.bottomRight,
          const Offset(0, 60),
          viewScale: 1.0,
          shiftDown: false,
        );
        final newBounds = AnnotationRenderer.boundingRect(resizedRotated);
        final anchorAfter = AnnotationRenderer.toCanvasSpace(
          resizedRotated,
          oppositeCorner(newBounds, AnnHandle.bottomRight),
        );
        expect(anchorAfter.dx, closeTo(anchorBefore.dx, 1e-6));
        expect(anchorAfter.dy, closeTo(anchorBefore.dy, 1e-6));

        final step = Annotation(
          id: 'st',
          tool: CanvasTool.stepMarker,
          color: const Color(0xFFEF4444),
          startPoint: const Offset(200, 200),
          stepNumber: 1,
          fontSize: 20,
        );
        final biggerStep = resizeAnnotation(
          step,
          AnnHandle.bottomRight,
          const Offset(25, 0),
          viewScale: 1.0,
          shiftDown: false,
        );
        expect(biggerStep.fontSize, closeTo(30.0, 1e-6));

        final smallerStep = resizeAnnotation(
          step,
          AnnHandle.topLeft,
          const Offset(25, 0),
          viewScale: 1.0,
          shiftDown: false,
        );
        expect(smallerStep.fontSize, closeTo(10.0, 1e-6));
      },
    );
  });
}
