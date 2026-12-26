import 'dart:math' as math;

// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import '../models/annotation.dart';
import '../utils/constants.dart';
import 'arrow_tool.dart';
import 'blur_tool.dart';
import 'color_picker_tool.dart';
import 'crop_tool.dart';
import 'fill_tool.dart';
import 'highlighter_tool.dart';
import 'line_tool.dart';
// Gene - Dec, 26, 2026: import spotlight and magnifier handlers
import 'magnifier_tool.dart';
import 'ocr_tool.dart';
import 'pen_tool.dart';
import 'ruler_tool.dart';
import 'select_tool.dart';
import 'shape_tool.dart';
import 'spotlight_tool.dart';
import 'step_marker_tool.dart';
import 'text_tool.dart';

abstract interface class ToolDelegate {
  void onAnnotationAdded(Annotation annotation);
  void onActiveCropRectChanged(Rect? rect);
  void onCurrentAnnotationChanged(Annotation? annotation);
  void onSelectedAnnotationIdChanged(String? id);
  void onToolSelected(CanvasTool tool);
  void onStepCounterIncremented(int step);
  void showTextPrompt(Offset pos);

  /// Requests text extraction over [canvasRegion], in **canvas** coordinates.
  /// A null region means the whole capture.
  ///
  /// The implementor converts to native image pixels before the request leaves
  /// the canvas — handlers never see image space.
  void onExtractText(Rect? canvasRegion);

  List<Annotation> get annotations;
  String? get selectedAnnotationId;
  Annotation? get currentAnnotation;
  Rect? get activeCropRect;

  Color get activeColor;
  double get strokeWidth;
  double get opacity;
  double get fontSize;
  bool get isFilled;
  Color? get textBackgroundColor;
  Color? get fillColor;
  int get stepCounter;
  double get blurStrength;
  double get borderRadius;
  ShapeKind get shapeKind;
  LineStyle get lineStyle;
  BlurType get blurType;
  bool get isDoubleArrow;
  bool get hasShadow;
  // Gene - Dec, 26, 2026: expose magnification and dimOpacity to tool handlers
  double get magnification;
  double get dimOpacity;
  double get fillTolerance;
  bool get isGlobalFill;
  bool get isShiftDown;
  bool get isAltDown;
  // Gene - Nov, 20, 2026: Live InteractiveViewer zoom scale so tool sampling and drag thresholds stay constant in screen pixels.
  double get viewScale;

  void updateAnnotation(String id, Annotation updatedAnnotation);
  void pushAnnotationsState(List<Annotation> newAnnotations);
  void onPerformCanvasFill(Offset pos);
  void onSampleColorFromCanvas(Offset pos);
  Annotation? hitTestAnnotation(Offset pos);
}

abstract class ToolHandler {
  final ToolDelegate delegate;

  ToolHandler(this.delegate);

  void onPanStart(DragStartDetails details, Offset pos);
  void onPanUpdate(DragUpdateDetails details, Offset pos);
  void onPanEnd(DragEndDetails details);
  void onTapUp(TapUpDetails details, Offset pos);

  /// A new annotation carrying **every** styling property the delegate exposes.
  ///
  /// Not merely a convenience: the moment a freshly drawn annotation is
  /// selected the parent adopts its style back into the tool defaults
  /// (`_updateActiveToolProperty(syncOnly: true, ...)` in `main_screen.dart`,
  /// which reads colour, background, fill colour, stroke, font size, opacity,
  /// fill, radius, shape kind, line style, blur type, blur strength, shadow and
  /// double-arrow). A handler that leaves one of those off its constructor call
  /// hands back a default, and the toolbar control silently resets after every
  /// stroke. Building them all in one place is what keeps that from drifting.
  @protected
  Annotation buildStyledAnnotation({
    required String id,
    required CanvasTool tool,
    Offset? startPoint,
    Offset? endPoint,
    List<Offset> points = const [],
  }) {
    // Gene - Dec, 26, 2026: forward magnification and dimOpacity to new annotations
    // Old:
    // return Annotation(
    //   id: id,
    //   tool: tool,
    //   color: delegate.activeColor,
    //   backgroundColor: delegate.textBackgroundColor,
    //   fillColor: delegate.fillColor,
    //   strokeWidth: delegate.strokeWidth,
    //   opacity: delegate.opacity,
    //   fontSize: delegate.fontSize,
    //   fill: delegate.isFilled,
    //   borderRadius: delegate.borderRadius,
    //   shapeKind: delegate.shapeKind,
    //   lineStyle: delegate.lineStyle,
    //   blurType: delegate.blurType,
    //   blurStrength: delegate.blurStrength,
    //   hasShadow: delegate.hasShadow,
    //   isDoubleArrow: delegate.isDoubleArrow,
    //   startPoint: startPoint,
    //   endPoint: endPoint,
    //   points: points,
    // );
    return Annotation(
      id: id,
      tool: tool,
      color: delegate.activeColor,
      backgroundColor: delegate.textBackgroundColor,
      fillColor: delegate.fillColor,
      strokeWidth: delegate.strokeWidth,
      opacity: delegate.opacity,
      fontSize: delegate.fontSize,
      fill: delegate.isFilled,
      borderRadius: delegate.borderRadius,
      shapeKind: delegate.shapeKind,
      lineStyle: delegate.lineStyle,
      blurType: delegate.blurType,
      blurStrength: delegate.blurStrength,
      hasShadow: delegate.hasShadow,
      isDoubleArrow: delegate.isDoubleArrow,
      magnification: delegate.magnification,
      dimOpacity: delegate.dimOpacity,
      startPoint: startPoint,
      endPoint: endPoint,
      points: points,
    );
  }

  /// Whether a finished drag-to-draw gesture is big enough to keep.
  ///
  /// The rule is deliberately an `||`, mirroring the canvas's own
  /// `bounds.width < 3 && bounds.height < 3` discard: a dead-straight
  /// horizontal line or a zero-height redaction bar has one degenerate axis and
  /// still has to commit. Per-tool `width >= n && height >= n` variants swallow
  /// exactly those.
  // Gene - Nov, 20, 2026: Scale minimum committable drag threshold by 1 / viewScale so small screen gestures work cleanly while zoomed.
  // Old implementation:
  // @protected
  // bool isCommittableDrag(Offset? start, Offset? end) {
  //   if (start == null || end == null) return false;
  //   final bounds = Rect.fromPoints(start, end);
  //   return bounds.width >= 3 || bounds.height >= 3;
  // }
  @protected
  bool isCommittableDrag(Offset? start, Offset? end) {
    if (start == null || end == null) return false;
    final bounds = Rect.fromPoints(start, end);
    final s = delegate.viewScale > 0 ? delegate.viewScale : 1.0;
    final minExtent = 3.0 / s;
    return bounds.width >= minExtent || bounds.height >= minExtent;
  }

  // Gene - Dec, 26, 2026: share Shift 1:1 lock and Alt center-drag math across box tools
  @protected
  ({Offset start, Offset end}) applyBoxDragModifiers(
    Offset origin,
    Offset pos,
  ) {
    var start = origin;
    var end = pos;

    if (delegate.isShiftDown) {
      final dx = end.dx - start.dx;
      final dy = end.dy - start.dy;
      final size = math.max(dx.abs(), dy.abs());
      end = Offset(
        start.dx + size * (dx >= 0 ? 1 : -1),
        start.dy + size * (dy >= 0 ? 1 : -1),
      );
    }

    if (delegate.isAltDown) {
      final half = end - origin;
      start = origin - half;
    }

    return (start: start, end: end);
  }
}

/// The handler that owns gestures for [tool].
///
/// `EditorCanvas` delegates to these rather than implementing gestures inline,
/// so tool behaviour lives in one place (GEMINI.md 1.1).
ToolHandler handlerFor(CanvasTool tool, ToolDelegate delegate) =>
    switch (tool) {
      CanvasTool.select => SelectToolHandler(delegate),
      CanvasTool.pen => PenToolHandler(delegate),
      CanvasTool.arrow => ArrowToolHandler(delegate),
      CanvasTool.line => LineToolHandler(delegate),
      CanvasTool.shape => ShapeToolHandler(delegate),
      CanvasTool.highlight => HighlighterToolHandler(delegate),
      CanvasTool.stepMarker => StepMarkerToolHandler(delegate),
      CanvasTool.text => TextToolHandler(delegate),
      CanvasTool.blur => BlurToolHandler(delegate),
      CanvasTool.ruler => RulerToolHandler(delegate),
      CanvasTool.crop => CropToolHandler(delegate),
      CanvasTool.fill => FillToolHandler(delegate),
      CanvasTool.colorPicker => ColorPickerToolHandler(delegate),
      CanvasTool.ocr => OcrToolHandler(delegate),
      // Gene - Dec, 26, 2026: wire spotlight and magnifier tool handlers
      CanvasTool.spotlight => SpotlightToolHandler(delegate),
      CanvasTool.magnifier => MagnifierToolHandler(delegate),
      // Not a pickable tool: `imagePatch` tags a dropped cut-and-move region,
      // and the Select tool owns every gesture that touches one.
      CanvasTool.imagePatch => SelectToolHandler(delegate),
    };
