import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/utils/annotation_alignment.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/views/components/annotation_renderer.dart';

Annotation _rectBox(
  String id,
  Rect rect, {
  bool isHidden = false,
  bool isLocked = false,
}) {
  return Annotation(
    id: id,
    tool: CanvasTool.shape,
    color: Colors.red,
    strokeWidth: 2,
    startPoint: rect.topLeft,
    endPoint: rect.bottomRight,
    isHidden: isHidden,
    isLocked: isLocked,
  );
}

Annotation _emptyPen(String id) {
  return Annotation(
    id: id,
    tool: CanvasTool.pen,
    color: Colors.red,
    strokeWidth: 2,
    points: const [],
  );
}

void main() {
  group('AnnotationAlignment.unionBounds', () {
    test('returns null when no eligible annotations match', () {
      final list = [
        _rectBox('a', const Rect.fromLTWH(10, 20, 40, 30), isHidden: true),
        _rectBox('b', const Rect.fromLTWH(50, 60, 40, 30), isLocked: true),
        _rectBox('c', const Rect.fromLTWH(90, 100, 40, 30)),
        _emptyPen('d'),
      ];

      expect(AnnotationAlignment.unionBounds(list, const {}), isNull);
      expect(
        AnnotationAlignment.unionBounds(list, const {'a', 'b', 'd'}),
        isNull,
      );
    });

    test('computes union across visible unlocked selected annotations', () {
      final list = [
        _rectBox('a', const Rect.fromLTWH(10, 20, 40, 30)),
        _rectBox('b', const Rect.fromLTWH(100, 80, 50, 40)),
        _rectBox('hidden', const Rect.fromLTWH(0, 0, 500, 500), isHidden: true),
        _rectBox('locked', const Rect.fromLTWH(0, 0, 500, 500), isLocked: true),
        _rectBox('unselected', const Rect.fromLTWH(0, 0, 500, 500)),
      ];

      final union = AnnotationAlignment.unionBounds(list, const {
        'a',
        'b',
        'hidden',
        'locked',
      });
      expect(union, const Rect.fromLTRB(10, 20, 150, 120));
    });
  });

  group('AnnotationAlignment.align', () {
    test('returns list unchanged when fewer than 2 eligible items', () {
      final list = [
        _rectBox('a', const Rect.fromLTWH(10, 20, 40, 30)),
        _rectBox(
          'locked',
          const Rect.fromLTWH(100, 120, 40, 30),
          isLocked: true,
        ),
      ];

      final res = AnnotationAlignment.align(list, const {
        'a',
        'locked',
      }, AlignmentAxis.left);
      expect(res, same(list));
    });

    test(
      'aligns along every axis while skipping hidden, locked, and unselected',
      () {
        final base = [
          _rectBox('unselected', const Rect.fromLTWH(5, 5, 20, 20)),
          _rectBox(
            'a',
            const Rect.fromLTWH(10, 20, 40, 20),
          ), // [10..50, 20..40]
          _rectBox(
            'hidden',
            const Rect.fromLTWH(300, 300, 50, 50),
            isHidden: true,
          ),
          _rectBox(
            'b',
            const Rect.fromLTWH(70, 60, 60, 40),
          ), // [70..130, 60..100]
          _rectBox(
            'locked',
            const Rect.fromLTWH(400, 400, 50, 50),
            isLocked: true,
          ),
        ];
        // Eligible union: LTRB(10, 20, 130, 100), center (70, 60).
        const selected = {'a', 'b', 'hidden', 'locked'};

        Rect boundsOf(List<Annotation> list, String id) =>
            AnnotationRenderer.boundingRect(list.firstWhere((e) => e.id == id));

        final leftAligned = AnnotationAlignment.align(
          base,
          selected,
          AlignmentAxis.left,
        );
        expect(leftAligned.map((e) => e.id), [
          'unselected',
          'a',
          'hidden',
          'b',
          'locked',
        ]);
        expect(boundsOf(leftAligned, 'a'), const Rect.fromLTWH(10, 20, 40, 20));
        expect(boundsOf(leftAligned, 'b'), const Rect.fromLTWH(10, 60, 60, 40));
        expect(
          boundsOf(leftAligned, 'unselected'),
          const Rect.fromLTWH(5, 5, 20, 20),
        );
        expect(
          boundsOf(leftAligned, 'hidden'),
          const Rect.fromLTWH(300, 300, 50, 50),
        );
        expect(
          boundsOf(leftAligned, 'locked'),
          const Rect.fromLTWH(400, 400, 50, 50),
        );

        final centerH = AnnotationAlignment.align(
          base,
          selected,
          AlignmentAxis.centerH,
        );
        expect(boundsOf(centerH, 'a').center.dx, 70);
        expect(boundsOf(centerH, 'a').top, 20);
        expect(boundsOf(centerH, 'b').center.dx, 70);
        expect(boundsOf(centerH, 'b').top, 60);

        final rightAligned = AnnotationAlignment.align(
          base,
          selected,
          AlignmentAxis.right,
        );
        expect(boundsOf(rightAligned, 'a').right, 130);
        expect(boundsOf(rightAligned, 'b').right, 130);

        final topAligned = AnnotationAlignment.align(
          base,
          selected,
          AlignmentAxis.top,
        );
        expect(boundsOf(topAligned, 'a').top, 20);
        expect(boundsOf(topAligned, 'b').top, 20);

        final middleV = AnnotationAlignment.align(
          base,
          selected,
          AlignmentAxis.middleV,
        );
        expect(boundsOf(middleV, 'a').center.dy, 60);
        expect(boundsOf(middleV, 'a').left, 10);
        expect(boundsOf(middleV, 'b').center.dy, 60);
        expect(boundsOf(middleV, 'b').left, 70);

        final bottomAligned = AnnotationAlignment.align(
          base,
          selected,
          AlignmentAxis.bottom,
        );
        expect(boundsOf(bottomAligned, 'a').bottom, 100);
        expect(boundsOf(bottomAligned, 'b').bottom, 100);
      },
    );

    test('translates multi-point pen annotations using rendered bounds', () {
      // Pen with strokeWidth 4 has bounds inflated by 2 on all sides: [8..32, 8..32].
      final pen = Annotation(
        id: 'pen1',
        tool: CanvasTool.pen,
        color: Colors.blue,
        strokeWidth: 4,
        points: const [Offset(10, 10), Offset(30, 30)],
      );
      final box = _rectBox('box1', const Rect.fromLTWH(50, 20, 40, 40));
      // Union is LTRB(8, 8, 90, 60). Right align moves pen right edge 32 -> 90 (+58).
      final aligned = AnnotationAlignment.align(
        [pen, box],
        const {'pen1', 'box1'},
        AlignmentAxis.right,
      );
      expect(AnnotationRenderer.boundingRect(aligned[0]).right, 90);
      expect(aligned[0].points, const [Offset(68, 10), Offset(88, 30)]);
    });
  });

  group('AnnotationAlignment.distribute', () {
    test('returns list unchanged when fewer than 3 eligible items', () {
      final list = [
        _rectBox('a', const Rect.fromLTWH(10, 10, 20, 20)),
        _rectBox('b', const Rect.fromLTWH(50, 10, 20, 20)),
        _rectBox('hidden', const Rect.fromLTWH(90, 10, 20, 20), isHidden: true),
      ];

      final res = AnnotationAlignment.distribute(list, const {
        'a',
        'b',
        'hidden',
      }, DistributeAxis.horizontal);
      expect(res, same(list));
    });

    test('distributes horizontally with even gaps and preserves z-order', () {
      // Deliberately out of spatial order in list: right, middle, left.
      // Total span: 150 - 0 = 150. Widths: 20 + 30 + 20 = 70.
      // Gap = (150 - 70) / 2 = 40.
      // Expected lefts: first=0, mid=20+40=60 (ends at 90), last=130 (90+40=130).
      final list = [
        _rectBox('last', const Rect.fromLTWH(130, 50, 20, 20)),
        _rectBox('locked', const Rect.fromLTWH(10, 10, 10, 10), isLocked: true),
        _rectBox('mid', const Rect.fromLTWH(30, 10, 30, 20)),
        _rectBox('first', const Rect.fromLTWH(0, 30, 20, 20)),
      ];

      final res = AnnotationAlignment.distribute(list, const {
        'last',
        'locked',
        'mid',
        'first',
      }, DistributeAxis.horizontal);

      expect(res.map((e) => e.id), ['last', 'locked', 'mid', 'first']);
      expect(
        AnnotationRenderer.boundingRect(res[0]),
        const Rect.fromLTWH(130, 50, 20, 20),
      );
      expect(
        AnnotationRenderer.boundingRect(res[1]),
        const Rect.fromLTWH(10, 10, 10, 10),
      );
      expect(
        AnnotationRenderer.boundingRect(res[2]),
        const Rect.fromLTWH(60, 10, 30, 20),
      );
      expect(
        AnnotationRenderer.boundingRect(res[3]),
        const Rect.fromLTWH(0, 30, 20, 20),
      );
    });

    test('distributes 4 items vertically with even gaps', () {
      // Span: 220 - 0 = 220. Heights: 20 + 40 + 20 + 20 = 100.
      // Gap = (220 - 100) / 3 = 40.
      // Tops: a=0 (0..20), b=60 (60..100), c=140 (140..160), d=200 (200..220).
      final list = [
        _rectBox('a', const Rect.fromLTWH(10, 0, 20, 20)),
        _rectBox('b', const Rect.fromLTWH(20, 30, 20, 40)),
        _rectBox('c', const Rect.fromLTWH(30, 90, 20, 20)),
        _rectBox('d', const Rect.fromLTWH(40, 200, 20, 20)),
      ];

      final res = AnnotationAlignment.distribute(list, const {
        'a',
        'b',
        'c',
        'd',
      }, DistributeAxis.vertical);

      expect(AnnotationRenderer.boundingRect(res[0]).top, 0);
      expect(AnnotationRenderer.boundingRect(res[1]).top, 60);
      expect(AnnotationRenderer.boundingRect(res[2]).top, 140);
      expect(AnnotationRenderer.boundingRect(res[3]).top, 200);
    });

    test('breaks leading-edge ties by original list index', () {
      // 'a' and 'b' share left=0, 'c' is at left=100 (right=120).
      // 'a' stays first (index 0), 'b' moves, 'c' stays last.
      // Span: 120 - 0 = 120. Widths: 20 + 20 + 20 = 60. Gap = 30.
      // 'b' moves to 20 + 30 = 50.
      final list = [
        _rectBox('a', const Rect.fromLTWH(0, 0, 20, 20)),
        _rectBox('b', const Rect.fromLTWH(0, 40, 20, 20)),
        _rectBox('c', const Rect.fromLTWH(100, 80, 20, 20)),
      ];

      final res = AnnotationAlignment.distribute(list, const {
        'a',
        'b',
        'c',
      }, DistributeAxis.horizontal);

      expect(AnnotationRenderer.boundingRect(res[0]).left, 0);
      expect(AnnotationRenderer.boundingRect(res[1]).left, 50);
      expect(AnnotationRenderer.boundingRect(res[2]).left, 100);
    });

    test('handles negative gaps when items overlap span', () {
      // Span: 50 - 0 = 50. Widths: 30 + 30 + 30 = 90.
      // Gap = (50 - 90) / 2 = -20.
      // 'mid' moves to 30 + (-20) = 10.
      final list = [
        _rectBox('first', const Rect.fromLTWH(0, 0, 30, 20)),
        _rectBox('mid', const Rect.fromLTWH(5, 30, 30, 20)),
        _rectBox('last', const Rect.fromLTWH(20, 60, 30, 20)),
      ];

      final res = AnnotationAlignment.distribute(list, const {
        'first',
        'mid',
        'last',
      }, DistributeAxis.horizontal);

      expect(AnnotationRenderer.boundingRect(res[0]).left, 0);
      expect(AnnotationRenderer.boundingRect(res[1]).left, 10);
      expect(AnnotationRenderer.boundingRect(res[2]).left, 20);
    });
  });
}
