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
// Gene - Dec, 26, 2026: import extracted geometry helpers and canvas painters
import 'editor_canvas/canvas_geometry_ops.dart';
import 'editor_canvas/canvas_painters.dart';

part 'editor_canvas/editor_canvas_viewport.dart';
part 'editor_canvas/editor_canvas_overlays.dart';
part 'editor_canvas/editor_canvas_gestures.dart';
part 'editor_canvas/editor_canvas_selection.dart';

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

// Gene - Dec, 26, 2026: moved handle enums and stroke tool constants to editor_canvas/canvas_geometry_ops.dart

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
  // Gene - Dec, 26, 2026: use AnnHandle and CropHandle from canvas_geometry_ops.dart
  // AnnHandle _currentAnnHandle = AnnHandle.none;
  AnnHandle _currentAnnHandle = AnnHandle.none;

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
  CropHandle _currentSelectionHandle = CropHandle.none;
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
  CropHandle _currentCropHandle = CropHandle.none;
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
        _currentAnnHandle != AnnHandle.curve &&
        _currentAnnHandle != AnnHandle.magnifierTarget) {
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
        _currentAnnHandle = AnnHandle.none;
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
        _currentAnnHandle = AnnHandle.none;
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
        _currentAnnHandle == AnnHandle.none &&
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
      _currentCropHandle = CropHandle.none;
      _cropOrigin = null;
      _isDraggingSelection = false;
      _currentSelectionHandle = CropHandle.none;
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

  // Gene - Dec, 26, 2026: moved viewport, image loading, zoom/pan, and projection helpers to editor_canvas/editor_canvas_viewport.dart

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

  List<Annotation>? _canvasAnnotationsCache;
  CanvasProjection? _cachedProjection;
  List<Annotation>? _cachedSource;

  // Gene - Dec, 26, 2026: moved modifier keys and selection helpers to editor_canvas/editor_canvas_gestures.dart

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

  // Gene - Dec, 26, 2026: moved handle hit-testing, write/edit helpers, and crop geometry to editor_canvas/editor_canvas_gestures.dart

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
  // Gene - Dec, 26, 2026: expose setState helper for part extensions
  void _mutate(VoidCallback fn) => setState(fn);

  @override
  void onAnnotationAdded(Annotation annotation) {
    _justAddedAnnotation = annotation;
    _emitAnnotation(annotation);
  }

  // Gene - Dec, 26, 2026: route crop rect update through _mutate
  // void onActiveCropRectChanged(Rect? rect) => setState(() {
  //   _activeCropRect = rect;
  //   _cropRectIsPristine = false;
  // });
  @override
  void onActiveCropRectChanged(Rect? rect) => _mutate(() {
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

  // Gene - Dec, 26, 2026: moved gesture handlers, inline text editing, keyboard shortcuts, and cursor logic to editor_canvas/editor_canvas_gestures.dart

  bool get hasActiveRegionSelection => _floatingSelectionRect != null;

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

  // Gene - Dec, 26, 2026: moved pixel sampling, floating selection, flood fill, and crop apply helpers to editor_canvas/editor_canvas_selection.dart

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
                                              FramedBackdropUnderlayPainter(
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
                                                  SteadyCheckerboardPainter(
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
                                    painter: CommittedAnnotationsPainter(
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
                                        clipper: ContentRRectClipper(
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
                                            painter: ActiveOverlayPainter(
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
                                        painter: FramedCardRimPainter(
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
                                  painter: FloatingSelectionPainter(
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
                                  painter: CropOverlayPainter(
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

  // Gene - Dec, 26, 2026: moved viewport tool overlays, panoramic HUD, and empty state to editor_canvas/editor_canvas_overlays.dart

  // Gene - Dec, 26, 2026: moved _applyCropAspectRatio to editor_canvas/editor_canvas_selection.dart
  // Gene - Dec, 26, 2026: moved crop bar, selection action bars, inline text editor, and magnifier loupe to editor_canvas/editor_canvas_overlays.dart
}

// Gene - Dec, 26, 2026: moved canvas painters, clippers, and quick chip to editor_canvas/canvas_painters.dart
