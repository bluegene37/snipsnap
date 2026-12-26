// Gene - Oct, 04, 2026: Added dart:async for unawaited support in fast image decoding.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

import '../models/annotation.dart';
// Gene - Dec, 26, 2026: import framing models, layout, edge sampler, and renderer
import '../models/canvas_framing.dart';
import '../services/capture_service.dart';
import '../services/clipboard_service.dart';
import '../services/native/rust_image_core.dart';
import '../services/render_service.dart';
import '../tools/tool_handler.dart';
import '../utils/canvas_projection.dart';
import '../utils/constants.dart';
import '../utils/framing_edge_sampler.dart';
import '../utils/framing_layout.dart';
import '../utils/image_eviction.dart';
import '../utils/image_operations.dart';
// Gene - Dec, 26, 2026: import snap guide engine for live drag alignment
import '../utils/snap_guide_engine.dart';
import '../utils/snip_theme.dart';
import 'components/annotation_renderer.dart';
import 'components/framing_renderer.dart';

// Gene - Nov, 08, 2026: Fast level-1 PNG encoder helper for background compute isolates (4x-6x faster than default level-6 compression).
Uint8List _encodePngFast(img.Image image) =>
    Uint8List.fromList(img.encodePng(image, level: 1));

// Gene - Nov, 20, 2026: Geometry helpers for dynamic panoramic max-zoom, image-bounds-aware pan/zoom constraining, and top/left-aligned initial zoom.
// Old implementation:
// Matrix4? computeInitialPanoramicTransform({
//   required Size viewportSize,
//   required Size imageSize,
//   double minZoom = 0.2,
//   double maxZoom = 4.0,
// }) { ... }

typedef PanoramicBounds = ({
  Rect imgRect,
  double minTx,
  double maxTx,
  double minTy,
  double maxTy,
  bool canPanX,
  bool canPanY,
});

bool _isPanoramicAspect(Size imageSize) {
  if (imageSize.width <= 0 || imageSize.height <= 0) return false;
  return (imageSize.height / imageSize.width) > 2.2 ||
      (imageSize.width / imageSize.height) > 3.0;
}

// Gene - Dec, 26, 2026: support optional framed imageRect and bounds overrides in zoom and pan helpers
// Old implementation:
// double computeEffectiveMaxZoom({
//   required Size viewportSize,
//   required Size imageSize,
//   double baseMaxZoom = 4.0,
//   double verticalPadding = 20.0,
// }) {
//   if (viewportSize.isEmpty ||
//       imageSize.isEmpty ||
//       !_isPanoramicAspect(imageSize)) {
//     return baseMaxZoom;
//   }
//   final canvasSize = Size(
//     viewportSize.width,
//     math.max(1.0, viewportSize.height - verticalPadding * 2),
//   );
//   final fitScale = math.min(
//     canvasSize.width / imageSize.width,
//     canvasSize.height / imageSize.height,
//   );
//   if (fitScale <= 0) return baseMaxZoom;
//   final nativeOneToOne = fitScale < 1.0 ? (1.0 / fitScale) : 1.0;
//   return math.max(baseMaxZoom, math.min(nativeOneToOne * 2.5, 48.0));
// }
double computeEffectiveMaxZoom({
  required Size viewportSize,
  required Size imageSize,
  double baseMaxZoom = 4.0,
  double verticalPadding = 20.0,
  Rect? imageRectOverride,
}) {
  if (viewportSize.isEmpty || imageSize.isEmpty) {
    return baseMaxZoom;
  }
  final isPanoramic = _isPanoramicAspect(imageSize);
  if (!isPanoramic && imageRectOverride == null) {
    return baseMaxZoom;
  }
  final double fitScale;
  if (imageRectOverride != null && !imageRectOverride.isEmpty) {
    fitScale = imageRectOverride.width / imageSize.width;
  } else {
    final canvasSize = Size(
      viewportSize.width,
      math.max(1.0, viewportSize.height - verticalPadding * 2),
    );
    fitScale = math.min(
      canvasSize.width / imageSize.width,
      canvasSize.height / imageSize.height,
    );
  }
  if (fitScale <= 0) return baseMaxZoom;
  final nativeOneToOne = fitScale < 1.0 ? (1.0 / fitScale) : 1.0;
  final targetMax = isPanoramic ? nativeOneToOne * 2.5 : nativeOneToOne;
  return math.max(baseMaxZoom, math.min(targetMax, 48.0));
}

// Old implementation:
// PanoramicBounds computePanoramicBounds({
//   required Size viewportSize,
//   required Size imageSize,
//   required double scale,
//   double verticalPadding = 20.0,
// }) {
//   final canvasSize = Size(
//     viewportSize.width,
//     math.max(1.0, viewportSize.height - verticalPadding * 2),
//   );
//   final imgRect = imageSize.isEmpty
//       ? Rect.zero
//       : RenderService.imageRectInCanvas(
//           imageSize: imageSize,
//           canvasSize: canvasSize,
//         ).shift(Offset(0, verticalPadding));
PanoramicBounds computePanoramicBounds({
  required Size viewportSize,
  required Size imageSize,
  required double scale,
  double verticalPadding = 20.0,
  Rect? imgRectOverride,
}) {
  final canvasSize = Size(
    viewportSize.width,
    math.max(1.0, viewportSize.height - verticalPadding * 2),
  );
  final imgRect =
      imgRectOverride ??
      (imageSize.isEmpty
          ? Rect.zero
          : RenderService.imageRectInCanvas(
              imageSize: imageSize,
              canvasSize: canvasSize,
            ).shift(Offset(0, verticalPadding)));

  ({double minT, double maxT, bool canPan}) solveAxis(
    double contentStart,
    double contentEnd,
    double viewportExtent,
  ) {
    if (imgRect.isEmpty) {
      final contentExtent = viewportExtent * scale;
      if (contentExtent <= viewportExtent + 0.5) {
        final centered = (viewportExtent - contentExtent) / 2.0;
        return (minT: centered, maxT: centered, canPan: false);
      }
      return (minT: viewportExtent - contentExtent, maxT: 0.0, canPan: true);
    }

    final scaledStart = contentStart * scale;
    final scaledEnd = contentEnd * scale;
    final scaledSize = scaledEnd - scaledStart;
    if (scaledSize <= viewportExtent + 0.5) {
      final centered = (viewportExtent - (scaledStart + scaledEnd)) / 2.0;
      return (minT: centered, maxT: centered, canPan: false);
    }

    final margin = contentStart <= 24.0
        ? contentStart
        : math.min(contentStart, math.max(84.0, viewportExtent * 0.17));
    final maxT = math.min(0.0, margin - scaledStart);
    final minT = math.max(
      viewportExtent - viewportExtent * scale,
      (viewportExtent - margin) - scaledEnd,
    );
    if (minT >= maxT) {
      final centered = (viewportExtent - (scaledStart + scaledEnd)) / 2.0;
      return (minT: centered, maxT: centered, canPan: false);
    }
    return (minT: minT, maxT: maxT, canPan: true);
  }

  final x = solveAxis(imgRect.left, imgRect.right, viewportSize.width);
  final y = solveAxis(imgRect.top, imgRect.bottom, viewportSize.height);
  return (
    imgRect: imgRect,
    minTx: x.minT,
    maxTx: x.maxT,
    minTy: y.minT,
    maxTy: y.maxT,
    canPanX: x.canPan,
    canPanY: y.canPan,
  );
}

// Gene - Dec, 26, 2026: pass optional imgRectOverride when constraining framed canvas transforms
// Old implementation:
// Matrix4 constrainCanvasTransform({
//   required Matrix4 matrix,
//   required Size viewportSize,
//   required Size imageSize,
//   double verticalPadding = 20.0,
// }) {
//   if (viewportSize.isEmpty) return matrix;
//   final scale = matrix.getMaxScaleOnAxis();
//   final storage = matrix.storage;
//   final b = computePanoramicBounds(
//     viewportSize: viewportSize,
//     imageSize: imageSize,
//     scale: scale,
//     verticalPadding: verticalPadding,
//   );
Matrix4 constrainCanvasTransform({
  required Matrix4 matrix,
  required Size viewportSize,
  required Size imageSize,
  double verticalPadding = 20.0,
  Rect? imgRectOverride,
}) {
  if (viewportSize.isEmpty) return matrix;
  final scale = matrix.getMaxScaleOnAxis();
  final storage = matrix.storage;
  final b = computePanoramicBounds(
    viewportSize: viewportSize,
    imageSize: imageSize,
    scale: scale,
    verticalPadding: verticalPadding,
    imgRectOverride: imgRectOverride,
  );
  storage[12] = storage[12].clamp(b.minTx, b.maxTx);
  storage[13] = storage[13].clamp(b.minTy, b.maxTy);
  return matrix;
}

Matrix4? computeInitialPanoramicTransform({
  required Size viewportSize,
  required Size imageSize,
  double minZoom = 0.2,
  double maxZoom = 4.0,
  double verticalPadding = 20.0,
}) {
  if (viewportSize.isEmpty || imageSize.isEmpty) return null;
  if (viewportSize.width <= 0 ||
      viewportSize.height <= 0 ||
      imageSize.width <= 0 ||
      imageSize.height <= 0) {
    return null;
  }

  final canvasSize = Size(
    viewportSize.width,
    math.max(1.0, viewportSize.height - verticalPadding * 2),
  );
  final fitScale = math.min(
    canvasSize.width / imageSize.width,
    canvasSize.height / imageSize.height,
  );
  if (fitScale <= 0) return null;

  final imgRect = RenderService.imageRectInCanvas(
    imageSize: imageSize,
    canvasSize: canvasSize,
  ).shift(Offset(0, verticalPadding));
  if (imgRect.isEmpty) return null;

  final effectiveMax = computeEffectiveMaxZoom(
    viewportSize: viewportSize,
    imageSize: imageSize,
    baseMaxZoom: maxZoom,
    verticalPadding: verticalPadding,
  );
  final nativeCap = fitScale < 1.0 ? (1.0 / fitScale) : 1.0;
  final upperScale = math.min(nativeCap, effectiveMax);

  final aspectHOverW = imageSize.height / imageSize.width;
  if (aspectHOverW > 2.2) {
    final desired = (viewportSize.width * 0.92) / imgRect.width;
    final scale = math.min(desired, upperScale).clamp(minZoom, effectiveMax);
    if (scale <= 1.02) return null;
    final tx =
        (viewportSize.width - (imgRect.left + imgRect.right) * scale) / 2.0;
    final ty = math.min(0.0, verticalPadding - imgRect.top * scale);
    return Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(scale, scale, scale, 1.0);
  }

  final aspectWOverH = imageSize.width / imageSize.height;
  if (aspectWOverH > 3.0) {
    final desired = (viewportSize.height * 0.90) / imgRect.height;
    final scale = math.min(desired, upperScale).clamp(minZoom, effectiveMax);
    if (scale <= 1.02) return null;
    final tx = math.min(0.0, verticalPadding - imgRect.left * scale);
    final ty =
        (viewportSize.height - (imgRect.top + imgRect.bottom) * scale) / 2.0;
    return Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(scale, scale, scale, 1.0);
  }

  return null;
}

class EditorCanvas extends StatefulWidget {
  final String? imagePath;
  final List<Annotation> annotations;
  final CanvasTool activeTool;
  final ValueChanged<CanvasTool>? onToolSelected;
  // Gene - Nov, 23, 2026: Optional inbound selection ID and action callbacks so MainScreen & canvas action pill stay synchronized.
  final String? selectedAnnotationId;
  // Gene - Dec, 26, 2026: optional multi-select IDs, change callback, and spotlight/magnifier defaults
  final Set<String> selectedAnnotationIds;
  final ValueChanged<Set<String>>? onSelectedAnnotationIdsChanged;
  final double magnification;
  final double dimOpacity;
  final VoidCallback? onDeleteSelected;
  final VoidCallback? onBringToFront;
  final VoidCallback? onSendToBack;
  final Color activeColor;
  final double strokeWidth;
  final double fontSize;
  final bool isFilled;
  final int stepCounter;
  final ValueChanged<Annotation> onAnnotationAdded;
  final ValueChanged<List<Annotation>>? onAnnotationsUpdated;
  final ValueChanged<List<Annotation>>? onAnnotationsLiveUpdated;
  final ValueChanged<int> onStepCounterIncremented;
  final ValueChanged<Annotation?>? onSelectAnnotation;
  final ValueChanged<Rect>? onApplyCrop;
  final ValueChanged<Color>? onSampleColor;
  final ValueChanged<Offset>? onPerformCanvasFill;

  /// Fired when the OCR tool asks for text, with the region in **native image
  /// pixels** or null for the whole capture. The handler works in canvas
  /// space; this callback is the converted side of that boundary.
  final void Function(Rect? imageRegionPx)? onExtractText;

  /// Fired with the file path and native pixel size every time a bitmap
  /// finishes decoding. The parent stores annotations in image pixels, so it
  /// needs the same size this canvas projects through — reading it from here
  /// rather than from a persisted field is what stops the two disagreeing
  /// after any operation that rewrites the file.
  final void Function(String imagePath, Size imageSize)? onImageSizeResolved;

  /// Fired after this canvas has rewritten the capture file in place.
  ///
  /// The floating-selection paths (cut, move, delete) edit the bitmap from
  /// inside the canvas and leave the path and the pixel dimensions unchanged,
  /// so `onImageSizeResolved` early-returns and the parent has no other way to
  /// notice. Anything the parent keys off the bitmap — the OCR cache key above
  /// all — is stale until this fires.
  final VoidCallback? onImageBytesChanged;

  /// Awaited before the flood fill overwrites the source file so the caller can
  /// snapshot the original bitmap for undo.
  final Future<void> Function()? onBeforeCanvasFill;

  /// Fired when a gesture's write had to be dropped because the projection is
  /// degenerate — the bitmap has not decoded yet, or failed to decode at all.
  ///
  /// The canvas refuses such writes rather than storing raw canvas numbers as
  /// image pixels, and a stroke that silently does not persist is its own bug,
  /// so the parent surfaces this. Throttled inside the canvas: a single drag
  /// emits hundreds of live updates and must not become hundreds of toasts.
  final VoidCallback? onEditUnplaceable;
  // Gene - Dec, 8, 2026: optional toast callback for canvas region copy/cut feedback
  final ValueChanged<String>? onShowMessage;
  final GlobalKey repaintBoundaryKey;
  final double opacity;
  final Color? textBackgroundColor;
  final Color? fillColor;
  final double zoomScale;
  final ValueChanged<double>? onZoomScaleChanged;
  // Gene - Nov, 20, 2026: Report dynamic max zoom scale so HeaderBar and GallerySidebar unlock crisp 1:1 inspection on tall/wide captures.
  final ValueChanged<double>? onMaxZoomChanged;
  final int imageRevision;

  /// Bumped by every undo and redo.
  ///
  /// Undo rewrites the annotation list from a snapshot, but the selection
  /// chrome, the marquee and any floating cut live in this canvas and nothing
  /// else can reach them — so they stayed painted over the restored state, and
  /// the box the user had just been dragging sat there looking like the edit
  /// had not been undone at all.
  final int historyRevision;
  final double borderRadius;
  final ShapeKind shapeKind;
  final LineStyle lineStyle;
  final BlurType blurType;
  final double blurStrength;
  final bool hasShadow;
  final bool isDoubleArrow;
  final double fillTolerance;
  final bool isGlobalFill;

  // Gene - Dec, 26, 2026: optional live canvas framing props and callbacks
  final CanvasFraming? framing;
  final Color? sampledEdgeColor;
  final ValueChanged<Color>? onEdgeColorSampled;
  final ValueChanged<bool>? onBackdropImageMissingChanged;

  // Gene - Nov, 08, 2026: Added optional Quick Launchpad callbacks for empty-state onboarding cards.
  final VoidCallback? onQuickSnipArea;
  final VoidCallback? onQuickSnipFull;
  final VoidCallback? onQuickRecordArea;
  final VoidCallback? onQuickRecordFull;
  final VoidCallback? onQuickOpenFile;
  final VoidCallback? onQuickPasteClipboard;

  const EditorCanvas({
    super.key,
    required this.imagePath,
    required this.annotations,
    required this.activeTool,
    this.onToolSelected,
    this.selectedAnnotationId,
    // Gene - Dec, 26, 2026: wire multi-select, magnification, and dimOpacity params
    this.selectedAnnotationIds = const <String>{},
    this.onSelectedAnnotationIdsChanged,
    this.magnification = 2.0,
    this.dimOpacity = 0.60,
    this.onDeleteSelected,
    this.onBringToFront,
    this.onSendToBack,
    this.onSelectAnnotation,
    required this.activeColor,
    this.textBackgroundColor,
    this.fillColor,
    required this.strokeWidth,
    required this.fontSize,
    required this.isFilled,
    required this.stepCounter,
    required this.onAnnotationAdded,
    this.onAnnotationsUpdated,
    this.onAnnotationsLiveUpdated,
    required this.onStepCounterIncremented,
    this.onApplyCrop,
    this.onSampleColor,
    this.onPerformCanvasFill,
    this.onExtractText,
    this.onImageSizeResolved,
    this.onBeforeCanvasFill,
    this.onImageBytesChanged,
    this.onEditUnplaceable,
    // Gene - Dec, 8, 2026: optional toast callback for canvas region copy/cut feedback
    this.onShowMessage,
    required this.repaintBoundaryKey,
    this.opacity = 1.0,
    this.zoomScale = 1.0,
    this.onZoomScaleChanged,
    this.onMaxZoomChanged,
    this.imageRevision = 0,
    this.historyRevision = 0,
    this.borderRadius = 8.0,
    this.shapeKind = ShapeKind.rectangle,
    this.lineStyle = LineStyle.solid,
    this.blurType = BlurType.gaussian,
    this.blurStrength = 14.0,
    this.hasShadow = false,
    this.isDoubleArrow = false,
    this.fillTolerance = 15.0,
    this.isGlobalFill = false,
    this.framing,
    this.sampledEdgeColor,
    this.onEdgeColorSampled,
    this.onBackdropImageMissingChanged,
    this.onQuickSnipArea,
    this.onQuickSnipFull,
    this.onQuickRecordArea,
    this.onQuickRecordFull,
    this.onQuickOpenFile,
    this.onQuickPasteClipboard,
  });

  // Gene - Dec, 8, 2026: expose EditorCanvasState so MainScreen can trigger non-destructive marquee copy
  // Old implementation:
  // @override
  // State<EditorCanvas> createState() => _EditorCanvasState();
  @override
  State<EditorCanvas> createState() => EditorCanvasState();
}

enum _AnnHandle {
  none,
  body,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  rotate,
  curve,
  // Gene - Nov, 23, 2026: Added direct endpoint handles for linear tools and single scale handle for step markers.
  startPoint,
  endPoint,
  stepScale,
  // Gene - Dec, 26, 2026: add magnifier source target handle
  magnifierTarget,
}

enum _CropHandle {
  none,
  move,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  top,
  bottom,
  left,
  right,
}

const _freehandTools = {CanvasTool.pen, CanvasTool.highlight};

/// Tools whose mark is a *stroke* rather than an area.
///
/// Their size and their thickness are the same property, so resizing one has to
/// scale both — dragging a 2px line out to twice the length and leaving it 2px
/// thick is not what "make it bigger" means. They also scale uniformly, which
/// is what stops a vertical drag on a near-horizontal arrow from reading as a
/// rotation: the bounding box of such an arrow is only a pixel or two tall, so
/// per-axis scaling turned any vertical movement into a huge change of angle.
/// Stroke tools whose weight a resize must leave alone.
///
/// The pen keeps its thickness slider, and that stays the only way to change a
/// stroke's weight: dragging a squiggle bigger should make it bigger, not
/// heavier. Resizing one of these scales it uniformly and touches nothing else.
const _fixedWeightStrokeTools = {CanvasTool.pen};

/// Stroke tools whose weight rides along with their length.
///
/// An arrow's head is sized from its weight, so lengthening the shaft alone —
/// what the plain along/across split does — left the head behind and the
/// arrow lost its proportions. For these, a drag *along* the mark scales
/// length and weight by one factor, about the opposite corner, so a longer
/// arrow is the same arrow, bigger. A drag *across* it still thickens at the
/// pointer exactly as it does for a line: a pure diagonal-ratio scale was
/// tried first and a vertical pull on a wide flat arrow moved its diagonal by
/// about one percent, so the handle simply did not follow.
// Gene - Nov, 23, 2026: Linear tools (line, arrow, ruler) now use direct endpoint handles; only freehand strokes remain box-resized.
// Old:
// const _proportionalStrokeTools = {CanvasTool.arrow};
//
// const _strokeTools = {
//   CanvasTool.pen,
//   CanvasTool.line,
//   CanvasTool.arrow,
//   CanvasTool.highlight,
//   CanvasTool.ruler,
// };
const _strokeTools = {CanvasTool.pen, CanvasTool.highlight};

/// The stroke-width range the properties slider offers. Resizing a mark that
/// still has a slider stays inside it, so the slider can always take over
/// afterwards.
const double _minStrokeWidth = 1.0;
const double _maxStrokeWidth = 30.0;

/// The ceiling for marks in [dragSizedStrokeTools], whose thickness is set by
/// dragging alone. No slider has to be able to reach these values, so the only
/// job of this number is to stop a runaway drag — 30 was simply the slider's
/// limit, and it made a dragged line stop growing well before it looked thick
/// on a large capture.
const double _maxDragStrokeWidth = 240.0;

/// Tools whose annotation is created on tap-up, so a stray drag cannot spawn
/// duplicates. Their handlers still own the placement — the canvas only
/// declines to start a drag for them.
const _tapToPlaceTools = {
  CanvasTool.stepMarker,
  CanvasTool.text,
  CanvasTool.fill,
  CanvasTool.colorPicker,
};

/// Tools whose tap acts on whatever sits under the cursor. They must run
/// before the generic "clicking an annotation selects it" fallback, otherwise
/// the eyedropper and the fill bucket would only ever select — and clicking to
/// read the whole image would merely select the annotation that happens to sit
/// where the user clicked.
const _tapActsUnderCursorTools = {
  CanvasTool.fill,
  CanvasTool.colorPicker,
  CanvasTool.ocr,
};

// Gene - Dec, 8, 2026: made EditorCanvasState public for parent marquee-copy access
// Old: class _EditorCanvasState extends State<EditorCanvas> implements ToolDelegate {
class EditorCanvasState extends State<EditorCanvas> implements ToolDelegate {
  final Uuid _uuid = const Uuid();
  final FocusNode _focusNode = FocusNode(debugLabel: 'EditorCanvas');
  bool _fileExists = false;
  late TransformationController _transformationController;
  // Gene - Nov, 20, 2026: Track which capture path has already received panoramic initial zoom so user pan/zoom is never overwritten.
  String? _autoZoomAppliedForPath;

  /// Marks the zoom viewport so pointer positions can be resolved against it.
  final GlobalKey _viewportKey = GlobalKey();

  /// Decoded pixels for every `CanvasTool.imagePatch` annotation on the canvas,
  /// keyed by annotation id. Rebuilt by [_syncPatchImages] whenever the set of
  /// patches changes, and swapped in wholesale so the painter can tell "some
  /// bitmap is new" by reference alone.
  Map<String, ui.Image> _patchImages = const {};
  // Gene - Nov, 27, 2026: Generation counter to guard _syncPatchImages against async decode races.
  int _patchSyncGeneration = 0;

  /// True while a space-held drag is moving the viewport rather than drawing.
  bool _isPanningView = false;

  static const double _minZoom = 0.2;
  static const double _maxZoom = 4.0;

  /// Decoded source pixels, used to render blur/pixelate regions on screen with
  /// exactly the same code path the exporter uses.
  ui.Image? _baseImage;
  img.Image? _cachedSourceImage;
  int _baseImageToken = 0;
  // Gene - Nov, 20, 2026: Track active lazy-decode token instead of a boolean so capture switches never stall behind an older decode isolate.
  // Old implementation:
  // bool _isDecodingSourceImage = false;
  int? _decodingSourceToken;

  // Gene - Dec, 26, 2026: cached custom backdrop ui.Image, load guard, and auto-sampled edge color
  ui.Image? _backdropUiImage;
  String? _backdropUiImagePath;
  int _backdropLoadGeneration = 0;
  bool _backdropImageMissing = false;
  Color? _localSampledEdgeColor;

  /// When the parent was last told a write could not be placed. See
  /// [_reportUnplaceableEdit].
  DateTime? _lastUnplaceableReport;

  /// Set just before notifying the parent about a bitmap this canvas rewrote
  /// itself (flood fill, floating-selection cut/move/delete). The parent
  /// answers with an `imageRevision` bump, and `didUpdateWidget` consumes this
  /// flag to skip re-decoding a bitmap that was already reloaded here.
  bool _suppressNextRevisionReload = false;

  /// Commits an in-flight cut before the process goes away — see
  /// [_commitFloatingSelectionBeforeExit].
  late final AppLifecycleListener _exitListener;

  // Selection / transform state
  String? _selectedAnnotationId;
  // Gene - Dec, 26, 2026: track multi-select IDs, Shift+Drag marquee, group drag origins, and live snap guides
  Set<String> _selectedAnnotationIds = <String>{};
  Rect? _multiSelectMarquee;
  List<SnapGuideLine> _activeSnapGuides = const [];
  Map<String, Annotation> _groupDragOrigins = const {};
  Rect? _groupDragOriginUnionBounds;
  bool _isDraggingAnnotation = false;
  bool _isResizingAnnotation = false;
  bool _isRotatingAnnotation = false;
  _AnnHandle _currentAnnHandle = _AnnHandle.none;

  // Marquee Selection & Cut-and-Move Floating State
  Rect? _selectionMarquee;

  /// The in-flight OCR region, in canvas coordinates, drawn while the drag is
  /// live so the user can see what will be read. Purely a preview — the
  /// authoritative rect is the handler's, and it is converted to image pixels
  /// in [onExtractText].
  Rect? _ocrRegion;
  Rect? _floatingSelectionOriginRect;
  Rect? _floatingSelectionRect;
  img.Image? _cutSelectionImage;
  ui.Image? _floatingSelectionUiImage;
  bool _hasExtractedSelection = false;
  bool _isDraggingSelection = false;
  _CropHandle _currentSelectionHandle = _CropHandle.none;
  Rect? _selectionGestureOriginRect;

  /// Geometry captured when a transform gesture begins so every frame is
  /// computed from the original shape instead of accumulating rounding drift.
  Annotation? _gestureOrigin;
  Offset _gestureStartPos = Offset.zero;

  // Crop state
  Rect? _activeCropRect;

  /// True while [_activeCropRect] is still the untouched default the crop tool
  /// installs (the whole image), rather than a box the user has drawn.
  ///
  /// The default covers the entire image, so *every* press that lands on the
  /// picture also lands inside the crop box — and the crop box's hit test
  /// reads an interior press as "move me". The first drag after picking the
  /// crop tool therefore slid the whole-image box off to one side instead of
  /// drawing a region, and applying it kept only the part still over the
  /// picture: the "it crops about half the image" bug. While pristine, an
  /// interior drag starts a fresh box instead; once the user owns the box,
  /// dragging its body moves it as before. Edge and corner handles are hit
  /// tested first either way, so the drag-outward canvas expansion still
  /// works straight from the default.
  bool _cropRectIsPristine = false;
  bool _isDraggingCrop = false;
  _CropHandle _currentCropHandle = _CropHandle.none;
  Rect? _cropOrigin;

  // Inline text editing state
  String? _editingAnnotationId;
  Offset? _inlineTextPos;
  final TextEditingController _inlineTextController = TextEditingController();
  final FocusNode _inlineTextFocusNode = FocusNode(
    debugLabel: 'InlineTextEditor',
  );

  // Eyedropper Magnifier state
  Offset? _hoverPos;
  Color? _hoverColor;
  ({int x, int y})? _hoverPixelPos;

  // Drawing state
  Annotation? _currentAnnotation;
  Offset? _drawStart;

  MouseCursor _cursor = SystemMouseCursors.basic;

  /// Trackpad pan/zoom gesture state. `PointerPanZoomUpdateEvent` reports
  /// cumulative values, so each frame's increment is the difference from the
  /// last one.
  double _trackpadPanZoomScale = 1.0;
  Offset? _trackpadPanZoomOrigin;
  Offset _trackpadPanLast = Offset.zero;
  // Gene - Nov, 20, 2026: Track middle-mouse panning and last reported dynamic maxZoom.
  bool _isMiddleMousePanning = false;
  double _reportedMaxZoom = _maxZoom;

  // Manual double-click detection (see _consumeDoubleTap).
  DateTime _lastTapAt = DateTime.fromMillisecondsSinceEpoch(0);
  Offset _lastTapPos = Offset.zero;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    _checkFileExists();
    _loadBaseImage();
    // Gene - Dec, 26, 2026: load custom framing backdrop image if configured on mount
    _syncBackdropImage();
    _syncPatchImages();
    // Gene - Dec, 26, 2026: seed initial multi-select state from widget props
    if (widget.selectedAnnotationIds.isNotEmpty) {
      final valid = _filterSelectableIds(widget.selectedAnnotationIds);
      _selectedAnnotationIds = valid;
      _selectedAnnotationId =
          widget.selectedAnnotationId != null &&
              valid.contains(widget.selectedAnnotationId)
          ? widget.selectedAnnotationId
          : (valid.isNotEmpty ? valid.last : null);
    } else if (widget.selectedAnnotationId != null) {
      final valid = _filterSelectableIds({widget.selectedAnnotationId!});
      _selectedAnnotationIds = valid;
      _selectedAnnotationId = valid.isNotEmpty ? valid.first : null;
    }
    _transformationController = TransformationController();
    if (widget.zoomScale != 1.0) {
      // Post-frame: the viewport has no size until it has been laid out, and
      // the focal point is measured against it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _zoomToCentre(widget.zoomScale);
      });
    }
    _ensureCropRectInitialized();
    _exitListener = AppLifecycleListener(
      onExitRequested: _commitFloatingSelectionBeforeExit,
    );
  }

  /// A floating cut lives only in memory while its hole is already in the
  /// capture file, so quitting in that state loses the pixels for good. A tool
  /// change and a capture switch both commit it; app exit is the third way
  /// out of that state and has to as well. Runs for Cmd+Q, the Quit menu item
  /// and the window's close button alike, because all three go through the
  /// platform's exit request.
  Future<ui.AppExitResponse> _commitFloatingSelectionBeforeExit() async {
    if (_hasExtractedSelection) {
      await _commitFloatingSelection();
    }
    return ui.AppExitResponse.exit;
  }

  @override
  void dispose() {
    _exitListener.dispose();
    for (final image in _patchImages.values) {
      image.dispose();
    }
    _patchImages = const {};
    _baseImage?.dispose();
    _baseImage = null;
    // Gene - Dec, 26, 2026: dispose cached backdrop ui.Image on teardown
    _backdropUiImage?.dispose();
    _backdropUiImage = null;
    _backdropUiImagePath = null;
    _cachedSourceImage = null;
    _floatingSelectionUiImage?.dispose();
    _floatingSelectionUiImage = null;
    _focusNode.dispose();
    _inlineTextFocusNode.dispose();
    _inlineTextController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant EditorCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);

    // A different capture invalidates everything this canvas holds about the
    // one that just went away. Run before the reload below, which is what
    // replaces `_cachedSourceImage` and `_baseImage` with the new bitmap.
    if (oldWidget.imagePath != widget.imagePath) {
      _discardStateForPreviousCapture(oldWidget.imagePath);
    }

    if (oldWidget.imagePath != widget.imagePath ||
        oldWidget.imageRevision != widget.imageRevision) {
      _checkFileExists();
      // A revision bump the canvas itself caused (flood fill, cut/move/delete)
      // has already reloaded the bitmap before notifying the parent — decoding
      // it a second time here would only burn CPU on the exact same bytes.
      final isSelfEdit =
          _suppressNextRevisionReload &&
          oldWidget.imagePath == widget.imagePath;
      _suppressNextRevisionReload = false;
      if (!isSelfEdit) _loadBaseImage();
    }

    // Guarded on the live scale, not on a gesture flag: this same callback is
    // what `_notifyZoom` triggers, so comparing against the controller is what
    // stops a pointer zoom from being re-applied centred on the way back.
    if (oldWidget.zoomScale != widget.zoomScale &&
        (_transformationController.value.getMaxScaleOnAxis() - widget.zoomScale)
                .abs() >
            0.001) {
      _zoomToCentre(widget.zoomScale);
    }

    if (!identical(oldWidget.annotations, widget.annotations)) {
      _syncPatchImages();
    }

    // A different list from the parent is authoritative: the only override
    // that should outlive a build is one belonging to a gesture still running.
    // Gene - Dec, 26, 2026: also guard live annotations while dragging magnifier target
    // Old:
    // if (!identical(oldWidget.annotations, widget.annotations) &&
    //     !_isDraggingAnnotation &&
    //     !_isResizingAnnotation &&
    //     !_isRotatingAnnotation &&
    //     _currentAnnHandle != _AnnHandle.curve) {
    //   _liveAnnotations = null;
    // }
    if (!identical(oldWidget.annotations, widget.annotations) &&
        !_isDraggingAnnotation &&
        !_isResizingAnnotation &&
        !_isRotatingAnnotation &&
        _currentAnnHandle != _AnnHandle.curve &&
        _currentAnnHandle != _AnnHandle.magnifierTarget) {
      _liveAnnotations = null;
    }

    // Gene - Nov, 27, 2026: Preserve parent-assigned selection when switching to Select alongside a newly inserted annotation (e.g. imagePatch).
    // Gene - Dec, 26, 2026: sync multi-select IDs alongside selectedAnnotationId and drop hidden/locked items
    // Old:
    // final parentAssignedNewSelection =
    //     oldWidget.selectedAnnotationId != widget.selectedAnnotationId &&
    //     widget.selectedAnnotationId != null;
    //
    // // Gene - Nov, 23, 2026: Sync parent-driven selection changes (e.g., StylePicker Deselect or Duplicate) to canvas selection chrome.
    // if (oldWidget.selectedAnnotationId != widget.selectedAnnotationId) {
    //   _selectedAnnotationId = widget.selectedAnnotationId;
    //   if (_selectedAnnotationId == null) {
    //     _isDraggingAnnotation = false;
    //     _isResizingAnnotation = false;
    //     _isRotatingAnnotation = false;
    //     _currentAnnHandle = _AnnHandle.none;
    //     _gestureOrigin = null;
    //   } else if (_floatingSelectionRect != null && !_hasExtractedSelection) {
    //     _floatingSelectionRect = null;
    //     _floatingSelectionOriginRect = null;
    //     _selectionMarquee = null;
    //   }
    // }
    final idsChanged = !setEquals(
      oldWidget.selectedAnnotationIds,
      widget.selectedAnnotationIds,
    );
    final idChanged =
        oldWidget.selectedAnnotationId != widget.selectedAnnotationId;
    final parentAssignedNewSelection =
        (idChanged && widget.selectedAnnotationId != null) ||
        (idsChanged && widget.selectedAnnotationIds.isNotEmpty);

    if (idsChanged) {
      final valid = _filterSelectableIds(widget.selectedAnnotationIds);
      _selectedAnnotationIds = valid;
      _selectedAnnotationId =
          widget.selectedAnnotationId != null &&
              valid.contains(widget.selectedAnnotationId)
          ? widget.selectedAnnotationId
          : (valid.isNotEmpty ? valid.last : null);
      if (_selectedAnnotationId == null) {
        _isDraggingAnnotation = false;
        _isResizingAnnotation = false;
        _isRotatingAnnotation = false;
        _currentAnnHandle = _AnnHandle.none;
        _gestureOrigin = null;
      } else if (_floatingSelectionRect != null && !_hasExtractedSelection) {
        _floatingSelectionRect = null;
        _floatingSelectionOriginRect = null;
        _selectionMarquee = null;
      }
    } else if (idChanged) {
      if (widget.selectedAnnotationId == null) {
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _isDraggingAnnotation = false;
        _isResizingAnnotation = false;
        _isRotatingAnnotation = false;
        _currentAnnHandle = _AnnHandle.none;
        _gestureOrigin = null;
      } else {
        // Gene - Dec, 26, 2026: keep multi-select intact when a single-select-only parent echoes back the primary ID
        // Old:
        // final valid = _filterSelectableIds({widget.selectedAnnotationId!});
        // _selectedAnnotationIds = valid;
        // _selectedAnnotationId = valid.isNotEmpty ? valid.first : null;
        final keepExistingGroup =
            widget.onSelectedAnnotationIdsChanged == null &&
            widget.selectedAnnotationIds.isEmpty &&
            widget.selectedAnnotationId == _selectedAnnotationId &&
            _selectedAnnotationIds.contains(_selectedAnnotationId);
        if (!keepExistingGroup) {
          final valid = _filterSelectableIds({widget.selectedAnnotationId!});
          _selectedAnnotationIds = valid;
          _selectedAnnotationId = valid.isNotEmpty ? valid.first : null;
        }
        if (_floatingSelectionRect != null && !_hasExtractedSelection) {
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
          _selectionMarquee = null;
        }
      }
    } else if (!identical(oldWidget.annotations, widget.annotations) &&
        !_isDraggingAnnotation &&
        !_isResizingAnnotation &&
        !_isRotatingAnnotation &&
        _currentAnnHandle == _AnnHandle.none &&
        _selectedAnnotationIds.isNotEmpty) {
      final pruned = _filterSelectableIds(_selectedAnnotationIds);
      if (!setEquals(pruned, _selectedAnnotationIds)) {
        _selectedAnnotationIds = pruned;
        _selectedAnnotationId =
            _selectedAnnotationId != null &&
                pruned.contains(_selectedAnnotationId)
            ? _selectedAnnotationId
            : (pruned.isNotEmpty ? pruned.last : null);
        final nextIds = Set<String>.unmodifiable(pruned);
        final nextPrimary = _selectedAnnotation;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          widget.onSelectedAnnotationIdsChanged?.call(nextIds);
          _notifySelectAnnotation(nextPrimary);
        });
      }
    }

    if (oldWidget.historyRevision != widget.historyRevision) {
      _clearTransientMarks();
    }

    if (oldWidget.activeTool != widget.activeTool) {
      if (oldWidget.activeTool == CanvasTool.select && _hasExtractedSelection) {
        _commitFloatingSelection();
      } else {
        _floatingSelectionUiImage?.dispose();
        _floatingSelectionUiImage = null;
        _cutSelectionImage = null;
        _floatingSelectionRect = null;
        _floatingSelectionOriginRect = null;
        _hasExtractedSelection = false;
        _selectionMarquee = null;
      }

      _ocrRegion = null;

      // Drag flags owned by the canvas rather than by a handler. The
      // annotation-drag flags self-heal at the next `_onPanStart`; these do
      // not, and `_onPanEnd` may never reach the branch that clears them
      // because single-letter tool shortcuts fire mid-drag on this same
      // FocusNode. Left set, `_isDraggingSelection` makes the *next* drag
      // rebuild `_floatingSelectionRect` from a stale origin and conjure a
      // phantom selection box. Cleared here rather than in any one tool's
      // branch so every present and future tool is covered.
      _isDraggingCrop = false;
      _currentCropHandle = _CropHandle.none;
      _cropOrigin = null;
      _isDraggingSelection = false;
      _currentSelectionHandle = _CropHandle.none;
      _selectionGestureOriginRect = null;

      // Gene - Nov, 27, 2026: Keep newly assigned parent selection intact when tool switches to Select for an inserted image/item.
      // Old implementation:
      // _selectedAnnotationId = null;
      // if (widget.activeTool != CanvasTool.crop) {
      //   _activeCropRect = null;
      //   _cropRectIsPristine = false;
      // }
      // final callback = widget.onSelectAnnotation;
      // if (callback != null) {
      //   WidgetsBinding.instance.addPostFrameCallback((_) {
      //     if (mounted) callback(null);
      //   });
      // }
      // Gene - Dec, 26, 2026: also clear multi-select, marquee, and snap guides on tool change
      _multiSelectMarquee = null;
      _activeSnapGuides = const [];
      _groupDragOrigins = const {};
      _groupDragOriginUnionBounds = null;
      if (!parentAssignedNewSelection) {
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
      }
      if (widget.activeTool != CanvasTool.crop) {
        _activeCropRect = null;
        _cropRectIsPristine = false;
      }
      if (!parentAssignedNewSelection) {
        final callback = widget.onSelectAnnotation;
        final idsCallback = widget.onSelectedAnnotationIdsChanged;
        if (callback != null || idsCallback != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            callback?.call(null);
            idsCallback?.call(const <String>{});
          });
        }
      }
      if (widget.activeTool == CanvasTool.crop) {
        _ensureCropRectInitialized();
      }
      // Gene - Nov, 20, 2026: Pre-decode img.Image lazily only when switching to a pixel-sampling tool.
      if (_toolNeedsPixelBuffer(widget.activeTool)) {
        unawaited(_ensureSourceImageDecoded());
      }
    }

    // Gene - Dec, 26, 2026: sync custom backdrop image and re-anchor crop rect when framing changes
    if (oldWidget.framing != widget.framing) {
      if (oldWidget.framing?.enabled != widget.framing?.enabled ||
          oldWidget.framing?.backdropKind != widget.framing?.backdropKind ||
          oldWidget.framing?.backgroundImagePath !=
              widget.framing?.backgroundImagePath) {
        _syncBackdropImage();
      }
      if (_activeCropRect != null) {
        if (_cropRectIsPristine) {
          _activeCropRect = null;
          _cropRectIsPristine = false;
          _ensureCropRectInitialized();
        } else if (_baseImage != null && !_canvasSize.isEmpty) {
          final oldFraming =
              (oldWidget.framing != null && oldWidget.framing!.enabled)
              ? oldWidget.framing
              : null;
          final oldImageRect = oldFraming == null
              ? RenderService.imageRectInCanvas(
                  imageSize: _imageSize,
                  canvasSize: _canvasSize,
                )
              : FramingLayout.compute(
                  imageSize: _imageSize,
                  framing: oldFraming,
                ).fitInViewport(_canvasSize).imageRect;
          final oldProj = CanvasProjection.fromImageRect(
            imageSize: _imageSize,
            canvasSize: _canvasSize,
            imageRect: oldImageRect,
          );
          final newProj = _projectionFor(_canvasSize);
          if (oldProj.isValid && newProj.isValid) {
            _activeCropRect = newProj.toCanvasRect(
              oldProj.toImageRect(_activeCropRect!),
            );
          }
        }
      }
      // Gene - Dec, 26, 2026: update reported max zoom when framing changes
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reportEffectiveMaxZoomIfChanged();
      });
    }
  }

  /// Drops every piece of canvas state that describes the capture the editor
  /// has just switched away from.
  ///
  /// All of it is keyed to one bitmap, and none of it used to be cleared: only
  /// a *tool* change reset any of it, so switching captures with the same tool
  /// still selected carried the previous capture's state onto the new one.
  /// Three of those leaks were destructive rather than cosmetic:
  ///
  /// * A floating cut is already erased from the previous capture's file and
  ///   lives only in `_cutSelectionImage`. Left in place, the next tool change
  ///   pasted those pixels into the **newly selected** capture's file and the
  ///   original capture kept the hole. Committed here against
  ///   [previousPath] instead, which is what switching away should mean.
  /// * An open inline text editor committed its text onto the new capture's
  ///   annotation list — the parent had already swapped it.
  /// * The crop box stayed at the old image's rectangle, so applying it cropped
  ///   the new capture through the previous one's geometry (and, at a different
  ///   aspect ratio, through its letterbox).
  void _discardStateForPreviousCapture(String? previousPath) {
    _autoZoomAppliedForPath = null;
    // Gene - Nov, 20, 2026: Reset viewport transform and reported maxZoom cleanly when switching captures so stale zoom/pan never carries over.
    _transformationController.value = Matrix4.identity();
    _reportedMaxZoom = _maxZoom;
    _isMiddleMousePanning = false;
    _liveAnnotations = null;
    if (_hasExtractedSelection) {
      // Fire-and-forget, like the tool-change path: the paste is a file write
      // and this runs inside `didUpdateWidget`. `_imageRect` is still the old
      // capture's here, because the reload that replaces `_baseImage` has not
      // run yet — capture it now rather than letting the async body read a
      // rect that by then describes the new bitmap.
      _commitFloatingSelection(
        toPath: previousPath,
        throughImageRect: _imageRect,
      );
    } else {
      _floatingSelectionUiImage?.dispose();
      _floatingSelectionUiImage = null;
      _cutSelectionImage = null;
      _floatingSelectionRect = null;
      _floatingSelectionOriginRect = null;
      _hasExtractedSelection = false;
    }
    _selectionMarquee = null;
    _ocrRegion = null;

    // The typed text belongs to a capture that is no longer on screen and
    // cannot be committed to it any more, so it is dropped rather than landing
    // on the wrong one.
    _inlineTextPos = null;
    _editingAnnotationId = null;
    _inlineTextController.clear();

    _activeCropRect = null;
    _cropRectIsPristine = false;
    _isDraggingCrop = false;
    _currentCropHandle = _CropHandle.none;
    _cropOrigin = null;

    _isDraggingSelection = false;
    _currentSelectionHandle = _CropHandle.none;
    _selectionGestureOriginRect = null;

    _isDraggingAnnotation = false;
    _isResizingAnnotation = false;
    _isRotatingAnnotation = false;
    _currentAnnHandle = _AnnHandle.none;
    _gestureOrigin = null;
    _currentAnnotation = null;
    _drawStart = null;

    // The loupe is showing a pixel colour read out of the old bitmap.
    _hoverPos = null;
    _hoverColor = null;
    _hoverPixelPos = null;

    // Gene - Dec, 26, 2026: clear multi-select, marquee, and snap guides on capture switch
    _multiSelectMarquee = null;
    _activeSnapGuides = const [];
    _groupDragOrigins = const {};
    _groupDragOriginUnionBounds = null;
    final hadSelection =
        _selectedAnnotationId != null || _selectedAnnotationIds.isNotEmpty;
    _selectedAnnotationId = null;
    _selectedAnnotationIds = <String>{};
    if (hadSelection &&
        (widget.onSelectAnnotation != null ||
            widget.onSelectedAnnotationIdsChanged != null)) {
      // The parent's `_selectedAnnotationId` still points at an annotation
      // belonging to the previous capture; post-frame because this runs during
      // the parent's own build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onSelectAnnotation?.call(null);
        widget.onSelectedAnnotationIdsChanged?.call(const <String>{});
      });
    }

    // Deliberately no `_ensureCropRectInitialized()` here: `_baseImage` still
    // holds the *previous* capture's bitmap at this point (the reload below is
    // async), so seeding a default now would hand the new capture the old
    // image's rectangle — the very carry-over this method exists to stop.
    // `_loadBaseImage` seeds it once the new decode lands.
  }

  /// Drops everything this canvas draws that is not in the annotation list.
  ///
  /// Used after an undo or redo: the restored list is authoritative, and any
  /// selection, marquee or in-flight cut describes the state that was just
  /// thrown away. A floating cut is *discarded* rather than committed — undo
  /// has already put those pixels back into the bitmap, so pasting the copy
  /// held in memory would stamp them in a second time.
  void _clearTransientMarks() {
    _liveAnnotations = null;
    _floatingSelectionUiImage?.dispose();
    _floatingSelectionUiImage = null;
    _cutSelectionImage = null;
    _floatingSelectionRect = null;
    _floatingSelectionOriginRect = null;
    _hasExtractedSelection = false;
    _selectionMarquee = null;
    _ocrRegion = null;

    _currentAnnotation = null;
    _drawStart = null;
    _gestureOrigin = null;
    _currentAnnHandle = _AnnHandle.none;
    _isDraggingAnnotation = false;
    _isResizingAnnotation = false;
    _isRotatingAnnotation = false;
    _isDraggingSelection = false;
    _currentSelectionHandle = _CropHandle.none;
    _selectionGestureOriginRect = null;
    _isPanningView = false;

    // Gene - Dec, 26, 2026: clear multi-select, marquee, and snap guides on undo/redo
    _multiSelectMarquee = null;
    _activeSnapGuides = const [];
    _groupDragOrigins = const {};
    _groupDragOriginUnionBounds = null;
    final hadSelection =
        _selectedAnnotationId != null || _selectedAnnotationIds.isNotEmpty;
    _selectedAnnotationId = null;
    _selectedAnnotationIds = <String>{};
    if (hadSelection &&
        (widget.onSelectAnnotation != null ||
            widget.onSelectedAnnotationIdsChanged != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onSelectAnnotation?.call(null);
        widget.onSelectedAnnotationIdsChanged?.call(const <String>{});
      });
    }
  }

  // Gene - Dec, 26, 2026: active framing helper, effective edge color, and backdrop ui.Image loader
  CanvasFraming? get _activeFraming =>
      (widget.framing != null && widget.framing!.enabled)
      ? widget.framing
      : null;

  Color? get _effectiveEdgeColor =>
      widget.sampledEdgeColor ?? _localSampledEdgeColor;

  void _notifyBackdropImageMissing(bool missing, {bool postFrame = false}) {
    if (_backdropImageMissing == missing) return;
    _backdropImageMissing = missing;
    final cb = widget.onBackdropImageMissingChanged;
    if (cb == null) return;
    if (postFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _backdropImageMissing == missing) {
          cb(missing);
        }
      });
    } else {
      cb(missing);
    }
  }

  Future<void> _syncBackdropImage() async {
    final framing = _activeFraming;
    final path = framing?.backgroundImagePath;
    if (framing == null ||
        framing.backdropKind != FramingBackdropKind.image ||
        path == null ||
        path.isEmpty) {
      _backdropLoadGeneration++;
      _backdropUiImage?.dispose();
      _backdropUiImage = null;
      _backdropUiImagePath = null;
      _notifyBackdropImageMissing(false, postFrame: true);
      return;
    }

    if (_backdropUiImagePath == path && _backdropUiImage != null) {
      _notifyBackdropImageMissing(false, postFrame: true);
      return;
    }

    final gen = ++_backdropLoadGeneration;
    _backdropUiImagePath = path;
    final image = await RenderService.decodeImageFile(path);
    if (!mounted || gen != _backdropLoadGeneration) {
      image?.dispose();
      return;
    }

    if (image == null) {
      final hadImage = _backdropUiImage != null;
      _backdropUiImage?.dispose();
      _backdropUiImage = null;
      if (hadImage && mounted) {
        setState(() {});
      }
      _notifyBackdropImageMissing(true);
      return;
    }

    setState(() {
      _backdropUiImage?.dispose();
      _backdropUiImage = image;
    });
    _notifyBackdropImageMissing(false);
  }

  // Gene - Oct, 04, 2026: Decoupled native ui.Image decode from pure-Dart img.decodeImage.
  // Decodes native ui.Image immediately via Flutter engine (~20-30ms) so the screenshot
  // renders on screen without delay. img.Image is pre-warmed asynchronously in the background
  // so color picker, flood fill, and cut tools remain instant without blocking visual render.
  Future<void> _loadBaseImage() async {
    final path = widget.imagePath;
    final token = ++_baseImageToken;

    if (path == null) {
      _baseImage?.dispose();
      if (mounted) {
        setState(() {
          _baseImage = null;
          _cachedSourceImage = null;
          // Gene - Dec, 26, 2026: clear sampled edge color when no capture is loaded
          _localSampledEdgeColor = null;
        });
      }
      return;
    }

    try {
      final bytes = await File(path).readAsBytes();
      final image = await RenderService.decodeImageBytes(bytes);
      // A newer load (or disposal) won the race — drop this frame's native memory.
      if (!mounted || token != _baseImageToken) {
        image?.dispose();
        return;
      }
      setState(() {
        _baseImage?.dispose();
        _baseImage = image;
        _cachedSourceImage = null;
        // Gene - Dec, 26, 2026: reset edge color until sampling completes for the new bitmap
        _localSampledEdgeColor = null;
      });
      // The crop tool's default box needs the decoded size; if the user picked
      // crop before this landed, `_ensureCropRectInitialized` bailed out and
      // this is the only other moment it can succeed.
      _ensureCropRectInitialized();
      if (image != null) {
        final resolvedSize = Size(
          image.width.toDouble(),
          image.height.toDouble(),
        );
        // After the setState, never during it: the listener drives the
        // parent's own setState.
        widget.onImageSizeResolved?.call(path, resolvedSize);

        // Gene - Dec, 26, 2026: sample border color asynchronously for inset framing fill
        unawaited(
          FramingEdgeSampler.sampleFromUiImage(image)
              .then((color) {
                if (!mounted ||
                    token != _baseImageToken ||
                    _baseImage != image ||
                    color == null) {
                  return;
                }
                setState(() {
                  _localSampledEdgeColor = color;
                });
                widget.onEdgeColorSampled?.call(color);
              })
              .catchError((Object _) {}),
        );

        // Gene - Nov, 20, 2026: Unlock dynamic maxZoom and auto fit-to-width top-aligned (or fit-to-height left-aligned) initial view for tall/wide captures.
        if (_autoZoomAppliedForPath != path) {
          _autoZoomAppliedForPath = path;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || widget.imagePath != path) return;
            _reportEffectiveMaxZoomIfChanged();
            final viewport = _viewportSize;
            if (viewport.isEmpty) return;
            if ((_transformationController.value.getMaxScaleOnAxis() - 1.0)
                    .abs() >
                0.01) {
              return;
            }
            final initialTransform = computeInitialPanoramicTransform(
              viewportSize: viewport,
              imageSize: resolvedSize,
              minZoom: _minZoom,
              maxZoom: _effectiveMaxZoom,
            );
            if (initialTransform != null) {
              _setTransform(initialTransform);
              _notifyZoom();
            }
          });
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _reportEffectiveMaxZoomIfChanged();
          });
        }
      }
      // Gene - Nov, 20, 2026: Replaced eager compute(img.decodeImage) on every capture switch with lazy on-demand _ensureSourceImageDecoded().
      // Old implementation:
      // unawaited(
      //   compute(img.decodeImage, bytes)
      //       .then((decodedImg) {
      //         if (mounted && token == _baseImageToken) {
      //           _cachedSourceImage = decodedImg;
      //         }
      //       })
      //       .catchError((Object e) {
      //         debugPrint('Background img.decodeImage note: $e');
      //       }),
      // );
      if (_toolNeedsPixelBuffer(widget.activeTool)) {
        unawaited(_ensureSourceImageDecoded(preloadedBytes: bytes));
      }
    } catch (e) {
      // A failed load keeps the previous bitmap on screen; without at least a
      // log line that failure is completely invisible.
      debugPrint('SnipSnap base image load failed for $path: $e');
    }
  }

  // Gene - Nov, 20, 2026: Lazy on-demand pixel-buffer decode helper; avoids ~60MB RAM & ~500ms CPU per capture load when only viewing/drawing vectors.
  bool _toolNeedsPixelBuffer(CanvasTool tool) =>
      tool == CanvasTool.colorPicker ||
      tool == CanvasTool.fill ||
      tool == CanvasTool.select;

  // Gene - Nov, 20, 2026: Token-guarded lazy on-demand pixel-buffer decode so switching captures never blocks on stale isolates.
  // Old implementation:
  // Future<void> _ensureSourceImageDecoded({Uint8List? preloadedBytes}) async {
  //   if (_cachedSourceImage != null || _isDecodingSourceImage) return;
  //   final path = widget.imagePath;
  //   if (path == null) return;
  //   final token = _baseImageToken;
  //   _isDecodingSourceImage = true;
  //   try {
  //     ...
  //   } finally {
  //     _isDecodingSourceImage = false;
  //   }
  // }
  Future<void> _ensureSourceImageDecoded({Uint8List? preloadedBytes}) async {
    final token = _baseImageToken;
    if (_cachedSourceImage != null || _decodingSourceToken == token) return;
    final path = widget.imagePath;
    if (path == null) return;
    _decodingSourceToken = token;
    try {
      final bytes = preloadedBytes ?? await File(path).readAsBytes();
      if (!mounted || token != _baseImageToken) return;
      final decodedImg = await compute(img.decodeImage, bytes);
      if (mounted && token == _baseImageToken && decodedImg != null) {
        _cachedSourceImage = decodedImg;
        if (widget.activeTool == CanvasTool.colorPicker) {
          setState(() {});
        }
      }
    } catch (e) {
      debugPrint('Lazy img.decodeImage note: $e');
    } finally {
      if (_decodingSourceToken == token) {
        _decodingSourceToken = null;
      }
    }
  }

  // Gene - Oct, 04, 2026: Preserved previous blocking implementation below for reference.
  // Future<void> _loadBaseImage() async {
  //   final path = widget.imagePath;
  //   final token = ++_baseImageToken;
  //
  //   if (path == null) {
  //     _baseImage?.dispose();
  //     if (mounted) {
  //       setState(() {
  //         _baseImage = null;
  //         _cachedSourceImage = null;
  //       });
  //     }
  //     return;
  //   }
  //
  //   try {
  //     final bytes = await File(path).readAsBytes();
  //     // Decoded off the UI isolate: a pure-Dart PNG decode of a Retina-sized
  //     // capture takes long enough to visibly freeze the interface, and this
  //     // runs on every capture switch and every bitmap rewrite.
  //     final decodedImg = await compute(img.decodeImage, bytes);
  //     final image = await RenderService.decodeImageFile(path);
  //     // A newer load (or disposal) won the race — drop this frame's native memory.
  //     if (!mounted || token != _baseImageToken) {
  //       image?.dispose();
  //       return;
  //     }
  //     setState(() {
  //       _baseImage?.dispose();
  //       _baseImage = image;
  //       _cachedSourceImage = decodedImg;
  //     });
  //     // The crop tool's default box needs the decoded size; if the user picked
  //     // crop before this landed, `_ensureCropRectInitialized` bailed out and
  //     // this is the only other moment it can succeed.
  //     _ensureCropRectInitialized();
  //     if (image != null) {
  //       // After the setState, never during it: the listener drives the
  //       // parent's own setState.
  //       widget.onImageSizeResolved?.call(
  //         path,
  //         Size(image.width.toDouble(), image.height.toDouble()),
  //       );
  //     }
  //   } catch (e) {
  //     // A failed load keeps the previous bitmap on screen; without at least a
  //     // log line that failure is completely invisible.
  //     debugPrint('SnipSnap base image load failed for $path: $e');
  //   }
  // }

  void _checkFileExists() {
    final exists =
        widget.imagePath != null && File(widget.imagePath!).existsSync();
    if (exists != _fileExists) {
      setState(() => _fileExists = exists);
    }
  }

  /// Size of the zoom viewport — the area the transform is applied *within*,
  /// which is what pointer positions from the surrounding [Listener] are
  /// relative to. Distinct from [_canvasSize], which is the untransformed child
  /// inside it.
  Size get _viewportSize {
    final box = _viewportKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) return box.size;
    return Size.zero;
  }

  /// Keeps the content from being panned out of sight.
  ///
  /// On an axis where the scaled content is smaller than the viewport there is
  /// nothing to pan, so it is pinned centred; on an axis where it is larger,
  /// translation is clamped to its own edges. Without this, `boundaryMargin:
  /// infinity` lets a flick throw the capture off screen with no way back.
  // Gene - Nov, 20, 2026: Image-bounds-aware viewport constraining and dynamic max zoom for crisp long-image navigation.
  // Old implementation:
  // Matrix4 _constrain(Matrix4 matrix) {
  //   final viewport = _viewportSize;
  //   if (viewport.isEmpty) return matrix;
  //   final scale = matrix.getMaxScaleOnAxis();
  //   final storage = matrix.storage;
  //   double axis(double translation, double viewportExtent) {
  //     final contentExtent = viewportExtent * scale;
  //     if (contentExtent <= viewportExtent) {
  //       return (viewportExtent - contentExtent) / 2;
  //     }
  //     return translation.clamp(viewportExtent - contentExtent, 0.0);
  //   }
  //   storage[12] = axis(storage[12], viewport.width);
  //   storage[13] = axis(storage[13], viewport.height);
  //   return matrix;
  // }
  // Gene - Dec, 26, 2026: unlock true 1:1 native zoom and pan bounds when framing shrinks the screenshot
  // Old implementation:
  // double get _effectiveMaxZoom => computeEffectiveMaxZoom(
  //   viewportSize: _viewportSize,
  //   imageSize: _imageSize,
  //   baseMaxZoom: _maxZoom,
  // );
  double get _effectiveMaxZoom {
    final viewport = _viewportSize;
    final canvasSize = viewport.isEmpty
        ? Size.zero
        : Size(viewport.width, math.max(1.0, viewport.height - 40.0));
    return computeEffectiveMaxZoom(
      viewportSize: viewport,
      imageSize: _imageSize,
      baseMaxZoom: _maxZoom,
      imageRectOverride: _framingFitFor(canvasSize)?.imageRect,
    );
  }

  // Gene - Nov, 20, 2026: Expose live zoom scale and canvas-to-viewport coordinate mapping helpers so tool sizes and chrome stay zoom-invariant.
  double get _viewScale {
    final s = _transformationController.value.getMaxScaleOnAxis();
    return s > 1e-4 ? s : 1.0;
  }

  Offset _canvasToViewport(Offset canvasPoint, Matrix4 matrix) =>
      MatrixUtils.transformPoint(
        matrix,
        Offset(canvasPoint.dx, canvasPoint.dy + 20.0),
      );

  Rect _canvasRectToViewport(Rect canvasRect, Matrix4 matrix) =>
      Rect.fromPoints(
        _canvasToViewport(canvasRect.topLeft, matrix),
        _canvasToViewport(canvasRect.bottomRight, matrix),
      );

  void _notifySelectAnnotation(Annotation? canvasAnnotation) {
    final cb = widget.onSelectAnnotation;
    if (cb == null) return;
    if (canvasAnnotation == null) {
      cb(null);
      return;
    }
    final s = _viewScale;
    if ((s - 1.0).abs() < 1e-4) {
      cb(canvasAnnotation);
      return;
    }
    cb(
      canvasAnnotation.copyWith(
        strokeWidth: canvasAnnotation.strokeWidth * s,
        fontSize: canvasAnnotation.fontSize * s,
        borderRadius: canvasAnnotation.borderRadius * s,
        blurStrength: canvasAnnotation.blurStrength * s,
      ),
    );
  }

  void _reportEffectiveMaxZoomIfChanged() {
    final next = _effectiveMaxZoom;
    if ((next - _reportedMaxZoom).abs() > 0.01) {
      _reportedMaxZoom = next;
      widget.onMaxZoomChanged?.call(next);
    }
  }

  // Gene - Dec, 26, 2026: constrain framed panning against outer card bounds and zoom 1:1 against framed imageRect
  // Old implementation:
  // Matrix4 _constrain(Matrix4 matrix) {
  //   final viewport = _viewportSize;
  //   if (viewport.isEmpty) return matrix;
  //   return constrainCanvasTransform(
  //     matrix: matrix,
  //     viewportSize: viewport,
  //     imageSize: _imageSize,
  //   );
  // }
  Rect? _framedPanBounds(Size viewport) {
    if (_activeFraming == null || viewport.isEmpty) return null;
    final canvasSize = Size(
      viewport.width,
      math.max(1.0, viewport.height - 40.0),
    );
    final fit = _framingFitFor(canvasSize);
    return fit?.outerRect.shift(const Offset(0, 20.0));
  }

  Matrix4 _constrain(Matrix4 matrix) {
    final viewport = _viewportSize;
    if (viewport.isEmpty) return matrix;
    return constrainCanvasTransform(
      matrix: matrix,
      viewportSize: viewport,
      imageSize: _imageSize,
      imgRectOverride: _framedPanBounds(viewport),
    );
  }

  void _fitToScreen() {
    _transformationController.value = Matrix4.identity();
    _notifyZoom();
  }

  // Old implementation:
  // void _zoomToActualNativeSize() {
  //   final viewport = _viewportSize;
  //   final imgSize = _imageSize;
  //   if (viewport.isEmpty || imgSize.isEmpty) return;
  //   final canvasSize = Size(
  //     viewport.width,
  //     math.max(1.0, viewport.height - 40.0),
  //   );
  //   final fitScale = math.min(
  //     canvasSize.width / imgSize.width,
  //     canvasSize.height / imgSize.height,
  //   );
  //   if (fitScale <= 0) return;
  //   final target = (1.0 / fitScale).clamp(_minZoom, _effectiveMaxZoom);
  //   final imgRect = RenderService.imageRectInCanvas(
  //     imageSize: imgSize,
  //     canvasSize: canvasSize,
  //   ).shift(const Offset(0, 20.0));
  //   final tx = (viewport.width - (imgRect.left + imgRect.right) * target) / 2.0;
  //   final ty = imgRect.height * target > viewport.height
  //       ? math.min(0.0, 20.0 - imgRect.top * target)
  //       : (viewport.height - (imgRect.top + imgRect.bottom) * target) / 2.0;
  //   final next = Matrix4.identity()
  //     ..translateByDouble(tx, ty, 0.0, 1.0)
  //     ..scaleByDouble(target, target, target, 1.0);
  //   _setTransform(next);
  //   _notifyZoom();
  // }
  void _zoomToActualNativeSize() {
    final viewport = _viewportSize;
    final imgSize = _imageSize;
    if (viewport.isEmpty || imgSize.isEmpty) return;
    final canvasSize = Size(
      viewport.width,
      math.max(1.0, viewport.height - 40.0),
    );
    final fit = _framingFitFor(canvasSize);
    final contentRect =
        fit?.imageRect ??
        RenderService.imageRectInCanvas(
          imageSize: imgSize,
          canvasSize: canvasSize,
        );
    if (contentRect.isEmpty) return;
    final fitScale = contentRect.width / imgSize.width;
    if (fitScale <= 0) return;
    final target = (1.0 / fitScale).clamp(_minZoom, _effectiveMaxZoom);
    final imgRect = contentRect.shift(const Offset(0, 20.0));
    final tx = (viewport.width - (imgRect.left + imgRect.right) * target) / 2.0;
    final ty = imgRect.height * target > viewport.height
        ? math.min(0.0, 20.0 - imgRect.top * target)
        : (viewport.height - (imgRect.top + imgRect.bottom) * target) / 2.0;
    final next = Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(target, target, target, 1.0);
    _setTransform(next);
    _notifyZoom();
  }

  void _setTransform(Matrix4 matrix) {
    _transformationController.value = _constrain(matrix);
  }

  /// Keeps [_patchImages] in step with the patch annotations on the canvas.
  ///
  /// Decoding is async and painting is not, so the bitmaps are decoded here
  /// and handed to the painter already usable; a patch with no entry yet is
  /// simply not drawn for a frame. Images for patches that have gone — deleted,
  /// undone, or belonging to a capture we switched away from — are disposed,
  /// because these are native handles and leaking them is exactly what
  /// AGENTS.md §2.1 is about.
  // Gene - Nov, 27, 2026: Guard _syncPatchImages with _patchSyncGeneration so superseded async decodes never dispose live _patchImages or overwrite newer maps.
  // Old implementation:
  // Future<void> _syncPatchImages() async {
  //   final wanted = <String, Uint8List>{};
  //   for (final ann in widget.annotations) {
  //     if (ann.tool != CanvasTool.imagePatch) continue;
  //     final bytes = ann.patchBytes;
  //     if (bytes != null) wanted[ann.id] = bytes;
  //   }
  //
  //   final haveIds = _patchImages.keys.toSet();
  //   if (haveIds.length == wanted.length && haveIds.every(wanted.containsKey)) {
  //     return;
  //   }
  //
  //   final next = <String, ui.Image>{};
  //   for (final entry in wanted.entries) {
  //     final existing = _patchImages[entry.key];
  //     if (existing != null) {
  //       next[entry.key] = existing;
  //       continue;
  //     }
  //     final decoded = await RenderService.decodeImageBytes(entry.value);
  //     if (decoded != null) next[entry.key] = decoded;
  //   }
  //
  //   // Anything the new map does not carry over is ours to release.
  //   for (final entry in _patchImages.entries) {
  //     if (!identical(next[entry.key], entry.value)) entry.value.dispose();
  //   }
  //
  //   if (!mounted) {
  //     for (final image in next.values) {
  //       image.dispose();
  //     }
  //     return;
  //   }
  //   setState(() => _patchImages = next);
  // }
  Future<void> _syncPatchImages() async {
    final generation = ++_patchSyncGeneration;
    final wanted = <String, Uint8List>{};
    for (final ann in widget.annotations) {
      if (ann.tool != CanvasTool.imagePatch) continue;
      final bytes = ann.patchBytes;
      if (bytes != null) wanted[ann.id] = bytes;
    }

    final haveIds = _patchImages.keys.toSet();
    if (haveIds.length == wanted.length && haveIds.every(wanted.containsKey)) {
      return;
    }

    final next = <String, ui.Image>{};
    final newlyDecoded = <ui.Image>[];
    for (final entry in wanted.entries) {
      final existing = _patchImages[entry.key];
      if (existing != null) {
        next[entry.key] = existing;
        continue;
      }
      final decoded = await RenderService.decodeImageBytes(entry.value);
      if (decoded != null) {
        next[entry.key] = decoded;
        newlyDecoded.add(decoded);
      }
    }

    if (!mounted || generation != _patchSyncGeneration) {
      for (final image in newlyDecoded) {
        image.dispose();
      }
      return;
    }

    // Anything the new map does not carry over is ours to release.
    for (final entry in _patchImages.entries) {
      if (!identical(next[entry.key], entry.value)) entry.value.dispose();
    }

    setState(() => _patchImages = next);
  }

  /// Scales to [targetScale] while holding [focalPoint] (viewport coordinates)
  /// still under the pointer.
  ///
  /// Composed onto the *current* matrix rather than rebuilt from identity. The
  /// previous implementation constructed a fresh centre-anchored matrix on
  /// every step, which threw away the translation — so any pan was undone by
  /// the next zoom, and zooming always dragged the view back to the middle of
  /// the image instead of magnifying what the cursor was over.
  void _zoomAt(double targetScale, Offset focalPoint) {
    final matrix = _transformationController.value;
    final current = matrix.getMaxScaleOnAxis();
    // Gene - Nov, 20, 2026: Use _effectiveMaxZoom so tall/wide scrolling captures zoom up to 1:1+ without ceiling lock.
    // Old: final clamped = targetScale.clamp(_minZoom, _maxZoom);
    final clamped = targetScale.clamp(_minZoom, _effectiveMaxZoom);
    final factor = clamped / current;
    if ((factor - 1.0).abs() < 1e-6) return;

    final zoom = Matrix4.identity()
      ..translateByDouble(focalPoint.dx, focalPoint.dy, 0, 1)
      // Z scales with X and Y, which matters only because `getMaxScaleOnAxis`
      // reports the largest column norm of all three: leaving Z at 1 makes it
      // report 1.0 for every scale below 1.0, so zooming out read back as "no
      // change" and stuck at 100%. Z has no effect on a 2D transform otherwise.
      ..scaleByDouble(factor, factor, factor, 1)
      ..translateByDouble(-focalPoint.dx, -focalPoint.dy, 0, 1);
    _setTransform(zoom.multiplied(matrix));
    _notifyZoom();
  }

  /// Zooms about the middle of the viewport — for the header's stepper, which
  /// has no pointer to anchor to.
  void _zoomToCentre(double targetScale) {
    final viewport = _viewportSize;
    if (viewport.isEmpty) return;
    _zoomAt(targetScale, viewport.center(Offset.zero));
  }

  void _panBy(Offset delta) {
    final matrix = _transformationController.value;
    if (matrix.getMaxScaleOnAxis() <= 1.0 + 1e-6) return;
    final pan = Matrix4.identity()..translateByDouble(delta.dx, delta.dy, 0, 1);
    _setTransform(pan.multiplied(matrix));
  }

  void _notifyZoom() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    if ((scale - widget.zoomScale).abs() > 0.001) {
      widget.onZoomScaleChanged?.call(scale);
    }
  }

  /// Mouse wheel and trackpad two-finger scroll.
  ///
  /// Plain scroll pans and Cmd/Ctrl+scroll zooms, which is what every image
  /// editor this one is measured against does — including Snagit. Scroll used
  /// to zoom unconditionally, which left no way to pan at all.
  void _handlePointerSignal(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent) return;
    if (_isZoomModifierDown) {
      _zoomByFactor(
        _zoomFactorForDelta(signal.scrollDelta.dy),
        signal.localPosition,
      );
      return;
    }
    var delta = signal.scrollDelta;
    // A notched wheel only reports dy. Shift swaps it onto the other axis, the
    // long-standing convention for horizontal scrolling without a tilt wheel;
    // a trackpad already reports both and needs no help.
    if (delta.dx == 0 && _isShiftDown) delta = Offset(delta.dy, 0);
    _panBy(-delta);
  }

  /// True when the view is zoomed in far enough that there is somewhere to pan.
  bool get _canPanView =>
      _transformationController.value.getMaxScaleOnAxis() > 1.0 + 1e-6;

  bool get _isZoomModifierDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.metaLeft) ||
        keys.contains(LogicalKeyboardKey.metaRight) ||
        keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight);
  }

  /// True while the view-pan modifier is held, so a drag moves the viewport
  /// instead of drawing. Space is the near-universal convention for this.
  bool get _isPanModifierDown => HardwareKeyboard.instance.logicalKeysPressed
      .contains(LogicalKeyboardKey.space);

  /// Exponential, and proportional to how far the wheel actually moved.
  ///
  /// The old step was a flat ±0.05 per event regardless of the gesture: a 25%
  /// jump at 0.2x and a 1.25% nudge at 4x, which is what made zooming feel
  /// coarse at the bottom and unresponsive at the top. Scaling multiplicatively
  /// makes every notch the same *perceived* step, and honouring the delta lets
  /// a trackpad resolve much finer than a notched wheel.
  double _zoomFactorForDelta(double delta) => math.exp(-delta * 0.0035);

  void _zoomByFactor(double factor, Offset focalPoint) {
    final current = _transformationController.value.getMaxScaleOnAxis();
    _zoomAt(current * factor, focalPoint);
  }

  /// Size of the editor canvas, or [Size.zero] before it has been laid out.
  ///
  /// Zero rather than a plausible-looking default on purpose: this feeds the
  /// projection, and inventing a size silently maps every annotation against a
  /// viewport that never existed. Callers detect the degenerate case through
  /// `CanvasProjection.isValid` and decline to convert.
  Size get _canvasSize {
    final renderObj = widget.repaintBoundaryKey.currentContext
        ?.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) return renderObj.size;
    return Size.zero;
  }

  // Gene - Dec, 26, 2026: compute framed layout fit inside viewport and route imageRect/projection through it
  ({FramingLayout layout, Rect outerRect, double displayScale, Rect imageRect})?
  _framingFitFor(Size canvasSize) {
    final framing = _activeFraming;
    if (framing == null || _baseImage == null || canvasSize.isEmpty) {
      return null;
    }
    final layout = FramingLayout.compute(
      imageSize: _imageSize,
      framing: framing,
    );
    final fit = layout.fitInViewport(canvasSize);
    if (fit.outerRect.isEmpty || fit.imageRect.isEmpty) return null;
    return (
      layout: layout,
      outerRect: fit.outerRect,
      displayScale: fit.displayScale,
      imageRect: fit.imageRect,
    );
  }

  RRect _scaledContentClipRRect(
    FramingLayout layout,
    CanvasFraming framing,
    Offset outerTopLeft,
    double displayScale,
  ) {
    final raw = FramingRenderer.contentClipRRect(layout, framing);
    return RRect.fromLTRBAndCorners(
      outerTopLeft.dx + raw.left * displayScale,
      outerTopLeft.dy + raw.top * displayScale,
      outerTopLeft.dx + raw.right * displayScale,
      outerTopLeft.dy + raw.bottom * displayScale,
      topLeft: Radius.circular(raw.tlRadiusX * displayScale),
      topRight: Radius.circular(raw.trRadiusX * displayScale),
      bottomLeft: Radius.circular(raw.blRadiusX * displayScale),
      bottomRight: Radius.circular(raw.brRadiusX * displayScale),
    );
  }

  /// Region the screenshot actually occupies inside the canvas viewport.
  // Old implementation:
  // Rect get _imageRect {
  //   final image = _baseImage;
  //   if (image == null) return Offset.zero & _canvasSize;
  //   return RenderService.imageRectInCanvas(
  //     imageSize: Size(image.width.toDouble(), image.height.toDouble()),
  //     canvasSize: _canvasSize,
  //   );
  // }
  Rect get _imageRect {
    final image = _baseImage;
    if (image == null) return Offset.zero & _canvasSize;
    final fit = _framingFitFor(_canvasSize);
    if (fit != null) return fit.imageRect;
    return RenderService.imageRectInCanvas(
      imageSize: Size(image.width.toDouble(), image.height.toDouble()),
      canvasSize: _canvasSize,
    );
  }

  /// Native pixel dimensions of the loaded screenshot, or [Size.zero] before it
  /// has decoded.
  Size get _imageSize {
    final image = _baseImage;
    if (image == null) return Size.zero;
    return Size(image.width.toDouble(), image.height.toDouble());
  }

  /// The image <-> canvas mapping for the canvas as it was laid out on the
  /// previous frame. Correct for gestures (which run after layout); the paint
  /// path uses [_projectionFor] with the live constraints instead, because the
  /// render box still reports the stale size while layout is in progress.
  CanvasProjection get _projection => _projectionFor(_canvasSize);

  // Old implementation:
  // CanvasProjection _projectionFor(Size canvasSize) =>
  //     CanvasProjection(imageSize: _imageSize, canvasSize: canvasSize);
  CanvasProjection _projectionFor(Size canvasSize) {
    final fit = _framingFitFor(canvasSize);
    if (fit != null) {
      return CanvasProjection.fromImageRect(
        imageSize: _imageSize,
        canvasSize: canvasSize,
        imageRect: fit.imageRect,
      );
    }
    return CanvasProjection(imageSize: _imageSize, canvasSize: canvasSize);
  }

  /// `widget.annotations` are stored in image pixels; painting and hit-testing
  /// work in canvas coordinates. Memoised because it runs every build.
  List<Annotation> get _canvasAnnotations => _canvasAnnotationsFor(_projection);

  List<Annotation> _canvasAnnotationsFor(CanvasProjection p) {
    if (_canvasAnnotationsCache != null &&
        _cachedProjection == p &&
        identical(_cachedSource, _sourceAnnotations)) {
      return _canvasAnnotationsCache!;
    }
    // An invalid projection (no image yet, or a zero-sized canvas) cannot place
    // anything, so the list passes through untouched rather than being mangled.
    final source = _sourceAnnotations;
    final mapped = p.isValid
        ? source.map((a) => a.mappedToCanvasSpace(p)).toList()
        : source;
    _canvasAnnotationsCache = mapped;
    _cachedProjection = p;
    _cachedSource = source;
    return mapped;
  }

  /// The annotation list as it looks mid-gesture, before the parent has been
  /// told — null whenever no gesture is in flight.
  ///
  /// A live drag used to round-trip every pointer move through the parent's
  /// `setState`, which rebuilt the header bar, both sidebars and the whole
  /// properties panel for a change only this painter cares about. Measured at
  /// ~92ms a frame with a few captures in the tray, which is the "clunky".
  /// The gesture now stays here and the parent hears about it once, on
  /// release, so a drag repaints the canvas and nothing else.
  List<Annotation>? _liveAnnotations;

  /// The list every read inside this canvas goes through: the in-flight
  /// version while a gesture is running, the parent's otherwise.
  List<Annotation> get _sourceAnnotations =>
      _liveAnnotations ?? widget.annotations;

  /// Hands the in-flight list to the parent and stops overriding.
  ///
  /// Goes out through the *live* callback so it lands without a second undo
  /// entry — the checkpoint for this gesture was already pushed at its start.
  void _flushLiveAnnotations() {
    final pending = _liveAnnotations;
    if (pending == null) return;
    _liveAnnotations = null;
    (widget.onAnnotationsLiveUpdated ?? widget.onAnnotationsUpdated)?.call(
      pending,
    );
  }

  List<Annotation>? _canvasAnnotationsCache;
  CanvasProjection? _cachedProjection;
  List<Annotation>? _cachedSource;

  void _ensureCropRectInitialized() {
    if (widget.activeTool != CanvasTool.crop || _activeCropRect != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activeCropRect != null) return;
      // Default the crop box to the image itself rather than the whole
      // viewport, so the first drag never includes empty letterbox area.
      //
      // `_imageRect` falls back to the whole canvas while the bitmap is still
      // decoding, which is exactly the letterbox-inclusive box this is meant
      // to avoid — pick the crop tool quickly enough and applying it padded
      // the capture with transparent bars instead of cropping it. Wait for the
      // decode instead; `_loadBaseImage`'s setState reruns this through build.
      if (_baseImage == null) return;
      final rect = _imageRect;
      if (rect.width > 0 && rect.height > 0) {
        setState(() {
          _activeCropRect = rect;
          _cropRectIsPristine = true;
        });
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Modifier keys
  // ---------------------------------------------------------------------------

  bool get _isShiftDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight);
  }

  bool get _isAltDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.altLeft) ||
        keys.contains(LogicalKeyboardKey.altRight);
  }

  bool get _isCommandDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.metaLeft) ||
        keys.contains(LogicalKeyboardKey.metaRight) ||
        keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight);
  }

  /// Shift-constrains the crop drag to a square. Every other tool's shift
  /// behaviour now lives in its `ToolHandler`; crop is the one drag the canvas
  /// still owns outright, because the same rect is also manipulated by the
  /// crop handles.
  Offset _constrainCropEndPoint(Offset start, Offset end) {
    if (!_isShiftDown) return end;
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final size = math.max(dx.abs(), dy.abs());
    return Offset(
      start.dx + (dx.isNegative ? -size : size),
      start.dy + (dy.isNegative ? -size : size),
    );
  }

  // ---------------------------------------------------------------------------
  // Selection helpers
  // ---------------------------------------------------------------------------

  // Gene - Dec, 26, 2026: filter selectable IDs, sync multi-select state, and ignore hidden/locked items
  bool _isIdSelectable(String id, {List<Annotation> extraAllowed = const []}) {
    for (final a in _sourceAnnotations) {
      if (a.id == id) return !a.isHidden && !a.isLocked;
    }
    for (final a in extraAllowed) {
      if (a.id == id) return !a.isHidden && !a.isLocked;
    }
    return false;
  }

  Set<String> _filterSelectableIds(
    Iterable<String> ids, {
    List<Annotation> extraAllowed = const [],
  }) {
    final out = <String>{};
    for (final id in ids) {
      if (_isIdSelectable(id, extraAllowed: extraAllowed)) {
        out.add(id);
      }
    }
    return out;
  }

  List<Annotation> get _selectedCanvasAnnotations {
    if (_selectedAnnotationIds.isEmpty) return const [];
    return _canvasAnnotations
        .where(
          (a) =>
              !a.isHidden &&
              !a.isLocked &&
              _selectedAnnotationIds.contains(a.id),
        )
        .toList();
  }

  void _setSelection(
    Set<String> ids, {
    String? primary,
    List<Annotation> extraAllowed = const [],
    bool notifySingle = true,
  }) {
    final filtered = _filterSelectableIds(ids, extraAllowed: extraAllowed);
    final nextPrimary = (primary != null && filtered.contains(primary))
        ? primary
        : (filtered.isNotEmpty ? filtered.last : null);
    setState(() {
      _selectedAnnotationIds = filtered;
      _selectedAnnotationId = nextPrimary;
    });
    widget.onSelectedAnnotationIdsChanged?.call(
      Set<String>.unmodifiable(_selectedAnnotationIds),
    );
    if (!notifySingle) return;
    Annotation? primaryAnn;
    if (nextPrimary != null) {
      for (final a in _canvasAnnotations) {
        if (a.id == nextPrimary) {
          primaryAnn = a;
          break;
        }
      }
      if (primaryAnn == null) {
        for (final a in extraAllowed) {
          if (a.id == nextPrimary) {
            primaryAnn = a;
            break;
          }
        }
      }
    }
    _notifySelectAnnotation(primaryAnn);
  }

  /// The selected annotation **in canvas space** — every caller (handle
  /// hit-testing, nudging, rotation, the selection chrome) works in canvas
  /// coordinates, and `_replaceAnnotation` converts back on the way out.
  // Old:
  // Annotation? get _selectedAnnotation {
  //   if (_selectedAnnotationId == null) return null;
  //   for (final a in _canvasAnnotations) {
  //     if (a.id == _selectedAnnotationId) return a;
  //   }
  //   return null;
  // }
  Annotation? get _selectedAnnotation {
    if (_selectedAnnotationId == null) return null;
    for (final a in _canvasAnnotations) {
      if (a.id == _selectedAnnotationId && !a.isHidden && !a.isLocked) {
        return a;
      }
    }
    return null;
  }

  /// Topmost annotation under [pos]. A precise pass runs first so a click
  /// inside a hollow shape reaches whatever sits under it; only if nothing is
  /// hit precisely does a bounding-box pass make large hollow shapes grabbable.
  ///
  /// Public because `ToolDelegate` declares it: the fill tool asks the canvas
  /// what it just clicked. Canvas space, like everything it returns.
  @override
  Annotation? hitTestAnnotation(Offset pos) {
    final canvasAnnotations = _canvasAnnotations;
    final s = _viewScale;
    // Gene - Nov, 20, 2026: Pass _viewScale into hit-testing & handle probing so selection feels identical at every zoom level.
    // Precise geometry first: never pick a giant shape because its hollow
    // center happens to enclose a stroke sitting inside it.
    // Gene - Dec, 26, 2026: skip hidden and locked annotations during hit testing
    for (int i = canvasAnnotations.length - 1; i >= 0; i--) {
      final ann = canvasAnnotations[i];
      if (ann.isHidden || ann.isLocked) continue;
      if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
        return ann;
      }
    }
    // Loose bounding-box fallback only if nothing was hit directly.
    for (int i = canvasAnnotations.length - 1; i >= 0; i--) {
      final ann = canvasAnnotations[i];
      if (ann.isHidden || ann.isLocked) continue;
      if (AnnotationRenderer.hitTestBounds(ann, pos, viewScale: s)) {
        return ann;
      }
    }
    return null;
  }

  _AnnHandle _hitTestAnnotationHandles(Offset pos, Annotation ann) {
    // Gene - Dec, 26, 2026: hidden and locked annotations expose no interactive handles
    if (ann.isHidden || ann.isLocked) return _AnnHandle.none;
    final s = _viewScale;
    final local = AnnotationRenderer.toLocalSpace(ann, pos);
    // Old: const r = AnnotationRenderer.handleHitRadius;
    final r = AnnotationRenderer.handleHitRadius / s;

    // Gene - Nov, 23, 2026: Hit-test direct endpoints and on-curve apex for linear tools, single scale handle for step markers, and conditional rotation handle.
    if (AnnotationRenderer.isLinearEndpointTool(ann.tool)) {
      final start = ann.startPoint;
      final end = ann.endPoint;
      if (start == null || end == null) return _AnnHandle.none;
      if ((local - end).distance <= r) return _AnnHandle.endPoint;
      if ((local - start).distance <= r) return _AnnHandle.startPoint;
      if (ann.tool == CanvasTool.arrow) {
        final apex = AnnotationRenderer.arrowCurveApex(ann);
        if ((local - apex).distance <= r + 2.0 / s) return _AnnHandle.curve;
      }
      if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
        return _AnnHandle.body;
      }
      return _AnnHandle.none;
    }

    if (ann.tool == CanvasTool.stepMarker) {
      if (ann.startPoint == null) return _AnnHandle.none;
      final scalePos = AnnotationRenderer.stepScaleHandlePosition(
        ann,
        viewScale: s,
      );
      if ((local - scalePos).distance <= r) return _AnnHandle.stepScale;
      if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
        return _AnnHandle.body;
      }
      return _AnnHandle.none;
    }

    // Gene - Dec, 26, 2026: hit-test offset magnifier target before corners when pulled outside the lens
    if (ann.tool == CanvasTool.magnifier && ann.controlPoint != null) {
      final targetPos = AnnotationRenderer.magnifierTargetPosition(ann);
      if ((pos - targetPos).distance <= r) {
        return _AnnHandle.magnifierTarget;
      }
    }

    final bounds = AnnotationRenderer.selectionRect(ann, viewScale: s);
    if (bounds == Rect.zero) return _AnnHandle.none;

    // Old:
    // // Curvature handle for Arrow
    // if (ann.tool == CanvasTool.arrow &&
    //     ann.startPoint != null &&
    //     ann.endPoint != null) {
    //   final curvePos =
    //       ann.controlPoint ?? ((ann.startPoint! + ann.endPoint!) / 2);
    //   if ((local - curvePos).distance <= r + 4.0 / s) return _AnnHandle.curve;
    // }
    //
    // final rotPos =
    //     bounds.topCenter - Offset(0, AnnotationRenderer.rotationHandleGap / s);
    // if ((local - rotPos).distance <= r) {
    //   return _AnnHandle.rotate;
    // }
    if (AnnotationRenderer.supportsRotation(ann.tool)) {
      final rotPos =
          bounds.topCenter -
          Offset(0, AnnotationRenderer.rotationHandleGap / s);
      if ((local - rotPos).distance <= r) {
        return _AnnHandle.rotate;
      }
    }
    if ((local - bounds.topLeft).distance <= r) {
      return _AnnHandle.topLeft;
    }
    if ((local - bounds.topRight).distance <= r) {
      return _AnnHandle.topRight;
    }
    if ((local - bounds.bottomLeft).distance <= r) {
      return _AnnHandle.bottomLeft;
    }
    if ((local - bounds.bottomRight).distance <= r) {
      return _AnnHandle.bottomRight;
    }

    // Gene - Dec, 26, 2026: hit-test centered magnifier target dot before the lens body
    if (ann.tool == CanvasTool.magnifier) {
      final targetPos = AnnotationRenderer.magnifierTargetPosition(ann);
      if ((pos - targetPos).distance <= 10.0 / s) {
        return _AnnHandle.magnifierTarget;
      }
    }

    if (AnnotationRenderer.hitTest(ann, pos, viewScale: s)) {
      return _AnnHandle.body;
    }
    return _AnnHandle.none;
  }

  /// Gate for every write that crosses canvas space into the parent's
  /// image-pixel storage.
  ///
  /// An invalid projection cannot map anything. Passing the annotation through
  /// unmapped would hand the parent raw canvas coordinates, which are then
  /// persisted and stamped `coordSpace: imagePixels` — wrong numbers, wrong
  /// scalars, no error, and no discriminator left to recover them. Refusing is
  /// the same choice every other boundary on this path already makes
  /// (`Annotation.withCanvasSpaceScalars`, `onExtractText`,
  /// `_insertExtractedText`).
  ///
  /// `_projection` is invalid whenever `_baseImage` is null, and `build()`
  /// puts the live gesture detector on screen as soon as the file exists. In
  /// the normal case that window is the handful of frames before the decode
  /// lands, and a stroke started that early simply does not stick. The state
  /// that actually matters is a decode that never succeeds (corrupt or
  /// unsupported file), where the canvas stays interactive forever — which is
  /// exactly why the refusal has to be audible rather than silent.
  bool _canPlaceWrite(CanvasProjection p) {
    if (p.isValid) return true;
    _reportUnplaceableEdit();
    return false;
  }

  /// Tells the parent a write was dropped, at most once every few seconds.
  /// A drag fires `_replaceAnnotation(live: true)` on every pointer move, so
  /// an unthrottled report would replace the toast hundreds of times a second.
  void _reportUnplaceableEdit() {
    final now = DateTime.now();
    final last = _lastUnplaceableReport;
    if (last != null && now.difference(last) < const Duration(seconds: 3)) {
      return;
    }
    _lastUnplaceableReport = now;
    widget.onEditUnplaceable?.call();
  }

  /// Writes [updated] — a **canvas-space** annotation — back to the parent,
  /// which stores image pixels.
  void _replaceAnnotation(Annotation updated, {required bool live}) {
    if (widget.onAnnotationsLiveUpdated == null &&
        widget.onAnnotationsUpdated == null) {
      return;
    }
    final source = _sourceAnnotations;
    final index = source.indexWhere((a) => a.id == updated.id);
    if (index == -1) return;
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    final list = List<Annotation>.from(source);
    list[index] = updated.mappedToImageSpace(p);

    if (live) {
      // Held here and painted from `_sourceAnnotations`; the parent is told at
      // gesture end by `_flushLiveAnnotations`.
      setState(() => _liveAnnotations = list);
      return;
    }
    _liveAnnotations = null;
    widget.onAnnotationsUpdated?.call(list);
  }

  /// Hands a newly drawn **canvas-space** annotation to the parent in image
  /// pixels.
  void _emitAnnotation(Annotation canvasSpaceAnnotation) {
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    widget.onAnnotationAdded(canvasSpaceAnnotation.mappedToImageSpace(p));
  }

  /// Records the pre-gesture state so the whole gesture collapses into a single
  /// undo step.
  void _pushHistoryCheckpoint() {
    widget.onAnnotationsUpdated?.call(
      List<Annotation>.from(widget.annotations),
    );
  }

  // Gene - Dec, 26, 2026: batch-update multiple canvas-space annotations in one list pass
  void _replaceAnnotationsGroup(
    Map<String, Annotation> updatedById, {
    required bool live,
    List<SnapGuideLine>? snapGuides,
  }) {
    if (updatedById.isEmpty) return;
    if (widget.onAnnotationsLiveUpdated == null &&
        widget.onAnnotationsUpdated == null) {
      return;
    }
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    final source = _sourceAnnotations;
    final list = List<Annotation>.from(source);
    var changed = false;
    for (int i = 0; i < list.length; i++) {
      final existing = list[i];
      if (existing.isHidden || existing.isLocked) continue;
      final updated = updatedById[existing.id];
      if (updated != null) {
        list[i] = updated.mappedToImageSpace(p);
        changed = true;
      }
    }
    if (!changed) return;
    if (live) {
      setState(() {
        _liveAnnotations = list;
        if (snapGuides != null) {
          _activeSnapGuides = snapGuides;
        }
      });
      return;
    }
    _liveAnnotations = null;
    if (snapGuides != null) {
      _activeSnapGuides = snapGuides;
    }
    widget.onAnnotationsUpdated?.call(list);
  }

  // Gene - Nov, 23, 2026: Delegate canvas delete & z-order to parent when wired (ensuring step-marker resequencing & undo) and fix keyboard nudge persistence.
  // Gene - Dec, 26, 2026: support group delete, duplicate, and nudge while skipping hidden and locked items
  // Old:
  // void _deleteSelectedAnnotation() {
  //   if (_selectedAnnotationId == null) return;
  //   if (widget.onDeleteSelected != null) {
  //     setState(() => _selectedAnnotationId = null);
  //     widget.onDeleteSelected!();
  //     return;
  //   }
  //   if (widget.onAnnotationsUpdated == null) return;
  //   final updated = widget.annotations
  //       .where((a) => a.id != _selectedAnnotationId)
  //       .toList();
  //   setState(() => _selectedAnnotationId = null);
  //   widget.onSelectAnnotation?.call(null);
  //   widget.onAnnotationsUpdated!(updated);
  // }
  void _deleteSelectedAnnotation() {
    final idsToDelete = _selectedAnnotationIds
        .where((id) => _isIdSelectable(id))
        .toSet();
    if (idsToDelete.isEmpty &&
        _selectedAnnotationId != null &&
        _isIdSelectable(_selectedAnnotationId!)) {
      idsToDelete.add(_selectedAnnotationId!);
    }
    if (idsToDelete.isEmpty) return;

    // Gene - Dec, 26, 2026: route multi-delete through onDeleteSelected so MainScreen resequences step markers
    // Old:
    // if (idsToDelete.length == 1 && widget.onDeleteSelected != null) {
    //   _setSelection(const <String>{}, notifySingle: false);
    //   widget.onDeleteSelected!();
    //   return;
    // }
    // if (widget.onAnnotationsUpdated == null) {
    //   if (widget.onDeleteSelected != null) {
    //     _setSelection(const <String>{}, notifySingle: false);
    //     widget.onDeleteSelected!();
    //   }
    //   return;
    // }
    if (widget.onDeleteSelected != null) {
      widget.onDeleteSelected!();
      if (mounted) {
        _setSelection(const <String>{}, notifySingle: false);
      }
      return;
    }
    if (widget.onAnnotationsUpdated == null) {
      return;
    }
    final updated = widget.annotations
        .where((a) => a.isHidden || a.isLocked || !idsToDelete.contains(a.id))
        .toList();
    _setSelection(const <String>{});
    widget.onAnnotationsUpdated!(updated);
  }

  void _bringSelectedToFront() {
    if (_selectedAnnotationId == null) return;
    if (widget.onBringToFront != null) {
      widget.onBringToFront!();
      return;
    }
    if (widget.onAnnotationsUpdated == null) return;
    final idx = widget.annotations.indexWhere(
      (a) => a.id == _selectedAnnotationId,
    );
    if (idx == -1 || idx == widget.annotations.length - 1) return;
    final reordered = List<Annotation>.of(widget.annotations);
    final item = reordered.removeAt(idx);
    reordered.add(item);
    widget.onAnnotationsUpdated!(reordered);
  }

  void _sendSelectedToBack() {
    if (_selectedAnnotationId == null) return;
    if (widget.onSendToBack != null) {
      widget.onSendToBack!();
      return;
    }
    if (widget.onAnnotationsUpdated == null) return;
    final idx = widget.annotations.indexWhere(
      (a) => a.id == _selectedAnnotationId,
    );
    if (idx <= 0) return;
    final reordered = List<Annotation>.of(widget.annotations);
    final item = reordered.removeAt(idx);
    reordered.insert(0, item);
    widget.onAnnotationsUpdated!(reordered);
  }

  void _straightenSelectedArrow() {
    final ann = _selectedAnnotation;
    if (ann == null ||
        ann.tool != CanvasTool.arrow ||
        ann.controlPoint == null) {
      return;
    }
    _replaceAnnotation(ann.copyWith(controlPoint: null), live: false);
  }

  void _resetSelectedRotation() {
    final ann = _selectedAnnotation;
    if (ann == null || ann.rotation == 0.0) return;
    _replaceAnnotation(ann.copyWith(rotation: 0.0), live: false);
  }

  // Old:
  // void _duplicateSelectedAnnotation() {
  //   final ann = _selectedAnnotation;
  //   if (ann == null) return;
  //   // Gene - Nov, 20, 2026: Scale duplicate offset and selection scalar reporting by 1 / _viewScale.
  //   // Old: const offset = Offset(16, 16);
  //   final step = 20.0 / _viewScale;
  //   final offset = Offset(step, step);
  //   final clone = ann.translated(offset).copyWith(id: _uuid.v4());
  //   _emitAnnotation(clone);
  //   setState(() => _selectedAnnotationId = clone.id);
  //   // Old: widget.onSelectAnnotation?.call(clone);
  //   _notifySelectAnnotation(clone);
  // }
  //
  // void _nudgeSelectedAnnotation(Offset delta) {
  //   final ann = _selectedAnnotation;
  //   if (ann == null) return;
  //   // Old:
  //   // _pushHistoryCheckpoint();
  //   // _replaceAnnotation(ann.translated(delta), live: true);
  //   _replaceAnnotation(ann.translated(delta), live: false);
  // }
  void _duplicateSelectedAnnotation() {
    final targets = _selectedCanvasAnnotations;
    if (targets.isEmpty) {
      final ann = _selectedAnnotation;
      if (ann == null) return;
      final step = 20.0 / _viewScale;
      final clone = ann.translated(Offset(step, step)).copyWith(id: _uuid.v4());
      _emitAnnotation(clone);
      _setSelection({clone.id}, primary: clone.id, extraAllowed: [clone]);
      return;
    }
    if (targets.length == 1) {
      final ann = targets.first;
      final step = 20.0 / _viewScale;
      final clone = ann.translated(Offset(step, step)).copyWith(id: _uuid.v4());
      _emitAnnotation(clone);
      _setSelection({clone.id}, primary: clone.id, extraAllowed: [clone]);
      return;
    }
    if (widget.onAnnotationsUpdated == null) return;
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    final step = 16.0 / _viewScale;
    final offset = Offset(step, step);
    final clonesCanvas = targets
        .map((a) => a.translated(offset).copyWith(id: _uuid.v4()))
        .toList();
    final clonesImage = clonesCanvas
        .map((a) => a.mappedToImageSpace(p))
        .toList();
    widget.onAnnotationsUpdated!([...widget.annotations, ...clonesImage]);
    final cloneIds = clonesCanvas.map((a) => a.id).toSet();
    _setSelection(
      cloneIds,
      primary: clonesCanvas.last.id,
      extraAllowed: clonesCanvas,
    );
  }

  void _nudgeSelectedAnnotation(Offset delta) {
    final targets = _selectedCanvasAnnotations;
    if (targets.isEmpty) {
      final ann = _selectedAnnotation;
      if (ann == null) return;
      _replaceAnnotation(ann.translated(delta), live: false);
      return;
    }
    if (targets.length == 1) {
      _replaceAnnotation(targets.first.translated(delta), live: false);
      return;
    }
    final updatedById = <String, Annotation>{
      for (final a in targets) a.id: a.translated(delta),
    };
    _replaceAnnotationsGroup(updatedById, live: false);
  }

  // ---------------------------------------------------------------------------
  // Crop geometry
  // ---------------------------------------------------------------------------

  /// Which part of [cropRect] sits under [pos] — a corner, an edge, its body,
  /// or nothing.
  ///
  /// The grab bands shrink with the rect instead of staying a flat 18px. At
  /// that fixed size anything under about 72px square was *entirely* edge:
  /// marquee a short word to cut it and there was no interior left to grab, so
  /// the one thing you could not do with the selection was move it. Each band
  /// is capped at a quarter of the side it runs along, which leaves at least
  /// half the rect draggable at every size, and the cap only binds on small
  /// rects — a comfortable selection keeps the full 18px.
  _CropHandle _hitTestCropRect(Offset pos, Rect cropRect) {
    // Gene - Nov, 20, 2026: Scale crop/floating-selection grab bands inversely with _viewScale so edges don't expand 12x when zoomed.
    // Old: const maxHandleRadius = 18.0;
    final maxHandleRadius = 18.0 / _viewScale;
    final bandX = math.min(maxHandleRadius, cropRect.width / 4);
    final bandY = math.min(maxHandleRadius, cropRect.height / 4);
    // Corners are round, so they answer to the tighter of the two.
    final cornerRadius = math.min(bandX, bandY);

    if ((pos - cropRect.topLeft).distance <= cornerRadius) {
      return _CropHandle.topLeft;
    }
    if ((pos - cropRect.topRight).distance <= cornerRadius) {
      return _CropHandle.topRight;
    }
    if ((pos - cropRect.bottomLeft).distance <= cornerRadius) {
      return _CropHandle.bottomLeft;
    }
    if ((pos - cropRect.bottomRight).distance <= cornerRadius) {
      return _CropHandle.bottomRight;
    }

    final withinX =
        pos.dx >= cropRect.left - bandX && pos.dx <= cropRect.right + bandX;
    final withinY =
        pos.dy >= cropRect.top - bandY && pos.dy <= cropRect.bottom + bandY;

    if ((pos.dy - cropRect.top).abs() <= bandY && withinX) {
      return _CropHandle.top;
    }
    if ((pos.dy - cropRect.bottom).abs() <= bandY && withinX) {
      return _CropHandle.bottom;
    }
    if ((pos.dx - cropRect.left).abs() <= bandX && withinY) {
      return _CropHandle.left;
    }
    if ((pos.dx - cropRect.right).abs() <= bandX && withinY) {
      return _CropHandle.right;
    }

    if (cropRect.contains(pos)) {
      return _CropHandle.move;
    }
    return _CropHandle.none;
  }

  void _updateCropRect(Offset totalDelta) {
    final origin = _cropOrigin;
    if (origin == null) return;
    _cropRectIsPristine = false;

    double left = origin.left;
    double top = origin.top;
    double right = origin.right;
    double bottom = origin.bottom;

    switch (_currentCropHandle) {
      case _CropHandle.move:
        left += totalDelta.dx;
        top += totalDelta.dy;
        right += totalDelta.dx;
        bottom += totalDelta.dy;
        setState(() {
          _activeCropRect = Rect.fromLTRB(left, top, right, bottom);
        });
        return;
      case _CropHandle.topLeft:
        left += totalDelta.dx;
        top += totalDelta.dy;
      case _CropHandle.topRight:
        right += totalDelta.dx;
        top += totalDelta.dy;
      case _CropHandle.bottomLeft:
        left += totalDelta.dx;
        bottom += totalDelta.dy;
      case _CropHandle.bottomRight:
        right += totalDelta.dx;
        bottom += totalDelta.dy;
      case _CropHandle.top:
        top += totalDelta.dy;
      case _CropHandle.bottom:
        bottom += totalDelta.dy;
      case _CropHandle.left:
        left += totalDelta.dx;
      case _CropHandle.right:
        right += totalDelta.dx;
      case _CropHandle.none:
        return;
    }

    // Gene - Nov, 20, 2026: Scale minimum crop box size by 1 / _viewScale so zoomed crops can target small elements.
    // Old: const minSize = 20.0;
    final minSize = 20.0 / _viewScale;
    if (right - left < minSize) {
      if (_currentCropHandle == _CropHandle.left ||
          _currentCropHandle == _CropHandle.topLeft ||
          _currentCropHandle == _CropHandle.bottomLeft) {
        left = right - minSize;
      } else {
        right = left + minSize;
      }
    }
    if (bottom - top < minSize) {
      if (_currentCropHandle == _CropHandle.top ||
          _currentCropHandle == _CropHandle.topLeft ||
          _currentCropHandle == _CropHandle.topRight) {
        top = bottom - minSize;
      } else {
        bottom = top + minSize;
      }
    }

    setState(() => _activeCropRect = Rect.fromLTRB(left, top, right, bottom));
  }

  // ---------------------------------------------------------------------------
  // Resize
  // ---------------------------------------------------------------------------

  /// Resizes a stroke by moving its bounding box exactly the way the shape tool
  /// does — the grabbed corner follows the pointer — and then reading the two
  /// things a stroke has out of the new box: its length along its own axis, and
  /// its weight across it.
  ///
  /// Working from box extents rather than from the raw drag is what makes the
  /// two axes fall out cleanly. A purely sideways drag on a horizontal line
  /// changes the box width and nothing else, so the length changes and the
  /// weight is untouched — exactly, with no threshold needed to suppress
  /// crosstalk. A purely vertical drag changes only the height, so only the
  /// weight moves.
  ///
  /// The angle is fixed by construction: the mark is scaled along its existing
  /// direction rather than stretched to fill the box, which is what used to
  /// swing a near-horizontal arrow around on the smallest vertical movement.
  Annotation _resizeStroke(
    Annotation origin,
    _AnnHandle handle,
    Offset totalDelta,
  ) {
    // `boundingRect`, not `selectionRect`: the handle sits a constant inset
    // outside, and a constant cancels out of every delta below.
    final bounds = AnnotationRenderer.boundingRect(origin);
    if (bounds == Rect.zero) return origin;

    double left = bounds.left;
    double top = bounds.top;
    double right = bounds.right;
    double bottom = bounds.bottom;
    switch (handle) {
      case _AnnHandle.topLeft:
        left += totalDelta.dx;
        top += totalDelta.dy;
      case _AnnHandle.topRight:
        right += totalDelta.dx;
        top += totalDelta.dy;
      case _AnnHandle.bottomLeft:
        left += totalDelta.dx;
        bottom += totalDelta.dy;
      case _AnnHandle.bottomRight:
        right += totalDelta.dx;
        bottom += totalDelta.dy;
      default:
        return origin;
    }
    final grown = Rect.fromLTRB(
      math.min(left, right),
      math.min(top, bottom),
      math.max(left, right),
      math.max(top, bottom),
    );

    // Which side of the box is the mark's length, and which is its weight.
    // Snapped to whichever screen axis the stroke is closer to, rather than
    // blended across both: a line drawn two pixels off horizontal is horizontal
    // as far as anyone using it is concerned, and blending would leak a slice
    // of every sideways drag into its thickness.
    final axis = _strokeAxis(origin, bounds);
    final runsHorizontally = axis.dx.abs() >= axis.dy.abs();
    double along(Rect r) => runsHorizontally ? r.width : r.height;
    double across(Rect r) => runsHorizontally ? r.height : r.width;

    final fixedWeight = _fixedWeightStrokeTools.contains(origin.tool);
    // Gene - Nov, 23, 2026: Linear tools use direct endpoint handles rather than proportional box scaling.
    // Old: final proportional = _proportionalStrokeTools.contains(origin.tool);
    final ceiling = dragSizedStrokeTools.contains(origin.tool)
        ? _maxDragStrokeWidth
        : _maxStrokeWidth;

    double diagonal(Rect r) =>
        math.sqrt(r.width * r.width + r.height * r.height);
    final wasDiagonal = diagonal(bounds);
    final uniformFactor = wasDiagonal < 1.0
        ? 1.0
        : (diagonal(grown) / wasDiagonal).clamp(0.05, 20.0);

    // Length from the change in the along-extent, one pixel for one pixel (see
    // the note below). Computed up front because a proportional mark's weight
    // is derived from it.
    // Gene - Nov, 20, 2026: Scale stroke-resize run/weight clamps by 1 / _viewScale so resizing stays smooth when zoomed in.
    // Old:
    // final oldRun = math.max(1.0, along(bounds) - origin.strokeWidth);
    // final newRun = math.max(1.0, oldRun + along(grown) - along(bounds));
    final s = _viewScale;
    final oldRun = math.max(1.0 / s, along(bounds) - origin.strokeWidth);
    final newRun = math.max(1.0 / s, oldRun + along(grown) - along(bounds));
    final alongFactor = (newRun / oldRun).clamp(0.05, 20.0);
    // The box change is what the pointer asked for; the stroke weight that
    // produces it is that divided by how fast this mark grows per unit of
    // weight. One for a plain stroke, eight for a ruler — whose caps reach
    // 3.5x the weight on each side of its line, so treating the two as
    // interchangeable made a ruler explode under the smallest drag.
    final perUnit = AnnotationRenderer.acrossExtentPerStrokeWidth(origin.tool);
    // A proportional mark's weight starts from the along-scaled value, then
    // takes the across drag on top — so a sideways pull thickens it just as it
    // thickens a line, and a lengthwise pull keeps it in proportion.
    // Gene - Nov, 23, 2026: Removed dead proportional-arrow branches from freehand stroke resize.
    // Old:
    // final baseWeight = proportional
    //     ? origin.strokeWidth * alongFactor
    //     : origin.strokeWidth;
    final baseWeight = origin.strokeWidth;
    // Old:
    // final width = fixedWeight
    //     ? origin.strokeWidth
    //     : (baseWeight + (across(grown) - across(bounds)) / perUnit).clamp(
    //         _minStrokeWidth,
    //         ceiling,
    //       );
    final width = fixedWeight
        ? origin.strokeWidth
        : (baseWeight + (across(grown) - across(bounds)) / perUnit).clamp(
            _minStrokeWidth / s,
            ceiling / s,
          );

    // Length follows the *change* in the box's along-extent, one pixel for one
    // pixel, so the far end tracks the pointer exactly as a shape's corner
    // does. Deriving it from the new extent instead would couple the two axes
    // back together: the bounds grow by the stroke weight on every side, so a
    // purely downward drag would have thickened the mark and shortened it by
    // the same amount in one gesture.
    // A fixed-weight mark reads nothing out of the across-axis on its own, so
    // the whole box drives a uniform scale: every corner drag makes it bigger
    // or smaller in proportion, whichever way it is pulled. Everything else
    // takes its length from the along-axis alone.
    final factor = fixedWeight ? uniformFactor : alongFactor;

    // A stroke straddles its own centre line, so growing the weight alone would
    // push it out in *both* directions — hold the bottom handle and the top
    // edge climbs away from you too. Offsetting the mark by half the growth,
    // away from the edge being held, pins that edge exactly as dragging a
    // shape's bottom corner leaves its top where it was.
    final acrossAxis = runsHorizontally
        ? const Offset(0, 1)
        : const Offset(1, 0);
    final growsPositive = runsHorizontally
        ? handle == _AnnHandle.bottomLeft || handle == _AnnHandle.bottomRight
        : handle == _AnnHandle.topRight || handle == _AnnHandle.bottomRight;
    // Offset by half the *achieved* growth in drawn height, not half the change
    // in stroke weight: for a ruler those differ by a factor of eight, and
    // using the weight left the top edge climbing away while the bottom was
    // held. Reading it back from the clamped width also keeps the pin honest
    // once the drag hits the ceiling.
    // No weight change means no edge to pin, so nothing is offset.
    // Only the across-drag's share of the growth is pinned: the part a
    // proportional mark gained from its along-scale is already anchored at
    // the opposite corner by the scale itself.
    final grownAcross = (width - baseWeight) * perUnit;
    final shift = fixedWeight
        ? Offset.zero
        : acrossAxis * (grownAcross / 2) * (growsPositive ? 1.0 : -1.0);

    // Scale about whichever end is nearest the corner being anchored, so that
    // end stays genuinely put rather than creeping as the mark grows. A
    // proportional mark scales about the box corner itself: its whole outline
    // — weight and head included — is linear in the scale, so the far corner
    // of the box is exactly what stays put, as it does for a shape.
    // Old:
    // final anchor = proportional
    //     ? _oppositeCorner(bounds, handle)
    //     : _resizeAnchor(origin, bounds, handle);
    final anchor = _resizeAnchor(origin, bounds, handle);
    Offset scaled(Offset p) => anchor + (p - anchor) * factor + shift;

    return origin.copyWith(
      strokeWidth: width,
      points: origin.points.isEmpty ? null : origin.points.map(scaled).toList(),
      startPoint: origin.startPoint == null ? null : scaled(origin.startPoint!),
      endPoint: origin.endPoint == null ? null : scaled(origin.endPoint!),
      // The curve control point rides along, or a curved arrow straightens out.
      controlPoint: origin.controlPoint == null
          ? null
          : scaled(origin.controlPoint!),
    );
  }

  Offset _oppositeCorner(Rect bounds, _AnnHandle handle) => switch (handle) {
    _AnnHandle.topLeft => bounds.bottomRight,
    _AnnHandle.topRight => bounds.bottomLeft,
    _AnnHandle.bottomLeft => bounds.topRight,
    _ => bounds.topLeft,
  };

  /// The point a resize scales about: the corner of [bounds] opposite [handle]
  /// for a freehand mark, or — for a two-point mark — whichever of its ends is
  /// nearest that corner, so that end does not drift.
  Offset _resizeAnchor(Annotation origin, Rect bounds, _AnnHandle handle) {
    final corner = switch (handle) {
      _AnnHandle.topLeft => bounds.bottomRight,
      _AnnHandle.topRight => bounds.bottomLeft,
      _AnnHandle.bottomLeft => bounds.topRight,
      _ => bounds.topLeft,
    };
    final start = origin.startPoint;
    final end = origin.endPoint;
    if (start == null || end == null) return corner;
    return (start - corner).distanceSquared <= (end - corner).distanceSquared
        ? start
        : end;
  }

  /// The unit vector a stroke runs along.
  ///
  /// Two-point marks have a real direction. A freehand squiggle does not, so it
  /// falls back to whichever way its bounding box is longer — the axis a user
  /// would call its length.
  Offset _strokeAxis(Annotation origin, Rect bounds) {
    final start = origin.startPoint;
    final end = origin.endPoint;
    if (start != null && end != null) {
      final span = end - start;
      if (span.distance > 1.0) return span / span.distance;
    }
    return bounds.width >= bounds.height
        ? const Offset(1, 0)
        : const Offset(0, 1);
  }

  Annotation _resizeAnnotation(
    Annotation origin,
    _AnnHandle handle,
    Offset totalDelta,
  ) {
    // Gene - Nov, 23, 2026: Rotate drag delta into the annotation's local space and anchor the opposite corner in canvas space after resizing rotated items.
    var localDelta = totalDelta;
    if (origin.rotation != 0.0) {
      final cos = math.cos(-origin.rotation);
      final sin = math.sin(-origin.rotation);
      localDelta = Offset(
        totalDelta.dx * cos - totalDelta.dy * sin,
        totalDelta.dx * sin + totalDelta.dy * cos,
      );
    }

    Annotation anchorRotatedResize(Annotation resized) {
      if (origin.rotation == 0.0) return resized;
      final oldBounds = AnnotationRenderer.boundingRect(origin);
      final newBounds = AnnotationRenderer.boundingRect(resized);
      if (oldBounds == Rect.zero || newBounds == Rect.zero) return resized;
      final anchorBefore = AnnotationRenderer.toCanvasSpace(
        origin,
        _oppositeCorner(oldBounds, handle),
      );
      final anchorAfter = AnnotationRenderer.toCanvasSpace(
        resized,
        _oppositeCorner(newBounds, handle),
      );
      return resized.translated(anchorBefore - anchorAfter);
    }

    if (origin.tool == CanvasTool.text ||
        origin.tool == CanvasTool.stepMarker) {
      // Point-anchored items scale by their type size rather than by bounds.
      final grow =
          (handle == _AnnHandle.bottomRight || handle == _AnnHandle.topRight)
          ? localDelta.dx
          : -localDelta.dx;
      // Gene - Nov, 20, 2026: Scale font resize range by 1 / _viewScale so zoomed badges don't jump to 8x viewScale.
      // Old: fontSize: (origin.fontSize + grow * 0.4).clamp(8.0, 120.0),
      final s = _viewScale;
      return anchorRotatedResize(
        origin.copyWith(
          fontSize: (origin.fontSize + grow * 0.4).clamp(8.0 / s, 120.0 / s),
        ),
      );
    }

    if (_strokeTools.contains(origin.tool)) {
      return anchorRotatedResize(_resizeStroke(origin, handle, localDelta));
    }

    final bounds = AnnotationRenderer.boundingRect(origin);
    if (bounds == Rect.zero) return origin;

    double left = bounds.left;
    double top = bounds.top;
    double right = bounds.right;
    double bottom = bounds.bottom;

    switch (handle) {
      case _AnnHandle.topLeft:
        left += localDelta.dx;
        top += localDelta.dy;
      case _AnnHandle.topRight:
        right += localDelta.dx;
        top += localDelta.dy;
      case _AnnHandle.bottomLeft:
        left += localDelta.dx;
        bottom += localDelta.dy;
      case _AnnHandle.bottomRight:
        right += localDelta.dx;
        bottom += localDelta.dy;
      default:
        return origin;
    }

    if (_isShiftDown && bounds.width > 0 && bounds.height > 0) {
      // Preserve the original aspect ratio, anchored at the opposite corner.
      final ratio = bounds.height / bounds.width;
      final anchorLeft =
          handle == _AnnHandle.topRight || handle == _AnnHandle.bottomRight;
      final anchorTop =
          handle == _AnnHandle.bottomLeft || handle == _AnnHandle.bottomRight;
      final width = (right - left).abs();
      final height = width * ratio;
      if (anchorLeft) {
        right = left + width;
      } else {
        left = right - width;
      }
      if (anchorTop) {
        bottom = top + height;
      } else {
        top = bottom - height;
      }
    }

    final newBounds = Rect.fromLTRB(
      math.min(left, right),
      math.min(top, bottom),
      math.max(left, right),
      math.max(top, bottom),
    );

    // Preserve the drag direction of the original shape so arrows/lines keep
    // pointing the same way after a resize.
    final origStart = origin.startPoint;
    final origEnd = origin.endPoint;
    if (origStart == null || origEnd == null) return origin;

    Offset remap(Offset p) => Offset(
      bounds.width == 0
          ? newBounds.left
          : newBounds.left +
                (p.dx - bounds.left) / bounds.width * newBounds.width,
      bounds.height == 0
          ? newBounds.top
          : newBounds.top +
                (p.dy - bounds.top) / bounds.height * newBounds.height,
    );

    return anchorRotatedResize(
      origin.copyWith(startPoint: remap(origStart), endPoint: remap(origEnd)),
    );
  }

  // ---------------------------------------------------------------------------
  // ToolDelegate
  //
  // The single boundary between the handlers and this widget. Handlers work
  // entirely in **canvas** coordinates — that is what gestures, painting and
  // hit-testing use — while `widget.annotations` is stored in **image pixels**.
  // Every member below is therefore either a canvas-space read (`annotations`,
  // `hitTestAnnotation`) or a write that converts on the way out
  // (`_emitAnnotation`, `_replaceAnnotation`, `pushAnnotationsState`). No
  // handler ever converts anything itself.
  // ---------------------------------------------------------------------------

  /// The handler for the active tool. Cached because handlers carry per-gesture
  /// state (`_drawStart`, the accumulated freehand points) that has to survive
  /// from `onPanStart` through to `onPanEnd`; rebuilding one per callback would
  /// reset that mid-drag.
  ToolHandler? _cachedHandler;
  CanvasTool? _cachedHandlerTool;

  ToolHandler get _toolHandler {
    if (_cachedHandlerTool != widget.activeTool || _cachedHandler == null) {
      _cachedHandler = handlerFor(widget.activeTool, this);
      _cachedHandlerTool = widget.activeTool;
    }
    return _cachedHandler!;
  }

  /// The annotation a handler most recently handed to [onAnnotationAdded].
  ///
  /// Selecting a brand-new annotation has to notify the parent with the object
  /// itself: it is not in `widget.annotations` yet (the parent's setState has
  /// not run), so looking it up by id would find nothing and the property panel
  /// would not follow what was just drawn.
  Annotation? _justAddedAnnotation;

  /// Canvas-space view. Never `widget.annotations` — that list is image pixels
  /// and handing it to a handler would place every gesture against the wrong
  /// geometry.
  @override
  List<Annotation> get annotations => _canvasAnnotations;

  @override
  String? get selectedAnnotationId => _selectedAnnotationId;

  @override
  Annotation? get currentAnnotation => _currentAnnotation;

  @override
  Rect? get activeCropRect => _activeCropRect;

  @override
  Color get activeColor => widget.activeColor;

  // Gene - Nov, 20, 2026: Expose zoom-compensated scalar dimensions so newly drawn annotations appear identically sized on screen at any zoom level.
  // Old:
  // @override
  // double get strokeWidth => widget.strokeWidth;
  // @override
  // double get fontSize => widget.fontSize;
  // ...
  // @override
  // double get blurStrength => widget.blurStrength;
  // @override
  // double get borderRadius => widget.borderRadius;
  @override
  double get viewScale => _viewScale;

  @override
  double get strokeWidth => widget.strokeWidth / _viewScale;

  @override
  double get opacity => widget.opacity;

  @override
  double get fontSize => widget.fontSize / _viewScale;

  @override
  bool get isFilled => widget.isFilled;

  @override
  Color? get textBackgroundColor => widget.textBackgroundColor;

  @override
  Color? get fillColor => widget.fillColor;

  @override
  int get stepCounter => widget.stepCounter;

  @override
  double get blurStrength => widget.blurStrength / _viewScale;

  @override
  double get borderRadius => widget.borderRadius / _viewScale;

  @override
  ShapeKind get shapeKind => widget.shapeKind;

  @override
  LineStyle get lineStyle => widget.lineStyle;

  @override
  BlurType get blurType => widget.blurType;

  @override
  bool get isDoubleArrow => widget.isDoubleArrow;

  @override
  bool get hasShadow => widget.hasShadow;

  // Gene - Dec, 26, 2026: return widget magnification and dimOpacity instead of temporary stubs
  // Old:
  // @override
  // double get magnification => 2.0;
  //
  // @override
  // double get dimOpacity => 0.60;
  @override
  double get magnification => widget.magnification;

  @override
  double get dimOpacity => widget.dimOpacity;

  @override
  double get fillTolerance => widget.fillTolerance;

  @override
  bool get isGlobalFill => widget.isGlobalFill;

  @override
  bool get isShiftDown => _isShiftDown;

  @override
  bool get isAltDown => _isAltDown;

  /// Canvas space in, image pixels out.
  @override
  void onAnnotationAdded(Annotation annotation) {
    _justAddedAnnotation = annotation;
    _emitAnnotation(annotation);
  }

  @override
  void onActiveCropRectChanged(Rect? rect) => setState(() {
    _activeCropRect = rect;
    _cropRectIsPristine = false;
  });

  @override
  void onCurrentAnnotationChanged(Annotation? annotation) =>
      setState(() => _currentAnnotation = annotation);

  @override
  void onSelectedAnnotationIdChanged(String? id) {
    // Gene - Dec, 26, 2026: keep _selectedAnnotationIds in sync when tool handlers select or clear
    // Old:
    // setState(() => _selectedAnnotationId = id);
    // // Mirrors what the inline implementation did and only what it did: selecting
    // // a *newly drawn* annotation told the parent, so the property panel opens on
    // // it and the toolbar adopts its style. Re-selecting an existing item (the
    // // fill bucket) and clearing the selection (crop) were both silent.
    // final added = _justAddedAnnotation;
    // _justAddedAnnotation = null;
    // if (id != null && added != null && added.id == id) {
    //   // Gene - Nov, 20, 2026: Convert newly added annotation scalars back to screen pixels before updating property sliders.
    //   // Old: widget.onSelectAnnotation?.call(added);
    //   _notifySelectAnnotation(added);
    // }
    final added = _justAddedAnnotation;
    _justAddedAnnotation = null;
    if (id == null) {
      _setSelection(const <String>{}, notifySingle: false);
      return;
    }
    final nextIds = <String>{id};
    setState(() {
      _selectedAnnotationIds = nextIds;
      _selectedAnnotationId = id;
    });
    widget.onSelectedAnnotationIdsChanged?.call(
      Set<String>.unmodifiable(nextIds),
    );
    if (added != null && added.id == id) {
      _notifySelectAnnotation(added);
    }
  }

  @override
  void onToolSelected(CanvasTool tool) => widget.onToolSelected?.call(tool);

  @override
  void onStepCounterIncremented(int step) =>
      widget.onStepCounterIncremented(step);

  @override
  void showTextPrompt(Offset pos) => _startInlineTextEdit(pos);

  /// A discrete edit to an existing annotation (today: the fill bucket
  /// recolouring what was clicked). The checkpoint is what makes it one undo
  /// step, matching the inline fill branch this replaced.
  @override
  void updateAnnotation(String id, Annotation updatedAnnotation) {
    // Gene - Nov, 23, 2026: Commit discrete tool updates (Fill bucket on shape) directly via live: false so parent checkpoint doesn't wipe _liveAnnotations.
    // Old:
    // _pushHistoryCheckpoint();
    // _replaceAnnotation(updatedAnnotation, live: true);
    _replaceAnnotation(updatedAnnotation, live: false);
  }

  /// Handlers pass canvas-space lists and the parent stores image pixels, so
  /// this converts before handing off. No handler calls it today, but the
  /// interface declares it and an unconverted implementation would be a latent
  /// coordinate bug waiting for the first caller.
  @override
  void pushAnnotationsState(List<Annotation> newAnnotations) {
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    widget.onAnnotationsUpdated?.call(
      newAnnotations.map((a) => a.mappedToImageSpace(p)).toList(),
    );
  }

  @override
  void onPerformCanvasFill(Offset pos) => _performCanvasFloodFill(pos);

  @override
  void onSampleColorFromCanvas(Offset pos) => _sampleColorAt(pos);

  /// The single crossing point between the OCR handler's canvas space and the
  /// image pixels `OcrService` crops in.
  ///
  /// An invalid projection cannot place the region anywhere — it would hand the
  /// service raw canvas numbers and crop an arbitrary rectangle of the bitmap —
  /// so nothing is requested at all rather than something wrong.
  @override
  void onExtractText(Rect? canvasRegion) {
    final p = _projection;
    if (!p.isValid) return;
    widget.onExtractText?.call(
      canvasRegion == null ? null : p.toImageRect(canvasRegion),
    );
  }

  // ---------------------------------------------------------------------------
  // Gestures
  // ---------------------------------------------------------------------------

  /// Builds the annotation for the inline text editor.
  ///
  /// Still here after the handlers took over drawing because `TextToolHandler`
  /// only raises the prompt — the annotation cannot exist until the user has
  /// typed something, which happens in `_commitInlineText`, long after the
  /// gesture ended.
  Annotation _buildAnnotationForTool(CanvasTool tool, Offset pos) {
    // Gene - Nov, 20, 2026: Scale inline-text scalar properties by 1 / _viewScale so newly typed text matches screen size when zoomed.
    final s = _viewScale;
    return Annotation(
      id: _uuid.v4(),
      tool: tool,
      color: widget.activeColor,
      backgroundColor: widget.textBackgroundColor,
      fillColor: widget.fillColor,
      // Old:
      // strokeWidth: widget.strokeWidth,
      // opacity: widget.opacity,
      // fontSize: widget.fontSize,
      // fill: widget.isFilled,
      // borderRadius: widget.borderRadius,
      // shapeKind: widget.shapeKind,
      // lineStyle: widget.lineStyle,
      // blurType: widget.blurType,
      // blurStrength: widget.blurStrength,
      strokeWidth: widget.strokeWidth / s,
      opacity: widget.opacity,
      fontSize: widget.fontSize / s,
      fill: widget.isFilled,
      borderRadius: widget.borderRadius / s,
      shapeKind: widget.shapeKind,
      lineStyle: widget.lineStyle,
      blurType: widget.blurType,
      blurStrength: widget.blurStrength / s,
      hasShadow: widget.hasShadow,
      isDoubleArrow: widget.isDoubleArrow,
      startPoint: pos,
      endPoint: _freehandTools.contains(tool) ? null : pos,
      points: _freehandTools.contains(tool) ? [pos] : const [],
    );
  }

  // Gene - Dec, 26, 2026: snapshot selected unlocked annotations and union bounds before dragging
  void _beginAnnotationDrag(Annotation primaryHit) {
    _pushHistoryCheckpoint();
    final selectable = _canvasAnnotations
        .where(
          (a) =>
              !a.isHidden &&
              !a.isLocked &&
              _selectedAnnotationIds.contains(a.id),
        )
        .toList();
    final origins = <String, Annotation>{for (final a in selectable) a.id: a};
    if (origins.isEmpty && !primaryHit.isHidden && !primaryHit.isLocked) {
      origins[primaryHit.id] = primaryHit;
    }
    Rect? unionBounds;
    for (final a in origins.values) {
      final b = AnnotationRenderer.boundingRect(a);
      if (b == Rect.zero || b.isEmpty) continue;
      unionBounds = unionBounds == null ? b : unionBounds.expandToInclude(b);
    }
    setState(() {
      _gestureOrigin = primaryHit;
      _groupDragOrigins = origins;
      _groupDragOriginUnionBounds = unionBounds;
      _activeSnapGuides = const [];
      _isDraggingAnnotation = true;
      _currentAnnHandle = _AnnHandle.body;
    });
  }

  void _onPanStart(DragStartDetails details) {
    if (widget.imagePath == null) return;
    _focusNode.requestFocus();
    final pos = details.localPosition;
    _gestureStartPos = pos;

    // Space held: drag moves the viewport rather than drawing on it. Checked
    // before every tool branch so it works from whichever tool is selected,
    // and it is the only way to reach an off-centre area with a mouse that has
    // no scroll wheel.
    if (_isPanModifierDown || _isMiddleMousePanning) {
      _isPanningView = true;
      return;
    }

    // The OCR tool only ever reads. Letting it fall through to the shared
    // fallbacks below would let a drag grab the annotation sitting on top of
    // the very text the user is trying to extract, and move it instead.
    if (widget.activeTool == CanvasTool.ocr) {
      setState(() {
        _selectedAnnotationId = null;
        _drawStart = pos;
        _ocrRegion = Rect.fromPoints(pos, pos);
      });
      _toolHandler.onPanStart(details, pos);
      return;
    }

    if (widget.activeTool == CanvasTool.crop) {
      if (_activeCropRect != null) {
        final handle = _hitTestCropRect(pos, _activeCropRect!);
        // An interior press on the untouched default box draws a new region
        // rather than dragging the default around — see `_cropRectIsPristine`.
        // Handles are unaffected, so expanding outward from the default still
        // works on the first gesture.
        final isPristineBodyDrag =
            handle == _CropHandle.move && _cropRectIsPristine;
        if (handle != _CropHandle.none && !isPristineBodyDrag) {
          setState(() {
            _isDraggingCrop = true;
            _currentCropHandle = handle;
            _cropOrigin = _activeCropRect;
            _cropRectIsPristine = false;
          });
          return;
        }
      }
      setState(() {
        _selectedAnnotationId = null;
        _drawStart = pos;
        _activeCropRect = Rect.fromPoints(pos, pos);
        _cropRectIsPristine = false;
      });
      return;
    }

    if (_activeCropRect != null) {
      final handle = _hitTestCropRect(pos, _activeCropRect!);
      if (handle != _CropHandle.none) {
        setState(() {
          _isDraggingCrop = true;
          _currentCropHandle = handle;
          _cropOrigin = _activeCropRect;
        });
        return;
      }
    }

    // Transform the current selection when one of its handles is grabbed.
    //
    // Ahead of every per-tool branch, because the Select tool's own workflow
    // below returns unconditionally: with Select active — the tool anyone would
    // reach for to resize something — the handles were unreachable, and
    // grabbing a corner fell through to `hitTestAnnotation`'s bounding-box
    // fallback and *moved* the annotation instead of resizing it.
    //
    // A live floating selection outranks it: those two selections are mutually
    // exclusive in practice, and the marquee's own handles share this space.
    // Gene - Dec, 26, 2026: skip single-annotation handles while multiple items are selected and support magnifierTarget
    // Old:
    // final selected = _floatingSelectionRect == null
    //     ? _selectedAnnotation
    //     : null;
    final selected =
        (_floatingSelectionRect == null && _selectedAnnotationIds.length <= 1)
        ? _selectedAnnotation
        : null;
    if (selected != null) {
      final handle = _hitTestAnnotationHandles(pos, selected);
      if (handle != _AnnHandle.none && handle != _AnnHandle.body) {
        _pushHistoryCheckpoint();
        // Gene - Nov, 23, 2026: Bake any legacy rotation into endpoints when grabbing linear endpoint/curve handles.
        var origin = selected;
        if ((handle == _AnnHandle.startPoint ||
                handle == _AnnHandle.endPoint ||
                handle == _AnnHandle.curve) &&
            origin.rotation != 0.0 &&
            origin.startPoint != null &&
            origin.endPoint != null) {
          origin = origin.copyWith(
            startPoint: AnnotationRenderer.toCanvasSpace(
              origin,
              origin.startPoint!,
            ),
            endPoint: AnnotationRenderer.toCanvasSpace(
              origin,
              origin.endPoint!,
            ),
            controlPoint: origin.controlPoint == null
                ? null
                : AnnotationRenderer.toCanvasSpace(
                    origin,
                    origin.controlPoint!,
                  ),
            rotation: 0.0,
          );
        }
        setState(() {
          // Old: _gestureOrigin = selected;
          _gestureOrigin = origin;
          _isDraggingAnnotation = false;
          _isRotatingAnnotation = handle == _AnnHandle.rotate;
          _isResizingAnnotation =
              !_isRotatingAnnotation &&
              handle != _AnnHandle.curve &&
              handle != _AnnHandle.magnifierTarget;
          _currentAnnHandle = handle;
        });
        return;
      }
    }

    // Selection tool workflow
    if (widget.activeTool == CanvasTool.select) {
      // 1. If clicking active floating selection handle or body
      if (_floatingSelectionRect != null) {
        final handle = _hitTestCropRect(pos, _floatingSelectionRect!);
        if (handle != _CropHandle.none) {
          if (!_hasExtractedSelection) {
            _extractFloatingSelection();
          }
          setState(() {
            _isDraggingSelection = true;
            _currentSelectionHandle = handle;
            _selectionGestureOriginRect = _floatingSelectionRect;
          });
          return;
        } else {
          // Clicked outside floating selection -> commit it!
          _commitFloatingSelection();
        }
      }

      // 2. Check if an existing annotation was grabbed
      // Gene - Dec, 26, 2026: preserve group selection when dragging a selected member and route Shift+Drag on empty space to multi-select marquee
      // Old:
      // final hit = hitTestAnnotation(pos);
      // if (hit != null) {
      //   _pushHistoryCheckpoint();
      //   setState(() {
      //     _selectedAnnotationId = hit.id;
      //     _gestureOrigin = hit;
      //     _isDraggingAnnotation = true;
      //     _currentAnnHandle = _AnnHandle.body;
      //   });
      //   // Gene - Nov, 20, 2026: Report screen-space scalars via _notifySelectAnnotation so sliders match screen size.
      //   // Old: widget.onSelectAnnotation?.call(hit);
      //   _notifySelectAnnotation(hit);
      //   return;
      // }
      //
      // // 3. Start drag marquee box on image
      // setState(() {
      //   _selectedAnnotationId = null;
      //   _drawStart = pos;
      //   _selectionMarquee = Rect.fromPoints(pos, pos);
      // });
      // widget.onSelectAnnotation?.call(null);
      // return;
      final hit = hitTestAnnotation(pos);
      if (hit != null) {
        if (_isShiftDown) {
          if (!_selectedAnnotationIds.contains(hit.id)) {
            _setSelection({..._selectedAnnotationIds, hit.id}, primary: hit.id);
          }
          _beginAnnotationDrag(hit);
        } else if (_selectedAnnotationIds.contains(hit.id) &&
            _selectedAnnotationIds.length >= 2) {
          _beginAnnotationDrag(hit);
        } else {
          _setSelection({hit.id}, primary: hit.id);
          _beginAnnotationDrag(hit);
        }
        return;
      }

      // 3. Shift+Drag on empty canvas starts multi-select marquee; unshifted starts Cut-and-Move.
      if (_isShiftDown) {
        setState(() {
          _drawStart = pos;
          _multiSelectMarquee = Rect.fromPoints(pos, pos);
        });
        return;
      }

      setState(() {
        _drawStart = pos;
        _selectionMarquee = Rect.fromPoints(pos, pos);
      });
      _setSelection(const <String>{});
      return;
    }

    // Existing items can be grabbed directly with any tool active
    // Old:
    // final hit = hitTestAnnotation(pos);
    // if (hit != null) {
    //   _pushHistoryCheckpoint();
    //   setState(() {
    //     _selectedAnnotationId = hit.id;
    //     _gestureOrigin = hit;
    //     _isDraggingAnnotation = true;
    //     _currentAnnHandle = _AnnHandle.body;
    //   });
    //   // Old: widget.onSelectAnnotation?.call(hit);
    //   _notifySelectAnnotation(hit);
    //   return;
    // }
    //
    // setState(() {
    //   _selectedAnnotationId = null;
    //   _isDraggingAnnotation = false;
    //   _isResizingAnnotation = false;
    //   _isRotatingAnnotation = false;
    //   _currentAnnHandle = _AnnHandle.none;
    //   _gestureOrigin = null;
    // });
    final hit = hitTestAnnotation(pos);
    if (hit != null) {
      if (_selectedAnnotationIds.contains(hit.id) &&
          _selectedAnnotationIds.length >= 2) {
        _beginAnnotationDrag(hit);
      } else {
        _setSelection({hit.id}, primary: hit.id);
        _beginAnnotationDrag(hit);
      }
      return;
    }

    setState(() {
      _selectedAnnotationId = null;
      _selectedAnnotationIds = <String>{};
      _isDraggingAnnotation = false;
      _isResizingAnnotation = false;
      _isRotatingAnnotation = false;
      _currentAnnHandle = _AnnHandle.none;
      _gestureOrigin = null;
      _groupDragOrigins = const {};
      _groupDragOriginUnionBounds = null;
      _activeSnapGuides = const [];
    });
    widget.onSelectedAnnotationIdsChanged?.call(const <String>{});

    // Click-to-place tools are created on tap-up so a stray drag cannot spawn
    // duplicates. Their handlers do implement `onPanStart`, so the guard has to
    // stay here rather than in the handler.
    if (_tapToPlaceTools.contains(widget.activeTool)) return;

    _drawStart = pos;
    _toolHandler.onPanStart(details, pos);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final pos = details.localPosition;
    final totalDelta = pos - _gestureStartPos;

    if (_isPanningView) {
      // `details.delta` is in the child's coordinate space, which is already
      // divided by the zoom; the viewport translation wants viewport pixels.
      _panBy(
        details.delta * _transformationController.value.getMaxScaleOnAxis(),
      );
      return;
    }

    // OCR produces no annotation, so it would never survive the
    // `_currentAnnotation == null` guard this method ends with.
    if (widget.activeTool == CanvasTool.ocr) {
      if (_drawStart == null) return;
      setState(() => _ocrRegion = Rect.fromPoints(_drawStart!, pos));
      _toolHandler.onPanUpdate(details, pos);
      return;
    }

    if (_isDraggingCrop) {
      _updateCropRect(totalDelta);
      return;
    }

    if (_isDraggingSelection && _selectionGestureOriginRect != null) {
      final origin = _selectionGestureOriginRect!;
      if (_currentSelectionHandle == _CropHandle.move) {
        setState(() {
          _floatingSelectionRect = origin.shift(totalDelta);
        });
      } else {
        double left = origin.left;
        double top = origin.top;
        double right = origin.right;
        double bottom = origin.bottom;
        switch (_currentSelectionHandle) {
          case _CropHandle.topLeft:
            left += totalDelta.dx;
            top += totalDelta.dy;
          case _CropHandle.topRight:
            right += totalDelta.dx;
            top += totalDelta.dy;
          case _CropHandle.bottomLeft:
            left += totalDelta.dx;
            bottom += totalDelta.dy;
          case _CropHandle.bottomRight:
            right += totalDelta.dx;
            bottom += totalDelta.dy;
          case _CropHandle.top:
            top += totalDelta.dy;
          case _CropHandle.bottom:
            bottom += totalDelta.dy;
          case _CropHandle.left:
            left += totalDelta.dx;
          case _CropHandle.right:
            right += totalDelta.dx;
          default:
        }
        // Gene - Nov, 20, 2026: Scale minimum floating selection extent by 1 / _viewScale.
        // Old: const minSize = 10.0;
        final minSize = 10.0 / _viewScale;
        if (right - left < minSize) {
          if (_currentSelectionHandle == _CropHandle.left ||
              _currentSelectionHandle == _CropHandle.topLeft ||
              _currentSelectionHandle == _CropHandle.bottomLeft) {
            left = right - minSize;
          } else {
            right = left + minSize;
          }
        }
        if (bottom - top < minSize) {
          if (_currentSelectionHandle == _CropHandle.top ||
              _currentSelectionHandle == _CropHandle.topLeft ||
              _currentSelectionHandle == _CropHandle.topRight) {
            top = bottom - minSize;
          } else {
            bottom = top + minSize;
          }
        }
        setState(() {
          _floatingSelectionRect = Rect.fromLTRB(left, top, right, bottom);
        });
      }
      return;
    }

    // Gene - Dec, 26, 2026: expand Shift+Drag multi-select marquee separately from Cut-and-Move
    if (widget.activeTool == CanvasTool.select &&
        _multiSelectMarquee != null &&
        _drawStart != null) {
      setState(() {
        _multiSelectMarquee = Rect.fromPoints(_drawStart!, pos);
      });
      return;
    }

    if (widget.activeTool == CanvasTool.select && _drawStart != null) {
      setState(() {
        _selectionMarquee = Rect.fromPoints(_drawStart!, pos);
      });
      return;
    }

    final origin = _gestureOrigin;

    // Gene - Nov, 23, 2026: Support on-curve apex dragging (with midpoint snap-to-straight), direct linear endpoint dragging (Shift angle snap), and step-badge single-handle scaling.
    // Old:
    // if (_currentAnnHandle == _AnnHandle.curve && origin != null) {
    //   final local = AnnotationRenderer.toLocalSpace(origin, pos);
    //   _replaceAnnotation(origin.copyWith(controlPoint: local), live: true);
    //   return;
    // }
    if (_currentAnnHandle == _AnnHandle.curve && origin != null) {
      final local = AnnotationRenderer.toLocalSpace(origin, pos);
      final start = origin.startPoint;
      final end = origin.endPoint;
      if (start != null && end != null) {
        final mid = (start + end) / 2;
        if ((local - mid).distance <= 6.0 / _viewScale) {
          _replaceAnnotation(origin.copyWith(controlPoint: null), live: true);
        } else {
          _replaceAnnotation(
            origin.copyWith(
              controlPoint: AnnotationRenderer.controlPointForApex(
                start,
                end,
                local,
              ),
            ),
            live: true,
          );
        }
      }
      return;
    }

    if ((_currentAnnHandle == _AnnHandle.startPoint ||
            _currentAnnHandle == _AnnHandle.endPoint) &&
        origin != null &&
        origin.startPoint != null &&
        origin.endPoint != null) {
      final isStart = _currentAnnHandle == _AnnHandle.startPoint;
      final anchor = isStart ? origin.endPoint! : origin.startPoint!;
      final oldEnd = isStart ? origin.startPoint! : origin.endPoint!;
      var target = pos;
      if (_isShiftDown) {
        final delta = target - anchor;
        final dist = delta.distance;
        if (dist > 0) {
          final snapAngle = origin.tool == CanvasTool.ruler
              ? math.pi / 4
              : math.pi / 12;
          final snapped =
              (math.atan2(delta.dy, delta.dx) / snapAngle).round() * snapAngle;
          target = anchor + Offset(math.cos(snapped), math.sin(snapped)) * dist;
        }
      }
      final movedDelta = target - oldEnd;
      final nextCp =
          origin.tool == CanvasTool.arrow && origin.controlPoint != null
          ? origin.controlPoint! + movedDelta * 0.5
          : origin.controlPoint;
      _replaceAnnotation(
        origin.copyWith(
          startPoint: isStart ? target : origin.startPoint,
          endPoint: isStart ? origin.endPoint : target,
          controlPoint: nextCp,
          rotation: 0.0,
        ),
        live: true,
      );
      return;
    }

    // Gene - Dec, 26, 2026: drag magnifier target handle clamped within the image rect
    if (_currentAnnHandle == _AnnHandle.magnifierTarget && origin != null) {
      final imgRect = _imageRect;
      final clamped = imgRect.isEmpty
          ? pos
          : Offset(
              pos.dx.clamp(imgRect.left, imgRect.right).toDouble(),
              pos.dy.clamp(imgRect.top, imgRect.bottom).toDouble(),
            );
      _replaceAnnotation(origin.copyWith(controlPoint: clamped), live: true);
      return;
    }

    if (_currentAnnHandle == _AnnHandle.stepScale &&
        origin != null &&
        origin.startPoint != null) {
      final s = _viewScale;
      final nextRadius = ((pos - origin.startPoint!).distance - 5.0 / s).clamp(
        8.0 / s,
        120.0 / s,
      );
      _replaceAnnotation(origin.copyWith(fontSize: nextRadius), live: true);
      return;
    }

    if (_isRotatingAnnotation && origin != null) {
      final center = AnnotationRenderer.boundingRect(origin).center;
      var angle =
          math.atan2(pos.dy - center.dy, pos.dx - center.dx) + math.pi / 2;
      if (_isShiftDown) {
        const step = math.pi / 12; // snap to 15°
        angle = (angle / step).round() * step;
      }
      _replaceAnnotation(origin.copyWith(rotation: angle), live: true);
      return;
    }

    if (_isResizingAnnotation && origin != null) {
      _replaceAnnotation(
        _resizeAnnotation(origin, _currentAnnHandle, totalDelta),
        live: true,
      );
      return;
    }

    // Gene - Dec, 26, 2026: move single or multi-selected items with live smart snap guides
    // Old:
    // if (_isDraggingAnnotation && origin != null) {
    //   var delta = totalDelta;
    //   if (_isShiftDown) {
    //     // Lock movement to the dominant axis.
    //     delta = delta.dx.abs() > delta.dy.abs()
    //         ? Offset(delta.dx, 0)
    //         : Offset(0, delta.dy);
    //   }
    //   _replaceAnnotation(origin.translated(delta), live: true);
    //   return;
    // }
    if (_isDraggingAnnotation && origin != null) {
      var delta = totalDelta;
      if (_isShiftDown) {
        // Lock movement to the dominant axis.
        delta = delta.dx.abs() > delta.dy.abs()
            ? Offset(delta.dx, 0)
            : Offset(0, delta.dy);
      }
      if (_groupDragOrigins.isNotEmpty && _groupDragOriginUnionBounds != null) {
        final movingBounds = _groupDragOriginUnionBounds!.shift(delta);
        final siblingBounds = <Rect>[];
        for (final ann in _canvasAnnotations) {
          if (ann.isHidden ||
              ann.isLocked ||
              _groupDragOrigins.containsKey(ann.id)) {
            continue;
          }
          final b = AnnotationRenderer.boundingRect(ann);
          if (b != Rect.zero && !b.isEmpty) siblingBounds.add(b);
        }
        final snap = SnapGuideEngine.computeDragSnap(
          movingBounds: movingBounds,
          imageRect: _imageRect,
          siblingBounds: siblingBounds,
          viewScale: _viewScale,
          bypass: _isAltDown,
        );
        final snappedDelta = delta + snap.delta;
        final updatedById = <String, Annotation>{
          for (final entry in _groupDragOrigins.entries)
            entry.key: entry.value.translated(snappedDelta),
        };
        _replaceAnnotationsGroup(
          updatedById,
          live: true,
          snapGuides: snap.guides,
        );
        return;
      }
      _replaceAnnotation(origin.translated(delta), live: true);
      return;
    }

    if (widget.activeTool == CanvasTool.crop && _drawStart != null) {
      final end = _constrainCropEndPoint(_drawStart!, pos);
      setState(() {
        _activeCropRect = Rect.fromPoints(_drawStart!, end);
        _cropRectIsPristine = false;
      });
      return;
    }

    // Nothing canvas-owned claimed the gesture: it is a tool drawing.
    if (_currentAnnotation == null || _drawStart == null) return;
    _toolHandler.onPanUpdate(details, pos);
  }

  void _onPanEnd(DragEndDetails details) {
    if (_isPanningView) {
      _isPanningView = false;
      return;
    }
    if (widget.activeTool == CanvasTool.ocr) {
      _toolHandler.onPanEnd(details);
      // `_currentAnnotation` is cleared here for the same reason the tail of
      // this method clears it: switch to OCR *mid-drag* with a single-letter
      // shortcut and this branch is what answers mouse-up, leaving the
      // previous tool's half-drawn preview painting forever.
      setState(() {
        _ocrRegion = null;
        _currentAnnotation = null;
      });
      _drawStart = null;
      return;
    }

    if (_isDraggingCrop) {
      setState(() {
        _isDraggingCrop = false;
        _currentCropHandle = _CropHandle.none;
        _cropOrigin = null;
      });
      return;
    }

    if (_isDraggingSelection) {
      setState(() {
        _isDraggingSelection = false;
        _currentSelectionHandle = _CropHandle.none;
        _selectionGestureOriginRect = null;
      });
      return;
    }

    // Gene - Dec, 26, 2026: finish Shift+Drag multi-select marquee without triggering Cut-and-Move
    if (widget.activeTool == CanvasTool.select && _multiSelectMarquee != null) {
      final marquee = _multiSelectMarquee!;
      final selectedIds = <String>{};
      for (final ann in _canvasAnnotations) {
        if (ann.isHidden || ann.isLocked) continue;
        final b = AnnotationRenderer.boundingRect(ann);
        if (b != Rect.zero && !b.isEmpty && b.overlaps(marquee)) {
          selectedIds.add(ann.id);
        }
      }
      setState(() {
        _multiSelectMarquee = null;
        _drawStart = null;
      });
      _setSelection(selectedIds);
      return;
    }

    if (widget.activeTool == CanvasTool.select && _selectionMarquee != null) {
      final marquee = _selectionMarquee!;
      // Gene - Nov, 20, 2026: Scale marquee minimum threshold by 1 / _viewScale.
      // Old: if (marquee.width >= 5 && marquee.height >= 5) {
      final minMarquee = 5.0 / _viewScale;
      if (marquee.width >= minMarquee && marquee.height >= minMarquee) {
        setState(() {
          _floatingSelectionRect = marquee;
          _floatingSelectionOriginRect = marquee;
          _hasExtractedSelection = false;
          _selectionMarquee = null;
          _drawStart = null;
        });
      } else {
        setState(() {
          _selectionMarquee = null;
          _drawStart = null;
        });
      }
      return;
    }

    // Gene - Dec, 26, 2026: flush and clear magnifierTarget drag, group drag origins, and snap guides on release
    // Old:
    // if (_isRotatingAnnotation ||
    //     _isResizingAnnotation ||
    //     _isDraggingAnnotation ||
    //     _currentAnnHandle == _AnnHandle.curve) {
    //   final settled = _selectedAnnotation;
    //   _flushLiveAnnotations();
    //   setState(() {
    //     _isRotatingAnnotation = false;
    //     _isResizingAnnotation = false;
    //     _isDraggingAnnotation = false;
    //     _currentAnnHandle = _AnnHandle.none;
    //     _gestureOrigin = null;
    //   });
    //   // Old: if (settled != null) widget.onSelectAnnotation?.call(settled);
    //   if (settled != null) _notifySelectAnnotation(settled);
    //   return;
    // }
    if (_isRotatingAnnotation ||
        _isResizingAnnotation ||
        _isDraggingAnnotation ||
        _currentAnnHandle == _AnnHandle.curve ||
        _currentAnnHandle == _AnnHandle.magnifierTarget) {
      final settled = _selectedAnnotation;
      _flushLiveAnnotations();
      setState(() {
        _isRotatingAnnotation = false;
        _isResizingAnnotation = false;
        _isDraggingAnnotation = false;
        _currentAnnHandle = _AnnHandle.none;
        _gestureOrigin = null;
        _groupDragOrigins = const {};
        _groupDragOriginUnionBounds = null;
        _activeSnapGuides = const [];
      });
      if (settled != null) _notifySelectAnnotation(settled);
      return;
    }

    if (widget.activeTool == CanvasTool.crop) {
      final rect = _activeCropRect;
      // Old: if (rect == null || rect.width < 15 || rect.height < 15) {
      final minCrop = 15.0 / _viewScale;
      if (rect == null || rect.width < minCrop || rect.height < minCrop) {
        // Back to the default box, so the next drag draws rather than moves.
        setState(() {
          _activeCropRect = _imageRect;
          _cropRectIsPristine = true;
        });
      }
      _drawStart = null;
      return;
    }

    // The handler decides whether the drag was big enough to keep and commits
    // it through `onAnnotationAdded`.
    _toolHandler.onPanEnd(details);

    // Then the canvas clears the in-flight preview itself, unconditionally.
    //
    // Handlers do null it on their way out, but only the handler for the tool
    // that is active *at mouse-up* runs — and the canvas owns single-letter
    // tool shortcuts on its own FocusNode (`_handleKeyEvent`), which fire
    // mid-drag. Change tool between pan start and pan end and `_toolHandler`
    // rebuilds for the new tool, whose `onPanEnd` is an empty body for text,
    // fill, colorPicker, stepMarker and select. The half-drawn shape would then
    // keep painting forever: not in the annotation list, so it cannot be
    // selected or deleted, and only the next drag replaces it.
    //
    // Clearing here rather than invalidating the cached handler on a tool
    // change is deliberate — it holds no matter which handler answers,
    // including future ones with an empty `onPanEnd`, instead of spreading the
    // invariant across `didUpdateWidget`. It is safe because every handler
    // reads `delegate.currentAnnotation` before returning, so the commit above
    // has already happened.
    setState(() => _currentAnnotation = null);
    _drawStart = null;
  }

  /// Double clicks are detected by hand
  bool _consumeDoubleTap(Offset pos) {
    final now = DateTime.now();
    // Gene - Nov, 20, 2026: Keep double-tap threshold constant in screen pixels and normalize selection scalar notifications.
    // Old: (pos - _lastTapPos).distance < 12;
    final isDouble =
        now.difference(_lastTapAt) < const Duration(milliseconds: 350) &&
        (pos - _lastTapPos).distance < 12.0 / _viewScale;
    _lastTapAt = isDouble ? DateTime.fromMillisecondsSinceEpoch(0) : now;
    _lastTapPos = pos;
    return isDouble;
  }

  void _onTapUp(TapUpDetails details) {
    if (widget.imagePath == null) return;
    _focusNode.requestFocus();
    if (widget.activeTool == CanvasTool.crop) return;

    final pos = details.localPosition;
    final hit = hitTestAnnotation(pos);

    // Gene - Nov, 23, 2026: Handle double-click before CanvasTool.select early-return so curved arrows straighten and text annotations open inline editing in any tool mode.
    // Gene - Dec, 26, 2026: support double-tap reset on magnifier target and Shift+Click multi-select toggle
    if (_consumeDoubleTap(pos)) {
      final selected = _selectedAnnotation;
      if (selected != null &&
          selected.tool == CanvasTool.arrow &&
          selected.controlPoint != null &&
          _hitTestAnnotationHandles(pos, selected) == _AnnHandle.curve) {
        _replaceAnnotation(selected.copyWith(controlPoint: null), live: false);
        return;
      }
      if (selected != null &&
          selected.tool == CanvasTool.magnifier &&
          selected.controlPoint != null &&
          _hitTestAnnotationHandles(pos, selected) ==
              _AnnHandle.magnifierTarget) {
        _replaceAnnotation(selected.copyWith(controlPoint: null), live: false);
        return;
      }
      if (hit != null && hit.tool == CanvasTool.text) {
        _setSelection({hit.id}, primary: hit.id);
        _startInlineTextEdit(hit.startPoint ?? pos, existing: hit);
        return;
      }
    }

    if (widget.activeTool == CanvasTool.select) {
      if (_floatingSelectionRect != null &&
          !_floatingSelectionRect!.contains(pos)) {
        // Drops the piece as a movable object, not as pasted pixels — see
        // `_commitFloatingSelection`.
        _commitFloatingSelection();
      }
      // Old:
      // if (hit != null) {
      //   setState(() => _selectedAnnotationId = hit.id);
      //   // Old: widget.onSelectAnnotation?.call(hit);
      //   _notifySelectAnnotation(hit);
      // } else {
      //   setState(() => _selectedAnnotationId = null);
      //   widget.onSelectAnnotation?.call(null);
      // }
      if (_isShiftDown) {
        if (hit != null) {
          final next = Set<String>.from(_selectedAnnotationIds);
          if (!next.remove(hit.id)) {
            next.add(hit.id);
            _setSelection(next, primary: hit.id);
          } else {
            _setSelection(next);
          }
        }
      } else if (hit != null) {
        _setSelection({hit.id}, primary: hit.id);
      } else {
        _setSelection(const <String>{});
      }
      return;
    }

    // Old:
    // if (_consumeDoubleTap(pos)) {
    //   // Double-click a text callout to edit it in place.
    //   if (hit != null && hit.tool == CanvasTool.text) {
    //     setState(() => _selectedAnnotationId = hit.id);
    //     // Old: widget.onSelectAnnotation?.call(hit);
    //     _notifySelectAnnotation(hit);
    //     _startInlineTextEdit(hit.startPoint ?? pos, existing: hit);
    //     return;
    //   }
    // }

    // Fill and the eyedropper act on what is under the cursor, so they run
    // before the fallback below — otherwise clicking a shape with the fill
    // bucket would merely select it.
    if (_tapActsUnderCursorTools.contains(widget.activeTool)) {
      _toolHandler.onTapUp(details, pos);
      return;
    }

    if (hit != null) {
      // Old:
      // setState(() => _selectedAnnotationId = hit.id);
      // // Old: widget.onSelectAnnotation?.call(hit);
      // _notifySelectAnnotation(hit);
      _setSelection({hit.id}, primary: hit.id);
      return;
    }

    _toolHandler.onTapUp(details, pos);
  }

  // ---------------------------------------------------------------------------
  // Inline On-Canvas Text Editing
  // ---------------------------------------------------------------------------

  void _startInlineTextEdit(Offset pos, {Annotation? existing}) {
    setState(() {
      _editingAnnotationId = existing?.id;
      _inlineTextPos = existing?.startPoint ?? pos;
      _inlineTextController.text = existing?.text ?? '';
      _inlineTextController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _inlineTextController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inlineTextFocusNode.requestFocus();
    });
  }

  void _commitInlineText() {
    if (_inlineTextPos == null) return;
    final text = _inlineTextController.text.trim();
    final pos = _inlineTextPos!;
    final editingId = _editingAnnotationId;

    setState(() {
      _inlineTextPos = null;
      _editingAnnotationId = null;
    });

    if (text.isEmpty) {
      if (editingId != null) {
        widget.onAnnotationsUpdated?.call(
          widget.annotations.where((a) => a.id != editingId).toList(),
        );
        // Gene - Dec, 26, 2026: clear both single and multi selection when deleting empty text
        // Old:
        // setState(() => _selectedAnnotationId = null);
        // widget.onSelectAnnotation?.call(null);
        _setSelection(const <String>{});
      }
      _focusNode.requestFocus();
      return;
    }

    if (editingId != null) {
      // Canvas space: `_replaceAnnotation` maps back to image pixels on the way
      // out, so handing it an image-space annotation would scale it twice.
      final existing = _canvasAnnotations
          .where((a) => a.id == editingId)
          .firstOrNull;
      if (existing != null) {
        // Gene - Nov, 23, 2026: Commit edited inline text via live: false so parent checkpoint rebuilds don't wipe _liveAnnotations.
        // Old:
        // _pushHistoryCheckpoint();
        // _replaceAnnotation(existing.copyWith(text: text), live: true);
        _replaceAnnotation(existing.copyWith(text: text), live: false);
      }
    } else {
      final annotation = _buildAnnotationForTool(
        CanvasTool.text,
        pos,
      ).copyWith(text: text, endPoint: null);
      _emitAnnotation(annotation);
      // Gene - Dec, 26, 2026: keep _selectedAnnotationIds synced when adding inline text
      // Old:
      // setState(() => _selectedAnnotationId = annotation.id);
      // // Gene - Nov, 20, 2026: Report screen-space scalars via _notifySelectAnnotation.
      // // Old: widget.onSelectAnnotation?.call(annotation);
      // _notifySelectAnnotation(annotation);
      _setSelection(
        {annotation.id},
        primary: annotation.id,
        extraAllowed: [annotation],
      );
    }
    _focusNode.requestFocus();
  }

  // ---------------------------------------------------------------------------
  // Pixel sampling tools
  // ---------------------------------------------------------------------------

  /// Converts a canvas point into a pixel coordinate of the source image, or
  /// null when the point lies outside the image (in the letterbox area).
  ({int x, int y})? _canvasPointToImagePixel(
    Offset localPos,
    int imgWidth,
    int imgHeight,
  ) {
    // Gene - Dec, 26, 2026: map pixel sampling against framed imageRect when framing is active
    // Old implementation:
    // final rect = RenderService.imageRectInCanvas(
    //   imageSize: Size(imgWidth.toDouble(), imgHeight.toDouble()),
    //   canvasSize: _canvasSize,
    // );
    final fit = _framingFitFor(_canvasSize);
    final rect =
        (fit != null &&
            _baseImage != null &&
            imgWidth == _baseImage!.width &&
            imgHeight == _baseImage!.height)
        ? fit.imageRect
        : RenderService.imageRectInCanvas(
            imageSize: Size(imgWidth.toDouble(), imgHeight.toDouble()),
            canvasSize: _canvasSize,
          );
    if (rect.isEmpty || !rect.contains(localPos)) return null;

    final x = ((localPos.dx - rect.left) / rect.width * imgWidth).round().clamp(
      0,
      imgWidth - 1,
    );
    final y = ((localPos.dy - rect.top) / rect.height * imgHeight)
        .round()
        .clamp(0, imgHeight - 1);
    return (x: x, y: y);
  }

  Future<void> _sampleColorAt(Offset localPos) async {
    img.Image? decoded = _cachedSourceImage;
    if (decoded == null) {
      final path = widget.imagePath;
      if (path == null || !File(path).existsSync()) return;
      try {
        decoded = await compute(
          img.decodeImage,
          await File(path).readAsBytes(),
        );
        if (!mounted) return;
        _cachedSourceImage = decoded;
      } catch (e) {
        debugPrint('Error loading image for sample: $e');
        return;
      }
    }
    if (decoded == null) return;

    final pixelPos = _canvasPointToImagePixel(
      localPos,
      decoded.width,
      decoded.height,
    );
    if (pixelPos == null) return;

    final pixel = decoded.getPixel(pixelPos.x, pixelPos.y);
    final sampled = Color.fromARGB(
      pixel.a.toInt(),
      pixel.r.toInt(),
      pixel.g.toInt(),
      pixel.b.toInt(),
    );
    final hex =
        '#${sampled.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
    await ClipboardService.copyText(hex);
    widget.onSampleColor?.call(sampled);
  }

  Future<ui.Image?> _imageToUiImage(img.Image image) async {
    try {
      final pngBytes = await compute(img.encodePng, image);
      final codec = await ui.instantiateImageCodec(
        Uint8List.fromList(pngBytes),
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (e) {
      debugPrint('Error converting image to ui.Image: $e');
      return null;
    }
  }

  Future<void> _extractFloatingSelection() async {
    if (_hasExtractedSelection) return;
    final origin = _floatingSelectionOriginRect;
    final path = widget.imagePath;
    if (origin == null || path == null || !File(path).existsSync()) return;

    try {
      img.Image? decoded = _cachedSourceImage;
      if (decoded == null) {
        decoded = await compute(
          img.decodeImage,
          await File(path).readAsBytes(),
        );
        if (!mounted) return;
        _cachedSourceImage = decoded;
      }
      if (decoded == null) return;

      final imageRect = _imageRect;
      if (imageRect.isEmpty) return;

      final scaleX = decoded.width / imageRect.width;
      final scaleY = decoded.height / imageRect.height;

      final relLeft = origin.left - imageRect.left;
      final relTop = origin.top - imageRect.top;
      final relRight = origin.right - imageRect.left;
      final relBottom = origin.bottom - imageRect.top;

      final pxX = (relLeft * scaleX).round().clamp(0, decoded.width - 1);
      final pxY = (relTop * scaleY).round().clamp(0, decoded.height - 1);
      final pxW = ((relRight - relLeft) * scaleX).round().clamp(
        1,
        decoded.width - pxX,
      );
      final pxH = ((relBottom - relTop) * scaleY).round().clamp(
        1,
        decoded.height - pxY,
      );

      final beforeFill = widget.onBeforeCanvasFill;
      if (beforeFill != null) await beforeFill();

      final extracted = ImageOperations.cutRegion(
        image: decoded,
        x: pxX,
        y: pxY,
        width: pxW,
        height: pxH,
      );
      if (extracted == null) return;

      final uiImg = await _imageToUiImage(extracted);
      if (!mounted) {
        uiImg?.dispose();
        return;
      }

      // Gene - Nov, 08, 2026: Use _encodePngFast (level: 1) for 4x-6x faster floating selection extraction.
      // Old implementation:
      // final cutBytes = await compute(img.encodePng, decoded);
      final cutBytes = await compute(_encodePngFast, decoded);
      if (!mounted || widget.imagePath != path) return;
      await File(path).writeAsBytes(cutBytes);
      // Targeted eviction only: the gallery thumbnail for this path must
      // refresh, but a global imageCache.clear() would force every other
      // thumbnail to re-decode too — the visible "everything flashes" bug.
      await evictImageFileFromCaches(path);

      setState(() {
        _cutSelectionImage = extracted;
        _floatingSelectionUiImage?.dispose();
        _floatingSelectionUiImage = uiImg;
        _hasExtractedSelection = true;
      });

      await _loadBaseImage();
      // The file just changed underneath the parent, at the same path and the
      // same pixel size, so nothing else tells it. `_deleteFloatingSelection`
      // reaches the bitmap through this method, so it is covered here too.
      if (mounted && widget.onImageBytesChanged != null) {
        _suppressNextRevisionReload = true;
        widget.onImageBytesChanged!.call();
      }
    } catch (e) {
      debugPrint('Error extracting floating selection: $e');
    }
  }

  /// Pastes the floating cut back into the bitmap and clears the selection.
  ///
  /// [toPath] and [throughImageRect] exist for the capture-switch path, which
  /// has to write into the capture the region was cut *out* of — by then
  /// `widget.imagePath` and `_imageRect` already describe the newly selected
  /// capture, and using them would stamp one capture's pixels into another
  /// capture's file. Every other caller wants the live values and passes
  /// neither.
  /// Turns the floating cut into a [CanvasTool.imagePatch] annotation carrying
  /// its own pixels, at the rect it was dropped on.
  ///
  /// Reported through `onAnnotationsLiveUpdated`, which does *not* push an undo
  /// state: the cut already pushed one before it took the pixels out of the
  /// bitmap (see the `onBeforeCanvasFill` call in `_extractFloatingSelection`),
  /// and that snapshot covers the annotation list too. A second push here would
  /// give the user an undo step that removes the patch but leaves the hole.
  Future<void> _dropCutAsObject(Rect rect, img.Image cutImg) async {
    final projection = _projection;
    if (!_canPlaceWrite(projection)) return;

    // Gene - Nov, 08, 2026: Use _encodePngFast (level: 1) for fast imagePatch encoding.
    // Old implementation:
    // final png = await compute(img.encodePng, cutImg);
    final png = await compute(_encodePngFast, cutImg);
    if (!mounted) return;

    final patch = Annotation(
      id: const Uuid().v4(),
      tool: CanvasTool.imagePatch,
      // Unused by the patch painter, which draws pixels — but `color` is
      // required and a transparent one cannot be mistaken for a real choice.
      color: const Color(0x00000000),
      startPoint: rect.topLeft,
      endPoint: rect.bottomRight,
      patchBytes: png,
    ).mappedToImageSpace(projection);

    widget.onAnnotationsLiveUpdated?.call([...widget.annotations, patch]);
    // Selected on arrival, so the piece the user just dropped is the thing the
    // handles are on and one drag moves it again.
    // Gene - Dec, 26, 2026: sync _selectedAnnotationIds when dropping a cut patch
    // Old: if (mounted) setState(() => _selectedAnnotationId = patch.id);
    if (mounted) {
      setState(() {
        _selectedAnnotationId = patch.id;
        _selectedAnnotationIds = {patch.id};
      });
      widget.onSelectedAnnotationIdsChanged?.call({patch.id});
    }
  }

  /// Ends the floating cut.
  ///
  /// On the live capture the piece becomes a [CanvasTool.imagePatch]
  /// annotation carrying its own pixels, so it stays selectable, movable,
  /// resizable and deletable until Flatten bakes it in — Snagit's model.
  /// Dropping a cut used to paste it straight back into the bitmap, which
  /// meant a mis-placed move could only be undone, never nudged.
  ///
  /// [toPath] and [throughImageRect] are the capture-switch path, which has to
  /// write into the capture the region was cut *out* of. That one still pastes
  /// into the file: the annotation list on screen belongs to the capture we
  /// have just moved to, so an object there would attach the pixels to the
  /// wrong image.
  Future<void> _commitFloatingSelection({
    String? toPath,
    Rect? throughImageRect,
  }) async {
    if (!_hasExtractedSelection ||
        _cutSelectionImage == null ||
        _floatingSelectionRect == null) {
      _floatingSelectionUiImage?.dispose();
      if (mounted) {
        setState(() {
          _floatingSelectionUiImage = null;
          _cutSelectionImage = null;
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
          _hasExtractedSelection = false;
        });
      }
      return;
    }

    final isForeignTarget = toPath != null && toPath != widget.imagePath;
    final path = toPath ?? widget.imagePath;
    final currentRect = _floatingSelectionRect!;
    final cutImg = _cutSelectionImage!;
    var wroteBitmap = false;

    try {
      if (!isForeignTarget) {
        await _dropCutAsObject(currentRect, cutImg);
        return;
      }

      // `_cachedSourceImage` tracks whatever the canvas is showing now, which
      // is the wrong bitmap once the target is a capture we have switched
      // away from — decode that file fresh instead, and leave the cache alone.
      img.Image? decoded = isForeignTarget ? null : _cachedSourceImage;
      if (decoded == null && path != null && File(path).existsSync()) {
        decoded = await compute(
          img.decodeImage,
          await File(path).readAsBytes(),
        );
        if (!isForeignTarget) _cachedSourceImage = decoded;
      }
      if (decoded != null && path != null) {
        final imageRect = throughImageRect ?? _imageRect;
        final scaleX = decoded.width / imageRect.width;
        final scaleY = decoded.height / imageRect.height;

        final relLeft = currentRect.left - imageRect.left;
        final relTop = currentRect.top - imageRect.top;
        final relRight = currentRect.right - imageRect.left;
        final relBottom = currentRect.bottom - imageRect.top;

        final dstX = (relLeft * scaleX).round();
        final dstY = (relTop * scaleY).round();
        final dstW = ((relRight - relLeft) * scaleX).round();
        final dstH = ((relBottom - relTop) * scaleY).round();

        ImageOperations.pasteRegion(
          destinationImage: decoded,
          subImage: cutImg,
          dstX: dstX,
          dstY: dstY,
          dstWidth: dstW,
          dstHeight: dstH,
        );

        // Gene - Nov, 08, 2026: Use _encodePngFast (level: 1) for fast floating selection paste.
        // Old implementation:
        // final pasted = await compute(img.encodePng, decoded);
        // await File(path).writeAsBytes(Uint8List.fromList(pasted));
        final pasted = await compute(_encodePngFast, decoded);
        await File(path).writeAsBytes(pasted);
        await evictImageFileFromCaches(path);
        wroteBitmap = true;
      }
    } catch (e) {
      debugPrint('Error committing floating selection: $e');
    } finally {
      _floatingSelectionUiImage?.dispose();
      if (mounted) {
        setState(() {
          _floatingSelectionUiImage = null;
          _cutSelectionImage = null;
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
          _hasExtractedSelection = false;
        });
        await _loadBaseImage();
      }
      // Only when the paste actually reached the file — an early bail or a
      // decode failure leaves the bitmap exactly as the parent already knows
      // it, and a spurious bump would throw away a valid OCR cache.
      if (wroteBitmap && mounted && widget.onImageBytesChanged != null) {
        // The suppression only ever applies to a revision bump for the bitmap
        // on screen. Claiming it for a write into a capture we just left would
        // make the *next* legitimate reload of the current capture a no-op.
        _suppressNextRevisionReload = !isForeignTarget;
        widget.onImageBytesChanged!.call();
      }
    }
  }

  Future<void> _deleteFloatingSelection() async {
    if (_floatingSelectionRect == null) return;
    if (!_hasExtractedSelection) {
      await _extractFloatingSelection();
    }
    _floatingSelectionUiImage?.dispose();
    setState(() {
      _floatingSelectionUiImage = null;
      _cutSelectionImage = null;
      _floatingSelectionRect = null;
      _floatingSelectionOriginRect = null;
      _hasExtractedSelection = false;
    });
  }

  // Gene - Dec, 8, 2026: copy marquee region without cutting a hole in the source image unless cut == true
  // Old implementation:
  // Future<void> _copyFloatingSelectionToClipboard({bool cut = false}) async {
  //   if (_floatingSelectionRect == null) return;
  //   if (!_hasExtractedSelection) {
  //     await _extractFloatingSelection();
  //   }
  //   if (_cutSelectionImage == null) return;
  //
  //   try {
  //     // Gene - Nov, 08, 2026: Use _encodePngFast and copyImageBytesToClipboard directly.
  //     // Old implementation:
  //     // final pngBytes = Uint8List.fromList(
  //     //   await compute(img.encodePng, _cutSelectionImage!),
  //     // );
  //     final pngBytes = await compute(_encodePngFast, _cutSelectionImage!);
  //     final copiedDirect = await ClipboardService.copyImageBytesToClipboard(
  //       pngBytes,
  //     );
  //     if (!copiedDirect) {
  //       final tempDir = Directory.systemTemp;
  //       final tempFile = File(
  //         '${tempDir.path}/snipsnap_sel_${DateTime.now().millisecondsSinceEpoch}.png',
  //       );
  //       await tempFile.writeAsBytes(pngBytes);
  //       await ClipboardService.copyImageToClipboard(tempFile.path);
  //     }
  //
  //     if (cut) {
  //       await _deleteFloatingSelection();
  //     }
  //   } catch (e) {
  //     debugPrint('Error copying selection to clipboard: $e');
  //   }
  // }
  bool get hasActiveRegionSelection => _floatingSelectionRect != null;

  // Gene - Dec, 26, 2026: map framed canvas rects to unframed canvas rects for RenderService.renderCroppedOrExpandedPng and onApplyCrop
  Rect _toUnframedCanvasRect(Rect canvasRect) {
    if (_activeFraming == null) return canvasRect;
    final canvasSize = _canvasSize;
    final imgSize = _imageSize;
    final proj = _projectionFor(canvasSize);
    if (!proj.isValid || imgSize.isEmpty || canvasSize.isEmpty) {
      return canvasRect;
    }
    final unframedProj = CanvasProjection(
      imageSize: imgSize,
      canvasSize: canvasSize,
    );
    if (!unframedProj.isValid) return canvasRect;
    return unframedProj.toCanvasRect(proj.toImageRect(canvasRect));
  }

  @visibleForTesting
  Rect? get activeSelectionCopyRectForTest {
    final rect = _floatingSelectionRect;
    if (rect == null) return null;
    final imageRect = _imageRect;
    final copyRect = imageRect.isEmpty ? rect : rect.intersect(imageRect);
    if (copyRect.width <= 0 || copyRect.height <= 0) return null;
    return _toUnframedCanvasRect(copyRect);
  }

  Future<bool> copyActiveSelectionToClipboard() async {
    if (_floatingSelectionRect == null) return false;
    await _copyFloatingSelectionToClipboard(cut: false);
    return true;
  }

  Future<void> _copyPngBytesWithTempFallback(Uint8List pngBytes) async {
    final copiedDirect = await ClipboardService.copyImageBytesToClipboard(
      pngBytes,
    );
    if (!copiedDirect) {
      final tempDir = Directory.systemTemp;
      final tempFile = File(
        '${tempDir.path}/snipsnap_sel_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await tempFile.writeAsBytes(pngBytes);
      await ClipboardService.copyImageToClipboard(tempFile.path);
    }
  }

  Future<void> _copyFloatingSelectionToClipboard({bool cut = false}) async {
    final rect = _floatingSelectionRect;
    if (rect == null) return;

    if (!cut && !_hasExtractedSelection) {
      final path = widget.imagePath;
      if (path == null || !File(path).existsSync()) return;
      try {
        final imageRect = _imageRect;
        final copyRect = imageRect.isEmpty ? rect : rect.intersect(imageRect);
        if (copyRect.width <= 0 || copyRect.height <= 0) return;

        Uint8List? pngBytes;
        final canvasSize = _canvasSize;
        if (!canvasSize.isEmpty) {
          // Old implementation:
          // final gpuCropped = await RenderService.renderCroppedOrExpandedPng(
          //   imagePath: path,
          //   annotations: widget.annotations,
          //   canvasSize: canvasSize,
          //   cropRectInCanvas: copyRect,
          // );
          final gpuCropped = await RenderService.renderCroppedOrExpandedPng(
            imagePath: path,
            annotations: widget.annotations,
            canvasSize: canvasSize,
            cropRectInCanvas: _toUnframedCanvasRect(copyRect),
          );
          pngBytes = gpuCropped?.bytes;
        }

        if (pngBytes == null) {
          img.Image? decoded = _cachedSourceImage;
          if (decoded == null) {
            decoded = await compute(
              img.decodeImage,
              await File(path).readAsBytes(),
            );
            if (!mounted) return;
            _cachedSourceImage = decoded;
          }
          if (decoded == null || imageRect.isEmpty) return;

          final scaleX = decoded.width / imageRect.width;
          final scaleY = decoded.height / imageRect.height;
          final relLeft = (copyRect.left - imageRect.left).clamp(
            0.0,
            imageRect.width,
          );
          final relTop = (copyRect.top - imageRect.top).clamp(
            0.0,
            imageRect.height,
          );
          final relRight = (copyRect.right - imageRect.left).clamp(
            0.0,
            imageRect.width,
          );
          final relBottom = (copyRect.bottom - imageRect.top).clamp(
            0.0,
            imageRect.height,
          );

          final pxX = (relLeft * scaleX).round().clamp(0, decoded.width - 1);
          final pxY = (relTop * scaleY).round().clamp(0, decoded.height - 1);
          final pxW = ((relRight - relLeft) * scaleX).round().clamp(
            1,
            decoded.width - pxX,
          );
          final pxH = ((relBottom - relTop) * scaleY).round().clamp(
            1,
            decoded.height - pxY,
          );

          final cropped = img.copyCrop(
            decoded,
            x: pxX,
            y: pxY,
            width: pxW,
            height: pxH,
          );
          pngBytes = await compute(_encodePngFast, cropped);
        }

        // Gene - Dec, 8, 2026: guard against null pngBytes before clipboard write
        // Old: if (!mounted) return;
        if (!mounted || pngBytes == null) return;
        await _copyPngBytesWithTempFallback(pngBytes);
        if (!mounted) return;
        setState(() {
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
        });
        widget.onShowMessage?.call('Copied selected region to clipboard!');
      } catch (e) {
        debugPrint('Error copying selection to clipboard: $e');
      }
      return;
    }

    if (!_hasExtractedSelection) {
      await _extractFloatingSelection();
    }
    if (_cutSelectionImage == null) return;

    try {
      final pngBytes = await compute(_encodePngFast, _cutSelectionImage!);
      await _copyPngBytesWithTempFallback(pngBytes);

      if (cut) {
        await _deleteFloatingSelection();
      }
      if (mounted) {
        widget.onShowMessage?.call(
          cut
              ? 'Cut selected region to clipboard!'
              : 'Copied selected region to clipboard!',
        );
      }
    } catch (e) {
      debugPrint('Error copying selection to clipboard: $e');
    }
  }

  Future<void> _performCanvasFloodFill(Offset localPos) async {
    final path = widget.imagePath;
    if (path == null || !File(path).existsSync()) return;
    try {
      // Gene - Nov, 20, 2026: Fast Rust FFI RGBA scanline fill + native ImageIO/WIC PNG write when available (10x-30x faster than Dart decode+fill+encode), with clean Dart isolate fallback.
      var snapshotted = false;
      final beforeFill = widget.onBeforeCanvasFill;

      if (RustImageCore.isAvailable && _baseImage != null) {
        final uiImg = _baseImage!;
        final pixelPos = _canvasPointToImagePixel(
          localPos,
          uiImg.width,
          uiImg.height,
        );
        if (pixelPos == null) return;

        // Gene - Nov, 22, 2026: Request straight (un-premultiplied) RGBA bytes and honor ByteData view bounds before passing pixels to Rust floodFillRgba and PNG encoders.
        // Old implementation:
        // final raw = await uiImg.toByteData(format: ui.ImageByteFormat.rawRgba);
        // if (raw != null && mounted && widget.imagePath == path) {
        //   final argb = widget.activeColor.toARGB32();
        //   final packedRgba =
        //       (((argb >> 16) & 0xFF) << 24) |
        //       (((argb >> 8) & 0xFF) << 16) |
        //       ((argb & 0xFF) << 8) |
        //       ((argb >> 24) & 0xFF);
        //   final rgba = Uint8List.fromList(raw.buffer.asUint8List());
        final raw = await uiImg.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (raw != null && mounted && widget.imagePath == path) {
          final argb = widget.activeColor.toARGB32();
          final packedRgba =
              (((argb >> 16) & 0xFF) << 24) |
              (((argb >> 8) & 0xFF) << 16) |
              ((argb & 0xFF) << 8) |
              ((argb >> 24) & 0xFF);
          final rgba = Uint8List.fromList(
            raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
          );
          // Old order ran beforeFill() before knowing whether any pixel changed or native write succeeded,
          // which risked pushing an extra undo snapshot on fallback. Run pure in-memory fill first.
          final changed = RustImageCore.floodFillRgba(
            rgba: rgba,
            width: uiImg.width,
            height: uiImg.height,
            startX: pixelPos.x,
            startY: pixelPos.y,
            fillRgbaPacked: packedRgba,
            tolerancePercent: widget.fillTolerance,
            opacity: widget.opacity,
            isGlobal: widget.isGlobalFill,
          );
          if (!changed) return;

          if (beforeFill != null) {
            await beforeFill();
            snapshotted = true;
          }
          if (!mounted || widget.imagePath != path) return;

          final savedNatively = await CaptureService.saveRgbaToPng(
            rgba: rgba,
            width: uiImg.width,
            height: uiImg.height,
            targetPath: path,
          );
          if (savedNatively) {
            if (!mounted || widget.imagePath != path) return;
            await evictImageFileFromCaches(path);
            await _loadBaseImage();
            if (mounted && widget.onPerformCanvasFill != null) {
              _suppressNextRevisionReload = true;
              widget.onPerformCanvasFill!.call(localPos);
            }
            return;
          }
        }
      }

      final bytes = await File(path).readAsBytes();
      if (!mounted) return;

      img.Image? decoded = _cachedSourceImage;
      if (decoded == null) {
        decoded = await compute(img.decodeImage, bytes);
        if (!mounted) return;
        _cachedSourceImage = decoded;
      }
      if (decoded == null) return;

      final pixelPos = _canvasPointToImagePixel(
        localPos,
        decoded.width,
        decoded.height,
      );
      if (pixelPos == null) return;

      // Snapshot the pre-fill bitmap *before* it is overwritten for undo (only once across Rust/Dart paths).
      // Old:
      // final beforeFill = widget.onBeforeCanvasFill;
      // if (beforeFill != null) await beforeFill();
      if (!snapshotted && beforeFill != null) {
        await beforeFill();
        snapshotted = true;
      }
      if (!mounted) return;

      // The fill itself runs on a worker isolate: it is a per-pixel walk of the
      // whole bitmap, plus a full PNG re-encode. Both on the UI isolate froze
      // the window for seconds on a large capture.
      final filled = await compute(floodFillPng, (
        pngBytes: bytes,
        startX: pixelPos.x,
        startY: pixelPos.y,
        fillArgb: widget.activeColor.toARGB32(),
        tolerancePercent: widget.fillTolerance,
        opacity: widget.opacity,
        isGlobal: widget.isGlobalFill,
      ));
      // Null means nothing matched the click, so there is nothing to write.
      if (filled == null) return;
      // The capture can be switched while the fill runs; writing now would put
      // one capture's pixels into another capture's file.
      if (!mounted || widget.imagePath != path) return;

      await File(path).writeAsBytes(filled);
      await evictImageFileFromCaches(path);

      await _loadBaseImage();
      if (mounted && widget.onPerformCanvasFill != null) {
        _suppressNextRevisionReload = true;
        widget.onPerformCanvasFill!.call(localPos);
      }
    } catch (e) {
      debugPrint('Error performing flood fill: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Keyboard
  // ---------------------------------------------------------------------------

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    // When typing in the inline text editor, do NOT let character keys, navigation keys,
    // or tool shortcut chords bubble up and switch tools or mutate canvas objects.
    if (_inlineTextPos != null || _inlineTextFocusNode.hasFocus) {
      if (key == LogicalKeyboardKey.escape) {
        _commitInlineText();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (_floatingSelectionRect != null) {
        _deleteFloatingSelection();
        return KeyEventResult.handled;
      }
      // Gene - Dec, 26, 2026: handle Delete/Backspace for both single and multi selection
      // Old:
      // if (_selectedAnnotationId != null) {
      //   _deleteSelectedAnnotation();
      //   return KeyEventResult.handled;
      // }
      if (_selectedAnnotationIds.isNotEmpty || _selectedAnnotationId != null) {
        _deleteSelectedAnnotation();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.escape) {
      if (_floatingSelectionRect != null) {
        _commitFloatingSelection();
        return KeyEventResult.handled;
      }
      // Gene - Dec, 26, 2026: clear multi-select, marquee, and snap guides on Escape
      // Old:
      // setState(() {
      //   _selectedAnnotationId = null;
      //   _activeCropRect = null;
      //   _currentAnnotation = null;
      //   _drawStart = null;
      //   _selectionMarquee = null;
      // });
      // widget.onSelectAnnotation?.call(null);
      setState(() {
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeCropRect = null;
        _currentAnnotation = null;
        _drawStart = null;
        _selectionMarquee = null;
        _multiSelectMarquee = null;
        _activeSnapGuides = const [];
        _groupDragOrigins = const {};
        _groupDragOriginUnionBounds = null;
      });
      widget.onSelectAnnotation?.call(null);
      widget.onSelectedAnnotationIdsChanged?.call(const <String>{});
      widget.onToolSelected?.call(CanvasTool.select);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_floatingSelectionRect != null) {
        _commitFloatingSelection();
        return KeyEventResult.handled;
      }
      if (widget.activeTool == CanvasTool.crop && _activeCropRect != null) {
        _applyCrop();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Gene - Nov, 20, 2026: Support PageUp/PageDown/Home/End/Arrow panning & Cmd+0/1/+/- zoom navigation on long/panoramic captures.
    if (key == LogicalKeyboardKey.pageDown && _canPanView) {
      _panBy(Offset(0, -_viewportSize.height * 0.8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp && _canPanView) {
      _panBy(Offset(0, _viewportSize.height * 0.8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home && _canPanView) {
      _panBy(const Offset(0, 1e6));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end && _canPanView) {
      _panBy(const Offset(0, -1e6));
      return KeyEventResult.handled;
    }

    // Nudge the selection with the arrow keys (Shift jumps 10px); when nothing is selected and zoomed in, arrow keys scroll cleanly.
    final nudges = <LogicalKeyboardKey, Offset>{
      LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight: const Offset(1, 0),
      LogicalKeyboardKey.arrowUp: const Offset(0, -1),
      LogicalKeyboardKey.arrowDown: const Offset(0, 1),
    };
    final nudge = nudges[key];
    if (nudge != null) {
      // Gene - Nov, 20, 2026: Scale arrow-key nudges by 1 / _viewScale so selections nudge 1 screen pixel (10 with Shift).
      // Old: nudge * (_isShiftDown ? 10.0 : 1.0)
      final screenStep = (_isShiftDown ? 10.0 : 1.0) / _viewScale;
      if (_floatingSelectionRect != null) {
        if (!_hasExtractedSelection) {
          _extractFloatingSelection();
        }
        setState(() {
          _floatingSelectionRect = _floatingSelectionRect!.shift(
            nudge * screenStep,
          );
        });
        return KeyEventResult.handled;
      }
      // Gene - Dec, 26, 2026: nudge all selected unlocked annotations
      // Old:
      // if (_selectedAnnotationId != null) {
      //   _nudgeSelectedAnnotation(nudge * screenStep);
      //   return KeyEventResult.handled;
      // }
      if (_selectedCanvasAnnotations.isNotEmpty) {
        _nudgeSelectedAnnotation(nudge * screenStep);
        return KeyEventResult.handled;
      }
      if (_canPanView) {
        final step = _isShiftDown ? 240.0 : 80.0;
        _panBy(-nudge * step);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_isCommandDown) {
      if (key == LogicalKeyboardKey.digit0 ||
          key == LogicalKeyboardKey.numpad0) {
        _fitToScreen();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit1 ||
          key == LogicalKeyboardKey.numpad1) {
        _zoomToActualNativeSize();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.add ||
          key == LogicalKeyboardKey.numpadAdd) {
        _zoomToCentre(
          (_transformationController.value.getMaxScaleOnAxis() * 1.25).clamp(
            _minZoom,
            _effectiveMaxZoom,
          ),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract) {
        _zoomToCentre(
          (_transformationController.value.getMaxScaleOnAxis() / 1.25).clamp(
            _minZoom,
            _effectiveMaxZoom,
          ),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC) {
        if (_floatingSelectionRect != null) {
          _copyFloatingSelectionToClipboard(cut: false);
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.keyX) {
        if (_floatingSelectionRect != null) {
          _copyFloatingSelectionToClipboard(cut: true);
          return KeyEventResult.handled;
        }
      }
      // Gene - Dec, 26, 2026: Cmd/Ctrl+A selects all visible unlocked annotations
      if (key == LogicalKeyboardKey.keyA) {
        // Old:
        // final allIds = _sourceAnnotations
        //     .where((a) => !a.isHidden && !a.isLocked)
        //     .map((a) => a.id)
        //     .toSet();
        // if (_floatingSelectionRect != null && !_hasExtractedSelection) {
        //   setState(() {
        //     _floatingSelectionRect = null;
        //     _floatingSelectionOriginRect = null;
        //     _selectionMarquee = null;
        //   });
        // }
        if (_hasExtractedSelection) {
          unawaited(_commitFloatingSelection());
        } else if (_floatingSelectionRect != null) {
          setState(() {
            _floatingSelectionRect = null;
            _floatingSelectionOriginRect = null;
            _selectionMarquee = null;
          });
        }
        final allIds = _sourceAnnotations
            .where((a) => !a.isHidden && !a.isLocked)
            .map((a) => a.id)
            .toSet();
        _setSelection(allIds);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD) {
        _duplicateSelectedAnnotation();
        return KeyEventResult.handled;
      }
      // Every other Cmd/Ctrl chord belongs to the app-level shortcut handler.
      return KeyEventResult.ignored;
    }

    if (event is KeyRepeatEvent) return KeyEventResult.ignored;

    final toolKeys = <LogicalKeyboardKey, CanvasTool>{
      LogicalKeyboardKey.keyV: CanvasTool.select,
      LogicalKeyboardKey.keyS: CanvasTool.select,
      LogicalKeyboardKey.keyP: CanvasTool.pen,
      LogicalKeyboardKey.keyL: CanvasTool.line,
      LogicalKeyboardKey.keyA: CanvasTool.arrow,
      LogicalKeyboardKey.keyR: CanvasTool.shape,
      LogicalKeyboardKey.keyU: CanvasTool.shape,
      LogicalKeyboardKey.keyH: CanvasTool.highlight,
      LogicalKeyboardKey.keyT: CanvasTool.text,
      LogicalKeyboardKey.keyN: CanvasTool.stepMarker,
      LogicalKeyboardKey.digit1: CanvasTool.stepMarker,
      LogicalKeyboardKey.keyB: CanvasTool.blur,
      LogicalKeyboardKey.keyM: CanvasTool.ruler,
      LogicalKeyboardKey.keyG: CanvasTool.fill,
      LogicalKeyboardKey.keyI: CanvasTool.colorPicker,
      LogicalKeyboardKey.keyC: CanvasTool.crop,
      LogicalKeyboardKey.keyE: CanvasTool.ocr,
      // Gene - Dec, 26, 2026: add O and Z shortcuts for spotlight and magnifier
      LogicalKeyboardKey.keyO: CanvasTool.spotlight,
      LogicalKeyboardKey.keyZ: CanvasTool.magnifier,
    };
    final tool = toolKeys[key];
    if (tool != null) {
      widget.onToolSelected?.call(tool);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  void _applyCrop() {
    final rect = _activeCropRect;
    if (rect == null) return;
    // Gene - Dec, 26, 2026: convert framed crop rect to unframed canvas coords expected by RenderService
    // Old implementation:
    // widget.onApplyCrop?.call(rect);
    widget.onApplyCrop?.call(_toUnframedCanvasRect(rect));
    setState(() {
      _activeCropRect = null;
      _cropRectIsPristine = false;
    });
    widget.onToolSelected?.call(CanvasTool.select);
  }

  // ---------------------------------------------------------------------------
  // Cursor
  // ---------------------------------------------------------------------------

  // Gene - Nov, 23, 2026: Rotate resize cursors by annotation rotation and map endpoint/step handles cleanly.
  // Old:
  // MouseCursor _cursorForHandle(_AnnHandle handle) {
  //   switch (handle) {
  //     case _AnnHandle.topLeft:
  //     case _AnnHandle.bottomRight:
  //       return SystemMouseCursors.resizeUpLeftDownRight;
  //     case _AnnHandle.topRight:
  //     case _AnnHandle.bottomLeft:
  //       return SystemMouseCursors.resizeUpRightDownLeft;
  //     case _AnnHandle.rotate:
  //     case _AnnHandle.curve:
  //       return SystemMouseCursors.grab;
  //     case _AnnHandle.body:
  //       return SystemMouseCursors.move;
  //     case _AnnHandle.none:
  //       return SystemMouseCursors.basic;
  //   }
  // }
  MouseCursor _cursorForHandle(_AnnHandle handle, {double rotation = 0.0}) {
    switch (handle) {
      case _AnnHandle.topLeft:
      case _AnnHandle.bottomRight:
      case _AnnHandle.topRight:
      case _AnnHandle.bottomLeft:
        final baseAngle =
            (handle == _AnnHandle.topLeft || handle == _AnnHandle.bottomRight)
            ? math.pi / 4
            : 3 * math.pi / 4;
        var a = (baseAngle + rotation) % math.pi;
        if (a < 0) a += math.pi;
        if (a < math.pi / 8 || a >= 7 * math.pi / 8) {
          return SystemMouseCursors.resizeLeftRight;
        }
        if (a < 3 * math.pi / 8) {
          return SystemMouseCursors.resizeUpLeftDownRight;
        }
        if (a < 5 * math.pi / 8) {
          return SystemMouseCursors.resizeUpDown;
        }
        return SystemMouseCursors.resizeUpRightDownLeft;
      case _AnnHandle.stepScale:
        return SystemMouseCursors.resizeUpLeftDownRight;
      case _AnnHandle.startPoint:
      case _AnnHandle.endPoint:
      case _AnnHandle.rotate:
      case _AnnHandle.curve:
      // Gene - Dec, 26, 2026: grab cursor for magnifier target handle
      case _AnnHandle.magnifierTarget:
        return SystemMouseCursors.grab;
      case _AnnHandle.body:
        return SystemMouseCursors.move;
      case _AnnHandle.none:
        return SystemMouseCursors.basic;
    }
  }

  void _updateCursor(Offset pos) {
    // Space held over a zoomed-in view (or middle mouse drag): this drag will pan.
    if ((_isPanModifierDown && _canPanView) || _isMiddleMousePanning) {
      final grab = (_isPanningView || _isMiddleMousePanning)
          ? SystemMouseCursors.grabbing
          : SystemMouseCursors.grab;
      if (_cursor != grab) setState(() => _cursor = grab);
      return;
    }

    if (widget.activeTool == CanvasTool.colorPicker) {
      final cached = _cachedSourceImage;
      // Gene - Nov, 20, 2026: Trigger lazy pixel decode on hover if colorPicker is active and buffer is not yet loaded.
      if (cached == null) {
        unawaited(_ensureSourceImageDecoded());
      } else {
        final pixelPos = _canvasPointToImagePixel(
          pos,
          cached.width,
          cached.height,
        );
        if (pixelPos != null) {
          final pixel = cached.getPixel(pixelPos.x, pixelPos.y);
          final color = Color.fromARGB(
            pixel.a.toInt(),
            pixel.r.toInt(),
            pixel.g.toInt(),
            pixel.b.toInt(),
          );
          setState(() {
            _hoverPos = pos;
            _hoverColor = color;
            _hoverPixelPos = pixelPos;
          });
        } else {
          if (_hoverPos != null) setState(() => _hoverPos = null);
        }
      }
    } else {
      if (_hoverPos != null) setState(() => _hoverPos = null);
    }

    MouseCursor next;

    // Gene - Dec, 26, 2026: only probe single-annotation handles when at most one item is selected
    // Old:
    // final selected = _selectedAnnotation;
    final selected = _selectedAnnotationIds.length <= 1
        ? _selectedAnnotation
        : null;
    final handle = selected != null
        ? _hitTestAnnotationHandles(pos, selected)
        : _AnnHandle.none;

    if (handle != _AnnHandle.none) {
      // Old: next = _cursorForHandle(handle);
      next = _cursorForHandle(handle, rotation: selected!.rotation);
    } else if (widget.activeTool == CanvasTool.crop) {
      final crop = _activeCropRect;
      final cropHandle = crop != null
          ? _hitTestCropRect(pos, crop)
          : _CropHandle.none;
      next = switch (cropHandle) {
        _CropHandle.move => SystemMouseCursors.move,
        _CropHandle.topLeft ||
        _CropHandle.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
        _CropHandle.topRight ||
        _CropHandle.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
        _CropHandle.top ||
        _CropHandle.bottom => SystemMouseCursors.resizeUpDown,
        _CropHandle.left ||
        _CropHandle.right => SystemMouseCursors.resizeLeftRight,
        _CropHandle.none => SystemMouseCursors.precise,
      };
    } else if (widget.activeTool == CanvasTool.select) {
      if (_floatingSelectionRect != null) {
        final handle = _hitTestCropRect(pos, _floatingSelectionRect!);
        next = switch (handle) {
          _CropHandle.move => SystemMouseCursors.move,
          _CropHandle.topLeft ||
          _CropHandle.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
          _CropHandle.topRight ||
          _CropHandle.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
          _CropHandle.top ||
          _CropHandle.bottom => SystemMouseCursors.resizeUpDown,
          _CropHandle.left ||
          _CropHandle.right => SystemMouseCursors.resizeLeftRight,
          _CropHandle.none =>
            hitTestAnnotation(pos) != null
                ? SystemMouseCursors.move
                : SystemMouseCursors.precise,
        };
      } else {
        next = hitTestAnnotation(pos) != null
            ? SystemMouseCursors.move
            : SystemMouseCursors.precise;
      }
    } else if (widget.activeTool == CanvasTool.colorPicker ||
        widget.activeTool == CanvasTool.fill) {
      next = SystemMouseCursors.precise;
    } else if (widget.activeTool == CanvasTool.text) {
      next = SystemMouseCursors.text;
    } else {
      next = SystemMouseCursors.precise;
    }

    if (next != _cursor) setState(() => _cursor = next);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (widget.imagePath == null || !_fileExists) {
      return _buildEmptyState();
    }

    final t = SnipTheme.of(context);
    // Gene - Nov, 20, 2026: Floating UI chrome overlays moved to viewport-space outside InteractiveViewer so they never scale with zoom.
    // Old:
    // final selected = _selectedAnnotation;
    // final selectedBounds = selected != null
    //     ? AnnotationRenderer.selectionRect(selected)
    //     : Rect.zero;
    // Resolved once. `imageRect` walks to the render object and refits the
    // bitmap on every read, and this build asked for it seven times a frame.
    final imageRect = _imageRect;
    final nativeImageSize = _baseImage == null
        ? null
        : Size(_baseImage!.width.toDouble(), _baseImage!.height.toDouble());

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: ClipRect(
        child: Stack(
          children: [
            // Solid workspace background (Snagit-style)
            Positioned.fill(child: Container(color: t.canvas)),
            SizedBox.expand(
              child: Listener(
                key: _viewportKey,
                onPointerSignal: _handlePointerSignal,
                // Gene - Nov, 20, 2026: Support middle-mouse drag panning and reset trackpad pan delta on start/cancel.
                onPointerDown: (event) {
                  if ((event.buttons & kMiddleMouseButton) != 0) {
                    _isMiddleMousePanning = true;
                    _focusNode.requestFocus();
                  }
                },
                onPointerMove: (event) {
                  if (_isMiddleMousePanning) {
                    if ((event.buttons & kMiddleMouseButton) != 0) {
                      _panBy(event.delta);
                    } else {
                      _isMiddleMousePanning = false;
                    }
                  }
                },
                onPointerUp: (_) {
                  if (_isMiddleMousePanning) _isMiddleMousePanning = false;
                },
                onPointerCancel: (_) {
                  if (_isMiddleMousePanning) _isMiddleMousePanning = false;
                },
                // Trackpad pan/zoom arrives as its own event family on desktop,
                // never as a scroll signal, so it needs handling of its own:
                // two-finger drag pans, pinch zooms about the gesture's origin.
                onPointerPanZoomStart: (event) {
                  _trackpadPanZoomScale = 1.0;
                  _trackpadPanZoomOrigin = event.localPosition;
                  _trackpadPanLast = Offset.zero;
                },
                onPointerPanZoomUpdate: (event) {
                  final origin = _trackpadPanZoomOrigin ?? event.localPosition;
                  if (event.scale != _trackpadPanZoomScale && event.scale > 0) {
                    _zoomByFactor(event.scale / _trackpadPanZoomScale, origin);
                    _trackpadPanZoomScale = event.scale;
                  }
                  final panDelta = event.localPan - _trackpadPanLast;
                  _trackpadPanLast = event.localPan;
                  if (panDelta != Offset.zero) _panBy(panDelta);
                },
                onPointerPanZoomEnd: (_) {
                  _trackpadPanZoomScale = 1.0;
                  _trackpadPanZoomOrigin = null;
                  _trackpadPanLast = Offset.zero;
                },
                // Gene - Nov, 20, 2026: Removed invalid Listener.onPointerPanZoomCancel parameter (Flutter Listener only defines Start/Update/End).
                // Old:
                // onPointerPanZoomCancel: (_) {
                //   _trackpadPanZoomScale = 1.0;
                //   _trackpadPanZoomOrigin = null;
                //   _trackpadPanLast = Offset.zero;
                // },
                child: InteractiveViewer(
                  transformationController: _transformationController,
                  // Old: maxScale: _maxZoom,
                  maxScale: _effectiveMaxZoom,
                  minScale: _minZoom,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  // Both disabled: this canvas owns every zoom and pan gesture
                  // itself (see `_handlePointerSignal` and the pan-modifier
                  // branch in `_onPanStart`). Leaving either on would put
                  // InteractiveViewer's own recognisers in the arena against
                  // the drawing tools, and double-apply the trackpad gestures
                  // handled above. What is left of it is the clipped Transform
                  // that follows the controller.
                  panEnabled: false,
                  scaleEnabled: false,
                  clipBehavior: Clip.hardEdge,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: RepaintBoundary(
                      key: widget.repaintBoundaryKey,
                      child: Stack(
                        alignment: Alignment.center,
                        clipBehavior: Clip.none,
                        children: [
                          // Checkerboard directly under the image (revealed
                          // under transparent PNG pixels).
                          //
                          // Sized from live constraints rather than
                          // `imageRect`, for the same reason the annotation
                          // layer below uses a LayoutBuilder: `_imageRect`
                          // measures the RepaintBoundary's render box, which
                          // still reports the *previous* layout. On the frame
                          // a resize lands, this layer kept the old geometry
                          // while `RawImage` re-fitted to the new one, so the
                          // checkerboard slid out from under the screenshot
                          // and showed as a transparent band beside it.
                          // Gene - Nov, 20, 2026: Isolated static checkerboard, static base RawImage, committed annotations layer, and active interaction layer into separate RepaintBoundaries for 120fps drawing without re-rasterizing the 5K screenshot or committed markup on every pointer move.
                          // Old implementation:
                          // Positioned.fill(
                          //   child: LayoutBuilder(
                          //     builder: (context, constraints) { ... },
                          //   ),
                          // ),
                          // RawImage(
                          //   image: _baseImage,
                          //   fit: BoxFit.contain,
                          //   filterQuality: FilterQuality.medium,
                          // ),
                          // Gene - Dec, 26, 2026: split framed backdrop/underlay and clipped RawImage into separate RepaintBoundaries while keeping the unframed path unchanged
                          if (_activeFraming != null && _baseImage != null) ...[
                            Positioned.fill(
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final framing = _activeFraming!;
                                  final fit = _framingFitFor(
                                    constraints.biggest,
                                  );
                                  if (fit == null) {
                                    return const SizedBox.shrink();
                                  }
                                  final clipRRect = _scaledContentClipRRect(
                                    fit.layout,
                                    framing,
                                    fit.outerRect.topLeft,
                                    fit.displayScale,
                                  );
                                  return Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      RepaintBoundary(
                                        child: CustomPaint(
                                          painter:
                                              _FramedBackdropUnderlayPainter(
                                                theme: t,
                                                layout: fit.layout,
                                                framing: framing,
                                                outerRect: fit.outerRect,
                                                displayScale: fit.displayScale,
                                                backdropImage: _backdropUiImage,
                                                autoEdgeColor:
                                                    _effectiveEdgeColor,
                                              ),
                                        ),
                                      ),
                                      Positioned.fromRect(
                                        rect: fit.imageRect,
                                        child: RepaintBoundary(
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.only(
                                              topLeft: Radius.circular(
                                                clipRRect.tlRadiusX,
                                              ),
                                              topRight: Radius.circular(
                                                clipRRect.trRadiusX,
                                              ),
                                              bottomLeft: Radius.circular(
                                                clipRRect.blRadiusX,
                                              ),
                                              bottomRight: Radius.circular(
                                                clipRRect.brRadiusX,
                                              ),
                                            ),
                                            child: RawImage(
                                              image: _baseImage,
                                              fit: BoxFit.fill,
                                              filterQuality:
                                                  FilterQuality.medium,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ] else ...[
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final rect =
                                        RenderService.imageRectInCanvas(
                                          imageSize: _imageSize,
                                          canvasSize: constraints.biggest,
                                        );
                                    if (rect.isEmpty) {
                                      return const SizedBox.shrink();
                                    }
                                    // `imageRectInCanvas` always centres the fitted
                                    // rect, so Center reproduces its offset without
                                    // repeating the arithmetic.
                                    return Center(
                                      child: SizedBox(
                                        width: rect.width,
                                        height: rect.height,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withValues(
                                                  alpha: t.isDark ? 0.35 : 0.08,
                                                ),
                                                blurRadius: 10,
                                                offset: const Offset(0, 3),
                                              ),
                                            ],
                                          ),
                                          child: ClipRect(
                                            child: CustomPaint(
                                              painter:
                                                  _SteadyCheckerboardPainter(
                                                    theme: t,
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),

                            // The already-decoded bitmap, not `Image.file`: a
                            // keyed Image.file remounts on every revision bump
                            // and paints nothing until its new decode lands —
                            // the visible flash on fill/crop/undo. `_baseImage`
                            // swaps atomically inside setState, so the old
                            // frame stays up until the new one is ready.
                            // Old:
                            // RepaintBoundary(
                            //   child: RawImage(
                            //     image: _baseImage,
                            //     fit: BoxFit.contain,
                            //     filterQuality: FilterQuality.medium,
                            //   ),
                            // ),
                            // Gene - Dec, 7, 2026: expand RawImage to canvas bounds so small captures scale with BoxFit.contain and match CanvasProjection
                            // RawImage(
                            //   image: _baseImage,
                            //   fit: BoxFit.contain,
                            //   filterQuality: FilterQuality.medium,
                            // ),
                            SizedBox.expand(
                              child: RawImage(
                                image: _baseImage,
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.medium,
                              ),
                            ),
                          ],

                          // Annotations + live preview + selection chrome.
                          //
                          // LayoutBuilder is load-bearing: nothing in this
                          // subtree depends on MediaQuery, so a bare window
                          // resize never rebuilds this widget. Without it the
                          // painter would keep the canvas-space annotations
                          // derived from the *old* viewport while painting at
                          // the new size — precisely the drift this change
                          // exists to remove. It also gives the true canvas
                          // size, which `_canvasSize` cannot during layout.
                          Positioned.fill(
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final fit = _framingFitFor(constraints.biggest);
                                final projection = _projectionFor(
                                  constraints.biggest,
                                );
                                final canvasAnnotations = _canvasAnnotationsFor(
                                  projection,
                                );
                                // Gene - Dec, 26, 2026: collect visible unlocked multi-selected annotations for overlay painting
                                // Old:
                                // Annotation? selectedCanvasAnn;
                                // if (_selectedAnnotationId != null &&
                                //     _selectedAnnotationId !=
                                //         _editingAnnotationId) {
                                //   for (final ann in canvasAnnotations) {
                                //     if (ann.id == _selectedAnnotationId) {
                                //       selectedCanvasAnn = ann;
                                //       break;
                                //     }
                                //   }
                                // }
                                Annotation? selectedCanvasAnn;
                                final multiSelectedCanvasAnns = <Annotation>[];
                                for (final ann in canvasAnnotations) {
                                  if (ann.isHidden ||
                                      ann.isLocked ||
                                      ann.id == _editingAnnotationId) {
                                    continue;
                                  }
                                  if (ann.id == _selectedAnnotationId) {
                                    selectedCanvasAnn = ann;
                                  }
                                  if (_selectedAnnotationIds.contains(ann.id)) {
                                    multiSelectedCanvasAnns.add(ann);
                                  }
                                }
                                // Gene - Dec, 26, 2026: clip committed annotations to the card content RRect when framed while leaving active selection handles unclipped
                                final committedLayer = RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _CommittedAnnotationsPainter(
                                      annotations: canvasAnnotations,
                                      pixelScale: projection.scale,
                                      patchImages: _patchImages,
                                      editingAnnotationId: _editingAnnotationId,
                                      baseImage: _baseImage,
                                      imageRect: projection.isValid
                                          ? projection.imageRect
                                          : null,
                                    ),
                                  ),
                                );
                                final clippedCommittedLayer =
                                    (fit != null && _activeFraming != null)
                                    ? ClipRRect(
                                        clipper: _ContentRRectClipper(
                                          _scaledContentClipRRect(
                                            fit.layout,
                                            _activeFraming!,
                                            fit.outerRect.topLeft,
                                            fit.displayScale,
                                          ),
                                        ),
                                        child: committedLayer,
                                      )
                                    : committedLayer;
                                return MouseRegion(
                                  cursor: _cursor,
                                  onHover: (e) =>
                                      _updateCursor(e.localPosition),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    // Everything except the trackpad's own
                                    // pan/zoom pointer.
                                    //
                                    // `DragGestureRecognizer` treats a
                                    // `PointerPanZoom` sequence as a drag, so a
                                    // two-finger swipe to scroll around a
                                    // zoomed-in capture also drew with whatever
                                    // tool was selected — one stray stroke per
                                    // pan. Those events carry
                                    // `PointerDeviceKind.trackpad`; a click-drag
                                    // on the same trackpad arrives as `mouse`
                                    // and still draws normally.
                                    supportedDevices: const {
                                      PointerDeviceKind.mouse,
                                      PointerDeviceKind.touch,
                                      PointerDeviceKind.stylus,
                                      PointerDeviceKind.invertedStylus,
                                      PointerDeviceKind.unknown,
                                    },
                                    // Report the press position, not the
                                    // position at which the recognizer won
                                    // (the default `start`): every tool
                                    // anchors its origin on `onPanStart`, so
                                    // with `start` a marquee, shape or stroke
                                    // began wherever the first move landed —
                                    // one pointer event past the click, and
                                    // more the faster the hand moved.
                                    dragStartBehavior: DragStartBehavior.down,
                                    onPanStart: _onPanStart,
                                    onPanUpdate: _onPanUpdate,
                                    onPanEnd: _onPanEnd,
                                    onTapUp: _onTapUp,
                                    // Old implementation:
                                    // child: CustomPaint(
                                    //   painter: _AnnotationPainter(
                                    //     annotations: _canvasAnnotationsFor(
                                    //       projection,
                                    //     ),
                                    //     pixelScale: projection.scale,
                                    //     patchImages: _patchImages,
                                    //     currentAnnotation: _currentAnnotation,
                                    //     selectedAnnotationId:
                                    //         _selectedAnnotationId,
                                    //     editingAnnotationId:
                                    //         _editingAnnotationId,
                                    //     baseImage: _baseImage,
                                    //     showHud:
                                    //         _currentAnnotation != null ||
                                    //         _isResizingAnnotation ||
                                    //         _isDraggingAnnotation,
                                    //   ),
                                    // ),
                                    // Old unclipped Stack:
                                    // child: Stack(
                                    //   fit: StackFit.expand,
                                    //   children: [
                                    //     RepaintBoundary(
                                    //       child: CustomPaint(
                                    //         painter:
                                    //             _CommittedAnnotationsPainter(
                                    //               annotations:
                                    //                   canvasAnnotations,
                                    //               pixelScale: projection.scale,
                                    //               patchImages: _patchImages,
                                    //               editingAnnotationId:
                                    //                   _editingAnnotationId,
                                    //               baseImage: _baseImage,
                                    //             ),
                                    //       ),
                                    //     ),
                                    //     RepaintBoundary(
                                    //       child: CustomPaint(
                                    //         painter: _ActiveOverlayPainter( ... ),
                                    //       ),
                                    //     ),
                                    //   ],
                                    // ),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        clippedCommittedLayer,
                                        RepaintBoundary(
                                          child: CustomPaint(
                                            painter: _ActiveOverlayPainter(
                                              theme: t,
                                              pixelScale: projection.scale,
                                              patchImages: _patchImages,
                                              transformationController:
                                                  _transformationController,
                                              currentAnnotation:
                                                  _currentAnnotation,
                                              selectedAnnotation:
                                                  selectedCanvasAnn,
                                              // Gene - Dec, 26, 2026: pass multi-select items, marquee, and snap guides to overlay painter
                                              multiSelectedAnnotations:
                                                  multiSelectedCanvasAnns,
                                              multiSelectMarquee:
                                                  _multiSelectMarquee,
                                              snapGuides: _activeSnapGuides,
                                              baseImage: _baseImage,
                                              imageRect: projection.isValid
                                                  ? projection.imageRect
                                                  : null,
                                              showHud:
                                                  _currentAnnotation != null ||
                                                  _isResizingAnnotation ||
                                                  _isDraggingAnnotation,
                                              hideRotationHandle:
                                                  _isDraggingAnnotation ||
                                                  _isResizingAnnotation,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),

                          // Gene - Dec, 26, 2026: card rim border overlay in its own RepaintBoundary
                          if (_activeFraming != null && _baseImage != null)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: RepaintBoundary(
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      final framing = _activeFraming!;
                                      final fit = _framingFitFor(
                                        constraints.biggest,
                                      );
                                      if (fit == null) {
                                        return const SizedBox.shrink();
                                      }
                                      return CustomPaint(
                                        painter: _FramedCardRimPainter(
                                          layout: fit.layout,
                                          framing: framing,
                                          outerRect: fit.outerRect,
                                          displayScale: fit.displayScale,
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),

                          // Floating Selection Overlay (Marquee / Cut-and-Move)
                          if (widget.activeTool == CanvasTool.select &&
                              (_selectionMarquee != null ||
                                  _floatingSelectionRect != null)) ...[
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: _FloatingSelectionPainter(
                                    theme: t,
                                    transformationController:
                                        _transformationController,
                                    marqueeRect: _selectionMarquee,
                                    floatingRect: _floatingSelectionRect,
                                    floatingImage: _floatingSelectionUiImage,
                                    nativeImageSize: nativeImageSize,
                                    imageRect: imageRect,
                                  ),
                                ),
                              ),
                            ),
                          ],

                          // Gene - Nov, 20, 2026: Zoom-invariant crop painter + viewport-space floating overlays moved outside InteractiveViewer.
                          if (_activeCropRect != null &&
                              _activeCropRect!.width > 0.5 &&
                              _activeCropRect!.height > 0.5) ...[
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: _CropOverlayPainter(
                                    theme: t,
                                    transformationController:
                                        _transformationController,
                                    cropRect: _activeCropRect!,
                                    imageRect: imageRect,
                                    nativeImageSize: nativeImageSize,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Gene - Nov, 20, 2026: Interactive viewport-space tool chrome (Crop bar, Delete chip, Inline text box, OCR marquee, Color loupe) rendered outside InteractiveViewer.
            Positioned.fill(child: _buildViewportToolOverlays(t)),
            // Gene - Nov, 20, 2026: Interactive overlay scrollbars & compact Fit / 1:1 pill for long/panoramic captures.
            if (_baseImage != null)
              Positioned.fill(child: _buildPanoramicNavigationHud(t)),
          ],
        ),
      ),
    );
  }

  // Gene - Nov, 23, 2026: Eliminate double projection in viewport overlays, derive live canvasSize from viewport constraints, and render contextual action pill instead of lone delete chip.
  Widget _buildViewportToolOverlays(SnipTheme t) {
    final hasAnyOverlay =
        _activeCropRect != null ||
        _selectedAnnotationId != null ||
        // Gene - Dec, 8, 2026: show viewport overlay for marquee region action bar
        _floatingSelectionRect != null ||
        _inlineTextPos != null ||
        (widget.activeTool == CanvasTool.ocr && _ocrRegion != null) ||
        (widget.activeTool == CanvasTool.colorPicker &&
            _hoverPos != null &&
            _hoverColor != null);
    if (!hasAnyOverlay) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        if (viewportSize.isEmpty) return const SizedBox.shrink();
        return ValueListenableBuilder<Matrix4>(
          valueListenable: _transformationController,
          builder: (context, matrix, _) {
            final rawScale = matrix.getMaxScaleOnAxis();
            final s = rawScale > 1e-4 ? rawScale : 1.0;

            // Old:
            // final selected = _selectedAnnotation;
            // Annotation? selectedCanvasAnn;
            // double? inlineFontSize;
            // if (_inlineTextPos != null && _editingAnnotationId != null) {
            //   for (final ann in _canvasAnnotations) {
            //     if (ann.id == _editingAnnotationId) {
            //       inlineFontSize = (ann.fontSize * s).clamp(8.0, 160.0);
            //       break;
            //     }
            //   }
            // }
            // if (selected != null && selected.id != _editingAnnotationId) {
            //   final projection = _projectionFor(_canvasSize);
            //   selectedCanvasAnn = selected.mappedToCanvasSpace(projection);
            // }
            final liveCanvasSize = Size(
              viewportSize.width,
              math.max(1.0, viewportSize.height - 40.0),
            );
            final projection = _projectionFor(liveCanvasSize);
            final canvasAnnotations = _canvasAnnotationsFor(projection);
            // Gene - Dec, 26, 2026: hide single-item action bar during magnifierTarget drag or multi-select
            // Old:
            // final isTransforming =
            //     _isDraggingAnnotation ||
            //     _isResizingAnnotation ||
            //     _isRotatingAnnotation ||
            //     _currentAnnHandle == _AnnHandle.curve;
            final isTransforming =
                _isDraggingAnnotation ||
                _isResizingAnnotation ||
                _isRotatingAnnotation ||
                _currentAnnHandle == _AnnHandle.curve ||
                _currentAnnHandle == _AnnHandle.magnifierTarget;

            Annotation? editingCanvasAnn;
            if (_inlineTextPos != null && _editingAnnotationId != null) {
              for (final ann in canvasAnnotations) {
                if (ann.id == _editingAnnotationId) {
                  editingCanvasAnn = ann;
                  break;
                }
              }
            }
            final inlineFontSize = editingCanvasAnn != null
                ? (editingCanvasAnn.fontSize * s).clamp(8.0, 160.0)
                : null;

            Annotation? selectedCanvasAnn;
            if (!isTransforming &&
                _selectedAnnotationIds.length <= 1 &&
                _selectedAnnotationId != null &&
                _selectedAnnotationId != _editingAnnotationId &&
                projection.isValid) {
              for (final ann in canvasAnnotations) {
                if (ann.id == _selectedAnnotationId &&
                    !ann.isHidden &&
                    !ann.isLocked) {
                  selectedCanvasAnn = ann;
                  break;
                }
              }
            }

            Rect? vpCropRect;
            if (_activeCropRect != null &&
                _activeCropRect!.width > 10.0 / s &&
                _activeCropRect!.height > 10.0 / s) {
              vpCropRect = _canvasRectToViewport(_activeCropRect!, matrix);
            }

            Rect? vpSelectedBounds;
            if (selectedCanvasAnn != null) {
              // Old:
              // final rawBounds = AnnotationRenderer.selectionRect(
              //   selectedCanvasAnn,
              //   viewScale: s,
              // );
              final rawBounds = AnnotationRenderer.rotatedSelectionBounds(
                selectedCanvasAnn,
                viewScale: s,
              );
              if (rawBounds != Rect.zero) {
                final projected = _canvasRectToViewport(rawBounds, matrix);
                if (projected.overlaps(Offset.zero & viewportSize)) {
                  vpSelectedBounds = projected;
                }
              }
            }

            // Gene - Dec, 8, 2026: project marquee selection bounds for the Copy/Cut/Delete pill
            Rect? vpFloatingSelectionBounds;
            if (widget.activeTool == CanvasTool.select &&
                _floatingSelectionRect != null &&
                !_isDraggingSelection &&
                _selectionMarquee == null) {
              final projected = _canvasRectToViewport(
                _floatingSelectionRect!,
                matrix,
              );
              if (projected.overlaps(Offset.zero & viewportSize)) {
                vpFloatingSelectionBounds = projected;
              }
            }

            return Stack(
              children: [
                if (widget.activeTool == CanvasTool.ocr &&
                    _ocrRegion != null) ...[
                  () {
                    final vpOcr = _canvasRectToViewport(_ocrRegion!, matrix);
                    return Positioned.fromRect(
                      rect: vpOcr.inflate(1.0),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: t.onActive, width: 2.2),
                          ),
                        ),
                      ),
                    );
                  }(),
                  () {
                    final vpOcr = _canvasRectToViewport(_ocrRegion!, matrix);
                    return Positioned.fromRect(
                      rect: vpOcr,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: t.ink.withValues(alpha: 0.1),
                            border: Border.all(color: t.ink, width: 1.4),
                          ),
                        ),
                      ),
                    );
                  }(),
                ],
                if (vpCropRect != null)
                  _buildCropActionBar(vpCropRect, viewportSize),
                // Old:
                // if (vpSelectedBounds != null)
                //   _buildDeleteChip(vpSelectedBounds, viewportSize),
                if (vpSelectedBounds != null && selectedCanvasAnn != null)
                  _buildSelectionActionBar(
                    t,
                    selectedCanvasAnn,
                    vpSelectedBounds,
                    viewportSize,
                  ),
                // Gene - Dec, 8, 2026: render Copy/Cut/Delete pill below active marquee selection
                if (vpFloatingSelectionBounds != null)
                  _buildFloatingSelectionActionBar(
                    t,
                    vpFloatingSelectionBounds,
                    viewportSize,
                  ),
                if (_inlineTextPos != null)
                  _buildInlineTextEditor(
                    _canvasToViewport(_inlineTextPos!, matrix),
                    viewportSize,
                    inlineFontSize ?? widget.fontSize,
                    editingAnn: editingCanvasAnn,
                    viewScale: s,
                  ),
                if (widget.activeTool == CanvasTool.colorPicker &&
                    _hoverPos != null &&
                    _hoverColor != null)
                  _buildMagnifierLoupe(
                    _canvasToViewport(_hoverPos!, matrix),
                    viewportSize,
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPanoramicNavigationHud(SnipTheme t) {
    return ValueListenableBuilder<Matrix4>(
      valueListenable: _transformationController,
      builder: (context, matrix, _) {
        final viewport = _viewportSize;
        final imgSize = _imageSize;
        if (viewport.isEmpty || imgSize.isEmpty) {
          return const SizedBox.shrink();
        }
        final scale = matrix.getMaxScaleOnAxis();
        // Gene - Dec, 26, 2026: use framed bounds and framed fitScale in panoramic HUD readout
        // Old implementation:
        // final b = computePanoramicBounds(
        //   viewportSize: viewport,
        //   imageSize: imgSize,
        //   scale: scale,
        // );
        // final storage = matrix.storage;
        // final tx = storage[12];
        // final ty = storage[13];
        //
        // final canvasSize = Size(
        //   viewport.width,
        //   math.max(1.0, viewport.height - 40.0),
        // );
        // final fitScale = math.min(
        //   canvasSize.width / imgSize.width,
        //   canvasSize.height / imgSize.height,
        // );
        final b = computePanoramicBounds(
          viewportSize: viewport,
          imageSize: imgSize,
          scale: scale,
          imgRectOverride: _framedPanBounds(viewport),
        );
        final storage = matrix.storage;
        final tx = storage[12];
        final ty = storage[13];

        final canvasSize = Size(
          viewport.width,
          math.max(1.0, viewport.height - 40.0),
        );
        final fit = _framingFitFor(canvasSize);
        final fitScale = fit != null
            ? (fit.imageRect.width / imgSize.width)
            : math.min(
                canvasSize.width / imgSize.width,
                canvasSize.height / imgSize.height,
              );
        final nativePct = fitScale > 0
            ? (scale * fitScale * 100.0).round()
            : 100;
        final isPano = _isPanoramicAspect(imgSize);
        final isZoomed = (scale - 1.0).abs() > 0.02;

        final scaledW = b.imgRect.width * scale;
        final scaledH = b.imgRect.height * scale;
        final showV = b.canPanY && scaledH > viewport.height + 2.0;
        final showH = b.canPanX && scaledW > viewport.width + 2.0;

        const barThickness = 8.0;
        const hitThickness = 14.0;
        final vTrackH = math.max(48.0, viewport.height - (showH ? 28.0 : 16.0));
        final hTrackW = math.max(48.0, viewport.width - (showV ? 28.0 : 16.0));
        final scrollRangeY = math.max(1.0, b.maxTy - b.minTy);
        final scrollRangeX = math.max(1.0, b.maxTx - b.minTx);

        final vThumbH = (vTrackH * (viewport.height / scaledH)).clamp(
          36.0,
          vTrackH,
        );
        final vTravel = math.max(1.0, vTrackH - vThumbH);
        final vProgress = ((b.maxTy - ty) / scrollRangeY).clamp(0.0, 1.0);
        final vThumbTop = vProgress * vTravel;

        final hThumbW = (hTrackW * (viewport.width / scaledW)).clamp(
          36.0,
          hTrackW,
        );
        final hTravel = math.max(1.0, hTrackW - hThumbW);
        final hProgress = ((b.maxTx - tx) / scrollRangeX).clamp(0.0, 1.0);
        final hThumbLeft = hProgress * hTravel;

        return Stack(
          children: [
            if (showV)
              Positioned(
                right: 3,
                top: 8,
                width: hitThickness,
                height: vTrackH,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    final targetProg =
                        ((d.localPosition.dy - vThumbH / 2.0) / vTravel).clamp(
                          0.0,
                          1.0,
                        );
                    final targetTy = b.maxTy - targetProg * scrollRangeY;
                    _panBy(Offset(0, targetTy - ty));
                  },
                  onVerticalDragUpdate: (d) {
                    final deltaTy = -(d.delta.dy / vTravel) * scrollRangeY;
                    _panBy(Offset(0, deltaTy));
                  },
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      width: barThickness,
                      height: vTrackH,
                      decoration: BoxDecoration(
                        color: t.surface.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Stack(
                        children: [
                          Positioned(
                            top: vThumbTop,
                            left: 0,
                            right: 0,
                            height: vThumbH,
                            child: Container(
                              decoration: BoxDecoration(
                                color: t.inkMuted.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: t.border.withValues(alpha: 0.6),
                                  width: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (showH)
              Positioned(
                left: 8,
                bottom: 3,
                width: hTrackW,
                height: hitThickness,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    final targetProg =
                        ((d.localPosition.dx - hThumbW / 2.0) / hTravel).clamp(
                          0.0,
                          1.0,
                        );
                    final targetTx = b.maxTx - targetProg * scrollRangeX;
                    _panBy(Offset(targetTx - tx, 0));
                  },
                  onHorizontalDragUpdate: (d) {
                    final deltaTx = -(d.delta.dx / hTravel) * scrollRangeX;
                    _panBy(Offset(deltaTx, 0));
                  },
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: hTrackW,
                      height: barThickness,
                      decoration: BoxDecoration(
                        color: t.surface.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Stack(
                        children: [
                          Positioned(
                            left: hThumbLeft,
                            top: 0,
                            bottom: 0,
                            width: hThumbW,
                            child: Container(
                              decoration: BoxDecoration(
                                color: t.inkMuted.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: t.border.withValues(alpha: 0.6),
                                  width: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (isPano || isZoomed)
              Positioned(
                left: 12,
                bottom: showH ? 20 : 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: t.surface.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: t.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CanvasQuickChip(
                        label: 'Fit',
                        active: !isZoomed,
                        theme: t,
                        onTap: _fitToScreen,
                      ),
                      const SizedBox(width: 4),
                      _CanvasQuickChip(
                        label: '1:1',
                        active: (nativePct - 100).abs() <= 3 && isZoomed,
                        theme: t,
                        onTap: _zoomToActualNativeSize,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${nativePct.clamp(1, 3200)}% native',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final t = SnipTheme.of(context);

    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 36),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: t.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: t.isDark ? 0.35 : 0.06),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 14,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Image.asset(
                  'assets/images/app_logo.png',
                  fit: BoxFit.cover,
                  errorBuilder: (ctx, err, stack) => ColoredBox(
                    color: t.surfaceRaised,
                    child: Icon(
                      Icons.crop_free_rounded,
                      size: 40,
                      color: t.emphasis,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Welcome to SnipSnap',
              style: TextStyle(
                color: t.ink,
                fontSize: 22,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Capture any screen area or open an existing image to start annotating, framing, and extracting text.',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.inkMuted, fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 20),
            // Gene - Nov, 08, 2026: Upgraded empty state into a Quick Launchpad with clickable action pills for Snip Area, Full Screen, Record Area, Record Screen, Open Image, and Paste Clipboard.
            // Old implementation:
            // Row(
            //   mainAxisAlignment: MainAxisAlignment.center,
            //   children: [
            //     _emptyStatePill(
            //       t,
            //       Icons.crop_free_rounded,
            //       'Snip Area',
            //       'Ctrl+Shift+X',
            //     ),
            //     const SizedBox(width: 8),
            //     _emptyStatePill(
            //       t,
            //       Icons.file_open_rounded,
            //       'Open Image',
            //       Platform.isMacOS ? 'Cmd+O' : 'Ctrl+O',
            //     ),
            //   ],
            // ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _emptyStatePill(
                  t,
                  Icons.crop_free_rounded,
                  'Snip Area',
                  'Ctrl+Shift+X',
                  onTap: widget.onQuickSnipArea,
                ),
                _emptyStatePill(
                  t,
                  Icons.fullscreen_rounded,
                  'Full Screen',
                  Platform.isMacOS ? 'Cmd+Shift+2' : 'Ctrl+Shift+2',
                  onTap: widget.onQuickSnipFull,
                ),
                _emptyStatePill(
                  t,
                  Icons.videocam_rounded,
                  'Record Area',
                  Platform.isMacOS ? 'Cmd+Shift+R' : 'Ctrl+Shift+R',
                  onTap: widget.onQuickRecordArea,
                ),
                _emptyStatePill(
                  t,
                  Icons.fiber_manual_record_rounded,
                  'Record Screen',
                  Platform.isMacOS ? 'Cmd+Shift+7' : 'Ctrl+Shift+7',
                  onTap: widget.onQuickRecordFull,
                ),
                _emptyStatePill(
                  t,
                  Icons.file_open_rounded,
                  'Open Image',
                  Platform.isMacOS ? 'Cmd+O' : 'Ctrl+O',
                  onTap: widget.onQuickOpenFile,
                ),
                _emptyStatePill(
                  t,
                  Icons.content_paste_rounded,
                  'Paste Image',
                  Platform.isMacOS ? 'Cmd+V' : 'Ctrl+V',
                  onTap: widget.onQuickPasteClipboard,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyStatePill(
    SnipTheme t,
    IconData icon,
    String label,
    String shortcut, {
    VoidCallback? onTap,
  }) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: t.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: t.emphasis),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: t.ink,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            shortcut,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: t.inkFaint,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: t.hoverFill,
        onTap: onTap,
        child: content,
      ),
    );
  }

  void _applyCropAspectRatio(double? ratio) {
    final imageRect = _imageRect;
    final current = _activeCropRect ?? imageRect;
    if (ratio == null) {
      setState(() {
        _activeCropRect = imageRect;
        _cropRectIsPristine = false;
      });
      return;
    }
    final center = current.center;
    double w = current.width;
    double h = w / ratio;
    if (h > imageRect.height) {
      h = imageRect.height;
      w = h * ratio;
    }
    if (w > imageRect.width) {
      w = imageRect.width;
      h = w / ratio;
    }
    setState(() {
      _activeCropRect = Rect.fromCenter(center: center, width: w, height: h);
      _cropRectIsPristine = false;
    });
  }

  // Gene - Nov, 20, 2026: Position crop action bar cleanly in viewport coordinates so it never scales or clips off-screen when zoomed.
  // Old: Widget _buildCropActionBar() {
  Widget _buildCropActionBar(Rect cropRect, Size size) {
    final t = SnipTheme.of(context);
    final rawCropRect = _activeCropRect;
    if (rawCropRect == null) return const SizedBox.shrink();

    double barTop = cropRect.bottom + 14;
    if (barTop > size.height - 92) {
      barTop = math.max(12, cropRect.top - 86);
      if (barTop < 12) barTop = math.max(12, cropRect.bottom - 86);
    }
    barTop = barTop.clamp(12.0, math.max(12.0, size.height - 92)).toDouble();
    final barLeft = (cropRect.center.dx - 125)
        .clamp(12.0, math.max(12.0, size.width - 272))
        .toDouble();

    final imageRect = _imageRect;
    final isExpanded =
        rawCropRect.left < imageRect.left - 1 ||
        rawCropRect.top < imageRect.top - 1 ||
        rawCropRect.right > imageRect.right + 1 ||
        rawCropRect.bottom > imageRect.bottom + 1;

    return Positioned(
      left: barLeft,
      top: barTop,
      child: Material(
        color: t.surface,
        elevation: 8,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: t.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: t.surfaceRaised,
                      foregroundColor: t.emphasis,
                      side: BorderSide(color: t.emphasis, width: 1.2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: Text(
                      isExpanded ? 'Apply Expansion' : 'Apply Crop',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    onPressed: _applyCrop,
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.ink,
                      side: BorderSide(color: t.border),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.close_rounded, size: 16),
                    label: const Text('Cancel', style: TextStyle(fontSize: 12)),
                    onPressed: () {
                      setState(() {
                        _activeCropRect = null;
                        _cropRectIsPristine = false;
                      });
                      widget.onToolSelected?.call(CanvasTool.select);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 5),
              // Gene - Nov, 08, 2026: Added aspect ratio presets (Free, 16:9, 4:3, 1:1) and Reset below main Crop actions so the bar remains narrow.
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final preset in const <(String, double?)>[
                    ('Free', null),
                    ('16:9', 16 / 9),
                    ('4:3', 4 / 3),
                    ('1:1', 1.0),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: InkWell(
                        key: ValueKey('crop-ratio-${preset.$1}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _applyCropAspectRatio(preset.$2),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: t.surfaceRaised,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: t.border,
                              width: t.hairline,
                            ),
                          ),
                          child: Text(
                            preset.$1,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: t.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  InkWell(
                    key: const ValueKey('crop-reset-btn'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      setState(() {
                        _activeCropRect = imageRect;
                        _cropRectIsPristine = true;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: t.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: t.border, width: t.hairline),
                      ),
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: t.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Gene - Nov, 23, 2026: Replaced lone top-right delete chip (which collided with corner handle) with a Skeleton-themed contextual action pill anchored cleanly below/above the selected item.
  // Old:
  // Widget _buildDeleteChip(Rect selectedBounds, Size viewportSize) {
  //   final t = SnipTheme.of(context);
  //   final left = (selectedBounds.topRight.dx - 10)
  //       .clamp(4.0, math.max(4.0, viewportSize.width - 28.0))
  //       .toDouble();
  //   final top = (selectedBounds.topRight.dy - 14)
  //       .clamp(4.0, math.max(4.0, viewportSize.height - 28.0))
  //       .toDouble();
  //   return Positioned(
  //     left: left,
  //     top: top,
  //     child: Tooltip(
  //       message: 'Delete selected annotation (Delete / Backspace)',
  //       child: Material(
  //         color: t.danger,
  //         elevation: 4,
  //         shape: const CircleBorder(),
  //         child: InkWell(
  //           customBorder: const CircleBorder(),
  //           onTap: _deleteSelectedAnnotation,
  //           child: Padding(
  //             padding: const EdgeInsets.all(5),
  //             child: Icon(Icons.close_rounded, size: 14, color: t.onDanger),
  //           ),
  //         ),
  //       ),
  //     ),
  //   );
  // }
  // Gene - Dec, 8, 2026: Copy/Cut/Delete floating action bar for active marquee regions
  Widget _buildFloatingSelectionActionBar(
    SnipTheme t,
    Rect vpBounds,
    Size viewportSize,
  ) {
    Widget actionButton({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 450),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(6),
            hoverColor: t.hoverFill,
            onTap: onTap,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Icon(icon, size: 15, color: color ?? t.ink),
            ),
          ),
        ),
      );
    }

    const barHeight = 36.0;
    const estimatedWidth = 3 * 30.0 + 22.0;

    double top = vpBounds.bottom + 12.0;
    if (top + barHeight > viewportSize.height - 10.0) {
      top = vpBounds.top - barHeight - 12.0;
    }
    top = top
        .clamp(8.0, math.max(8.0, viewportSize.height - barHeight - 8.0))
        .toDouble();
    final left = (vpBounds.center.dx - estimatedWidth / 2)
        .clamp(8.0, math.max(8.0, viewportSize.width - estimatedWidth - 8.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        key: const ValueKey('floating-selection-action-bar'),
        color: t.surfaceRaised,
        elevation: 6,
        shadowColor: Colors.black38,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: t.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              actionButton(
                key: const ValueKey('floating-selection-action-copy'),
                icon: Icons.copy_rounded,
                tooltip: 'Copy selected region (Cmd/Ctrl+C)',
                onTap: () => _copyFloatingSelectionToClipboard(cut: false),
              ),
              const SizedBox(width: 2),
              actionButton(
                key: const ValueKey('floating-selection-action-cut'),
                icon: Icons.content_cut_rounded,
                tooltip: 'Cut selected region (Cmd/Ctrl+X)',
                onTap: () => _copyFloatingSelectionToClipboard(cut: true),
              ),
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: t.border,
              ),
              actionButton(
                key: const ValueKey('floating-selection-action-delete'),
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete selected region (Delete / Backspace)',
                color: t.danger,
                onTap: _deleteFloatingSelection,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionActionBar(
    SnipTheme t,
    Annotation selectedAnn,
    Rect vpBounds,
    Size viewportSize,
  ) {
    final canStraighten =
        selectedAnn.tool == CanvasTool.arrow &&
        selectedAnn.controlPoint != null;
    final canResetRotation = selectedAnn.rotation.abs() > 0.005;
    final canEditText = selectedAnn.tool == CanvasTool.text;

    Widget actionButton({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 450),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(6),
            hoverColor: t.hoverFill,
            onTap: onTap,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Icon(icon, size: 15, color: color ?? t.ink),
            ),
          ),
        ),
      );
    }

    final buttons = <Widget>[
      actionButton(
        key: const ValueKey('selection-action-duplicate'),
        icon: Icons.copy_rounded,
        tooltip: 'Duplicate (Cmd/Ctrl+D)',
        onTap: _duplicateSelectedAnnotation,
      ),
      actionButton(
        key: const ValueKey('selection-action-front'),
        icon: Icons.flip_to_front_rounded,
        tooltip: 'Bring to Front',
        onTap: _bringSelectedToFront,
      ),
      actionButton(
        key: const ValueKey('selection-action-back'),
        icon: Icons.flip_to_back_rounded,
        tooltip: 'Send to Back',
        onTap: _sendSelectedToBack,
      ),
      if (canStraighten)
        actionButton(
          key: const ValueKey('selection-action-straighten'),
          icon: Icons.linear_scale_rounded,
          tooltip: 'Straighten Arrow',
          onTap: _straightenSelectedArrow,
        ),
      if (canResetRotation)
        actionButton(
          key: const ValueKey('selection-action-reset-rotation'),
          icon: Icons.rotate_left_rounded,
          tooltip: 'Reset Rotation (0°)',
          onTap: _resetSelectedRotation,
        ),
      if (canEditText)
        actionButton(
          key: const ValueKey('selection-action-edit-text'),
          icon: Icons.edit_rounded,
          tooltip: 'Edit Text (Double-click)',
          onTap: () => _startInlineTextEdit(
            selectedAnn.startPoint ?? Offset.zero,
            existing: selectedAnn,
          ),
        ),
    ];

    const barHeight = 36.0;
    final totalButtonCount = buttons.length + 1;
    final estimatedWidth = totalButtonCount * 30.0 + 22.0;

    double top = vpBounds.bottom + 12.0;
    if (top + barHeight > viewportSize.height - 10.0) {
      final extraTop = AnnotationRenderer.supportsRotation(selectedAnn.tool)
          ? AnnotationRenderer.rotationHandleGap + 14.0
          : 12.0;
      top = vpBounds.top - barHeight - extraTop;
    }
    top = top
        .clamp(8.0, math.max(8.0, viewportSize.height - barHeight - 8.0))
        .toDouble();
    final left = (vpBounds.center.dx - estimatedWidth / 2)
        .clamp(8.0, math.max(8.0, viewportSize.width - estimatedWidth - 8.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        key: const ValueKey('selection-action-bar'),
        color: t.surfaceRaised,
        elevation: 6,
        shadowColor: Colors.black38,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: t.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                buttons[i],
              ],
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: t.border,
              ),
              actionButton(
                key: const ValueKey('selection-action-delete'),
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete selected annotation (Delete / Backspace)',
                color: t.danger,
                onTap: _deleteSelectedAnnotation,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Gene - Nov, 23, 2026: Adopt existing text annotation styling immediately in the inline editor so double-click edits match the canvas without a 1-frame flash.
  // Old: Widget _buildInlineTextEditor() {
  Widget _buildInlineTextEditor(
    Offset vpPos,
    Size viewportSize,
    double editorFontSize, {
    Annotation? editingAnn,
    double viewScale = 1.0,
  }) {
    if (_inlineTextPos == null) return const SizedBox.shrink();

    final t = SnipTheme.of(context);
    final effectiveColor = editingAnn?.color ?? widget.activeColor;
    final effectiveFilled = editingAnn?.fill ?? widget.isFilled;
    final effectiveBg = editingAnn != null
        ? editingAnn.backgroundColor
        : widget.textBackgroundColor;
    final effectiveRadius = editingAnn != null
        ? editingAnn.borderRadius * viewScale
        : widget.borderRadius;
    final showBg = effectiveFilled && effectiveBg != null && effectiveBg.a > 0;
    final frameBg = showBg ? effectiveBg : t.surface;

    final left = (vpPos.dx - 8)
        .clamp(10.0, math.max(10.0, viewportSize.width - 160.0))
        .toDouble();
    final top = (vpPos.dy - 6)
        .clamp(10.0, math.max(10.0, viewportSize.height - 60.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(minWidth: 120, maxWidth: 450),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: frameBg,
            borderRadius: BorderRadius.circular(
              effectiveRadius.clamp(4.0, 16.0),
            ),
            border: Border.all(
              color: t.ringOn(frameBg, backdrop: t.surface),
              width: 2.0,
            ),
            boxShadow: const [
              BoxShadow(
                color: Colors.black38,
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: IntrinsicWidth(
            child: TextField(
              focusNode: _inlineTextFocusNode,
              controller: _inlineTextController,
              autofocus: true,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              style: TextStyle(
                color: effectiveColor,
                fontSize: editorFontSize,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                hintText: 'Type text here...',
                hintStyle: TextStyle(color: t.inkMuted, fontSize: 13),
              ),
              onSubmitted: (_) => _commitInlineText(),
              onTapOutside: (_) => _commitInlineText(),
            ),
          ),
        ),
      ),
    );
  }

  // Old: Widget _buildMagnifierLoupe() {
  Widget _buildMagnifierLoupe(Offset vpPos, Size size) {
    final t = SnipTheme.of(context);
    final color = _hoverColor;
    final pixelPos = _hoverPixelPos;
    final cached = _cachedSourceImage;
    if (_hoverPos == null ||
        color == null ||
        pixelPos == null ||
        cached == null) {
      return const SizedBox.shrink();
    }

    final hex =
        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
    final rgb =
        'RGB(${(color.r * 255).round()}, ${(color.g * 255).round()}, ${(color.b * 255).round()})';

    double left = vpPos.dx + 20;
    double top = vpPos.dy - 120;
    if (left + 120 > size.width) left = vpPos.dx - 120;
    if (top < 10) top = vpPos.dy + 25;

    return Positioned(
      left: left.clamp(10.0, math.max(10.0, size.width - 130)),
      top: top.clamp(10.0, math.max(10.0, size.height - 150)),
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Circular 9x9 Zoom Grid Loupe. The brief names "the loupe
            // frame" itself as an example of chrome that sits on unknown
            // image pixels near the cursor, so — like the crop and
            // floating-selection boundaries, and the OCR marquee — the
            // outer ring is a paired onActive/ink halo rather than a single
            // `ink` ring that could blend into a similarly-toned screenshot
            // region right where the user is about to sample a colour.
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: t.onActive, width: 2.2),
              ),
              child: Center(
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: t.ink, width: 1.6),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black45,
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: CustomPaint(
                      size: const Size(80, 80),
                      painter: _LoupeGridPainter(
                        theme: t,
                        sourceImage: cached,
                        centerPixel: pixelPos,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            // Color readout badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: t.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: t.border),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          // A sampled pixel from a screenshot with an alpha
                          // channel (e.g. a cropped/erased region) can be
                          // translucent — this badge paints it on
                          // t.surfaceRaised, so that's the real backdrop.
                          border: Border.all(
                            color: t.ringOn(color, backdrop: t.surfaceRaised),
                            width: 0.8,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        hex,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                          color: t.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  Text(rgb, style: TextStyle(fontSize: 9, color: t.inkMuted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SteadyCheckerboardPainter extends CustomPainter {
  final SnipTheme theme;

  _SteadyCheckerboardPainter({required this.theme});

  @override
  void paint(Canvas canvas, Size size) {
    const squareSize = 14.0;
    // Neutral, low-contrast panel-on-panel pair in both modes — the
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
  bool shouldRepaint(covariant _SteadyCheckerboardPainter oldDelegate) =>
      oldDelegate.theme != theme;
}

class _CropOverlayPainter extends CustomPainter {
  final Rect cropRect;
  final Rect imageRect;
  final Size? nativeImageSize;
  final SnipTheme theme;
  // Gene - Nov, 20, 2026: Repaint directly from transformationController so crop borders, handles, and pill badge stay 1x screen size when zoomed.
  final TransformationController transformationController;

  _CropOverlayPainter({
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
    // deliberately mode-invariant — see its own doc comment — so the mask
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
      // overlap is only subtracted when it exists — a crop dragged entirely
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

    // 3. Draw original image boundary if cropRect is adjusted — this is the
    // only indicator of where the real image ends and the transparent
    // expansion padding begins, so it is load-bearing, not decorative. It
    // draws whenever cropRect != imageRect, which in practice is mostly the
    // *expansion* case (the crop action bar even labels it "Apply
    // Expansion") — meaning this line typically sits on the checkerboard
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
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) =>
      oldDelegate.cropRect != cropRect ||
      oldDelegate.imageRect != imageRect ||
      oldDelegate.theme != theme ||
      oldDelegate.transformationController != transformationController;
}

class _FloatingSelectionPainter extends CustomPainter {
  final SnipTheme theme;
  final TransformationController transformationController;
  final Rect? marqueeRect;
  final Rect? floatingRect;
  final ui.Image? floatingImage;
  final Size? nativeImageSize;
  final Rect? imageRect;

  // Gene - Nov, 20, 2026: Listen to transformationController so marquee/floating selection borders, dashes, handles, and pill badge stay constant screen size.
  _FloatingSelectionPainter({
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
  // Already unconditional, so a theme change (like every other change) is
  // covered without inspecting `oldDelegate.theme` explicitly.
  bool shouldRepaint(covariant _FloatingSelectionPainter oldDelegate) =>
      oldDelegate.marqueeRect != marqueeRect ||
      oldDelegate.floatingRect != floatingRect ||
      oldDelegate.floatingImage != floatingImage ||
      oldDelegate.nativeImageSize != nativeImageSize ||
      oldDelegate.imageRect != imageRect ||
      oldDelegate.theme != theme ||
      oldDelegate.transformationController != transformationController;
}

// Gene - Nov, 20, 2026: Split monolithic _AnnotationPainter into _CommittedAnnotationsPainter (cached GPU layer) and _ActiveOverlayPainter (120fps live interaction layer).
// Old implementation:
// class _AnnotationPainter extends CustomPainter {
//   final List<Annotation> annotations;
//   final Annotation? currentAnnotation;
//   final String? selectedAnnotationId;
//   final String? editingAnnotationId;
//   final ui.Image? baseImage;
//   final bool showHud;
//   final Map<String, ui.Image> patchImages;
//   final double pixelScale;
//
//   _AnnotationPainter({
//     required this.annotations,
//     required this.pixelScale,
//     required this.patchImages,
//     this.currentAnnotation,
//     this.selectedAnnotationId,
//     this.editingAnnotationId,
//     this.baseImage,
//     this.showHud = false,
//   });
//
//   @override
//   void paint(Canvas canvas, Size size) {
//     final image = baseImage;
//     final imageRect = image == null
//         ? null
//         : RenderService.imageRectInCanvas(
//             imageSize: Size(image.width.toDouble(), image.height.toDouble()),
//             canvasSize: size,
//           );
//
//     final visibleAnnotations = editingAnnotationId != null
//         ? annotations.where((a) => a.id != editingAnnotationId).toList()
//         : annotations;
//
//     AnnotationRenderer.paintAll(
//       canvas,
//       [...visibleAnnotations, ?currentAnnotation],
//       baseImage: image,
//       imageRect: imageRect,
//       pixelScale: pixelScale,
//       patchImages: patchImages,
//     );
//
//     if (selectedAnnotationId != null &&
//         selectedAnnotationId != editingAnnotationId) {
//       for (final ann in annotations) {
//         if (ann.id == selectedAnnotationId) {
//           AnnotationRenderer.paintSelection(canvas, ann);
//           if (showHud) AnnotationRenderer.paintMeasurementHud(canvas, ann);
//           break;
//         }
//       }
//     }
//
//     if (showHud && currentAnnotation != null) {
//       AnnotationRenderer.paintMeasurementHud(canvas, currentAnnotation!);
//     }
//   }
//
//   @override
//   bool shouldRepaint(covariant _AnnotationPainter oldDelegate) {
//     return !listEquals(oldDelegate.annotations, annotations) ||
//         oldDelegate.pixelScale != pixelScale ||
//         oldDelegate.currentAnnotation != currentAnnotation ||
//         oldDelegate.selectedAnnotationId != selectedAnnotationId ||
//         oldDelegate.editingAnnotationId != editingAnnotationId ||
//         oldDelegate.baseImage != baseImage ||
//         oldDelegate.showHud != showHud ||
//         !identical(oldDelegate.patchImages, patchImages);
//   }
// }

class _CommittedAnnotationsPainter extends CustomPainter {
  final List<Annotation> annotations;
  final String? editingAnnotationId;
  final ui.Image? baseImage;
  final Map<String, ui.Image> patchImages;
  final double pixelScale;
  // Gene - Dec, 26, 2026: accept optional framed imageRect so blur/pixelate annotations sample accurately
  final Rect? imageRect;

  _CommittedAnnotationsPainter({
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
    // Old implementation:
    // final imageRect = image == null
    //     ? null
    //     : RenderService.imageRectInCanvas(
    //         imageSize: Size(image.width.toDouble(), image.height.toDouble()),
    //         canvasSize: size,
    //       );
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
  bool shouldRepaint(covariant _CommittedAnnotationsPainter oldDelegate) {
    return !listEquals(oldDelegate.annotations, annotations) ||
        oldDelegate.pixelScale != pixelScale ||
        oldDelegate.editingAnnotationId != editingAnnotationId ||
        oldDelegate.baseImage != baseImage ||
        oldDelegate.imageRect != imageRect ||
        !identical(oldDelegate.patchImages, patchImages);
  }
}

class _ActiveOverlayPainter extends CustomPainter {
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

  _ActiveOverlayPainter({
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
    // Gene - Dec, 26, 2026: paint live spotlight scrim, multi-select outlines, marquee, snap guides, and magnifier target handle
    // Old:
    // if (currentAnnotation == null && selectedAnnotation == null) return;
    // final rawS = transformationController.value.getMaxScaleOnAxis();
    // final viewScale = rawS > 1e-4 ? rawS : 1.0;
    //
    // if (currentAnnotation != null) {
    //   final image = baseImage;
    //   final resolvedImageRect = ...
    //   AnnotationRenderer.paintAll(
    //     canvas,
    //     [currentAnnotation!],
    //     baseImage: image,
    //     imageRect: resolvedImageRect,
    //     pixelScale: pixelScale,
    //     patchImages: patchImages,
    //   );
    // }
    //
    // if (selectedAnnotation != null) {
    //   AnnotationRenderer.paintSelection( ... );
    //   if (showHud) { ... }
    // }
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
  bool shouldRepaint(covariant _ActiveOverlayPainter oldDelegate) {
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

// Gene - Dec, 26, 2026: clippers and painters for framed canvas backdrop, underlay, and rim border
class _ContentRRectClipper extends CustomClipper<RRect> {
  final RRect rrect;

  const _ContentRRectClipper(this.rrect);

  @override
  RRect getClip(Size size) => rrect;

  @override
  bool shouldReclip(covariant _ContentRRectClipper oldClipper) =>
      oldClipper.rrect != rrect;
}

class _FramedBackdropUnderlayPainter extends CustomPainter {
  final SnipTheme theme;
  final FramingLayout layout;
  final CanvasFraming framing;
  final Rect outerRect;
  final double displayScale;
  final ui.Image? backdropImage;
  final Color? autoEdgeColor;

  _FramedBackdropUnderlayPainter({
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
    // Gene - Dec, 26, 2026: keep transparency grid tiles around 12 logical screen px across display scales
    // FramingRenderer.paintBackdrop(
    //   canvas,
    //   outRect,
    //   framing,
    //   backdropImage: backdropImage,
    //   autoEdgeColor: autoEdgeColor,
    //   drawTransparencyGrid: true,
    //   gridTheme: theme,
    // );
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
  bool shouldRepaint(covariant _FramedBackdropUnderlayPainter oldDelegate) {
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

class _FramedCardRimPainter extends CustomPainter {
  final FramingLayout layout;
  final CanvasFraming framing;
  final Rect outerRect;
  final double displayScale;

  _FramedCardRimPainter({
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
  bool shouldRepaint(covariant _FramedCardRimPainter oldDelegate) {
    return oldDelegate.framing != framing ||
        oldDelegate.outerRect != outerRect ||
        oldDelegate.displayScale != displayScale ||
        oldDelegate.layout.cardRect != layout.cardRect ||
        oldDelegate.layout.scaledRim != layout.scaledRim ||
        oldDelegate.layout.scaledRadius != layout.scaledRadius;
  }
}

class _LoupeGridPainter extends CustomPainter {
  final SnipTheme theme;
  final img.Image sourceImage;
  final ({int x, int y}) centerPixel;

  _LoupeGridPainter({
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

        // Grid cell outline — a faint, non-interactive separator between
        // sampled-pixel cells. Kept fixed rather than theme-driven for the
        // same reason as the crop overlay's rule-of-thirds guides: it sits
        // directly on arbitrary sampled image colour, and its job is only to
        // be a barely-visible hint of the grid, not a legible mark.
        canvas.drawRect(
          cellRect,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.12)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5,
        );
      }
    }

    // Center pixel crosshair target — the loupe's one load-bearing mark, so
    // (unlike the grid outline above) it gets the guaranteed-contrast
    // ink/onActive pairing: whichever of the two is near-black or near-white
    // in this mode, the other one is always the opposite, so the crosshair
    // stays visible against any sampled colour underneath.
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
  bool shouldRepaint(covariant _LoupeGridPainter oldDelegate) =>
      oldDelegate.centerPixel.x != centerPixel.x ||
      oldDelegate.centerPixel.y != centerPixel.y ||
      oldDelegate.theme != theme;
}

// Gene - Nov, 20, 2026: Compact quick-zoom chip ("Fit" / "1:1") for the panoramic navigation HUD.
class _CanvasQuickChip extends StatelessWidget {
  final String label;
  final bool active;
  final SnipTheme theme;
  final VoidCallback onTap;

  const _CanvasQuickChip({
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
