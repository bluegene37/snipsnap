import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/utils/snap_guide_engine.dart';

void main() {
  const imageRect = Rect.fromLTWH(0, 0, 800, 600);

  group('SnapGuideLine and SnapResult', () {
    test('SnapGuideLine supports value equality and hashCode', () {
      const a = SnapGuideLine(
        start: Offset(10, 0),
        end: Offset(10, 100),
        isCanvasCenter: true,
      );
      const b = SnapGuideLine(
        start: Offset(10, 0),
        end: Offset(10, 100),
        isCanvasCenter: true,
      );
      const c = SnapGuideLine(
        start: Offset(10, 0),
        end: Offset(10, 100),
        isCanvasCenter: false,
      );

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('SnapResult.zero and hasSnap behave as expected', () {
      expect(SnapResult.zero.delta, Offset.zero);
      expect(SnapResult.zero.guides, isEmpty);
      expect(SnapResult.zero.hasSnap, isFalse);

      const zeroDeltaWithGuide = SnapResult(
        delta: Offset.zero,
        guides: [SnapGuideLine(start: Offset(0, 0), end: Offset(0, 100))],
      );
      expect(zeroDeltaWithGuide.hasSnap, isTrue);

      const nonZeroDelta = SnapResult(delta: Offset(2, 0), guides: []);
      expect(nonZeroDelta.hasSnap, isTrue);
    });
  });

  group('SnapGuideEngine.computeDragSnap', () {
    test('uses baseThresholdPx of 6.0', () {
      expect(SnapGuideEngine.baseThresholdPx, 6.0);
    });

    test('returns zero when bypass is true or rects are empty', () {
      final centered = Rect.fromCenter(
        center: const Offset(400, 300),
        width: 80,
        height: 40,
      );

      expect(
        SnapGuideEngine.computeDragSnap(
          movingBounds: centered,
          imageRect: imageRect,
          siblingBounds: const [],
          viewScale: 1.0,
          bypass: true,
        ).hasSnap,
        isFalse,
      );

      expect(
        SnapGuideEngine.computeDragSnap(
          movingBounds: Rect.zero,
          imageRect: imageRect,
          siblingBounds: const [],
          viewScale: 1.0,
        ).hasSnap,
        isFalse,
      );

      expect(
        SnapGuideEngine.computeDragSnap(
          movingBounds: centered,
          imageRect: Rect.zero,
          siblingBounds: const [],
          viewScale: 1.0,
        ).hasSnap,
        isFalse,
      );
    });

    test('returns zero when no target is within threshold', () {
      final res = SnapGuideEngine.computeDragSnap(
        movingBounds: const Rect.fromLTWH(100, 100, 80, 40),
        imageRect: imageRect,
        siblingBounds: const [Rect.fromLTWH(500, 400, 60, 60)],
        viewScale: 1.0,
      );
      expect(res.delta, Offset.zero);
      expect(res.guides, isEmpty);
      expect(res.hasSnap, isFalse);
    });

    test('snaps moving center to canvas center on both axes', () {
      // Canvas center is (400, 300); moving center is (403, 296).
      final moving = Rect.fromCenter(
        center: const Offset(403, 296),
        width: 100,
        height: 50,
      );
      final res = SnapGuideEngine.computeDragSnap(
        movingBounds: moving,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 1.0,
      );

      expect(res.delta, const Offset(-3, 4));
      expect(res.guides, hasLength(2));
      expect(
        res.guides,
        containsAll([
          const SnapGuideLine(
            start: Offset(400, 0),
            end: Offset(400, 600),
            isCanvasCenter: true,
          ),
          const SnapGuideLine(
            start: Offset(0, 300),
            end: Offset(800, 300),
            isCanvasCenter: true,
          ),
        ]),
      );
    });

    test('emits guide even when delta is already zero', () {
      final moving = Rect.fromCenter(
        center: const Offset(400, 120),
        width: 80,
        height: 40,
      );
      final res = SnapGuideEngine.computeDragSnap(
        movingBounds: moving,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 1.0,
      );

      expect(res.delta, Offset.zero);
      expect(res.hasSnap, isTrue);
      expect(res.guides, [
        const SnapGuideLine(
          start: Offset(400, 0),
          end: Offset(400, 600),
          isCanvasCenter: true,
        ),
      ]);
    });

    test('snaps edges to canvas left, right, top, and bottom', () {
      // Moving left=4 (near 0), bottom=597 (near 600).
      const moving = Rect.fromLTRB(4, 547, 104, 597);
      final res = SnapGuideEngine.computeDragSnap(
        movingBounds: moving,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 1.0,
      );

      expect(res.delta, const Offset(-4, 3));
      expect(res.guides, [
        const SnapGuideLine(
          start: Offset(0, 0),
          end: Offset(0, 600),
          isCanvasCenter: false,
        ),
        const SnapGuideLine(
          start: Offset(0, 600),
          end: Offset(800, 600),
          isCanvasCenter: false,
        ),
      ]);
    });

    test('snaps to sibling edges and centers using shifted span', () {
      const sibling = Rect.fromLTWH(200, 100, 80, 60);
      // Moving left=204 (4px from sibling.left=200), top=164 (4px from sibling.bottom=160).
      // After shift (-4, -4), moving becomes LTRB(200, 160, 260, 210).
      const moving = Rect.fromLTWH(204, 164, 60, 50);

      final res = SnapGuideEngine.computeDragSnap(
        movingBounds: moving,
        imageRect: imageRect,
        siblingBounds: const [Rect.zero, sibling],
        viewScale: 1.0,
      );

      expect(res.delta, const Offset(-4, -4));
      expect(res.guides, [
        const SnapGuideLine(
          start: Offset(200, 100),
          end: Offset(200, 210),
          isCanvasCenter: false,
        ),
        const SnapGuideLine(
          start: Offset(200, 160),
          end: Offset(280, 160),
          isCanvasCenter: false,
        ),
      ]);
    });

    test('scales threshold inversely with viewScale', () {
      // At viewScale 2.0, threshold is 6.0 / 2.0 = 3.0.
      const moving4px = Rect.fromLTWH(4, 120, 60, 40);
      final tooFarAt2x = SnapGuideEngine.computeDragSnap(
        movingBounds: moving4px,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 2.0,
      );
      expect(tooFarAt2x.hasSnap, isFalse);

      const moving2_5px = Rect.fromLTWH(2.5, 120, 60, 40);
      final snapsAt2x = SnapGuideEngine.computeDragSnap(
        movingBounds: moving2_5px,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 2.0,
      );
      expect(snapsAt2x.delta, const Offset(-2.5, 0));

      // At viewScale 0.5, threshold is 6.0 / 0.5 = 12.0.
      const moving10px = Rect.fromLTWH(10, 120, 60, 40);
      final snapsAtHalf = SnapGuideEngine.computeDragSnap(
        movingBounds: moving10px,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 0.5,
      );
      expect(snapsAtHalf.delta, const Offset(-10, 0));

      // Zero or negative viewScale falls back to 1.0 (threshold = 6.0).
      const moving5px = Rect.fromLTWH(5, 120, 60, 40);
      final snapsFallback = SnapGuideEngine.computeDragSnap(
        movingBounds: moving5px,
        imageRect: imageRect,
        siblingBounds: const [],
        viewScale: 0.0,
      );
      expect(snapsFallback.delta, const Offset(-5, 0));
    });

    test('prefers canvas center over sibling when equidistant', () {
      // Sibling center X is also at 400.
      const sibling = Rect.fromLTWH(360, 80, 80, 40);
      final moving = Rect.fromCenter(
        center: const Offset(402, 200),
        width: 50,
        height: 30,
      );

      final res = SnapGuideEngine.computeDragSnap(
        movingBounds: moving,
        imageRect: imageRect,
        siblingBounds: const [sibling],
        viewScale: 1.0,
      );

      expect(res.delta, const Offset(-2, 0));
      expect(res.guides, [
        const SnapGuideLine(
          start: Offset(400, 0),
          end: Offset(400, 600),
          isCanvasCenter: true,
        ),
      ]);
    });
  });
}
