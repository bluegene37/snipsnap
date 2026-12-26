import 'package:material_ui/material_ui.dart';

import '../models/annotation.dart';
import '../views/components/annotation_renderer.dart';

enum AlignmentAxis { left, centerH, right, top, middleV, bottom }

enum DistributeAxis { horizontal, vertical }

class _EligibleItem {
  final int index;
  final Annotation annotation;
  final Rect bounds;

  const _EligibleItem({
    required this.index,
    required this.annotation,
    required this.bounds,
  });
}

/// Pure alignment and even-distribution transforms for selected annotations.
class AnnotationAlignment {
  const AnnotationAlignment._();

  static List<_EligibleItem> _eligibleItems(
    List<Annotation> annotations,
    Set<String> selectedIds,
  ) {
    final items = <_EligibleItem>[];
    for (var i = 0; i < annotations.length; i++) {
      final ann = annotations[i];
      if (!selectedIds.contains(ann.id) || ann.isHidden || ann.isLocked) {
        continue;
      }
      final bounds = AnnotationRenderer.boundingRect(ann);
      if (bounds.isEmpty) continue;
      items.add(_EligibleItem(index: i, annotation: ann, bounds: bounds));
    }
    return items;
  }

  static Rect? _unionOf(List<_EligibleItem> items) {
    if (items.isEmpty) return null;
    var union = items.first.bounds;
    for (var i = 1; i < items.length; i++) {
      union = union.expandToInclude(items[i].bounds);
    }
    return union;
  }

  /// Returns the combined bounding box of eligible selected annotations, or
  /// null if none qualify.
  static Rect? unionBounds(
    List<Annotation> annotations,
    Set<String> selectedIds,
  ) {
    return _unionOf(_eligibleItems(annotations, selectedIds));
  }

  /// Aligns eligible selected annotations along [axis] relative to their
  /// combined bounding box, keeping list order and untouched items intact.
  static List<Annotation> align(
    List<Annotation> annotations,
    Set<String> selectedIds,
    AlignmentAxis axis,
  ) {
    final items = _eligibleItems(annotations, selectedIds);
    if (items.length < 2) return annotations;

    final union = _unionOf(items)!;
    final result = List<Annotation>.of(annotations);

    for (final item in items) {
      final delta = switch (axis) {
        AlignmentAxis.left => Offset(union.left - item.bounds.left, 0),
        AlignmentAxis.centerH => Offset(
          union.center.dx - item.bounds.center.dx,
          0,
        ),
        AlignmentAxis.right => Offset(union.right - item.bounds.right, 0),
        AlignmentAxis.top => Offset(0, union.top - item.bounds.top),
        AlignmentAxis.middleV => Offset(
          0,
          union.center.dy - item.bounds.center.dy,
        ),
        AlignmentAxis.bottom => Offset(0, union.bottom - item.bounds.bottom),
      };
      if (delta != Offset.zero) {
        result[item.index] = item.annotation.translated(delta);
      }
    }

    return result;
  }

  /// Distributes eligible selected annotations with equal spacing along
  /// [axis], keeping the outermost two items fixed and preserving z-order.
  static List<Annotation> distribute(
    List<Annotation> annotations,
    Set<String> selectedIds,
    DistributeAxis axis,
  ) {
    final items = _eligibleItems(annotations, selectedIds);
    if (items.length < 3) return annotations;

    final isHorizontal = axis == DistributeAxis.horizontal;
    double leading(Rect r) => isHorizontal ? r.left : r.top;
    double trailing(Rect r) => isHorizontal ? r.right : r.bottom;
    double extent(Rect r) => isHorizontal ? r.width : r.height;

    final sorted = List<_EligibleItem>.of(items)
      ..sort((a, b) {
        final cmp = leading(a.bounds).compareTo(leading(b.bounds));
        return cmp != 0 ? cmp : a.index.compareTo(b.index);
      });

    final totalSpan =
        trailing(sorted.last.bounds) - leading(sorted.first.bounds);
    var totalItemExtent = 0.0;
    for (final item in sorted) {
      totalItemExtent += extent(item.bounds);
    }
    final gap = (totalSpan - totalItemExtent) / (sorted.length - 1);

    final result = List<Annotation>.of(annotations);
    var cursor = trailing(sorted.first.bounds) + gap;

    for (var i = 1; i < sorted.length - 1; i++) {
      final item = sorted[i];
      final shift = cursor - leading(item.bounds);
      if (shift != 0.0) {
        final delta = isHorizontal ? Offset(shift, 0) : Offset(0, shift);
        result[item.index] = item.annotation.translated(delta);
      }
      cursor += extent(item.bounds) + gap;
    }

    return result;
  }
}
