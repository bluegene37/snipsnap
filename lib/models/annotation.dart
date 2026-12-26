import 'package:flutter/foundation.dart';
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import '../utils/canvas_projection.dart';
import '../utils/constants.dart';

/// Sentinel used by [Annotation.copyWith] so nullable fields can be explicitly
/// cleared (`fillColor: null`) instead of "leave unchanged".
const Object _unset = Object();

class Annotation {
  /// Upper bound on [blurStrength], in whatever space the annotation is in.
  ///
  /// The bound exists to reject an absurd or corrupt sigma, not to cap what
  /// the user can pick: the blur slider tops out at 50 *canvas* pixels, and
  /// the stored value is that number multiplied by the projection scale. The
  /// worst realistic scale is roughly 25x — a 1200x20000 full-page capture
  /// letterboxed into a 1200x800 canvas occupies a 48x800 rectangle — which
  /// puts the largest legitimate stored sigma near 1250. 2000 clears that with
  /// headroom while still being wider than the short edge of any capture, so a
  /// value that reaches it is meaningless by construction rather than merely
  /// large. The old 60 was a display-space number, and once annotations moved
  /// into image pixels it silently ate the top half of the slider's travel on
  /// every Retina capture.
  static const double maxBlurStrength = 2000.0;

  // Gene - Dec, 26, 2026: bounds for magnifier zoom and spotlight dim opacity
  static const double minMagnification = 1.5;
  static const double maxMagnification = 4.0;
  static const double minDimOpacity = 0.20;
  static const double maxDimOpacity = 0.90;

  final String id;
  final CanvasTool tool;

  /// Stroke / primary colour of the annotation.
  final Color color;

  /// Background box colour for text callouts.
  final Color? backgroundColor;

  /// Independent shape fill colour. When null and [fill] is true the stroke
  /// colour is used at a reduced alpha (Snagit/Shottr default behaviour).
  final Color? fillColor;

  final double strokeWidth;
  final List<Offset> points;
  final Offset? startPoint;
  final Offset? endPoint;

  /// Optional Bezier control point for curved arrows.
  final Offset? controlPoint;

  final String? text;
  final double fontSize;
  final int? stepNumber;
  final bool fill;
  final Rect? rect;
  final double opacity;
  final double rotation; // In radians (0.0 = 0 degrees)
  final double borderRadius;

  /// Which outline a [CanvasTool.shape] annotation draws.
  final ShapeKind shapeKind;

  final LineStyle lineStyle;
  final BlurType blurType;

  /// Gaussian sigma / pixelate block size for blur regions.
  final double blurStrength;

  final bool isDoubleArrow;

  /// Drop shadow behind the annotation — keeps markup legible on busy
  /// screenshots (standard in Snagit, CleanShot and Shottr).
  final bool hasShadow;

  /// PNG bytes of a region cut out of the capture, for [CanvasTool.imagePatch]
  /// and nothing else. Drawn into [rect], so moving or resizing the annotation
  /// moves or scales the pixels.
  ///
  /// Bytes rather than a `ui.Image` on purpose (AGENTS.md §2.1): annotation
  /// lists go into the undo stack and into Drift, and a native image handle
  /// survives neither. The canvas decodes these once and caches the result for
  /// painting.
  final Uint8List? patchBytes;

  // Gene - Dec, 26, 2026: add magnifier zoom, spotlight dim, and layer flags
  final double magnification;
  final double dimOpacity;
  final bool isHidden;
  final bool isLocked;

  // Gene - Dec, 26, 2026: clamp magnification and dimOpacity with finite guards
  // Old:
  // Annotation({
  //   required this.id,
  //   required this.tool,
  //   required this.color,
  //   this.backgroundColor,
  //   this.fillColor,
  //   this.strokeWidth = 4.0,
  //   this.points = const [],
  //   this.startPoint,
  //   this.endPoint,
  //   this.controlPoint,
  //   this.text,
  //   this.fontSize = 18.0,
  //   this.stepNumber,
  //   this.fill = false,
  //   this.rect,
  //   double opacity = 1.0,
  //   this.rotation = 0.0,
  //   this.borderRadius = 8.0,
  //   this.shapeKind = ShapeKind.rectangle,
  //   this.lineStyle = LineStyle.solid,
  //   this.blurType = BlurType.gaussian,
  //   double blurStrength = 14.0,
  //   this.isDoubleArrow = false,
  //   this.hasShadow = false,
  //   this.patchBytes,
  // }) : opacity = opacity.clamp(0.0, 1.0),
  //      blurStrength = blurStrength.clamp(1.0, maxBlurStrength),
  //      assert(strokeWidth > 0, 'strokeWidth must be > 0'),
  //      assert(fontSize > 0, 'fontSize must be > 0');
  Annotation({
    required this.id,
    required this.tool,
    required this.color,
    this.backgroundColor,
    this.fillColor,
    this.strokeWidth = 4.0,
    this.points = const [],
    this.startPoint,
    this.endPoint,
    this.controlPoint,
    this.text,
    this.fontSize = 18.0,
    this.stepNumber,
    this.fill = false,
    this.rect,
    double opacity = 1.0,
    this.rotation = 0.0,
    this.borderRadius = 8.0,
    this.shapeKind = ShapeKind.rectangle,
    this.lineStyle = LineStyle.solid,
    this.blurType = BlurType.gaussian,
    double blurStrength = 14.0,
    this.isDoubleArrow = false,
    this.hasShadow = false,
    this.patchBytes,
    double magnification = 2.0,
    double dimOpacity = 0.60,
    this.isHidden = false,
    this.isLocked = false,
  }) : opacity = opacity.clamp(0.0, 1.0),
       blurStrength = blurStrength.clamp(1.0, maxBlurStrength),
       magnification = (magnification.isFinite ? magnification : 2.0).clamp(
         minMagnification,
         maxMagnification,
       ),
       dimOpacity = (dimOpacity.isFinite ? dimOpacity : 0.60).clamp(
         minDimOpacity,
         maxDimOpacity,
       ),
       assert(strokeWidth > 0, 'strokeWidth must be > 0'),
       assert(fontSize > 0, 'fontSize must be > 0');

  // Gene - Dec, 26, 2026: support new fields in copyWith
  // Old:
  // Annotation copyWith({
  //   String? id,
  //   CanvasTool? tool,
  //   Color? color,
  //   Object? backgroundColor = _unset,
  //   Object? fillColor = _unset,
  //   double? strokeWidth,
  //   List<Offset>? points,
  //   Object? startPoint = _unset,
  //   Object? endPoint = _unset,
  //   Object? controlPoint = _unset,
  //   String? text,
  //   double? fontSize,
  //   int? stepNumber,
  //   bool? fill,
  //   Object? rect = _unset,
  //   double? opacity,
  //   double? rotation,
  //   double? borderRadius,
  //   ShapeKind? shapeKind,
  //   LineStyle? lineStyle,
  //   BlurType? blurType,
  //   double? blurStrength,
  //   bool? isDoubleArrow,
  //   bool? hasShadow,
  //   Object? patchBytes = _unset,
  // }) {
  //   return Annotation(
  //     id: id ?? this.id,
  //     tool: tool ?? this.tool,
  //     color: color ?? this.color,
  //     backgroundColor: identical(backgroundColor, _unset)
  //         ? this.backgroundColor
  //         : backgroundColor as Color?,
  //     fillColor: identical(fillColor, _unset)
  //         ? this.fillColor
  //         : fillColor as Color?,
  //     strokeWidth: strokeWidth ?? this.strokeWidth,
  //     points: points ?? this.points,
  //     startPoint: identical(startPoint, _unset)
  //         ? this.startPoint
  //         : startPoint as Offset?,
  //     endPoint: identical(endPoint, _unset)
  //         ? this.endPoint
  //         : endPoint as Offset?,
  //     controlPoint: identical(controlPoint, _unset)
  //         ? this.controlPoint
  //         : controlPoint as Offset?,
  //     text: text ?? this.text,
  //     fontSize: fontSize ?? this.fontSize,
  //     stepNumber: stepNumber ?? this.stepNumber,
  //     fill: fill ?? this.fill,
  //     rect: identical(rect, _unset) ? this.rect : rect as Rect?,
  //     opacity: opacity ?? this.opacity,
  //     rotation: rotation ?? this.rotation,
  //     borderRadius: borderRadius ?? this.borderRadius,
  //     shapeKind: shapeKind ?? this.shapeKind,
  //     lineStyle: lineStyle ?? this.lineStyle,
  //     blurType: blurType ?? this.blurType,
  //     blurStrength: blurStrength ?? this.blurStrength,
  //     isDoubleArrow: isDoubleArrow ?? this.isDoubleArrow,
  //     hasShadow: hasShadow ?? this.hasShadow,
  //     patchBytes: identical(patchBytes, _unset)
  //         ? this.patchBytes
  //         : patchBytes as Uint8List?,
  //   );
  // }
  Annotation copyWith({
    String? id,
    CanvasTool? tool,
    Color? color,
    Object? backgroundColor = _unset,
    Object? fillColor = _unset,
    double? strokeWidth,
    List<Offset>? points,
    Object? startPoint = _unset,
    Object? endPoint = _unset,
    Object? controlPoint = _unset,
    String? text,
    double? fontSize,
    int? stepNumber,
    bool? fill,
    Object? rect = _unset,
    double? opacity,
    double? rotation,
    double? borderRadius,
    ShapeKind? shapeKind,
    LineStyle? lineStyle,
    BlurType? blurType,
    double? blurStrength,
    bool? isDoubleArrow,
    bool? hasShadow,
    Object? patchBytes = _unset,
    double? magnification,
    double? dimOpacity,
    bool? isHidden,
    bool? isLocked,
  }) {
    return Annotation(
      id: id ?? this.id,
      tool: tool ?? this.tool,
      color: color ?? this.color,
      backgroundColor: identical(backgroundColor, _unset)
          ? this.backgroundColor
          : backgroundColor as Color?,
      fillColor: identical(fillColor, _unset)
          ? this.fillColor
          : fillColor as Color?,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      points: points ?? this.points,
      startPoint: identical(startPoint, _unset)
          ? this.startPoint
          : startPoint as Offset?,
      endPoint: identical(endPoint, _unset)
          ? this.endPoint
          : endPoint as Offset?,
      controlPoint: identical(controlPoint, _unset)
          ? this.controlPoint
          : controlPoint as Offset?,
      text: text ?? this.text,
      fontSize: fontSize ?? this.fontSize,
      stepNumber: stepNumber ?? this.stepNumber,
      fill: fill ?? this.fill,
      rect: identical(rect, _unset) ? this.rect : rect as Rect?,
      opacity: opacity ?? this.opacity,
      rotation: rotation ?? this.rotation,
      borderRadius: borderRadius ?? this.borderRadius,
      shapeKind: shapeKind ?? this.shapeKind,
      lineStyle: lineStyle ?? this.lineStyle,
      blurType: blurType ?? this.blurType,
      blurStrength: blurStrength ?? this.blurStrength,
      isDoubleArrow: isDoubleArrow ?? this.isDoubleArrow,
      hasShadow: hasShadow ?? this.hasShadow,
      patchBytes: identical(patchBytes, _unset)
          ? this.patchBytes
          : patchBytes as Uint8List?,
      magnification: magnification ?? this.magnification,
      dimOpacity: dimOpacity ?? this.dimOpacity,
      isHidden: isHidden ?? this.isHidden,
      isLocked: isLocked ?? this.isLocked,
    );
  }

  /// Translate every geometric component of the annotation by [delta].
  Annotation translated(Offset delta) {
    return copyWith(
      startPoint: startPoint == null ? null : startPoint! + delta,
      endPoint: endPoint == null ? null : endPoint! + delta,
      controlPoint: controlPoint == null ? null : controlPoint! + delta,
      points: points.map((p) => p + delta).toList(),
      rect: rect?.shift(delta),
    );
  }

  /// Converts every geometric and scalar dimension from canvas coordinates
  /// into native image pixels.
  Annotation mappedToImageSpace(CanvasProjection p) =>
      _mapped(p.toImage, p.toImageLength);

  /// Inverse of [mappedToImageSpace].
  Annotation mappedToCanvasSpace(CanvasProjection p) =>
      _mapped(p.toCanvas, p.toCanvasLength);

  Annotation _mapped(
    Offset Function(Offset) mapPoint,
    double Function(double) mapLength,
  ) {
    return copyWith(
      startPoint: startPoint == null ? null : mapPoint(startPoint!),
      endPoint: endPoint == null ? null : mapPoint(endPoint!),
      controlPoint: controlPoint == null ? null : mapPoint(controlPoint!),
      points: points.map(mapPoint).toList(),
      rect: rect == null
          ? null
          : Rect.fromPoints(
              mapPoint(rect!.topLeft),
              mapPoint(rect!.bottomRight),
            ),
      strokeWidth: mapLength(strokeWidth),
      fontSize: mapLength(fontSize),
      borderRadius: mapLength(borderRadius),
      blurStrength: mapLength(blurStrength),
    );
  }

  /// Applies scale-dependent scalars supplied in **canvas** units to this
  /// **image-space** annotation.
  ///
  /// Stroke width, font size, corner radius and blur sigma are the four
  /// dimensions [mappedToImageSpace] scales, so a value read straight off a
  /// toolbar slider — which is in canvas units, because that is what the user
  /// sees — cannot be written to a stored annotation unconverted. Doing so
  /// makes a slider drag move the rendered value the wrong way on any
  /// downscaled capture.
  ///
  /// A null [p] means the projection is degenerate and no canvas unit can be
  /// converted. The stored values are then left untouched: refusing the edit is
  /// recoverable, writing canvas numbers into image-space storage is not.
  // Gene - Nov, 20, 2026: Compensate canvas-space scalars by viewScale so slider edits on zoomed captures keep uniform screen size.
  // Old implementation:
  // Annotation withCanvasSpaceScalars(
  //   CanvasProjection? p, {
  //   double? strokeWidth,
  //   double? fontSize,
  //   double? borderRadius,
  //   double? blurStrength,
  // }) {
  //   if (p == null || !p.isValid) return this;
  //   double? toImage(double? canvasValue) =>
  //       canvasValue == null ? null : p.toImageLength(canvasValue);
  //   return copyWith(
  //     strokeWidth: toImage(strokeWidth),
  //     fontSize: toImage(fontSize),
  //     borderRadius: toImage(borderRadius),
  //     blurStrength: toImage(blurStrength),
  //   );
  // }
  Annotation withCanvasSpaceScalars(
    CanvasProjection? p, {
    double? strokeWidth,
    double? fontSize,
    double? borderRadius,
    double? blurStrength,
    double viewScale = 1.0,
  }) {
    if (p == null || !p.isValid) return this;
    final s = viewScale > 0 ? viewScale : 1.0;
    double? toImage(double? canvasValue) =>
        canvasValue == null ? null : p.toImageLength(canvasValue / s);
    return copyWith(
      strokeWidth: toImage(strokeWidth),
      fontSize: toImage(fontSize),
      borderRadius: toImage(borderRadius),
      blurStrength: toImage(blurStrength),
    );
  }

  /// Extra properties that do not have dedicated database columns. Kept as a
  /// single JSON blob so new tool properties never silently stop persisting.
  // Gene - Dec, 26, 2026: persist magnification, dimOpacity, isHidden, and isLocked in propsJson and guard against bad types
  // Old:
  // Map<String, dynamic> toPropsJson() {
  //   return {
  //     'borderRadius': borderRadius,
  //     'shapeKind': shapeKind.name,
  //     'lineStyle': lineStyle.name,
  //     'blurType': blurType.name,
  //     'blurStrength': blurStrength,
  //     'isDoubleArrow': isDoubleArrow,
  //     'hasShadow': hasShadow,
  //     'rotation': rotation,
  //     if (controlPoint != null)
  //       'controlPoint': {'x': controlPoint!.dx, 'y': controlPoint!.dy},
  //     if (backgroundColor != null)
  //       'backgroundColor': backgroundColor!.toARGB32(),
  //     if (fillColor != null) 'fillColor': fillColor!.toARGB32(),
  //     if (rect != null)
  //       'rect': {
  //         'l': rect!.left,
  //         't': rect!.top,
  //         'r': rect!.right,
  //         'b': rect!.bottom,
  //       },
  //   };
  // }
  //
  // /// Rebuilds the extra properties written by [toPropsJson] onto this instance.
  // Annotation withPropsJson(Map<String, dynamic> map) {
  //   Rect? parsedRect;
  //   final rectMap = map['rect'];
  //   if (rectMap is Map) {
  //     parsedRect = Rect.fromLTRB(
  //       (rectMap['l'] as num).toDouble(),
  //       (rectMap['t'] as num).toDouble(),
  //       (rectMap['r'] as num).toDouble(),
  //       (rectMap['b'] as num).toDouble(),
  //     );
  //   }
  //
  //   Offset? parsedControlPoint;
  //   final cpMap = map['controlPoint'];
  //   if (cpMap is Map) {
  //     parsedControlPoint = Offset(
  //       (cpMap['x'] as num).toDouble(),
  //       (cpMap['y'] as num).toDouble(),
  //     );
  //   }
  //
  //   return copyWith(
  //     borderRadius: (map['borderRadius'] as num?)?.toDouble(),
  //     shapeKind: _enumByName(ShapeKind.values, map['shapeKind'] as String?),
  //     lineStyle: _enumByName(LineStyle.values, map['lineStyle'] as String?),
  //     blurType: _enumByName(BlurType.values, map['blurType'] as String?),
  //     blurStrength: (map['blurStrength'] as num?)?.toDouble(),
  //     isDoubleArrow: map['isDoubleArrow'] as bool?,
  //     hasShadow: map['hasShadow'] as bool?,
  //     rotation: (map['rotation'] as num?)?.toDouble(),
  //     controlPoint: parsedControlPoint,
  //     backgroundColor: map.containsKey('backgroundColor')
  //         ? Color(map['backgroundColor'] as int)
  //         : backgroundColor,
  //     fillColor: map.containsKey('fillColor')
  //         ? Color(map['fillColor'] as int)
  //         : fillColor,
  //     rect: map.containsKey('rect') ? parsedRect : rect,
  //   );
  // }
  Map<String, dynamic> toPropsJson() {
    return {
      'borderRadius': borderRadius,
      'shapeKind': shapeKind.name,
      'lineStyle': lineStyle.name,
      'blurType': blurType.name,
      'blurStrength': blurStrength,
      'isDoubleArrow': isDoubleArrow,
      'hasShadow': hasShadow,
      'rotation': rotation,
      'magnification': magnification,
      'dimOpacity': dimOpacity,
      'isHidden': isHidden,
      'isLocked': isLocked,
      if (controlPoint != null)
        'controlPoint': {'x': controlPoint!.dx, 'y': controlPoint!.dy},
      if (backgroundColor != null)
        'backgroundColor': backgroundColor!.toARGB32(),
      if (fillColor != null) 'fillColor': fillColor!.toARGB32(),
      if (rect != null)
        'rect': {
          'l': rect!.left,
          't': rect!.top,
          'r': rect!.right,
          'b': rect!.bottom,
        },
    };
  }

  static double? _finiteDouble(Object? v) =>
      (v is num && v.toDouble().isFinite) ? v.toDouble() : null;

  static int? _intOrNull(Object? v) => v is int ? v : null;

  /// Rebuilds the extra properties written by [toPropsJson] onto this instance.
  Annotation withPropsJson(Map<String, dynamic> map) {
    Rect? parsedRect = rect;
    final rectMap = map['rect'];
    if (rectMap is Map) {
      final l = _finiteDouble(rectMap['l']);
      final t = _finiteDouble(rectMap['t']);
      final r = _finiteDouble(rectMap['r']);
      final b = _finiteDouble(rectMap['b']);
      if (l != null && t != null && r != null && b != null) {
        parsedRect = Rect.fromLTRB(l, t, r, b);
      }
    }

    Offset? parsedControlPoint = controlPoint;
    final cpMap = map['controlPoint'];
    if (cpMap is Map) {
      final x = _finiteDouble(cpMap['x']);
      final y = _finiteDouble(cpMap['y']);
      if (x != null && y != null) {
        parsedControlPoint = Offset(x, y);
      }
    }

    final parsedBorderRadius = _finiteDouble(map['borderRadius']);
    final safeBorderRadius =
        (parsedBorderRadius != null && parsedBorderRadius >= 0)
        ? parsedBorderRadius
        : null;
    final bgInt = _intOrNull(map['backgroundColor']);
    final fillInt = _intOrNull(map['fillColor']);

    return copyWith(
      borderRadius: safeBorderRadius,
      shapeKind: _enumByName(
        ShapeKind.values,
        map['shapeKind'] is String ? map['shapeKind'] as String : null,
      ),
      lineStyle: _enumByName(
        LineStyle.values,
        map['lineStyle'] is String ? map['lineStyle'] as String : null,
      ),
      blurType: _enumByName(
        BlurType.values,
        map['blurType'] is String ? map['blurType'] as String : null,
      ),
      blurStrength: _finiteDouble(map['blurStrength']),
      isDoubleArrow: map['isDoubleArrow'] is bool
          ? map['isDoubleArrow'] as bool
          : null,
      hasShadow: map['hasShadow'] is bool ? map['hasShadow'] as bool : null,
      rotation: _finiteDouble(map['rotation']),
      magnification: _finiteDouble(map['magnification']),
      dimOpacity: _finiteDouble(map['dimOpacity']),
      isHidden: map['isHidden'] is bool ? map['isHidden'] as bool : null,
      isLocked: map['isLocked'] is bool ? map['isLocked'] as bool : null,
      controlPoint: parsedControlPoint,
      backgroundColor: bgInt != null ? Color(bgInt) : backgroundColor,
      fillColor: fillInt != null ? Color(fillInt) : fillColor,
      rect: parsedRect,
    );
  }

  static T? _enumByName<T extends Enum>(List<T> values, String? name) {
    if (name == null) return null;
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }

  // Gene - Dec, 26, 2026: include magnification, dimOpacity, isHidden, and isLocked in equality and hashCode
  // Old:
  // @override
  // bool operator ==(Object other) {
  //   if (identical(this, other)) return true;
  //   return other is Annotation &&
  //       other.id == id &&
  //       other.tool == tool &&
  //       other.color == color &&
  //       other.backgroundColor == backgroundColor &&
  //       other.fillColor == fillColor &&
  //       other.strokeWidth == strokeWidth &&
  //       listEquals(other.points, points) &&
  //       other.startPoint == startPoint &&
  //       other.endPoint == endPoint &&
  //       other.controlPoint == controlPoint &&
  //       other.text == text &&
  //       other.fontSize == fontSize &&
  //       other.stepNumber == stepNumber &&
  //       other.fill == fill &&
  //       other.rect == rect &&
  //       other.opacity == opacity &&
  //       other.rotation == rotation &&
  //       other.borderRadius == borderRadius &&
  //       other.shapeKind == shapeKind &&
  //       other.lineStyle == lineStyle &&
  //       other.blurType == blurType &&
  //       other.blurStrength == blurStrength &&
  //       other.isDoubleArrow == isDoubleArrow &&
  //       other.hasShadow == hasShadow &&
  //       identical(other.patchBytes, patchBytes);
  // }
  //
  // @override
  // int get hashCode => Object.hash(
  //   id,
  //   tool,
  //   color,
  //   backgroundColor,
  //   fillColor,
  //   strokeWidth,
  //   Object.hashAll(points),
  //   startPoint,
  //   endPoint,
  //   controlPoint,
  //   text,
  //   fontSize,
  //   stepNumber,
  //   fill,
  //   rect,
  //   opacity,
  //   rotation,
  //   Object.hash(
  //     borderRadius,
  //     shapeKind,
  //     lineStyle,
  //     blurType,
  //     blurStrength,
  //     isDoubleArrow,
  //     hasShadow,
  //     patchBytes == null ? null : identityHashCode(patchBytes),
  //   ),
  // );
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Annotation &&
        other.id == id &&
        other.tool == tool &&
        other.color == color &&
        other.backgroundColor == backgroundColor &&
        other.fillColor == fillColor &&
        other.strokeWidth == strokeWidth &&
        listEquals(other.points, points) &&
        other.startPoint == startPoint &&
        other.endPoint == endPoint &&
        other.controlPoint == controlPoint &&
        other.text == text &&
        other.fontSize == fontSize &&
        other.stepNumber == stepNumber &&
        other.fill == fill &&
        other.rect == rect &&
        other.opacity == opacity &&
        other.rotation == rotation &&
        other.borderRadius == borderRadius &&
        other.shapeKind == shapeKind &&
        other.lineStyle == lineStyle &&
        other.blurType == blurType &&
        other.blurStrength == blurStrength &&
        other.isDoubleArrow == isDoubleArrow &&
        other.hasShadow == hasShadow &&
        other.magnification == magnification &&
        other.dimOpacity == dimOpacity &&
        other.isHidden == isHidden &&
        other.isLocked == isLocked &&
        // Identity, not content: these are whole PNGs and equality is called
        // on every rebuild to decide whether a repaint is needed. Patch bytes
        // are never mutated in place — a new cut makes a new list — so the
        // reference is a sound stand-in for the contents.
        identical(other.patchBytes, patchBytes);
  }

  @override
  int get hashCode => Object.hash(
    id,
    tool,
    color,
    backgroundColor,
    fillColor,
    strokeWidth,
    Object.hashAll(points),
    startPoint,
    endPoint,
    controlPoint,
    text,
    fontSize,
    stepNumber,
    fill,
    rect,
    opacity,
    rotation,
    Object.hash(
      borderRadius,
      shapeKind,
      lineStyle,
      blurType,
      blurStrength,
      isDoubleArrow,
      hasShadow,
      magnification,
      dimOpacity,
      isHidden,
      isLocked,
      // identityHashCode to match `==`, which compares patch bytes by
      // reference rather than hashing a whole PNG on every rebuild.
      patchBytes == null ? null : identityHashCode(patchBytes),
    ),
  );
}
