import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../utils/constants.dart';
import 'tool_handler.dart';

class MagnifierToolHandler extends ToolHandler {
  final Uuid _uuid = const Uuid();
  Offset? _drawStart;

  MagnifierToolHandler(super.delegate);

  @override
  void onPanStart(DragStartDetails details, Offset pos) {
    _drawStart = pos;
    final kind = delegate.shapeKind == ShapeKind.rectangle
        ? ShapeKind.rectangle
        : ShapeKind.ellipse;
    final annotation = buildStyledAnnotation(
      id: _uuid.v4(),
      tool: CanvasTool.magnifier,
      startPoint: pos,
      endPoint: pos,
    ).copyWith(shapeKind: kind);
    delegate.onCurrentAnnotationChanged(annotation);
  }

  @override
  void onPanUpdate(DragUpdateDetails details, Offset pos) {
    final current = delegate.currentAnnotation;
    if (current != null && _drawStart != null) {
      final box = applyBoxDragModifiers(_drawStart!, pos);
      delegate.onCurrentAnnotationChanged(
        current.copyWith(startPoint: box.start, endPoint: box.end),
      );
    }
  }

  @override
  void onPanEnd(DragEndDetails details) {
    final current = delegate.currentAnnotation;
    if (current != null &&
        isCommittableDrag(current.startPoint, current.endPoint)) {
      delegate.onAnnotationAdded(current);
      delegate.onSelectedAnnotationIdChanged(current.id);
    }
    delegate.onCurrentAnnotationChanged(null);
    _drawStart = null;
  }

  @override
  void onTapUp(TapUpDetails details, Offset pos) {}
}
