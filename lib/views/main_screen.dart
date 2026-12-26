import 'dart:async';
import 'dart:io';
// Gene - Dec, 26, 2026: alias dart:ui so ui.Image can be passed to video studio framing
// import 'dart:ui' show AppExitResponse;
import 'dart:ui' as ui show AppExitResponse, Image;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../app_info.dart';
import '../models/annotation.dart';
import '../models/app_shortcut.dart';
// Gene - Dec, 26, 2026: import canvas framing model and preset service for live backdrop studio
import '../models/canvas_framing.dart';
import '../models/capture_item.dart';
// Gene - Dec, 26, 2026: import LastCaptureRegion and Phase 2B services for repeat region and quick-access overlays
import '../models/last_capture_region.dart';
import '../models/tool_properties.dart';
import '../services/batch_export_service.dart';
import '../services/capture_service.dart';
import '../services/clipboard_service.dart';
// Gene - Dec, 01, 2026: Import CrashLogService for lightweight capture breadcrumbs.
import '../services/crash_log_service.dart';
import '../services/database_service.dart';
import '../services/framing_preset_service.dart';
import '../services/last_capture_region_service.dart';
import '../services/ocr/ocr_engine.dart';
import '../services/ocr/ocr_service.dart';
import '../services/ocr_indexer_service.dart';
import '../services/quick_access_overlay_service.dart';
import '../services/render_service.dart';
import '../services/shortcut_service.dart';
import '../services/storage_service.dart';
// Gene - Oct, 22, 2026: Import PdfExportService for PDF export.
import '../services/pdf_export_service.dart';
// Gene - Nov, 20, 2026: Re-enabled panoramic scrolling capture controller and HUD imports.
// Old implementation:
// // Gene - Oct, 30, 2026: Commented out panoramic scrolling imports for beta testing.
// // import '../services/scrolling/scrolling_capture_controller.dart';
// // import 'capture/scrolling_capture_hud.dart';
import '../services/scrolling/scrolling_capture_controller.dart';
import 'capture/scrolling_capture_hud.dart';
import '../services/update/update_controller.dart';
// Gene - Nov, 08, 2026: Added ScreenRecordingController, ImageHeaderParser, and VideoCapturePlayerView imports.
import '../services/screen_recording_controller.dart';
// Gene - Nov, 27, 2026: Import CanvasImageInsert helper for pasting/inserting images onto the active canvas.
import '../utils/annotation_alignment.dart';
import '../utils/canvas_image_insert.dart';
import '../utils/canvas_projection.dart';
// Gene - Nov, 25, 2026: Imported date grouping utility and CaptureHistoryDialog for 7-day tray loading and date-grouped archive browser.
import '../utils/capture_date_group.dart';
import '../utils/capture_tags.dart';
import '../utils/constants.dart';
// Gene - Dec, 26, 2026: import edge sampler for auto-copy framed captures with inset > 0
import '../utils/framing_edge_sampler.dart';
import '../utils/image_eviction.dart';
import '../utils/image_header_parser.dart';
import '../utils/image_operations.dart';
import '../utils/snip_theme.dart';
import 'components/backdrop_panel.dart';
import 'components/canvas_busy_overlay.dart';
import 'components/header_bar.dart';
import 'components/inspector_panel.dart';
import 'components/layers_panel.dart';
import 'components/ocr_result_panel.dart';
import 'components/style_picker.dart';
import 'components/tool_sidebar.dart';
import 'components/update_gate.dart';
import 'dialogs/about_dialog.dart';
import 'dialogs/auto_redact_dialog.dart';
import 'dialogs/batch_export_dialog.dart';
import 'dialogs/capture_history_dialog.dart';
import 'dialogs/save_as_dialog.dart';
import 'dialogs/shortcut_settings_dialog.dart';
import 'dialogs/tag_editor_dialog.dart';
import 'dialogs/user_manual_dialog.dart';
import 'editor_canvas.dart';
import 'gallery_sidebar.dart';
// Gene - Dec, 26, 2026: import Video Studio models, services, and panel
import '../models/video_studio_config.dart';
import '../services/video_studio_export_service.dart';
import '../services/video_studio_storage.dart';
import '../services/video_zoom_engine.dart';
import 'components/video_studio_panel.dart';
import 'video_capture_player_view.dart';

/// Builds the root [ColorScheme] entirely from [t]'s tokens, filling every
/// M3 colour role explicitly rather than deriving one from a seed colour.
///
/// `ColorScheme.fromSeed` cannot be used here: its `SchemeTonalSpot`
/// algorithm hardcodes non-zero chroma for `secondary` (16), `tertiary`
/// (24), and every `*Container`/`outline`/`surfaceContainer*` role
/// *regardless of the seed colour's own chroma* — so even a perfectly
/// neutral seed like [SnipTheme.ink] leaks colour into roles this app never
/// reads directly, but that stock Material widgets do: an `AlertDialog`'s
/// icon defaults to `colorScheme.secondary`, its background to
/// `surfaceContainerHigh`, a `PopupMenuButton`'s highlight to `secondary`,
/// and so on. `copyWith`-ing a handful of roles after `fromSeed` is
/// whack-a-mole against a ~30-role scheme; constructing every role
/// explicitly removes the entire class of leak instead.
///
/// Only [SnipTheme.danger]/[SnipTheme.onDanger] are allowed to carry
/// chroma here — the one sanctioned exception, same as everywhere else in
/// this design language. `test/main_screen_color_scheme_test.dart` asserts
/// every other role stays neutral.
///
/// A top-level function (not a method on [_MainScreenState]) so it is
/// importable and unit-testable without pumping `MainScreen` — which
/// cannot be widget-tested (it builds an `EditorCanvas`, which emits
/// `Image.file`, which hangs `flutter_tester`).
ColorScheme snipColorScheme(SnipTheme t) {
  final brightness = t.isDark ? Brightness.dark : Brightness.light;
  return ColorScheme(
    brightness: brightness,
    primary: t.ink,
    onPrimary: t.onActive,
    primaryContainer: t.activeFill,
    onPrimaryContainer: t.onActive,
    primaryFixed: t.activeFill,
    primaryFixedDim: t.activeFill,
    onPrimaryFixed: t.onActive,
    onPrimaryFixedVariant: t.onActive,
    secondary: t.inkMuted,
    onSecondary: t.surfaceRaised,
    secondaryContainer: t.surfaceRaised,
    onSecondaryContainer: t.ink,
    secondaryFixed: t.surfaceRaised,
    secondaryFixedDim: t.surface,
    onSecondaryFixed: t.ink,
    onSecondaryFixedVariant: t.ink,
    tertiary: t.inkMuted,
    onTertiary: t.surfaceRaised,
    tertiaryContainer: t.surfaceRaised,
    onTertiaryContainer: t.ink,
    tertiaryFixed: t.surfaceRaised,
    tertiaryFixedDim: t.surface,
    onTertiaryFixed: t.ink,
    onTertiaryFixedVariant: t.ink,
    error: t.danger,
    onError: t.onDanger,
    errorContainer: t.danger,
    onErrorContainer: t.onDanger,
    surface: t.surface,
    onSurface: t.ink,
    surfaceDim: t.canvas,
    surfaceBright: t.surfaceRaised,
    surfaceContainerLowest: t.canvas,
    surfaceContainerLow: t.surface,
    surfaceContainer: t.surface,
    surfaceContainerHigh: t.surfaceRaised,
    surfaceContainerHighest: t.surfaceRaised,
    onSurfaceVariant: t.inkMuted,
    outline: t.border,
    outlineVariant: t.border,
    // Deliberately not per-mode: see SnipTheme.scrim's own doc comment.
    shadow: SnipTheme.scrim,
    scrim: SnipTheme.scrim,
    inverseSurface: t.activeFill,
    onInverseSurface: t.onActive,
    inversePrimary: t.onActive,
    // Killed rather than mapped: M3's default elevation overlay tints raised
    // surfaces with `surfaceTint` (normally `primary`), which would wash
    // higher-elevation panels with a visible grey overlay — exactly the kind
    // of unearned visual weight the hairline/flat skeleton language avoids.
    surfaceTint: Colors.transparent,
  );
}

/// The root [ThemeData] for the app's one and only [MaterialApp].
///
/// A top-level function for the same reason [snipColorScheme] is: `MainScreen`
/// cannot be pumped (it builds an `EditorCanvas`, which emits `Image.file`,
/// which hangs `flutter_tester`), so anything that needs testing has to live
/// outside its `State`. `test/dialog_route_theme_test.dart` builds the real
/// app shell out of this plus [SnipThemeScope], and
/// `test/switch_contrast_test.dart` reads [ThemeData.switchTheme] straight
/// out of it.
// Gene - Nov, 20, 2026: Memoized snipThemeData per theme signature so MainScreen.setState() calls do not rebuild ThemeData and GoogleFonts.interTextTheme every frame.
final Map<int, ThemeData> _snipThemeDataCache = <int, ThemeData>{};

// Old implementation:
// ThemeData snipThemeData(SnipTheme t) {
//   return ThemeData(
//     useMaterial3: true,
//     brightness: t.isDark ? Brightness.dark : Brightness.light,
//     scaffoldBackgroundColor: t.canvas,
//     colorScheme: snipColorScheme(t),
//     textTheme: GoogleFonts.interTextTheme(
//       t.isDark ? ThemeData.dark().textTheme : ThemeData.light().textTheme,
//     ).apply(bodyColor: t.ink, displayColor: t.ink),
//     dividerColor: t.border,
//     switchTheme: snipSwitchTheme(t),
//   );
// }
ThemeData snipThemeData(SnipTheme t) {
  final key = Object.hash(
    t.isDark,
    t.canvas,
    t.ink,
    t.surface,
    t.border,
    t.activeFill,
    t.onActive,
  );
  return _snipThemeDataCache.putIfAbsent(key, () {
    return ThemeData(
      useMaterial3: true,
      brightness: t.isDark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: t.canvas,
      colorScheme: snipColorScheme(t),
      textTheme: GoogleFonts.interTextTheme(
        t.isDark ? ThemeData.dark().textTheme : ThemeData.light().textTheme,
      ).apply(bodyColor: t.ink, displayColor: t.ink),
      dividerColor: t.border,
      switchTheme: snipSwitchTheme(t),
    );
  });
}

/// The [Switch] treatment, applied at the root so all four switches in the app
/// (three in `style_picker.dart`, one in `save_as_dialog.dart`) get it — those
/// call sites set only `activeTrackColor`, and everything about the **off**
/// state fell through to `_SwitchDefaultsM3`.
///
/// Those defaults are hostile to this palette. M3 draws the unselected thumb
/// and the track outline in `colorScheme.outline`, and the unselected track in
/// `surfaceContainerHighest` — which [snipColorScheme] maps to [SnipTheme.border]
/// and [SnipTheme.surfaceRaised] respectively. Both are near-invisible hairline
/// tones by design, so the off switch effectively disappeared:
///
/// ```text
///                              light   dark
///   outline vs panel            1.38    1.45   <- the whole control's outline
///   thumb vs track              1.43    1.34   <- the state indicator itself
///   track vs panel              1.04    1.09
/// ```
///
/// This is a regression this branch caused, not a pre-existing wart: before
/// the hand-built 46-role scheme, `outline` was never specified, so it fell
/// back to `onBackground` (`Colors.black`) and the off thumb sat at 4.58:1.
///
/// The replacement follows the skeleton language rather than reaching for a
/// grey plate: **off is a hairline outline with a solid ink thumb; on is the
/// [SnipTheme.activeFill] plate with the thumb knocked out to
/// [SnipTheme.onActive]** — the same inversion every other control in this
/// design uses. The off track is [SnipTheme.surface], i.e. deliberately no
/// fill against the panels these switches actually sit on (the style picker
/// body and the save-as dialog are both `t.surface`); the outline and thumb
/// carry the shape, exactly as with every other resting control here.
///
/// Measured with the same WCAG maths as [SnipTheme.ringOn]
/// (`test/switch_contrast_test.dart` recomputes all of these):
///
/// ```text
///                                        light    dark
///   OFF thumb (ink) vs track             17.79    16.14
///   OFF outline (inkMuted) vs panel       6.46     6.92
///   ON  thumb (onActive) vs track        17.79    16.44
///   ON  track (activeFill) vs panel      17.79    16.14
/// ```
SwitchThemeData snipSwitchTheme(SnipTheme t) {
  return SwitchThemeData(
    thumbColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return t.inkFaint;
      // The inversion: knocked out on the active plate, full ink off it.
      return states.contains(WidgetState.selected) ? t.onActive : t.ink;
    }),
    trackColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) {
        return states.contains(WidgetState.disabled)
            ? t.selectedFill
            : t.activeFill;
      }
      // No fill when off — the outline is the control, per the resting-state
      // convention in SnipTheme.controlDecoration.
      return t.surface;
    }),
    trackOutlineColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.selected)) {
        return states.contains(WidgetState.disabled)
            ? t.selectedFill
            : t.activeFill;
      }
      if (states.contains(WidgetState.disabled)) return t.border;
      // Hover strengthens the hairline, matching controlDecoration's
      // border -> borderStrong hover step.
      return states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.pressed)
          ? t.borderStrong
          : t.inkMuted;
    }),
    trackOutlineWidth: WidgetStatePropertyAll(t.hairline),
  );
}

/// Sentinel mirroring the one in the models so "leave unchanged" stays
/// distinguishable from "clear this colour".
const Object _unsetProperty = Object();

class CanvasSnapshot {
  final Uint8List? imageBytes;
  final List<Annotation> annotations;

  CanvasSnapshot({this.imageBytes, required this.annotations});
}

typedef _OcrResultCb = void Function(OcrResult);

class MainScreen extends StatefulWidget {
  // Gene - Dec, 26, 2026: allow injecting OcrService for auto-redact testing
  final OcrService? ocrService;

  // Old: const MainScreen({super.key});
  const MainScreen({super.key, this.ocrService});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  final CaptureService _captureService = CaptureService();
  final GlobalKey _repaintKey = GlobalKey();
  // Gene - Dec, 8, 2026: key for EditorCanvasState so Copy can export an active marquee region
  final GlobalKey<EditorCanvasState> _editorCanvasKey =
      GlobalKey<EditorCanvasState>();

  // App State
  final List<CaptureItem> _captures = [];
  CaptureItem? _activeCapture;

  List<Annotation> _annotations = [];

  /// Size of the bitmap the editor canvas has decoded, and the file it came
  /// from. The single source of truth for [_activeProjection] — see there.
  ({String path, Size size})? _decodedImage;
  // Gene - Dec, 8, 2026: serialize async base-canvas expansions triggered after patch inserts/moves
  Future<void>? _pendingCanvasExpansion;
  final List<CanvasSnapshot> _undoStack = [];
  final List<CanvasSnapshot> _redoStack = [];
  static const int _maxUndoSteps = 80;

  /// Ceiling on the bitmap pixels the history is allowed to retain.
  ///
  /// The step count alone is not a bound. A snapshot that reversed a crop,
  /// flatten, flood fill or cut carries a full PNG of the capture, so 80 steps
  /// on a 5K screenshot approaches a gigabyte — and `_applyHistorySnapshot`
  /// pushes the *current* bytes onto the opposite stack, so an undo/redo
  /// ping-pong holds two copies. Past this budget the oldest snapshots give up
  /// their pixels but keep their annotation list: the vector history stays
  /// complete, only the bitmap restore for those steps is lost.
  static const int _maxUndoBytes = 256 * 1024 * 1024;
  int _imageRevision = 0;

  /// Bumped by every undo and redo, so the canvas can drop the selection,
  /// marquee and floating cut that described the state just replaced.
  int _historyRevision = 0;

  // Text extraction (OCR)
  // Gene - Dec, 26, 2026: use injected OcrService when provided
  // final OcrService _ocrService = OcrService();
  late final OcrService _ocrService = widget.ocrService ?? OcrService();
  // Gene - Dec, 26, 2026: add OCR indexer service and smart library UI action state
  late final OcrIndexerService _ocrIndexer = OcrIndexerService(
    ocrService: _ocrService,
  );
  bool _autoIndexNewCaptures = true;
  bool _isOpeningHistoryDialog = false;
  bool _isEditingTags = false;
  bool _isBatchDeleting = false;

  /// Null while the result panel is closed. `OcrResult.empty` with no
  /// [_ocrUnavailableReason] is the genuine "ran, found nothing" state.
  OcrResult? _ocrResult;
  bool _isOcrRunning = false;
  String? _ocrUnavailableReason;

  /// Guards against an older extraction landing after a newer one. Region
  /// requests are never cached, so two quick drags really do race.
  int _ocrRequestToken = 0;

  /// Debounces persistence during high-frequency drag updates.
  Timer? _persistDebounce;

  /// The most recent annotation write. `saveCaptureToDb` is two awaits (the
  /// capture row, then its annotation rows), so anything that must observe a
  /// consistent database — deleting the capture, quitting the app — awaits
  /// this first instead of racing the second half; see [_flushPersist].
  Future<void>? _lastPersist;

  /// Collapses a burst of property-slider edits into one undo step.
  String? _propertyUndoAnnotationId;
  DateTime _propertyUndoAt = DateTime.fromMillisecondsSinceEpoch(0);

  CanvasTool _activeTool = CanvasTool.select;
  CanvasTool _previousToolBeforeEyedropper = CanvasTool.pen;

  void _setActiveTool(CanvasTool tool) {
    if (tool == CanvasTool.colorPicker) {
      if (_activeTool != CanvasTool.colorPicker &&
          _activeTool != CanvasTool.select) {
        _previousToolBeforeEyedropper = _activeTool;
      }
    }
    setState(() => _activeTool = tool);
  }

  final Map<CanvasTool, ToolProperties> _toolPropertiesMap =
      ToolProperties.createDefaults();
  double _zoomScale = 1.0;
  // Gene - Nov, 20, 2026: Dynamic upper zoom limit computed by EditorCanvas for long panoramic captures.
  double _maxZoomScale = 4.0;
  int _stepCounter = 1;
  bool _isSidebarOpen = true;
  bool _isPropertiesOpen = true;
  bool _isCapturing = false;
  // Gene - Nov, 20, 2026: Re-enabled scrolling capture controller and completion tracker.
  // Old implementation:
  // // Gene - Oct, 30, 2026: Commented out scrolling capture controller and completion tracker while switched off for beta testing.
  // // ScrollingCaptureController? _scrollingController;
  // // Completer<String?>? _scrollingCompleter;
  ScrollingCaptureController? _scrollingController;
  Completer<String?>? _scrollingCompleter;
  bool _darkMode = true;

  /// Caption for the progress overlay shown over the canvas, or null when
  /// idle. Driven only by [_runBusy].
  String? _busyMessage;

  /// Fires [_busyGrace] after a long operation starts, unless it finished
  /// first. Held so [_runBusy] and [dispose] can cancel it.
  Timer? _busyTimer;

  /// The resolved theme for the current [_darkMode] state.
  ///
  /// `MainScreen` is the widget that *establishes* [SnipThemeScope] — its
  /// `build()` constructs and returns it (see below). That means this
  /// State's own [context] sits above, not below, that scope:
  /// `SnipTheme.of(context)` walks context's ancestors, and there is no
  /// SnipThemeScope among them (`lib/main.dart` hands `MainScreen` straight
  /// to `runApp`, so this State's context has no ancestors worth speaking
  /// of) — it would never see the scope this same build() call mounts
  /// beneath it. So every chrome read that
  /// belongs to main_screen.dart itself is forced through [SnipTheme.forMode],
  /// hoisted here once rather than repeating the ternary at each call site.
  ///
  /// Any *descendant* widget — HeaderBar, ToolSidebar, StylePicker, the
  /// dialogs, GallerySidebar, OcrResultPanel, EditorCanvas (Tasks 3-6) — is
  /// mounted with its own BuildContext genuinely inside the scope this
  /// build() constructs, and should read via `SnipTheme.of(context)` instead.
  SnipTheme get _theme =>
      SnipTheme.forMode(_darkMode ? SnipThemeMode.dark : SnipThemeMode.light);

  // Gene - Dec, 26, 2026: live backdrop studio state and helpers
  InspectorTab _inspectorTab = InspectorTab.style;
  List<FramingPreset> _customFramingPresets = const [];
  CanvasFraming? _defaultCaptureFraming;
  Color? _activeSampledEdgeColor;
  bool _backdropImageMissing = false;
  bool _pendingLegacyFramingSave = false;

  CanvasFraming get _activeFraming =>
      _activeCapture?.framing ?? CanvasFraming.defaults;
  bool get _hasActiveFraming => _activeCapture?.framing?.enabled == true;
  bool get _applyDefaultFramingToNewCaptures =>
      _defaultCaptureFraming?.enabled == true;

  String? _selectedAnnotationId;
  // Gene - Dec, 26, 2026: track multi-select IDs alongside primary selection
  Set<String> _selectedAnnotationIds = <String>{};

  Set<String> get _effectiveSelectedIds => {
    ..._selectedAnnotationIds,
    ?_selectedAnnotationId,
  };

  Annotation? get _selectedAnnotation {
    if (_selectedAnnotationId == null) return null;
    for (final a in _annotations) {
      if (a.id == _selectedAnnotationId) return a;
    }
    return null;
  }

  ToolProperties get _currentToolProperties {
    final targetTool = _selectedAnnotation?.tool ?? _activeTool;
    // Defensive fallback: `_toolPropertiesMap` is seeded with every
    // `CanvasTool` by `ToolProperties.createDefaults()`, so this branch is
    // never actually reached. The colour is chrome-adjacent rather than
    // annotation data, so it reads from the theme like everything else here.
    final t = _theme;
    return _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);
  }

  // Gene - Dec, 26, 2026: extend _updateActiveToolProperty for spotlight/magnifier and multi-select batch edits
  void _updateActiveToolProperty({
    Color? activeColor,
    double? strokeWidth,
    double? opacity,
    double? fontSize,
    bool? isFilled,
    Object? textBackgroundColor = _unsetProperty,
    Object? fillColor = _unsetProperty,
    double? borderRadius,
    ShapeKind? shapeKind,
    LineStyle? lineStyle,
    BlurType? blurType,
    double? blurStrength,
    bool? hasShadow,
    bool? isDoubleArrow,
    double? fillTolerance,
    bool? isGlobalFill,
    double? magnification,
    double? dimOpacity,
    bool syncOnly = false,
  }) {
    final selectedAnn = _selectedAnnotation;
    final targetTool = selectedAnn?.tool ?? _activeTool;
    final effectiveIds = _effectiveSelectedIds;
    final isMultiSelect = effectiveIds.length >= 2;

    if (!syncOnly) {
      if (isMultiSelect) {
        final hasUnlocked = _annotations.any(
          (a) => effectiveIds.contains(a.id) && !a.isLocked,
        );
        // Gene - Dec, 26, 2026: skip undo snapshot on multi-select edits that don't change any annotation
        final editsMultiProp =
            activeColor != null ||
            opacity != null ||
            strokeWidth != null ||
            hasShadow != null;
        // Old: if (hasUnlocked) {
        if (editsMultiProp && hasUnlocked) {
          final sorted = effectiveIds.toList()..sort();
          _pushPropertyUndoState(sorted.join(','));
        }
      } else if (selectedAnn != null && !selectedAnn.isLocked) {
        _pushPropertyUndoState(selectedAnn.id);
      }
    }

    var changed = false;
    setState(() {
      final t = _theme;
      final currentProps =
          _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);

      _toolPropertiesMap[targetTool] = currentProps.copyWith(
        activeColor: activeColor,
        strokeWidth: strokeWidth,
        opacity: opacity,
        fontSize: fontSize,
        isFilled: isFilled,
        textBackgroundColor: textBackgroundColor,
        fillColor: fillColor,
        borderRadius: borderRadius,
        shapeKind: shapeKind,
        lineStyle: lineStyle,
        blurType: blurType,
        blurStrength: blurStrength,
        hasShadow: hasShadow,
        isDoubleArrow: isDoubleArrow,
        fillTolerance: fillTolerance,
        isGlobalFill: isGlobalFill,
        magnification: magnification,
        dimOpacity: dimOpacity,
      );

      if (syncOnly || effectiveIds.isEmpty) return;

      final indices = <int>[
        for (var i = 0; i < _annotations.length; i++)
          if (effectiveIds.contains(_annotations[i].id) &&
              !_annotations[i].isLocked)
            i,
      ];
      if (indices.isEmpty) return;

      _annotations = List<Annotation>.of(_annotations);
      for (final idx in indices) {
        changed = true;
        if (isMultiSelect) {
          _annotations[idx] = _annotations[idx]
              .copyWith(
                color: activeColor,
                opacity: opacity,
                hasShadow: hasShadow,
              )
              .withCanvasSpaceScalars(
                _activeProjection,
                strokeWidth: strokeWidth,
                viewScale: _zoomScale,
              );
        } else {
          _annotations[idx] = _annotations[idx]
              .copyWith(
                color: activeColor,
                opacity: opacity,
                fill: isFilled,
                backgroundColor: textBackgroundColor,
                fillColor: fillColor,
                shapeKind: shapeKind,
                lineStyle: lineStyle,
                blurType: blurType,
                hasShadow: hasShadow,
                isDoubleArrow: isDoubleArrow,
                magnification: magnification,
                dimOpacity: dimOpacity,
              )
              .withCanvasSpaceScalars(
                _activeProjection,
                strokeWidth: strokeWidth,
                fontSize: fontSize,
                borderRadius: borderRadius,
                blurStrength: blurStrength,
                viewScale: _zoomScale,
              );
        }
      }
    });

    if (changed) {
      _syncCurrentCaptureAnnotations();
    }
  }
  // Old _updateActiveToolProperty preserved below:
  // void _updateActiveToolProperty({
  //   Color? activeColor,
  //   double? strokeWidth,
  //   double? opacity,
  //   double? fontSize,
  //   bool? isFilled,
  //   Object? textBackgroundColor = _unsetProperty,
  //   Object? fillColor = _unsetProperty,
  //   double? borderRadius,
  //   ShapeKind? shapeKind,
  //   LineStyle? lineStyle,
  //   BlurType? blurType,
  //   double? blurStrength,
  //   bool? hasShadow,
  //   bool? isDoubleArrow,
  //   double? fillTolerance,
  //   bool? isGlobalFill,
  //   bool syncOnly = false,
  // }) {
  //   final selectedAnn = _selectedAnnotation;
  //   final targetTool = selectedAnn?.tool ?? _activeTool;
  //
  //   if (!syncOnly && selectedAnn != null) {
  //     _pushPropertyUndoState(selectedAnn.id);
  //   }
  //
  //   setState(() {
  //     final t = _theme;
  //     final currentProps =
  //         _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);
  //
  //     _toolPropertiesMap[targetTool] = currentProps.copyWith(
  //       activeColor: activeColor,
  //       strokeWidth: strokeWidth,
  //       opacity: opacity,
  //       fontSize: fontSize,
  //       isFilled: isFilled,
  //       textBackgroundColor: textBackgroundColor,
  //       fillColor: fillColor,
  //       borderRadius: borderRadius,
  //       shapeKind: shapeKind,
  //       lineStyle: lineStyle,
  //       blurType: blurType,
  //       blurStrength: blurStrength,
  //       hasShadow: hasShadow,
  //       isDoubleArrow: isDoubleArrow,
  //       fillTolerance: fillTolerance,
  //       isGlobalFill: isGlobalFill,
  //     );
  //
  //     if (syncOnly || _selectedAnnotationId == null) return;
  //
  //     final idx = _annotations.indexWhere((a) => a.id == _selectedAnnotationId);
  //     if (idx == -1) return;
  //     _annotations = List<Annotation>.of(_annotations);
  //     _annotations[idx] = _annotations[idx]
  //         .copyWith(
  //           color: activeColor,
  //           opacity: opacity,
  //           fill: isFilled,
  //           backgroundColor: textBackgroundColor,
  //           fillColor: fillColor,
  //           shapeKind: shapeKind,
  //           lineStyle: lineStyle,
  //           blurType: blurType,
  //           hasShadow: hasShadow,
  //           isDoubleArrow: isDoubleArrow,
  //         )
  //         .withCanvasSpaceScalars(
  //           _activeProjection,
  //           strokeWidth: strokeWidth,
  //           fontSize: fontSize,
  //           borderRadius: borderRadius,
  //           blurStrength: blurStrength,
  //           viewScale: _zoomScale,
  //         );
  //   });
  //
  //   if (!syncOnly && _selectedAnnotationId != null) {
  //     _syncCurrentCaptureAnnotations();
  //   }
  // }

  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();

  /// Handed to the [MaterialApp] below, and the **only** context this State
  /// may pass to `showDialog`.
  ///
  /// This State's own `context` is above the MaterialApp that `build()`
  /// mounts (same reason [_theme] exists), so it has neither a Navigator nor
  /// MaterialLocalizations among its ancestors — `showDialog(context:
  /// context)` asserts `No MaterialLocalizations found` before it ever
  /// reaches the navigator lookup. The navigator's own context sits *inside*
  /// the MaterialApp and *inside* [SnipThemeScope], which is exactly what a
  /// dialog route needs: `showDialog` pushes onto
  /// `Navigator.of(context, rootNavigator: true)`, and now that `main.dart`
  /// no longer stacks a second MaterialApp above this one, that root
  /// navigator *is* this one — below the scope, so every dialog's
  /// `SnipTheme.of(context)` resolves and every dialog's `Theme.of(context)`
  /// is [snipThemeData] rather than a stock M3 baseline.
  ///
  /// Both halves are load-bearing; `test/dialog_route_theme_test.dart` pins
  /// each one failing on its own.
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  /// The dialog-safe context — see [_navigatorKey]. Null only before the
  /// first frame, which no dialog trigger can precede.
  BuildContext? get _dialogContext => _navigatorKey.currentContext;

  Map<AppShortcutAction, CustomShortcut> _shortcuts =
      ShortcutService.getDefaultShortcuts();

  /// User-saved custom colours, shown as extra swatches in every colour
  /// palette (fill bucket included) and persisted across sessions.
  List<Color> _savedColors = [];
  static const int _maxSavedColors = 18;

  /// Releases the OS-wide hotkeys on quit. They die with the process today, so
  /// this is insurance rather than a fix — it stops being insurance the moment
  /// the app grows a background or menu-bar mode.
  ///
  /// Registered after the first frame rather than in `initState`, so that it
  /// sits *behind* the canvas's own exit listener in the observer list: the
  /// framework runs exit observers in registration order, and this one has to
  /// flush the write that the canvas's commit of an in-flight cut produces.
  AppLifecycleListener? _lifecycleListener;

  /// Update-checker state, shared by the [UpdateGate] around the root
  /// Scaffold (startup check + dialog) and the header's check button.
  final UpdateController _updateController = UpdateController();

  // Gene - Nov, 08, 2026: Added ScreenRecordingController and auto-copy after capture preference.
  late final ScreenRecordingController _recordingController;
  // Gene - Dec, 26, 2026: own last-region and quick-access overlay services for Phase 2B
  final LastCaptureRegionService _lastRegionService =
      LastCaptureRegionService();
  late final QuickAccessOverlayService _quickAccessOverlayService =
      QuickAccessOverlayService(captureService: _captureService);
  bool _autoCopyAfterCapture = false;
  // Gene - Dec, 01, 2026: Show the blocking Screen Recording modal at most once per launch so subsequent clicks stay non-intrusive.
  bool _permissionDialogShownThisLaunch = false;
  // Gene - Nov, 13, 2026: Per-video edit undo history for non-destructive Snagit Cut/Trim with 1-click Undo / Restore Original.
  final Map<String, List<({String filePath, int durationMs})>>
  _videoEditUndoStacks = {};
  // Gene - Dec, 26, 2026: Video Studio sidecar state, export progress, and backdrop image lifecycle
  late final VideoStudioExportService _videoStudioExportService =
      VideoStudioExportService(captureService: _captureService);
  VideoStudioConfig _activeVideoStudioConfig = VideoStudioConfig.empty;
  // Gene - Dec, 26, 2026: track active video companion webcam file path
  String? _activeVideoWebcamPath;
  String? _selectedZoomSegmentId;
  int _activeVideoPositionMs = 0;
  double? _videoExportProgress;
  bool _isVideoStudioPanelOpen = true;
  Timer? _videoStudioSaveDebounce;
  int _videoExportGeneration = 0;
  bool _videoExportCancelled = false;
  ui.Image? _videoBackdropImage;
  String? _videoBackdropImagePath;
  int _videoBackdropLoadToken = 0;
  // Gene - Nov, 20, 2026: Paginated gallery DB tracking state for two-phase startup and lazy scroll loading.
  // Gene - Nov, 25, 2026: Added 7-day history cutoff and older captures count for date-grouped tray and archive browsing.
  static const int _historyPageSize = 30;
  int _historyDbOffset = 0;
  bool _hasMoreHistory = true;
  bool _isLoadingMoreHistory = false;
  DateTime _recentHistoryCutoff = recentHistoryCutoff();
  int _olderCapturesCount = 0;

  @override
  void initState() {
    super.initState();
    // Gene - Nov, 20, 2026: Removed root MainScreen.setState() from _recordingController listener (HeaderBar now wraps itself in ListenableBuilder) and coalesced startup preference loads into _loadInitialPreferences().
    // Old implementation:
    // _recordingController =
    //     ScreenRecordingController(
    //       captureService: _captureService,
    //       onRecordingCompleted: _handleRecordingCompleted,
    //       onRecordingCancelled: () {
    //         unawaited(_captureService.setMainWindowVisible(true));
    //         if (mounted) _showToast('Screen recording cancelled');
    //       },
    //       onRecordingFailed: (errMsg) {
    //         unawaited(_captureService.setMainWindowVisible(true));
    //         if (mounted) {
    //           _showToast(errMsg ?? 'Could not save screen recording');
    //         }
    //       },
    //     )..addListener(() {
    //       if (mounted) setState(() {});
    //     });
    // unawaited(_recordingController.refreshAudioDevices());
    // ...
    // _loadShortcuts();
    // _loadHistory();
    // _loadThemePreference();
    // _loadAutoCopyPreference();
    // _loadSavedColors();
    _recordingController = ScreenRecordingController(
      captureService: _captureService,
      onRecordingCompleted: _handleRecordingCompleted,
      onRecordingCancelled: () {
        unawaited(_captureService.setMainWindowVisible(true));
        if (mounted) _showToast('Screen recording cancelled');
      },
      onRecordingFailed: (errMsg) {
        unawaited(_captureService.setMainWindowVisible(true));
        if (mounted) {
          _showToast(errMsg ?? 'Could not save screen recording');
        }
      },
    );
    unawaited(_recordingController.refreshAudioDevices());
    // Gene - Dec, 26, 2026: load saved recording preferences and refresh cameras when webcam PiP is enabled
    // unawaited(_recordingController.loadPreferences());
    unawaited(_initRecordingPreferences());
    // Gene - Dec, 26, 2026: wire native callbacks for last capture region and quick-access overlay actions
    _captureService.setLastCaptureRegionCallback(
      _handleLastCaptureRegionRecorded,
    );
    _captureService.setQuickAccessActionCallback(
      _quickAccessOverlayService.handleNativeAction,
    );
    _quickAccessOverlayService.onAction = _handleQuickAccessAction;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _lifecycleListener = AppLifecycleListener(
        onExitRequested: () async {
          await _flushPersist();
          await ShortcutService.unregisterGlobalHotKeys();
          // Gene - Dec, 26, 2026: use aliased ui.AppExitResponse
          // return AppExitResponse.exit;
          return ui.AppExitResponse.exit;
        },
      );
    });
    unawaited(_loadInitialPreferences());
    unawaited(_loadHistory());
    // Gene - Oct, 30, 2026: Disabled native panoramic HUD callbacks for beta testing.
    // Old implementation:
    // // Gene - Oct, 27, 2026: Register callbacks for native panoramic scrolling capture HUD.
    // _captureService.setScrollingCallbacks(
    //   onDone: _finishScrollingCapture,
    //   onCancel: _cancelScrollingCapture,
    // );
  }

  // Gene - Nov, 20, 2026: Coalesce startup preference reads (shortcuts, theme, auto-copy, saved colors) into a single parallel Future.wait + single setState.
  // Gene - Dec, 26, 2026: also load custom framing presets and default capture framing at startup
  // Old implementation:
  // Future<void> _loadInitialPreferences() async {
  //   final results = await Future.wait<Object?>([
  //     ShortcutService.loadShortcuts(),
  //     DatabaseService.getSetting('theme_mode'),
  //     DatabaseService.getSetting('auto_copy_after_capture'),
  //     DatabaseService.getSetting('saved_colors'),
  //   ]);
  //   if (!mounted) return;
  //   final loadedShortcuts =
  //       results[0] as Map<AppShortcutAction, CustomShortcut>;
  //   final themePref = results[1] as String?;
  //   final autoCopyPref = results[2] as String?;
  //   final colorsRaw = results[3] as String?;
  //   final parsedColors = (colorsRaw != null && colorsRaw.isNotEmpty)
  //       ? <Color>[
  //           for (final part in colorsRaw.split(','))
  //             if (int.tryParse(part) case final v?) Color(v),
  //         ]
  //       : null;
  //   setState(() {
  //     _shortcuts = loadedShortcuts;
  //     if (themePref != null) {
  //       _darkMode = themePref == 'dark';
  //     }
  //     if (autoCopyPref != null) {
  //       _autoCopyAfterCapture = autoCopyPref == 'true';
  //     }
  //     if (parsedColors != null) {
  //       _savedColors = parsedColors;
  //     }
  //   });
  //   unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
  //   unawaited(_registerGlobalHotKeys());
  // }
  // Gene - Dec, 26, 2026: load auto-index OCR preference alongside startup settings
  // Future<void> _loadInitialPreferences() async {
  //   final results = await Future.wait<Object?>([
  //     ShortcutService.loadShortcuts(),
  //     DatabaseService.getSetting('theme_mode'),
  //     DatabaseService.getSetting('auto_copy_after_capture'),
  //     DatabaseService.getSetting('saved_colors'),
  //     FramingPresetService.loadCustomPresets(),
  //     FramingPresetService.loadDefaultCaptureFraming(),
  //   ]);
  //   if (!mounted) return;
  //
  //   final loadedShortcuts =
  //       results[0] as Map<AppShortcutAction, CustomShortcut>;
  //   final themePref = results[1] as String?;
  //   final autoCopyPref = results[2] as String?;
  //   final colorsRaw = results[3] as String?;
  //   final loadedFramingPresets = results[4] as List<FramingPreset>;
  //   final loadedDefaultFraming = results[5] as CanvasFraming?;
  //
  //   final parsedColors = (colorsRaw != null && colorsRaw.isNotEmpty)
  //       ? <Color>[
  //           for (final part in colorsRaw.split(','))
  //             if (int.tryParse(part) case final v?) Color(v),
  //         ]
  //       : null;
  //
  //   setState(() {
  //     _shortcuts = loadedShortcuts;
  //     if (themePref != null) {
  //       _darkMode = themePref == 'dark';
  //     }
  //     if (autoCopyPref != null) {
  //       _autoCopyAfterCapture = autoCopyPref == 'true';
  //     }
  //     if (parsedColors != null) {
  //       _savedColors = parsedColors;
  //     }
  //     _customFramingPresets = loadedFramingPresets;
  //     _defaultCaptureFraming = loadedDefaultFraming;
  //   });
  //   // Gene - Nov, 24, 2026: Sync Windows DWM titlebar dark/light theme on startup.
  //   unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
  //   unawaited(_registerGlobalHotKeys());
  // }
  Future<void> _loadInitialPreferences() async {
    // Gene - Dec, 26, 2026: load last region and quick-access overlay preferences at startup
    // Old implementation:
    // final results = await Future.wait<Object?>([
    //   ShortcutService.loadShortcuts(),
    //   DatabaseService.getSetting('theme_mode'),
    //   DatabaseService.getSetting('auto_copy_after_capture'),
    //   DatabaseService.getSetting('saved_colors'),
    //   FramingPresetService.loadCustomPresets(),
    //   FramingPresetService.loadDefaultCaptureFraming(),
    //   OcrIndexerService.loadAutoIndexEnabled(),
    // ]);
    final results = await Future.wait<Object?>([
      ShortcutService.loadShortcuts(),
      DatabaseService.getSetting('theme_mode'),
      DatabaseService.getSetting('auto_copy_after_capture'),
      DatabaseService.getSetting('saved_colors'),
      FramingPresetService.loadCustomPresets(),
      FramingPresetService.loadDefaultCaptureFraming(),
      OcrIndexerService.loadAutoIndexEnabled(),
      _lastRegionService.load(),
      _quickAccessOverlayService.loadPreferences(),
    ]);
    if (!mounted) return;

    final loadedShortcuts =
        results[0] as Map<AppShortcutAction, CustomShortcut>;
    final themePref = results[1] as String?;
    final autoCopyPref = results[2] as String?;
    final colorsRaw = results[3] as String?;
    final loadedFramingPresets = results[4] as List<FramingPreset>;
    final loadedDefaultFraming = results[5] as CanvasFraming?;
    final loadedAutoIndex = results[6] as bool;

    final parsedColors = (colorsRaw != null && colorsRaw.isNotEmpty)
        ? <Color>[
            for (final part in colorsRaw.split(','))
              if (int.tryParse(part) case final v?) Color(v),
          ]
        : null;

    _ocrIndexer.autoIndexEnabled = loadedAutoIndex;
    setState(() {
      _shortcuts = loadedShortcuts;
      if (themePref != null) {
        _darkMode = themePref == 'dark';
      }
      if (autoCopyPref != null) {
        _autoCopyAfterCapture = autoCopyPref == 'true';
      }
      if (parsedColors != null) {
        _savedColors = parsedColors;
      }
      _customFramingPresets = loadedFramingPresets;
      _defaultCaptureFraming = loadedDefaultFraming;
      _autoIndexNewCaptures = loadedAutoIndex;
    });
    // Gene - Nov, 24, 2026: Sync Windows DWM titlebar dark/light theme on startup.
    unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
    unawaited(_registerGlobalHotKeys());
  }

  // Gene - Nov, 20, 2026: Replaced individual _loadSavedColors call with coalesced _loadInitialPreferences().
  // Future<void> _loadSavedColors() async {
  //   final raw = await DatabaseService.getSetting('saved_colors');
  //   if (raw == null || raw.isEmpty || !mounted) return;
  //   final colors = <Color>[
  //     for (final part in raw.split(','))
  //       if (int.tryParse(part) case final v?) Color(v),
  //   ];
  //   setState(() => _savedColors = colors);
  // }

  void _persistSavedColors() {
    DatabaseService.setSetting(
      'saved_colors',
      _savedColors.map((c) => c.toARGB32().toString()).join(','),
    );
  }

  void _handleSaveColor(Color color) {
    if (_savedColors.any((c) => c.toARGB32() == color.toARGB32())) {
      _showToast('Colour is already in your saved swatches');
      return;
    }
    setState(() {
      _savedColors = [..._savedColors, color];
      // Oldest out first once the strip is full — a bounded strip stays
      // scannable, and the newest save is always present.
      if (_savedColors.length > _maxSavedColors) {
        _savedColors = _savedColors.sublist(
          _savedColors.length - _maxSavedColors,
        );
      }
    });
    _persistSavedColors();
    _showToast('Colour saved to your swatches');
  }

  void _handleRemoveSavedColor(Color color) {
    setState(() {
      _savedColors = _savedColors
          .where((c) => c.toARGB32() != color.toARGB32())
          .toList();
    });
    _persistSavedColors();
  }

  @override
  void dispose() {
    // Gene - Dec, 26, 2026: dismiss active quick-access overlays and detach callbacks on teardown
    unawaited(_quickAccessOverlayService.dismissAll());
    _quickAccessOverlayService.onAction = null;
    _captureService.setLastCaptureRegionCallback(null);
    _captureService.setQuickAccessActionCallback(null);
    // Gene - Dec, 26, 2026: dispose OCR indexer queue on screen teardown
    _ocrIndexer.dispose();
    _recordingController.dispose();
    _updateController.dispose();
    // Gene - Nov, 20, 2026: Re-enabled scrolling controller disposal on screen teardown.
    // Old implementation:
    // // Gene - Oct, 30, 2026: Commented out scrolling controller disposal while switched off for beta testing.
    // // _scrollingController?.dispose();
    _scrollingController?.dispose();
    _lifecycleListener?.dispose();
    // Flush any annotation edit still waiting on the debounce timer.
    _persistDebounce?.cancel();
    _busyTimer?.cancel();
    // Gene - Dec, 26, 2026: flush pending video studio save, cancel active export, and release decoded backdrop
    if (_videoStudioSaveDebounce?.isActive ?? false) {
      _videoStudioSaveDebounce!.cancel();
      final pendingStudioCapture = _activeCapture;
      if (pendingStudioCapture != null && pendingStudioCapture.isVideo) {
        unawaited(
          VideoStudioStorage.save(
            pendingStudioCapture.filePath,
            _activeVideoStudioConfig,
          ),
        );
      }
    } else {
      _videoStudioSaveDebounce?.cancel();
    }
    if (_videoExportProgress != null) {
      _videoExportCancelled = true;
      _videoExportGeneration++;
      unawaited(_videoStudioExportService.cancelExport());
    }
    _videoBackdropLoadToken++;
    _videoBackdropImage?.dispose();
    _videoBackdropImage = null;
    final pending = _activeCapture;
    // Same reasoning as the guard in _syncCurrentCaptureAnnotations: a
    // capture still waiting on legacy-coordinate conversion must not be
    // saved directly, since every save unconditionally stamps
    // coordSpace = imagePixels — closing the app on an unconverted legacy
    // capture before its post-frame conversion callback runs would otherwise
    // permanently mislabel its still-viewport annotations.
    if (pending != null && !pending.annotationsNeedConversion) {
      StorageService.saveCaptureItem(pending);
    } else if (pending != null && _pendingLegacyFramingSave) {
      _pendingLegacyFramingSave = false;
      DatabaseService.saveCaptureToDb(pending);
    }
    super.dispose();
  }

  // Gene - Nov, 20, 2026: Replaced individual _loadThemePreference and _loadAutoCopyPreference calls with coalesced _loadInitialPreferences().
  // Future<void> _loadThemePreference() async {
  //   final pref = await DatabaseService.getSetting('theme_mode');
  //   if (pref != null && mounted) {
  //     setState(() {
  //       _darkMode = pref == 'dark';
  //     });
  //   }
  // }
  //
  // // Gene - Nov, 08, 2026: Load and toggle auto-copy after capture preference.
  // Future<void> _loadAutoCopyPreference() async {
  //   final pref = await DatabaseService.getSetting('auto_copy_after_capture');
  //   if (pref != null && mounted) {
  //     setState(() {
  //       _autoCopyAfterCapture = pref == 'true';
  //     });
  //   }
  // }

  void _toggleAutoCopyAfterCapture() {
    setState(() {
      _autoCopyAfterCapture = !_autoCopyAfterCapture;
    });
    DatabaseService.setSetting(
      'auto_copy_after_capture',
      _autoCopyAfterCapture ? 'true' : 'false',
    );
    _showToast(
      _autoCopyAfterCapture
          ? 'Auto-copy after capture enabled'
          : 'Auto-copy after capture disabled',
    );
  }

  void _toggleThemeMode() {
    setState(() {
      _darkMode = !_darkMode;
    });
    DatabaseService.setSetting('theme_mode', _darkMode ? 'dark' : 'light');
    // Gene - Nov, 24, 2026: Sync Windows DWM titlebar when in-app dark/light theme toggles.
    unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
  }

  void _openAboutDialog() {
    showDialog<void>(
      context: _dialogContext!,
      builder: (ctx) => const AboutSnipSnapDialog(),
    );
  }

  void _openUserManualDialog([String? initialTopic]) {
    final topic =
        initialTopic ??
        switch (_activeTool) {
          CanvasTool.ocr => 'ocr_text',
          CanvasTool.arrow ||
          CanvasTool.shape ||
          CanvasTool.line ||
          CanvasTool.pen ||
          CanvasTool.highlight ||
          CanvasTool.text ||
          CanvasTool.stepMarker ||
          CanvasTool.blur ||
          CanvasTool.spotlight ||
          CanvasTool.magnifier ||
          CanvasTool.ruler ||
          CanvasTool.fill ||
          CanvasTool.colorPicker => 'annotation_tools',
          _ => 'getting_started',
        };

    UserManualDialog.show(
      _dialogContext!,
      initialTopicId: topic,
      onOpenShortcuts: _openShortcutSettingsDialog,
    );
  }

  int _findMaxStepNumber(List<Annotation> anns) {
    int maxStep = 0;
    for (final a in anns) {
      if (a.tool == CanvasTool.stepMarker && a.stepNumber != null) {
        if (a.stepNumber! > maxStep) maxStep = a.stepNumber!;
      }
    }
    return maxStep;
  }

  /// Mirrors the working annotation list onto the active capture and persists
  /// it.
  ///
  /// [debounce] is used for the high-frequency updates emitted while dragging;
  /// without it every pointer move would run a SQLite transaction.
  void _syncCurrentCaptureAnnotations({bool debounce = false}) {
    if (_activeCapture == null) return;

    // A legacy capture's annotations are still in viewport coordinates until
    // _convertActiveCaptureAnnotations runs and clears this flag. Every save
    // unconditionally stamps coordSpace = imagePixels on every row (see
    // DatabaseService._convertAnnotationToCompanion), so persisting here
    // before that conversion has actually happened would permanently
    // mislabel still-viewport data as image pixels. Nothing has touched
    // these annotations yet in that state, so skipping the write loses
    // nothing — the pending conversion will persist them once it runs.
    if (_activeCapture!.annotationsNeedConversion) return;

    final updatedItem = _activeCapture!.copyWith(
      annotations: List.from(_annotations),
    );
    _activeCapture = updatedItem;

    final idx = _captures.indexWhere((c) => c.id == updatedItem.id);
    if (idx != -1) {
      _captures[idx] = updatedItem;
    }

    _persistDebounce?.cancel();
    if (!debounce) {
      _lastPersist = StorageService.saveCaptureItem(updatedItem);
      return;
    }
    _persistDebounce = Timer(
      const Duration(milliseconds: 400),
      _persistActiveCaptureNow,
    );
  }

  /// The debounced write, split out so [_flushPersist] can fire it early.
  // Gene - Dec, 26, 2026: handle framing persistence on unconverted legacy captures as well
  // Old implementation:
  // void _persistActiveCaptureNow() {
  //   final pending = _activeCapture;
  //   if (pending != null && !pending.annotationsNeedConversion) {
  //     _lastPersist = StorageService.saveCaptureItem(pending);
  //   }
  // }
  void _persistActiveCaptureNow() {
    final pending = _activeCapture;
    if (pending == null) return;
    // Must re-check the flag here, at fire time, not rely on the guard in
    // `_syncCurrentCaptureAnnotations` at schedule time: the active capture
    // can change during the 400ms window (e.g. the user switches to a legacy
    // capture that still needs conversion), and this always persists whatever
    // _activeCapture is when it actually fires.
    if (!pending.annotationsNeedConversion) {
      _pendingLegacyFramingSave = false;
      _lastPersist = StorageService.saveCaptureItem(pending);
    } else if (_pendingLegacyFramingSave) {
      _pendingLegacyFramingSave = false;
      _lastPersist = DatabaseService.saveCaptureToDb(pending);
    }
  }

  // Gene - Dec, 26, 2026: update active capture framing, toggle backdrop from header, and manage presets
  void _flushPendingFramingBeforeSwitch() {
    if (_persistDebounce?.isActive ?? false) {
      _persistDebounce!.cancel();
      _persistActiveCaptureNow();
    } else if (_pendingLegacyFramingSave && _activeCapture != null) {
      _pendingLegacyFramingSave = false;
      _lastPersist = DatabaseService.saveCaptureToDb(_activeCapture!);
    }
  }

  // Gene - Dec, 26, 2026: allow framing updates on video captures as well and sync decoded video backdrop
  void _updateActiveFraming(CanvasFraming next, {bool debounce = true}) {
    final capture = _activeCapture;
    // if (capture == null || capture.isVideo) return;
    if (capture == null) return;

    final updated = capture.copyWith(framing: next);
    final resetMissing =
        next.backdropKind != FramingBackdropKind.image ||
        next.backgroundImagePath != capture.framing?.backgroundImagePath;

    setState(() {
      _activeCapture = updated;
      final idx = _captures.indexWhere((c) => c.id == updated.id);
      if (idx != -1) {
        _captures[idx] = updated;
      }
      if (resetMissing) {
        _backdropImageMissing = false;
      }
    });

    if (updated.isVideo) {
      unawaited(_syncVideoBackdropImage(updated));
    }

    _persistDebounce?.cancel();
    if (!updated.annotationsNeedConversion) {
      _pendingLegacyFramingSave = false;
      if (!debounce) {
        _lastPersist = StorageService.saveCaptureItem(updated);
      } else {
        _persistDebounce = Timer(
          const Duration(milliseconds: 400),
          _persistActiveCaptureNow,
        );
      }
    } else {
      if (!debounce) {
        _pendingLegacyFramingSave = false;
        _lastPersist = DatabaseService.saveCaptureToDb(updated);
      } else {
        _pendingLegacyFramingSave = true;
        _persistDebounce = Timer(
          const Duration(milliseconds: 400),
          _persistActiveCaptureNow,
        );
      }
    }
  }

  void _toggleBackdropFromHeader() {
    final capture = _activeCapture;
    if (capture == null || capture.isVideo) return;

    if (!_isPropertiesOpen || _inspectorTab != InspectorTab.backdrop) {
      setState(() {
        _isPropertiesOpen = true;
        _inspectorTab = InspectorTab.backdrop;
      });
      if (!_hasActiveFraming) {
        _updateActiveFraming(
          _activeFraming.copyWith(enabled: true),
          debounce: false,
        );
      }
      return;
    }

    _updateActiveFraming(
      _activeFraming.copyWith(enabled: !_hasActiveFraming),
      debounce: false,
    );
  }

  Future<void> _handleSaveCustomFramingPreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final updated = await FramingPresetService.addCustomPreset(
      name: trimmed,
      framing: _activeFraming,
    );
    if (!mounted) return;
    setState(() => _customFramingPresets = updated);
    _showToast('Saved backdrop preset "$trimmed"');
  }

  Future<void> _handleDeleteCustomFramingPreset(String id) async {
    final updated = await FramingPresetService.deleteCustomPreset(id);
    if (!mounted) return;
    setState(() => _customFramingPresets = updated);
  }

  Future<void> _handleToggleDefaultFramingForNewCaptures(bool enable) async {
    final nextDefault = enable ? _activeFraming.copyWith(enabled: true) : null;
    setState(() => _defaultCaptureFraming = nextDefault);
    await FramingPresetService.saveDefaultCaptureFraming(nextDefault);
    if (!mounted) return;
    _showToast(
      enable
          ? 'Applied current backdrop as default for new captures'
          : 'Cleared default backdrop for new captures',
    );
  }

  /// Brings the database up to date with the working annotations: fires a
  /// pending debounced write now and waits for the last write to land.
  ///
  /// Two callers need this. Deleting a capture used to let the write started
  /// by its own pre-delete sync interleave with the delete transaction — the
  /// capture row went, then the write's second half put the annotation rows
  /// back, orphaned, patch blobs and all. And a quit used to exit between a
  /// cut's commit and the write of the piece it produced.
  Future<void> _flushPersist() async {
    if (_persistDebounce?.isActive ?? false) {
      _persistDebounce!.cancel();
      _persistActiveCaptureNow();
    }
    // Gene - Dec, 26, 2026: flush pending video studio save before exit or delete
    await _flushPendingVideoStudioSave();
    await _lastPersist;
  }

  // Gene - Nov, 20, 2026: Two-phase startup history load: page 1 + saved active item render immediately; orphan directory scan defers until after the first frame.
  // Gene - Nov, 25, 2026: Scoped bottom tray history loading to the last 7 calendar days while tracking older capture count for the end-of-list archive browser.
  // Old implementation:
  // Future<void> _loadHistory() async {
  //   final results = await Future.wait<Object?>([
  //     StorageService.loadHistoryPage(limit: _historyPageSize, offset: 0),
  //     DatabaseService.getSetting('active_capture_id'),
  //   ]);
  //   final page =
  //       results[0] as ({List<CaptureItem> items, int dbCount, bool hasMore});
  //   final savedSelectedId = results[1] as String?;
  //
  //   final items = List<CaptureItem>.of(page.items);
  //   if (savedSelectedId != null && !items.any((c) => c.id == savedSelectedId)) {
  //     final savedItem = await DatabaseService.loadCaptureByIdFromDb(
  //       savedSelectedId,
  //     );
  //     if (savedItem != null && await File(savedItem.filePath).exists()) {
  //       items.add(savedItem);
  //       items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  //     }
  //   }
  //
  //   var adoptedCount = 0;
  //   final shouldAdoptInBackground = items.isNotEmpty;
  //   if (items.isEmpty) {
  //     final adopted = await StorageService.adoptOrphanedFilesInDirectory(
  //       knownPaths: <String>{},
  //       knownThumbnails: <String>{},
  //     );
  //     if (adopted.isNotEmpty) {
  //       items.addAll(adopted);
  //       items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  //       adoptedCount = adopted.length;
  //     }
  //   }
  //
  //   if (mounted) {
  //     setState(() {
  //       _historyDbOffset = page.dbCount + adoptedCount;
  //       _hasMoreHistory = page.hasMore;
  //       _captures.clear();
  //       _captures.addAll(items);
  //       if (_captures.isNotEmpty) {
  //         CaptureItem targetItem = _captures.first;
  //         if (savedSelectedId != null) {
  //           final found = _captures.where((c) => c.id == savedSelectedId);
  //           if (found.isNotEmpty) {
  //             targetItem = found.first;
  //           }
  //         }
  //         _activeCapture = targetItem;
  //         _annotations = List.from(_activeCapture!.annotations);
  //         _stepCounter = _findMaxStepNumber(_annotations) + 1;
  //       }
  //     });
  //
  //     if (_activeCapture != null && _activeCapture!.annotationsNeedConversion) {
  //       WidgetsBinding.instance.addPostFrameCallback((_) {
  //         if (!mounted) return;
  //         _convertActiveCaptureAnnotations();
  //       });
  //     }
  //
  //     if (shouldAdoptInBackground) {
  //       unawaited(_adoptOrphanedFilesInBackground());
  //     }
  //   }
  // }
  Future<void> _loadHistory() async {
    final cutoff = recentHistoryCutoff();
    _recentHistoryCutoff = cutoff;

    final results = await Future.wait<Object?>([
      StorageService.loadRecentHistoryPage(
        since: cutoff,
        limit: _historyPageSize,
        offset: 0,
        includeOlderCount: true,
      ),
      DatabaseService.getSetting('active_capture_id'),
    ]);
    final page =
        results[0]
            as ({
              List<CaptureItem> items,
              int dbCount,
              bool hasMore,
              int olderCount,
            });
    final savedSelectedId = results[1] as String?;

    final items = List<CaptureItem>.of(page.items);
    CaptureItem? restoredOlderActiveItem;
    if (savedSelectedId != null && !items.any((c) => c.id == savedSelectedId)) {
      final savedItem = await DatabaseService.loadCaptureByIdFromDb(
        savedSelectedId,
      );
      if (savedItem != null && await File(savedItem.filePath).exists()) {
        if (!savedItem.createdAt.isBefore(cutoff)) {
          items.add(savedItem);
          items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        } else {
          restoredOlderActiveItem = savedItem;
        }
      }
    }

    var recentAdoptedCount = 0;
    var olderAdoptedCount = 0;
    final shouldAdoptInBackground = items.isNotEmpty || page.olderCount > 0;
    if (items.isEmpty && page.olderCount == 0) {
      final adopted = await StorageService.adoptOrphanedFilesInDirectory(
        knownPaths: <String>{},
        knownThumbnails: <String>{},
      );
      if (adopted.isNotEmpty) {
        final recentAdopted = adopted
            .where((c) => !c.createdAt.isBefore(cutoff))
            .toList();
        recentAdoptedCount = recentAdopted.length;
        olderAdoptedCount = adopted.length - recentAdoptedCount;
        if (recentAdopted.isNotEmpty) {
          items.addAll(recentAdopted);
          items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        }
      }
    }

    if (mounted) {
      setState(() {
        _historyDbOffset = page.dbCount + recentAdoptedCount;
        _hasMoreHistory = page.hasMore;
        _olderCapturesCount = page.olderCount + olderAdoptedCount;
        _captures.clear();
        _captures.addAll(items);
        if (restoredOlderActiveItem != null) {
          _activeCapture = restoredOlderActiveItem;
          _annotations = List.from(restoredOlderActiveItem.annotations);
          _stepCounter = _findMaxStepNumber(_annotations) + 1;
        } else if (_captures.isNotEmpty) {
          CaptureItem targetItem = _captures.first;
          if (savedSelectedId != null) {
            final found = _captures.where((c) => c.id == savedSelectedId);
            if (found.isNotEmpty) {
              targetItem = found.first;
            }
          }
          _activeCapture = targetItem;
          _annotations = List.from(_activeCapture!.annotations);
          _stepCounter = _findMaxStepNumber(_annotations) + 1;
        }
      });

      if (_activeCapture != null && _activeCapture!.annotationsNeedConversion) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _convertActiveCaptureAnnotations();
        });
      }

      // Gene - Dec, 26, 2026: load Video Studio sidecar and backdrop when initial capture is a video
      if (_activeCapture != null && _activeCapture!.isVideo) {
        unawaited(_loadVideoStudioForCapture(_activeCapture!));
        unawaited(_syncVideoBackdropImage(_activeCapture));
      }

      if (shouldAdoptInBackground) {
        unawaited(_adoptOrphanedFilesInBackground());
      }
    }
  }

  // Gene - Nov, 20, 2026: Load next page of capture history lazily when GallerySidebar scrolls near the end.
  // Gene - Nov, 25, 2026: Page within the 7-day recent window for GallerySidebar.
  // Old implementation:
  // Future<void> _loadMoreHistory() async {
  //   if (_isLoadingMoreHistory || !_hasMoreHistory) return;
  //   _isLoadingMoreHistory = true;
  //   try {
  //     final page = await StorageService.loadHistoryPage(
  //       limit: _historyPageSize,
  //       offset: _historyDbOffset,
  //     );
  //     if (!mounted) return;
  //     _historyDbOffset += page.dbCount;
  //     _hasMoreHistory = page.hasMore;
  //     if (page.items.isNotEmpty) {
  //       final existingIds = _captures.map((c) => c.id).toSet();
  //       final fresh = page.items
  //           .where((c) => !existingIds.contains(c.id))
  //           .toList();
  //       if (fresh.isNotEmpty) {
  //         setState(() {
  //           _captures.addAll(fresh);
  //         });
  //       }
  //     }
  //   } finally {
  //     _isLoadingMoreHistory = false;
  //   }
  // }
  Future<void> _loadMoreHistory() async {
    if (_isLoadingMoreHistory || !_hasMoreHistory) return;
    _isLoadingMoreHistory = true;
    try {
      final page = await StorageService.loadRecentHistoryPage(
        since: _recentHistoryCutoff,
        limit: _historyPageSize,
        offset: _historyDbOffset,
        includeOlderCount: false,
      );
      if (!mounted) return;
      _historyDbOffset += page.dbCount;
      _hasMoreHistory = page.hasMore;
      if (page.items.isNotEmpty) {
        final existingIds = _captures.map((c) => c.id).toSet();
        final fresh = page.items
            .where((c) => !existingIds.contains(c.id))
            .toList();
        if (fresh.isNotEmpty) {
          setState(() {
            _captures.addAll(fresh);
          });
        }
      }
    } finally {
      _isLoadingMoreHistory = false;
    }
  }

  // Gene - Nov, 20, 2026: Deferred background directory scan after first frame so orphan image/video files are adopted without blocking startup; queries only paths/thumbnails with zero annotation BLOB reads.
  // Gene - Nov, 25, 2026: Partition background-adopted orphan files between recent 7-day tray items and older capture count.
  // Old implementation:
  // Future<void> _adoptOrphanedFilesInBackground() async {
  //   final dbKnown = await DatabaseService.loadKnownCapturePaths();
  //   final knownPaths = <String>{
  //     ..._captures.map((c) => c.filePath),
  //     ...dbKnown.filePaths,
  //   };
  //   final knownThumbnails = <String>{
  //     ..._captures.map((c) => c.thumbnailPath).whereType<String>(),
  //     ...dbKnown.thumbnailPaths,
  //   };
  //   final adopted = await StorageService.adoptOrphanedFilesInDirectory(
  //     knownPaths: knownPaths,
  //     knownThumbnails: knownThumbnails,
  //   );
  //   if (!mounted || adopted.isEmpty) return;
  //
  //   final existingIds = _captures.map((c) => c.id).toSet();
  //   final fresh = adopted.where((c) => !existingIds.contains(c.id)).toList();
  //   if (fresh.isEmpty) return;
  //   setState(() {
  //     _captures.addAll(fresh);
  //     _captures.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  //     _historyDbOffset += fresh.length;
  //     if (_activeCapture == null && _captures.isNotEmpty) {
  //       _activeCapture = _captures.first;
  //       _annotations = List.from(_activeCapture!.annotations);
  //       _stepCounter = _findMaxStepNumber(_annotations) + 1;
  //     }
  //   });
  // }
  Future<void> _adoptOrphanedFilesInBackground() async {
    final dbKnown = await DatabaseService.loadKnownCapturePaths();
    final knownPaths = <String>{
      ..._captures.map((c) => c.filePath),
      ...dbKnown.filePaths,
    };
    final knownThumbnails = <String>{
      ..._captures.map((c) => c.thumbnailPath).whereType<String>(),
      ...dbKnown.thumbnailPaths,
    };
    final adopted = await StorageService.adoptOrphanedFilesInDirectory(
      knownPaths: knownPaths,
      knownThumbnails: knownThumbnails,
    );
    if (!mounted || adopted.isEmpty) return;

    final existingIds = _captures.map((c) => c.id).toSet();
    final fresh = adopted.where((c) => !existingIds.contains(c.id)).toList();
    if (fresh.isEmpty) return;

    final recentFresh = fresh
        .where((c) => !c.createdAt.isBefore(_recentHistoryCutoff))
        .toList();
    final olderFreshCount = fresh.length - recentFresh.length;

    setState(() {
      if (olderFreshCount > 0) {
        _olderCapturesCount += olderFreshCount;
      }
      if (recentFresh.isNotEmpty) {
        _captures.addAll(recentFresh);
        _captures.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _historyDbOffset += recentFresh.length;
        if (_activeCapture == null && _captures.isNotEmpty) {
          _activeCapture = _captures.first;
          _annotations = List.from(_activeCapture!.annotations);
          _stepCounter = _findMaxStepNumber(_annotations) + 1;
        }
      }
    });
    // Gene - Dec, 26, 2026: load Video Studio sidecar if adopted first capture is a video
    if (_activeCapture != null && _activeCapture!.isVideo) {
      unawaited(_loadVideoStudioForCapture(_activeCapture!));
      unawaited(_syncVideoBackdropImage(_activeCapture));
    }
  }

  /// One-time migration of a pre-v4 capture's annotations into image pixels.
  Future<void> _convertActiveCaptureAnnotations() async {
    final original = _activeCapture;
    if (original == null || !original.annotationsNeedConversion) return;

    var capture = original;

    // Captures written before Task 1 have no recorded dimensions, which is the
    // common case for existing installs. Decode once to recover them.
    if (!capture.hasDimensions) {
      try {
        // Gene - Nov, 08, 2026: Use fast header parser instead of full image decode.
        // Old implementation:
        // final decoded = await compute(
        //   img.decodeImage,
        //   await File(capture.filePath).readAsBytes(),
        // );
        // if (decoded == null) return;
        // capture = capture.copyWith(
        //   width: decoded.width,
        //   height: decoded.height,
        // );
        final dims = await ImageHeaderParser.readDimensions(capture.filePath);
        if (dims == null) return;
        capture = capture.copyWith(width: dims.width, height: dims.height);
      } catch (e) {
        debugPrint('SnipSnap legacy dimension read error: $e');
        return;
      }
      // The decode above is the only await in this method. If the user
      // switched to a different capture while it was in flight, _activeCapture
      // now points elsewhere: abort without writing anything, so we neither
      // map the newly-selected capture's annotations against this capture's
      // dimensions nor clobber the user's new selection by overwriting
      // _activeCapture with this stale one. The newly active capture (if it
      // also needs conversion) schedules its own run.
      if (!mounted || _activeCapture?.id != original.id) return;
    }

    final imageSize = Size(capture.width.toDouble(), capture.height.toDouble());
    final result = convertLegacyAnnotationsChecked(
      annotations: _annotations,
      imageSize: imageSize,
      canvasSize: _canvasSize,
    );

    // A degenerate canvas means the projection was invalid and nothing was
    // actually converted (convertLegacyAnnotationsChecked returned the input
    // untouched). Leave annotationsNeedConversion set so a later load, once
    // the canvas has a real size, retries instead of permanently mislabeling
    // still-viewport data as image pixels.
    if (!result.converted) return;

    final resolved = capture;
    setState(() {
      _annotations = result.annotations;
      _activeCapture = resolved.copyWith(
        annotationsNeedConversion: false,
        annotations: result.annotations,
      );
    });
    // Rewrites the rows with coordSpace = imagePixels so this never runs again.
    _syncCurrentCaptureAnnotations();
  }

  // Gene - Nov, 20, 2026: Replaced individual _loadShortcuts call with coalesced _loadInitialPreferences().
  // Future<void> _loadShortcuts() async {
  //   final loaded = await ShortcutService.loadShortcuts();
  //   if (mounted) {
  //     setState(() {
  //       _shortcuts = loaded;
  //     });
  //     // Deliberately not awaited: registration talks to the OS and the UI is
  //     // usable without it. Failures surface through its own toast.
  //     unawaited(_registerGlobalHotKeys());
  //   }
  // }

  // Gene - Nov, 03, 2026: Preflight macOS Accessibility permissions when registering global hotkeys so users are alerted if macOS revoked permissions on update.
  // Old implementation:
  // Future<void> _registerGlobalHotKeys() async {
  //   final failed = await ShortcutService.registerGlobalHotKeys(
  //     shortcuts: _shortcuts,
  //     onHotKeyTriggered: (action) {
  //       final handler = _getHandlerForAction(action);
  //       if (handler != null) {
  //         handler();
  //       }
  //     },
  //   );
  //   // A hotkey the OS refuses is indistinguishable from a broken app: the user
  //   // presses it and nothing happens, forever. Say so once, when it is set.
  //   if (!mounted || failed.isEmpty) return;
  //   final names = failed.map((a) => a.displayName).join(', ');
  //   _showToast(
  //     'The system already owns the shortcut for $names. '
  //     'Pick another in Keyboard Shortcuts.',
  //   );
  // }
  Future<void> _registerGlobalHotKeys() async {
    // Gene - Nov, 13, 2026: Removed false-positive startup Accessibility check and "Open Settings" toast. Carbon RegisterEventHotKey (hotkey_manager_macos) works without macOS Accessibility permission, and ad-hoc build cdhash changes caused AXIsProcessTrusted() to return false on launch even when Accessibility was toggled on in System Settings.
    // if (Platform.isMacOS) {
    //   final isTrusted = await _captureService.hasAccessibilityPermission();
    //   if (!isTrusted && mounted) {
    //     _showToast(
    //       'SnipSnap needs Accessibility access for global capture shortcuts. '
    //       'If you just updated, remove SnipSnap with [-] in System Settings > Accessibility and re-add it.',
    //       duration: const Duration(seconds: 10),
    //       action: SnackBarAction(
    //         label: 'Open Settings',
    //         textColor: _theme.emphasis,
    //         onPressed: () =>
    //             unawaited(_captureService.openAccessibilitySettings()),
    //       ),
    //     );
    //   }
    // }

    final failed = await ShortcutService.registerGlobalHotKeys(
      shortcuts: _shortcuts,
      onHotKeyTriggered: (action) {
        final handler = _getHandlerForAction(action);
        if (handler != null) {
          handler();
        }
      },
    );
    // A hotkey the OS refuses is indistinguishable from a broken app: the user
    // presses it and nothing happens, forever. Say so once, when it is set.
    if (!mounted || failed.isEmpty) return;
    final names = failed.map((a) => a.displayName).join(', ');
    _showToast(
      'The system already owns the shortcut for $names. '
      'Pick another in Keyboard Shortcuts.',
    );
  }

  Future<void> _openShortcutSettingsDialog() async {
    // The OS-wide hotkeys come down for as long as this dialog is open.
    //
    // They are registered at system level, so they fire *before* Flutter sees
    // the key: recording a chord that matched a live capture shortcut took a
    // screenshot instead of being written into the field, and there was no way
    // to type over an existing binding. Held down for the whole dialog rather
    // than just while a row is being recorded, so the chord cannot fire on the
    // way in or out of edit mode either.
    await ShortcutService.unregisterGlobalHotKeys();
    var saved = false;
    try {
      await showDialog<void>(
        context: _dialogContext!,
        builder: (ctx) => ShortcutSettingsDialog(
          initialShortcuts: _shortcuts,
          onShortcutsSaved: (updatedShortcuts) {
            saved = true;
            setState(() {
              _shortcuts = updatedShortcuts;
            });
          },
        ),
      );
    } finally {
      // Whatever happened — saved, cancelled, or an error on the way — the
      // hotkeys have to come back, or capture stays dead until a restart.
      if (mounted) {
        await _registerGlobalHotKeys();
        if (saved) _showToast('Keyboard shortcuts updated');
      }
    }
  }

  // Gene - Oct, 27, 2026: Added handling for AppShortcutAction.scrollingSnip.
  // Old implementation:
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off AppShortcutAction.scrollingSnip handler for beta testing.
  // Old implementation:
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.scrollingSnip:
  //       return _handleScrollingCapture;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //   }
  // }
  // Gene - Nov, 08, 2026: Added handlers for recordArea, recordFullScreen, and pasteImage shortcuts.
  // Old implementation:
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.scrollingSnip:
  //       // Panoramic capture switched off for beta testing.
  //       return null;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //   }
  // }
  // Gene - Dec, 26, 2026: add repeatLastRegion placeholder until Task 6 wires the handler
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.scrollingSnip:
  //       return _handleScrollingCapture;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.recordArea:
  //       return _handleRecordArea;
  //     case AppShortcutAction.recordFullScreen:
  //       return _handleRecordFullScreen;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.pasteImage:
  //       return _handlePasteFromClipboard;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //     case AppShortcutAction.pinToScreen:
  //       return _handlePinToScreen;
  //   }
  // }
  VoidCallback? _getHandlerForAction(AppShortcutAction action) {
    switch (action) {
      case AppShortcutAction.interactiveSnip:
        return _handleInteractiveCapture;
      // Gene - Dec, 26, 2026: wire repeatLastRegion shortcut action
      // case AppShortcutAction.repeatLastRegion:
      //   return null;
      case AppShortcutAction.repeatLastRegion:
        return _handleRepeatLastRegion;
      // Gene - Nov, 20, 2026: Re-enabled AppShortcutAction.scrollingSnip global hotkey dispatch.
      // Old implementation:
      // case AppShortcutAction.scrollingSnip:
      //   // Panoramic capture switched off for beta testing.
      //   return null;
      case AppShortcutAction.scrollingSnip:
        return _handleScrollingCapture;
      case AppShortcutAction.fullScreenSnip:
        return _handleFullScreenCapture;
      case AppShortcutAction.timerSnip:
        return _handleTimerCapture;
      case AppShortcutAction.recordArea:
        return _handleRecordArea;
      case AppShortcutAction.recordFullScreen:
        return _handleRecordFullScreen;
      case AppShortcutAction.openImage:
        return _handleImportImage;
      case AppShortcutAction.pasteImage:
        return _handlePasteFromClipboard;
      case AppShortcutAction.copyToClipboard:
        return _handleCopyToClipboard;
      case AppShortcutAction.saveAs:
        return _handleSaveAs;
      case AppShortcutAction.undo:
        return _undoStack.isNotEmpty ? _undo : null;
      case AppShortcutAction.redo:
        return _redoStack.isNotEmpty ? _redo : null;
      case AppShortcutAction.clearAnnotations:
        return _annotations.isNotEmpty ? _clearAnnotations : null;
      case AppShortcutAction.toggleHistory:
        return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
      case AppShortcutAction.flattenCanvas:
        return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
      // Gene - Dec, 20, 2026: wire Pin to Screen shortcut to floating pin window handler
      case AppShortcutAction.pinToScreen:
        return _handlePinToScreen;
    }
  }

  /// True when a text field currently owns the keyboard.
  ///
  /// App-level chords are registered on a [CallbackShortcuts] *inside* the
  /// MaterialApp, which puts them below `DefaultTextEditingShortcuts` in the
  /// tree — and a key event travels up from the focused node, so an unguarded
  /// binding wins before the focused field can act on it. Cmd+C while typing
  /// an on-canvas text annotation copied the whole screenshot instead of the
  /// selected characters; Cmd+Z undid the last annotation instead of the last
  /// keystroke. Editing intent beats app intent whenever a field is focused.
  ///
  /// Dialog fields (Save As, the colour picker's hex input, shortcut settings)
  /// were never affected — they live on a separate route, outside this
  /// subtree — but this covers them harmlessly too.
  bool get _isTextFieldFocused {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// Cached so a rebuild does not reallocate the map and a closure per action.
  /// [build] runs on every pointer move of a live annotation drag, and
  /// `CallbackShortcuts` only needs a new map when the bindings really change.
  Map<ShortcutActivator, VoidCallback>? _shortcutBindingsCache;
  Object? _shortcutBindingsKey;

  Map<ShortcutActivator, VoidCallback> _buildShortcutBindings() {
    // Which actions resolve to a handler depends on these four, and nothing
    // else — see `_getHandlerForAction`.
    final key = Object.hash(
      _shortcuts,
      _undoStack.isEmpty,
      _redoStack.isEmpty,
      _annotations.isEmpty,
    );
    final cached = _shortcutBindingsCache;
    if (cached != null && _shortcutBindingsKey == key) return cached;

    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final entry in _shortcuts.entries) {
      final handler = _getHandlerForAction(entry.key);
      if (handler != null) {
        bindings[entry.value.toSingleActivator()] = () {
          // Checked at invoke time rather than at registration: focus moves
          // without rebuilding this map.
          if (_isTextFieldFocused) return;
          handler();
        };
      }
    }

    // Help & Manual shortcuts (F1, Cmd+?, Ctrl+?)
    bindings[const SingleActivator(LogicalKeyboardKey.f1)] = () {
      if (_isTextFieldFocused) return;
      _openUserManualDialog();
    };
    bindings[const SingleActivator(
      LogicalKeyboardKey.slash,
      meta: true,
      shift: true,
    )] = () {
      if (_isTextFieldFocused) return;
      _openUserManualDialog();
    };
    bindings[const SingleActivator(
      LogicalKeyboardKey.slash,
      control: true,
      shift: true,
    )] = () {
      if (_isTextFieldFocused) return;
      _openUserManualDialog();
    };

    _shortcutBindingsCache = bindings;
    _shortcutBindingsKey = key;
    return bindings;
  }

  /// Records an undo checkpoint.
  ///
  /// Bitmap pixels are only snapshotted for operations that actually rewrite
  /// the image file (crop, flatten, flood fill). Vector-only edits store just
  /// the annotation list, which keeps the history cheap — a full-resolution
  /// screenshot copy per annotation would exhaust memory in a long session.
  Future<void> _pushUndoState({
    Uint8List? imageBytes,
    bool captureImage = false,
  }) async {
    _propertyUndoAnnotationId = null;

    Uint8List? bytes = imageBytes;
    if (bytes == null &&
        captureImage &&
        _activeCapture != null &&
        File(_activeCapture!.filePath).existsSync()) {
      bytes = await File(_activeCapture!.filePath).readAsBytes();
    }

    _undoStack.add(
      CanvasSnapshot(imageBytes: bytes, annotations: List.from(_annotations)),
    );
    _trimUndoStack();
    _redoStack.clear();
  }

  void _trimUndoStack() {
    _trimStack(_undoStack);
    // The redo stack grows through the same push in `_applyHistorySnapshot`
    // and needs the same ceiling, or an undo/redo ping-pong defeats the budget.
    _trimStack(_redoStack);
  }

  static void _trimStack(List<CanvasSnapshot> stack) {
    while (stack.length > _maxUndoSteps) {
      stack.removeAt(0);
    }

    var bytes = 0;
    for (final snapshot in stack) {
      bytes += snapshot.imageBytes?.lengthInBytes ?? 0;
    }
    if (bytes <= _maxUndoBytes) return;

    // Oldest first: the further back a step is, the less likely the user is to
    // walk all the way to it, and dropping pixels there costs the least.
    for (var i = 0; i < stack.length && bytes > _maxUndoBytes; i++) {
      final size = stack[i].imageBytes?.lengthInBytes ?? 0;
      if (size == 0) continue;
      stack[i] = CanvasSnapshot(annotations: stack[i].annotations);
      bytes -= size;
    }
  }

  /// Coalesces the stream of checkpoints produced while a property slider is
  /// being dragged into a single undo step per item per pause.
  void _pushPropertyUndoState(String annotationId) {
    final now = DateTime.now();
    if (_propertyUndoAnnotationId == annotationId &&
        now.difference(_propertyUndoAt) < const Duration(milliseconds: 900)) {
      _propertyUndoAt = now;
      return;
    }
    _propertyUndoAnnotationId = annotationId;
    _propertyUndoAt = now;

    _undoStack.add(CanvasSnapshot(annotations: List.from(_annotations)));
    _trimUndoStack();
    _redoStack.clear();
  }

  /// The key `OcrService` caches full-image results under.
  ///
  /// The service cannot see the bitmap change underneath it, so invalidation is
  /// entirely the caller's job. Three components, each covering a different way
  /// the bytes at [CaptureItem.filePath] can stop matching a cached result:
  ///
  /// * the capture id — a different capture is a different image;
  /// * the file path — the same capture can be repointed at another file;
  /// * [_imageRevision] — bumped by crop, flatten, flood fill, undo/redo and
  ///   the canvas's own cut/move/delete of a floating selection, i.e. every
  ///   operation that rewrites the file in place while the id and the path
  ///   both stay the same. All of them go through [_bumpImageRevision]. It only ever increments and is never reset,
  ///   so a key can never be reused for different pixels — undo does not walk
  ///   it back onto the pre-edit key, it moves forward onto a fresh one and
  ///   simply re-runs.
  String _ocrCacheKeyFor(CaptureItem capture) =>
      '${capture.id}|${capture.filePath}|$_imageRevision';

  /// Runs OCR over the active capture, optionally limited to [imageRegionPx]
  /// (native image pixels — `EditorCanvas` has already projected it).
  // Gene - Dec, 26, 2026: support silent OCR scan for auto-redact while keeping the OCR tool path unchanged
  Future<void> _handleExtractText(
    Rect? imageRegionPx, [
    _OcrResultCb? cb,
  ]) async {
    final capture = _activeCapture;
    if (capture == null) return;

    final isSilent = cb != null;
    final token = isSilent ? _ocrRequestToken : ++_ocrRequestToken;

    // "Unavailable" and "found nothing" both come back from the service as an
    // empty result. Probing availability first is the only way to tell the
    // user which one happened.
    final availability = await _ocrService.availability();
    if (!mounted || (!isSilent && token != _ocrRequestToken)) return;
    if (!availability.available) {
      if (isSilent) return;
      setState(() {
        _isOcrRunning = false;
        _ocrUnavailableReason =
            availability.reason ??
            'Text extraction is not available on this system.';
        _ocrResult = OcrResult.empty;
      });
      return;
    }

    if (!isSilent) {
      setState(() {
        _isOcrRunning = true;
        _ocrUnavailableReason = null;
        _ocrResult = OcrResult.empty;
      });
    }

    final result = await _ocrService.recognizeCapture(
      imagePath: capture.filePath,
      cacheKey: _ocrCacheKeyFor(capture),
      regionPx: imageRegionPx,
    );

    if (!mounted) return;
    // Gene - Dec, 26, 2026: save full-image OCR text to SQLite FTS and update tray state
    // Old implementation:
    // if (isSilent) {
    //   cb(result);
    //   return;
    // }
    // if (token != _ocrRequestToken) return;
    if (isSilent) {
      if (imageRegionPx == null &&
          !result.hasError &&
          _activeCapture?.id == capture.id) {
        _persistOcrIndexResult(capture.id, result.plainText.trim());
      }
      cb(result);
      return;
    }
    if (token != _ocrRequestToken) return;
    if (imageRegionPx == null && !result.hasError) {
      _persistOcrIndexResult(capture.id, result.plainText.trim());
    }
    setState(() {
      _isOcrRunning = false;
      _ocrResult = result;
    });
    // Gene - Dec, 7, 2026: copy extracted text to clipboard right away to match the OCR tool instructions
    if (!result.isEmpty) {
      unawaited(ClipboardService.copyText(result.plainText));
      _showToast('Extracted text copied to clipboard');
    }
  }

  // Gene - Dec, 26, 2026: run OCR scan and open Smart Auto-Redact dialog
  Future<void> _handleAutoRedact() async {
    final capture = _activeCapture;
    if (capture == null || capture.isVideo) return;

    final avail = await _ocrService.availability();
    if (!mounted || _activeCapture?.id != capture.id) return;
    if (!avail.available) {
      _showToast(avail.reason ?? 'Auto-Redact requires macOS or Windows OCR.');
      return;
    }

    OcrResult? result;
    await _runBusy('Scanning for sensitive text\u2026', () async {
      await _handleExtractText(null, (res) => result = res);
    });
    if (!mounted || _activeCapture?.id != capture.id || result == null) {
      return;
    }
    final ocrResult = result!;
    if (ocrResult.hasError) {
      _showToast(
        ocrResult.errorMessage ?? 'Text extraction failed. Try again.',
      );
      return;
    }

    final dialogCtx = _dialogContext;
    if (dialogCtx == null || !dialogCtx.mounted) return;
    final initialBlurType =
        _toolPropertiesMap[CanvasTool.blur]?.blurType ?? BlurType.pixelate;
    await showDialog<void>(
      context: dialogCtx,
      builder: (_) => AutoRedactDialog(
        ocrResult: ocrResult,
        initialBlurType: initialBlurType,
        onApply: (selection) => _applyAutoRedactMatches(capture.id, selection),
      ),
    );
  }

  void _applyAutoRedactMatches(
    String captureId,
    AutoRedactSelection selection,
  ) {
    if (!mounted ||
        _activeCapture?.id != captureId ||
        selection.matches.isEmpty) {
      return;
    }

    _pushUndoState();
    final blurProps =
        _toolPropertiesMap[CanvasTool.blur] ??
        const ToolProperties(activeColor: Colors.grey);
    final projection = _activeProjection;
    final viewScale = _zoomScale > 1e-4 ? _zoomScale : 1.0;
    final rawStrength = (projection != null && projection.isValid)
        ? projection.toImageLength(blurProps.blurStrength / viewScale)
        : blurProps.blurStrength;
    final blurStrength = rawStrength.isFinite
        ? rawStrength.clamp(1.0, Annotation.maxBlurStrength)
        : 14.0;

    const uuid = Uuid();
    final added = <Annotation>[
      for (final match in selection.matches)
        Annotation(
          id: uuid.v4(),
          tool: CanvasTool.blur,
          color: Colors.grey,
          opacity: 1.0,
          blurType: selection.blurType,
          blurStrength: blurStrength,
          startPoint: match.boundsPx.topLeft,
          endPoint: match.boundsPx.bottomRight,
        ),
    ];

    setState(() {
      _annotations = [..._annotations, ...added];
      _selectedAnnotationIds = {for (final a in added) a.id};
      _selectedAnnotationId = added.last.id;
      _activeTool = CanvasTool.select;
    });
    _syncCurrentCaptureAnnotations();
    _showToast('Redacted ${selection.matches.length} sensitive item(s)!');
  }
  // Old _handleExtractText preserved below:
  // Future<void> _handleExtractText(Rect? imageRegionPx) async {
  //   final capture = _activeCapture;
  //   if (capture == null) return;
  //
  //   final token = ++_ocrRequestToken;
  //
  //   final availability = await _ocrService.availability();
  //   if (!mounted || token != _ocrRequestToken) return;
  //   if (!availability.available) {
  //     setState(() {
  //       _isOcrRunning = false;
  //       _ocrUnavailableReason =
  //           availability.reason ??
  //           'Text extraction is not available on this system.';
  //       _ocrResult = OcrResult.empty;
  //     });
  //     return;
  //   }
  //
  //   setState(() {
  //     _isOcrRunning = true;
  //     _ocrUnavailableReason = null;
  //     _ocrResult = OcrResult.empty;
  //   });
  //
  //   final result = await _ocrService.recognizeCapture(
  //     imagePath: capture.filePath,
  //     cacheKey: _ocrCacheKeyFor(capture),
  //     regionPx: imageRegionPx,
  //   );
  //
  //   if (!mounted || token != _ocrRequestToken) return;
  //   setState(() {
  //     _isOcrRunning = false;
  //     _ocrResult = result;
  //   });
  //   if (!result.isEmpty) {
  //     unawaited(ClipboardService.copyText(result.plainText));
  //     _showToast('Extracted text copied to clipboard');
  //   }
  // }

  /// The one way the bitmap generation advances.
  ///
  /// Every in-place rewrite of the capture file has to come through here, not
  /// through a bare increment of the counter: it is what makes the OCR cache
  /// key stop matching, and `_resetOcr` is what stops the open panel from going
  /// on displaying text read out of the previous bitmap. Splitting the two
  /// invites a call site that does one and forgets the other.
  ///
  /// Callers are already inside `setState`; this deliberately does not wrap
  /// itself in another one.
  void _bumpImageRevision() {
    _imageRevision++;
    _resetOcr();
  }

  /// Drops the extracted text onto the canvas as a text annotation.
  ///
  /// Two different coordinate obligations meet here and only one of them is
  /// the rect contract:
  ///
  /// * `startPoint` is already in **image pixels**, the space annotations are
  ///   stored in, because this goes through [_onAnnotationAdded] — the
  ///   storage-side path, which does not convert. Nothing to do.
  /// * the scale-dependent **scalars** are not. `ToolProperties.fontSize` and
  ///   friends are the numbers the toolbar sliders show, which are canvas
  ///   units by definition. Writing 18.0 straight into an image-space
  ///   annotation means `mappedToCanvasSpace` divides it by the projection
  ///   scale at paint time, so on a Retina capture the inserted text renders
  ///   at 5-9 canvas pixels and persists that way to disk. That is exactly
  ///   what `Annotation.withCanvasSpaceScalars` exists to prevent, and it is
  ///   the same helper the property sliders go through.
  ///
  /// A degenerate projection cannot convert anything, so the insert is refused
  /// outright rather than silently storing canvas numbers as image pixels —
  /// consistent with `withCanvasSpaceScalars`' own contract, which would
  /// otherwise leave the model defaults in place and look like it worked.
  void _insertExtractedText(String text) {
    final projection = _activeProjection;
    if (projection == null || !projection.isValid) {
      _showToast('Cannot insert text until the image has finished loading');
      return;
    }

    // The Text tool's own defaults, not `_currentToolProperties` — that would
    // read the OCR tool's placeholder style and drop an accent-coloured
    // caption at the wrong size.
    final style =
        _toolPropertiesMap[CanvasTool.text] ??
        const ToolProperties(activeColor: Colors.white);

    final annotation =
        Annotation(
          id: const Uuid().v4(),
          tool: CanvasTool.text,
          color: style.activeColor,
          backgroundColor: style.textBackgroundColor,
          fill: style.isFilled,
          opacity: style.opacity,
          text: text,
          startPoint: const Offset(40, 40),
        ).withCanvasSpaceScalars(
          projection,
          strokeWidth: style.strokeWidth,
          fontSize: style.fontSize,
          borderRadius: style.borderRadius,
          blurStrength: style.blurStrength,
          // Gene - Nov, 20, 2026: Compensate inserted OCR text by live _zoomScale when zoomed on long captures.
          viewScale: _zoomScale,
        );

    _onAnnotationAdded(annotation);
    setState(() {
      _ocrResult = null;
      _ocrUnavailableReason = null;
      // Switching to Select lets the user click the new label and drag it into
      // place. The canvas owns its own selection state with no inbound prop,
      // so this deliberately does *not* set `_selectedAnnotationId` — that
      // would point the sliders and Delete at an annotation the canvas draws
      // without handles.
      _activeTool = CanvasTool.select;
    });
  }

  /// Closes the panel and drops every cached page. Called whenever the editor
  /// switches to a different bitmap.
  void _resetOcr() {
    _ocrService.clearCache();
    _ocrRequestToken++;
    _ocrResult = null;
    _isOcrRunning = false;
    _ocrUnavailableReason = null;
  }

  void _onAnnotationAdded(Annotation annotation) {
    _pushUndoState();
    setState(() {
      _annotations = [..._annotations, annotation];
    });
    _syncCurrentCaptureAnnotations();
  }

  // Gene - Dec, 26, 2026: group delete, group duplicate, align, distribute, magnifier reset, and layer handlers
  void _deleteAnnotationsByIds(Set<String> targetIds) {
    if (targetIds.isEmpty) return;
    final deletable = _annotations
        .where((a) => targetIds.contains(a.id) && !a.isLocked)
        .toList();
    if (deletable.isEmpty) {
      final hasLockedTarget = _annotations.any(
        (a) => targetIds.contains(a.id) && a.isLocked,
      );
      if (hasLockedTarget) {
        _showToast('Unlock layer before deleting');
      }
      return;
    }

    _pushUndoState();
    final deletableIds = deletable.map((a) => a.id).toSet();
    final remaining = _annotations
        .where((a) => !deletableIds.contains(a.id))
        .toList();
    final deletedStepMarker = deletable.any(
      (a) => a.tool == CanvasTool.stepMarker,
    );

    if (deletedStepMarker) {
      var step = 1;
      final resequenced = remaining.map((ann) {
        if (ann.tool == CanvasTool.stepMarker) {
          final updated = ann.copyWith(stepNumber: step);
          step++;
          return updated;
        }
        return ann;
      }).toList();
      setState(() {
        _annotations = resequenced;
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..removeAll(deletableIds);
        if (_selectedAnnotationId != null &&
            deletableIds.contains(_selectedAnnotationId)) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
        _stepCounter = step;
      });
    } else {
      setState(() {
        _annotations = remaining;
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..removeAll(deletableIds);
        if (_selectedAnnotationId != null &&
            deletableIds.contains(_selectedAnnotationId)) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
      });
    }
    _syncCurrentCaptureAnnotations();
  }

  void _handleDeleteSelectedAnnotations() {
    _deleteAnnotationsByIds(_effectiveSelectedIds);
  }

  void _handleDuplicateSelectedAnnotations() {
    final ids = _effectiveSelectedIds;
    if (ids.isEmpty) return;
    final targets = _annotations
        .where((a) => ids.contains(a.id) && !a.isLocked)
        .toList();
    if (targets.isEmpty) {
      _showToast('Unlock layer before duplicating');
      return;
    }

    _pushUndoState();
    const uuid = Uuid();
    final clones = <Annotation>[
      for (final ann in targets)
        ann
            .translated(const Offset(16, 16))
            .copyWith(id: uuid.v4(), isLocked: false),
    ];
    setState(() {
      _annotations = [..._annotations, ...clones];
      _selectedAnnotationIds = {for (final c in clones) c.id};
      _selectedAnnotationId = clones.last.id;
    });
    _syncCurrentCaptureAnnotations();
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  void _handleAlignSelected(AlignmentAxis axis) {
    final aligned = AnnotationAlignment.align(
      _annotations,
      _effectiveSelectedIds,
      axis,
    );
    if (identical(aligned, _annotations) || listEquals(aligned, _annotations)) {
      return;
    }
    _pushUndoState();
    setState(() {
      _annotations = aligned;
    });
    _syncCurrentCaptureAnnotations();
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  void _handleDistributeSelected(DistributeAxis axis) {
    final distributed = AnnotationAlignment.distribute(
      _annotations,
      _effectiveSelectedIds,
      axis,
    );
    if (identical(distributed, _annotations) ||
        listEquals(distributed, _annotations)) {
      return;
    }
    _pushUndoState();
    setState(() {
      _annotations = distributed;
    });
    _syncCurrentCaptureAnnotations();
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  void _handleResetMagnifierTarget() {
    final ann = _selectedAnnotation;
    if (ann == null ||
        ann.tool != CanvasTool.magnifier ||
        ann.isLocked ||
        ann.controlPoint == null) {
      return;
    }
    final idx = _annotations.indexWhere((a) => a.id == ann.id);
    if (idx == -1) return;
    _pushUndoState();
    setState(() {
      _annotations = List<Annotation>.of(_annotations);
      _annotations[idx] = _annotations[idx].copyWith(controlPoint: null);
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleSelectLayer(String id, {bool additive = false}) {
    final ann = _annotations.where((a) => a.id == id).firstOrNull;
    if (ann == null) return;
    if (ann.isHidden) {
      _showToast('Layer is hidden. Show it to select on canvas.');
      return;
    }
    if (ann.isLocked) {
      _showToast('Layer is locked. Unlock it to select on canvas.');
      return;
    }

    late final Set<String> nextIds;
    late final String? nextPrimary;
    if (additive) {
      nextIds = Set<String>.from(_effectiveSelectedIds);
      if (nextIds.contains(id)) {
        nextIds.remove(id);
        nextPrimary = nextIds.isNotEmpty ? nextIds.last : null;
      } else {
        nextIds.add(id);
        nextPrimary = id;
      }
    } else {
      nextIds = <String>{id};
      nextPrimary = id;
    }

    setState(() {
      if (_activeTool != CanvasTool.select) {
        _activeTool = CanvasTool.select;
      }
      _selectedAnnotationIds = nextIds;
      _selectedAnnotationId = nextPrimary;
    });

    final primaryAnn = _selectedAnnotation;
    if (primaryAnn != null) {
      final p = _activeProjection;
      final viewScale = _zoomScale > 1e-4 ? _zoomScale : 1.0;
      var mapped = (p != null && p.isValid)
          ? primaryAnn.mappedToCanvasSpace(p)
          : primaryAnn;
      if (p != null && p.isValid && (viewScale - 1.0).abs() >= 1e-4) {
        mapped = mapped.copyWith(
          strokeWidth: mapped.strokeWidth * viewScale,
          fontSize: mapped.fontSize * viewScale,
          borderRadius: mapped.borderRadius * viewScale,
          blurStrength: mapped.blurStrength * viewScale,
        );
      }
      _updateActiveToolProperty(
        syncOnly: true,
        activeColor: mapped.color,
        textBackgroundColor: mapped.backgroundColor,
        fillColor: mapped.fillColor,
        strokeWidth: mapped.strokeWidth,
        fontSize: mapped.fontSize,
        opacity: mapped.opacity,
        isFilled: mapped.fill,
        borderRadius: mapped.borderRadius,
        shapeKind: mapped.shapeKind,
        lineStyle: mapped.lineStyle,
        blurType: mapped.blurType,
        blurStrength: mapped.blurStrength,
        hasShadow: mapped.hasShadow,
        isDoubleArrow: mapped.isDoubleArrow,
        magnification: mapped.magnification,
        dimOpacity: mapped.dimOpacity,
      );
    }
  }

  void _handleReorderLayers(int oldBackToFront, int newBackToFront) {
    if (oldBackToFront < 0 ||
        oldBackToFront >= _annotations.length ||
        newBackToFront < 0 ||
        newBackToFront >= _annotations.length ||
        oldBackToFront == newBackToFront) {
      return;
    }
    _pushUndoState();
    setState(() {
      final reordered = List<Annotation>.of(_annotations);
      final moved = reordered.removeAt(oldBackToFront);
      reordered.insert(newBackToFront, moved);
      _annotations = reordered;
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleToggleLayerVisibility(String id) {
    final idx = _annotations.indexWhere((a) => a.id == id);
    if (idx == -1) return;
    _pushUndoState();
    final nextHidden = !_annotations[idx].isHidden;
    setState(() {
      _annotations = List<Annotation>.of(_annotations);
      _annotations[idx] = _annotations[idx].copyWith(isHidden: nextHidden);
      if (nextHidden) {
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..remove(id);
        if (_selectedAnnotationId == id) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
      }
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleToggleLayerLock(String id) {
    final idx = _annotations.indexWhere((a) => a.id == id);
    if (idx == -1) return;
    _pushUndoState();
    final nextLocked = !_annotations[idx].isLocked;
    setState(() {
      _annotations = List<Annotation>.of(_annotations);
      _annotations[idx] = _annotations[idx].copyWith(isLocked: nextLocked);
      if (nextLocked) {
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..remove(id);
        if (_selectedAnnotationId == id) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
      }
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleDeleteLayer(String id) {
    final idx = _annotations.indexWhere((a) => a.id == id);
    if (idx == -1) return;
    if (_annotations[idx].isLocked) {
      _showToast('Unlock layer before deleting');
      return;
    }
    _deleteAnnotationsByIds(<String>{id});
  }

  // Old single-select delete/duplicate preserved below:
  // void _deleteSelectedAnnotation() {
  //   if (_selectedAnnotationId == null) return;
  //   _pushUndoState();
  //   final deletingAnn = _annotations
  //       .where((a) => a.id == _selectedAnnotationId)
  //       .firstOrNull;
  //   final remaining = _annotations
  //       .where((a) => a.id != _selectedAnnotationId)
  //       .toList();
  //
  //   // Auto re-sequence step markers if a step marker was deleted
  //   if (deletingAnn != null && deletingAnn.tool == CanvasTool.stepMarker) {
  //     int step = 1;
  //     final resequenced = remaining.map((ann) {
  //       if (ann.tool == CanvasTool.stepMarker) {
  //         final updated = ann.copyWith(stepNumber: step);
  //         step++;
  //         return updated;
  //       }
  //       return ann;
  //     }).toList();
  //     setState(() {
  //       _annotations = resequenced;
  //       _selectedAnnotationId = null;
  //       _stepCounter = step;
  //     });
  //   } else {
  //     setState(() {
  //       _annotations = remaining;
  //       _selectedAnnotationId = null;
  //     });
  //   }
  //   _syncCurrentCaptureAnnotations();
  // }

  void _renumberStepMarkers() {
    _pushUndoState();
    int currentStep = 1;
    final updated = _annotations.map((ann) {
      if (ann.tool == CanvasTool.stepMarker) {
        final renumbered = ann.copyWith(stepNumber: currentStep);
        currentStep++;
        return renumbered;
      }
      return ann;
    }).toList();

    setState(() {
      _annotations = updated;
      _stepCounter = currentStep;
    });
    _syncCurrentCaptureAnnotations();
    _showToast('Step numbers resequenced (1 to ${currentStep - 1})');
  }

  // Gene - Nov, 23, 2026: Added _duplicateSelectedAnnotation so StylePicker's Duplicate action stays in sync with MainScreen and EditorCanvas.
  // Old:
  // void _duplicateSelectedAnnotation() {
  //   final ann = _selectedAnnotation;
  //   if (ann == null) return;
  //   final p = _activeProjection;
  //   final step = (p != null && p.isValid)
  //       ? p.toImageLength(20.0 / (_zoomScale > 1e-4 ? _zoomScale : 1.0))
  //       : 20.0;
  //   final clone = ann
  //       .translated(Offset(step, step))
  //       .copyWith(id: const Uuid().v4());
  //   _onAnnotationAdded(clone);
  //   setState(() => _selectedAnnotationId = clone.id);
  //   unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  // }

  /// Moves the selected annotation to the top or the bottom of the paint order.
  void _reorderSelectedAnnotation({required bool toFront}) {
    if (_selectedAnnotationId == null) return;
    final idx = _annotations.indexWhere((a) => a.id == _selectedAnnotationId);
    if (idx == -1) return;
    if (toFront && idx == _annotations.length - 1) return;
    if (!toFront && idx == 0) return;

    _pushUndoState();
    setState(() {
      final reordered = List<Annotation>.of(_annotations);
      final item = reordered.removeAt(idx);
      if (toFront) {
        reordered.add(item);
      } else {
        reordered.insert(0, item);
      }
      _annotations = reordered;
    });
    _syncCurrentCaptureAnnotations();
  }

  void _onAnnotationsUpdated(List<Annotation> updatedList) {
    _pushUndoState();
    setState(() {
      _annotations = List.from(updatedList);
    });
    _syncCurrentCaptureAnnotations();
    // Gene - Dec, 8, 2026: expand canvas if a moved or nudged image patch crosses the canvas border
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  /// Live update during drag/resize/rotate – no undo push (undo is pushed once
  /// at gesture start) and the database write is debounced.
  void _onAnnotationsLiveUpdated(List<Annotation> updatedList) {
    setState(() {
      _annotations = List.from(updatedList);
    });
    _syncCurrentCaptureAnnotations(debounce: true);
    // Gene - Dec, 8, 2026: expand canvas if dragging, resizing, or dropping a patch crosses the canvas border
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  Future<void> _applyHistorySnapshot(
    CanvasSnapshot snapshot,
    List<CanvasSnapshot> pushTo,
  ) async {
    final capture = _activeCapture;

    // Only carry bitmap pixels into the opposite stack when the step being
    // reversed actually changed them.
    Uint8List? currentBytes;
    if (snapshot.imageBytes != null &&
        capture != null &&
        File(capture.filePath).existsSync()) {
      currentBytes = await File(capture.filePath).readAsBytes();
    }
    pushTo.add(
      CanvasSnapshot(
        imageBytes: currentBytes,
        annotations: List.from(_annotations),
      ),
    );
    // This is the one push that does not go through `_pushUndoState`, so it is
    // also the one that could grow a stack past the budget unchecked.
    _trimUndoStack();

    if (snapshot.imageBytes != null && capture != null) {
      await _replaceActiveImageBytes(
        snapshot.imageBytes!,
        targetPath: capture.filePath,
      );
    }

    // The selection can move during the file read and write above; applying
    // this snapshot's annotations to a capture it did not come from would
    // silently transplant one capture's markup onto another.
    if (!mounted || _activeCapture?.id != capture?.id) return;

    setState(() {
      _bumpImageRevision();
      _historyRevision++;
      _annotations = List.from(snapshot.annotations);
      // Gene - Dec, 26, 2026: clear multi-select IDs alongside primary selection on undo/redo
      _selectedAnnotationId = null;
      _selectedAnnotationIds = <String>{};
      _stepCounter = _findMaxStepNumber(snapshot.annotations) + 1;
      // Gene - Dec, 26, 2026: drop cached OCR text when undo/redo restores a different bitmap
      if (snapshot.imageBytes != null && capture != null) {
        _clearInMemoryOcrText(capture.id);
      }
    });
    _syncCurrentCaptureAnnotations();
    if (snapshot.imageBytes != null && capture != null) {
      _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty) return;
    _propertyUndoAnnotationId = null;
    await _applyHistorySnapshot(_undoStack.removeLast(), _redoStack);
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty) return;
    _propertyUndoAnnotationId = null;
    await _applyHistorySnapshot(_redoStack.removeLast(), _undoStack);
  }

  void _clearAnnotations() {
    if (_annotations.isNotEmpty) {
      _pushUndoState();
      setState(() {
        _annotations = [];
        // Gene - Dec, 26, 2026: clear selection IDs on clear all
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
      });
      _syncCurrentCaptureAnnotations();
    }
  }

  /// Gate every capture trigger on the OS grant.
  ///
  /// Returns false and explains when the grant is missing. macOS only applies
  /// a newly granted Screen Recording permission after a relaunch, so the
  /// message says that rather than inviting the user to retry immediately.
  ///
  // Gene - Oct, 06, 2026: Updated Screen Recording prompt instructions. On macOS Sonoma/Sequoia,
  // toggling an ad-hoc signed app off and on does not re-read or update a stale cdhash/csreq in TCC.db;
  // users must remove the stale entry via the [-] button or tccutil, then grant and relaunch.
  // Old implementation:
  // /// The "already on? turn it off and on" wording is deliberate: TCC binds the
  // /// grant to the binary's code signature, so after a rebuild or update of an
  // /// ad-hoc signed build the toggle in System Settings still shows on for the
  // /// old binary while this one is refused. Re-toggling rebinds it.
  // Future<bool> _ensureCapturePermission() async {
  //   if (await _captureService.hasScreenCapturePermission()) return true;
  //   if (!mounted) return false;
  //   _showToast(
  //     'SnipSnap needs Screen Recording access. In System Settings > Privacy & '
  //     'Security > Screen Recording, turn SnipSnap on (if it already shows on, '
  //     'turn it off and on again), then relaunch SnipSnap.',
  //     duration: const Duration(seconds: 8),
  //     action: SnackBarAction(
  //       label: 'Open Settings',
  //       textColor: _theme.emphasis,
  //       onPressed: () =>
  //           unawaited(_captureService.openScreenRecordingSettings()),
  //     ),
  //   );
  //   return false;
  // }
  // Gene - Nov, 25, 2026: Replaced snackbar with an actionable recovery dialog offering one-click Reset & Reopen for stale TCC entries (common once when upgrading from an ad-hoc build to a Developer ID signed release).
  // Old implementation:
  // Future<bool> _ensureCapturePermission() async {
  //   if (await _captureService.hasScreenCapturePermission()) return true;
  //   if (!mounted) return false;
  //   _showToast(
  //     'SnipSnap needs Screen Recording access. In System Settings > Privacy & '
  //     'Security > Screen Recording, turn SnipSnap on. If already on, remove SnipSnap '
  //     'using the [-] button first, then quit & reopen SnipSnap.',
  //     duration: const Duration(seconds: 10),
  //     action: SnackBarAction(
  //       label: 'Open Settings',
  //       textColor: _theme.emphasis,
  //       onPressed: () =>
  //           unawaited(_captureService.openScreenRecordingSettings()),
  //     ),
  //   );
  //   return false;
  // }
  // Gene - Dec, 01, 2026: Show the blocking Screen Recording modal at most once per launch, offer non-destructive Relaunch when already toggled ON, and avoid re-popping when Settings was just opened.
  // Old implementation:
  // Future<bool> _ensureCapturePermission() async {
  //   if (await _captureService.hasScreenCapturePermission()) return true;
  //   if (!mounted) return false;
  //   final dialogCtx = _dialogContext;
  //   if (dialogCtx == null || !dialogCtx.mounted) {
  //     _showToast(
  //       'SnipSnap needs Screen Recording access. In System Settings > Privacy & '
  //       'Security > Screen Recording, turn SnipSnap on. If already on, remove SnipSnap '
  //       'using the [-] button first, then quit & reopen SnipSnap.',
  //       duration: const Duration(seconds: 10),
  //       action: SnackBarAction(
  //         label: 'Open Settings',
  //         textColor: _theme.emphasis,
  //         onPressed: () =>
  //             unawaited(_captureService.openScreenRecordingSettings()),
  //       ),
  //     );
  //     return false;
  //   }
  //   final t = _theme;
  //   await showDialog<void>(
  //     context: dialogCtx,
  //     builder: (ctx) => AlertDialog(
  //       backgroundColor: t.surfaceRaised,
  //       shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  //       title: Text(
  //         'Screen Recording Permission Needed',
  //         style: TextStyle(
  //           color: t.ink,
  //           fontSize: 16,
  //           fontWeight: FontWeight.w600,
  //         ),
  //       ),
  //       content: SizedBox(
  //         width: 440,
  //         child: Text(
  //           'SnipSnap needs macOS Screen Recording access to capture your screen.\n\n'
  //           'If SnipSnap is already toggled ON in System Settings (which happens once '
  //           'after upgrading from an older unsigned build), click Reset & Reopen to '
  //           'clear the stale macOS entry automatically, then allow permission once — '
  //           'future signed updates will keep it automatically.',
  //           style: TextStyle(color: t.inkMuted, fontSize: 13, height: 1.45),
  //         ),
  //       ),
  //       actions: [
  //         TextButton(
  //           onPressed: () => Navigator.of(ctx).pop(),
  //           child: Text('Later', style: TextStyle(color: t.inkMuted)),
  //         ),
  //         OutlinedButton(
  //           onPressed: () {
  //             Navigator.of(ctx).pop();
  //             unawaited(
  //               _captureService.resetScreenCapturePermissionAndRelaunch(),
  //             );
  //           },
  //           child: Text('Reset & Reopen', style: TextStyle(color: t.ink)),
  //         ),
  //         FilledButton(
  //           style: FilledButton.styleFrom(backgroundColor: t.emphasis),
  //           onPressed: () {
  //             Navigator.of(ctx).pop();
  //             unawaited(_captureService.openScreenRecordingSettings());
  //           },
  //           child: const Text('Open Settings'),
  //         ),
  //       ],
  //     ),
  //   );
  //   return false;
  // }
  Future<bool> _ensureCapturePermission() async {
    if (await _captureService.hasScreenCapturePermission()) return true;
    if (!mounted) return false;
    final dialogCtx = _dialogContext;
    if (_permissionDialogShownThisLaunch ||
        dialogCtx == null ||
        !dialogCtx.mounted) {
      final openedSettings =
          _captureService.hasOpenedScreenRecordingSettingsThisLaunch;
      _showToast(
        openedSettings
            ? 'If SnipSnap is toggled ON in Screen Recording, click Relaunch so macOS applies it.'
            : 'SnipSnap needs Screen Recording access. Turn SnipSnap ON in Settings, or Relaunch if already enabled.',
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: openedSettings ? 'Relaunch' : 'Open Settings',
          textColor: _theme.emphasis,
          onPressed: () => unawaited(
            openedSettings
                ? _captureService.relaunchApp()
                : _captureService.openScreenRecordingSettings(),
          ),
        ),
      );
      return false;
    }
    _permissionDialogShownThisLaunch = true;
    final t = _theme;
    await showDialog<void>(
      context: dialogCtx,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surfaceRaised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          'Screen Recording Permission Needed',
          style: TextStyle(
            color: t.ink,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: SizedBox(
          width: 460,
          child: Text(
            'SnipSnap needs macOS Screen Recording access to capture your screen.\n\n'
            '• Not enabled yet: click Open Settings and toggle SnipSnap ON.\n'
            '• Already toggled ON: click Relaunch — macOS requires restarting a running app to apply the toggle.\n'
            '• Upgraded from an older unsigned build and still blocked after relaunch: use Reset & Reopen once.',
            style: TextStyle(color: t.inkMuted, fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Later', style: TextStyle(color: t.inkMuted)),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(
                _captureService.resetScreenCapturePermissionAndRelaunch(),
              );
            },
            child: Text('Reset & Reopen', style: TextStyle(color: t.inkMuted)),
          ),
          OutlinedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(_captureService.relaunchApp());
            },
            child: Text('Relaunch', style: TextStyle(color: t.ink)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: t.emphasis),
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(_captureService.openScreenRecordingSettings());
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
    return false;
  }

  // Capture Triggers
  // Gene - Oct, 27, 2026: Handled "scrolling:x:y:w:h" result from interactive capture overlay to launch panoramic capture.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off panoramic scrolling capture route from interactive capture for beta testing.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       final parts = path.substring('scrolling:'.length).split(':');
  //       if (parts.length == 4) {
  //         final x = double.tryParse(parts[0]) ?? 0.0;
  //         final y = double.tryParse(parts[1]) ?? 0.0;
  //         final w = double.tryParse(parts[2]) ?? 800.0;
  //         final h = double.tryParse(parts[3]) ?? 600.0;
  //         final rect = Rect.fromLTWH(x, y, w, h);
  //         await _handleScrollingCapture(rect);
  //       }
  //       return;
  //     }
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Nov, 08, 2026: Support interactive overlay returning "record:x:y:w:h" when Record button is clicked.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       // Panoramic capture switched off for beta testing.
  //       return;
  //     }
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Nov, 13, 2026: Pass current recording options into interactive capture so switching to Video preserves settings, and auto-hide main window before starting recording countdown.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       // Panoramic capture switched off for beta testing.
  //       return;
  //     }
  //     if (path.startsWith('record:')) {
  //       await _startRecordingFromOverlayString(path);
  //       return;
  //     }
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Nov, 24, 2026: Add _isCapturing re-entrancy guard, skip unnecessary audio device enumeration before still captures, and bring main window to foreground on Windows after capture completes.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   unawaited(_recordingController.refreshAudioDevices());
  //   ...
  //   await _addCaptureFromPath(path);
  // }
  // Gene - Dec, 26, 2026: route background still captures to quick-access overlay and keep frontmost captures in editor
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   // Gene - Dec, 01, 2026: Record capture flow breadcrumbs in memory / native ring buffer for post-capture crash diagnosis.
  //   CrashLogService.recordBreadcrumb('interactiveCapture:start');
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive(
  //     initialFps: _recordingController.fps,
  //     initialRecordMic: _recordingController.recordMicrophone,
  //     initialMicDeviceId: _recordingController.selectedMicrophoneId,
  //     initialRecordSystemAudio: _recordingController.recordSystemAudio,
  //     initialRecordCursor: _recordingController.recordCursor,
  //     initialHighlightClicks: _recordingController.highlightClicks,
  //   );
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       CrashLogService.recordBreadcrumb('interactiveCapture:scrolling');
  //       final parts = path.substring('scrolling:'.length).split(':');
  //       if (parts.length == 4) {
  //         final x = double.tryParse(parts[0]) ?? 0.0;
  //         final y = double.tryParse(parts[1]) ?? 0.0;
  //         final w = double.tryParse(parts[2]) ?? 800.0;
  //         final h = double.tryParse(parts[3]) ?? 600.0;
  //         await _captureService.setMainWindowVisible(false);
  //         await Future<void>.delayed(
  //           Duration(milliseconds: Platform.isWindows ? 30 : 80),
  //         );
  //         await _handleScrollingCapture(Rect.fromLTWH(x, y, w, h));
  //       }
  //       return;
  //     }
  //     if (path.startsWith('record:')) {
  //       CrashLogService.recordBreadcrumb('interactiveCapture:record');
  //       await _captureService.setMainWindowVisible(false);
  //       await Future<void>.delayed(
  //         Duration(milliseconds: Platform.isWindows ? 30 : 120),
  //       );
  //       await _startRecordingFromOverlayString(path);
  //       return;
  //     }
  //     CrashLogService.recordBreadcrumb('interactiveCapture:addCapture');
  //     await _addCaptureFromPath(path);
  //     CrashLogService.recordBreadcrumb('interactiveCapture:addCapture_done');
  //     if (Platform.isWindows) {
  //       CrashLogService.recordBreadcrumb('interactiveCapture:showWindow');
  //       unawaited(_captureService.setMainWindowVisible(true));
  //     }
  //   } else {
  //     CrashLogService.recordBreadcrumb('interactiveCapture:cancelled');
  //   }
  // }
  // Gene - Dec, 26, 2026: accept wasFrontmostOverride so off-screen repeat fallback preserves frontmost state
  // Future<void> _handleInteractiveCapture() async {
  Future<void> _handleInteractiveCapture({bool? wasFrontmostOverride}) async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    // final wasFrontmost = await _captureService.isMainWindowFrontmost();
    final wasFrontmost =
        wasFrontmostOverride ?? await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    CrashLogService.recordBreadcrumb('interactiveCapture:start');
    setState(() => _isCapturing = true);
    final path = await _captureService.captureInteractive(
      initialFps: _recordingController.fps,
      initialRecordMic: _recordingController.recordMicrophone,
      initialMicDeviceId: _recordingController.selectedMicrophoneId,
      initialRecordSystemAudio: _recordingController.recordSystemAudio,
      initialRecordCursor: _recordingController.recordCursor,
      initialHighlightClicks: _recordingController.highlightClicks,
      keepMainWindowHidden: !wasFrontmost && _quickAccessOverlayService.enabled,
    );
    if (mounted) setState(() => _isCapturing = false);
    if (!mounted) return;
    if (path != null) {
      if (path.startsWith('scrolling:')) {
        CrashLogService.recordBreadcrumb('interactiveCapture:scrolling');
        final parts = path.substring('scrolling:'.length).split(':');
        if (parts.length == 4) {
          final x = double.tryParse(parts[0]) ?? 0.0;
          final y = double.tryParse(parts[1]) ?? 0.0;
          final w = double.tryParse(parts[2]) ?? 800.0;
          final h = double.tryParse(parts[3]) ?? 600.0;
          await _captureService.setMainWindowVisible(false);
          await Future<void>.delayed(
            Duration(milliseconds: Platform.isWindows ? 30 : 80),
          );
          await _handleScrollingCapture(
            Rect.fromLTWH(x, y, w, h),
            null,
            wasFrontmost,
          );
        }
        return;
      }
      if (path.startsWith('record:')) {
        CrashLogService.recordBreadcrumb('interactiveCapture:record');
        await _captureService.setMainWindowVisible(false);
        await Future<void>.delayed(
          Duration(milliseconds: Platform.isWindows ? 30 : 120),
        );
        await _startRecordingFromOverlayString(path);
        return;
      }
      CrashLogService.recordBreadcrumb('interactiveCapture:addCapture');
      final created = await _addCaptureFromPath(
        path,
        selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
      );
      CrashLogService.recordBreadcrumb('interactiveCapture:addCapture_done');
      await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
    } else {
      CrashLogService.recordBreadcrumb('interactiveCapture:cancelled');
    }
  }

  void _handleLastCaptureRegionRecorded(LastCaptureRegion region) {
    unawaited(_lastRegionService.record(region));
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _handleRepeatLastRegion() async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    final region =
        _lastRegionService.current ?? await _lastRegionService.load();
    if (!mounted) return;
    if (region == null || !region.isValid) {
      _showToast('No previous region saved. Drag to select an area.');
      await _handleInteractiveCapture();
      return;
    }

    final wasFrontmost = await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    setState(() => _isCapturing = true);
    if (wasFrontmost) {
      await _captureService.setMainWindowVisible(false);
      await Future<void>.delayed(
        Duration(milliseconds: Platform.isWindows ? 40 : 120),
      );
    }
    final path = await _captureService.captureRegionToFile(region);
    if (mounted) setState(() => _isCapturing = false);
    if (!mounted) return;
    if (path == null) {
      // Gene - Dec, 26, 2026: wait for window restore and keep frontmost state on fallback snip
      // if (wasFrontmost) {
      //   unawaited(_captureService.setMainWindowVisible(true));
      // }
      // _showToast('Previous region is off-screen. Drag to select a new area.');
      // await _handleInteractiveCapture();
      if (wasFrontmost) {
        await _captureService.setMainWindowVisible(true);
        if (!mounted) return;
      }
      _showToast('Previous region is off-screen. Drag to select a new area.');
      await _handleInteractiveCapture(wasFrontmostOverride: wasFrontmost);
      return;
    }

    final created = await _addCaptureFromPath(
      path,
      selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
    );
    await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
  }

  Future<void> _routeStillCapturePresentation(
    CaptureItem? item, {
    required bool wasFrontmost,
  }) async {
    if (!mounted) return;
    if (item != null && !wasFrontmost && _quickAccessOverlayService.enabled) {
      final darkTheme = _theme.isDark;
      final shown = await _quickAccessOverlayService.showCard(
        id: item.id,
        imagePath: item.filePath,
        title: item.title,
        isDark: darkTheme,
        initialBadge: _autoCopyAfterCapture ? 'Copied' : null,
      );
      if (shown) {
        return;
      }
    }
    if (!mounted) return;
    if (item != null && _activeCapture?.id != item.id) {
      _selectCaptureItem(item);
    }
    unawaited(_captureService.setMainWindowVisible(true));
  }

  Future<CaptureItem?> _resolveCaptureById(String id) async {
    // Gene - Dec, 26, 2026: prefer _activeCapture first so live framing and metadata are kept
    if (_activeCapture?.id == id) return _activeCapture;
    for (final c in _captures) {
      if (c.id == id) return c;
    }
    // if (_activeCapture?.id == id) return _activeCapture;
    if (_lastPersist != null) {
      await _lastPersist;
    }
    return DatabaseService.loadCaptureByIdFromDb(id);
  }

  Future<Uint8List?> _renderBytesForQuickAccess(CaptureItem item) async {
    if (item.isVideo) return null;
    final hasLiveFraming = item.framing?.enabled == true;
    final anns = item.id == _activeCapture?.id
        ? _annotations
        : item.annotations;
    if (!hasLiveFraming && anns.isEmpty) {
      if (File(item.filePath).existsSync()) {
        return File(item.filePath).readAsBytes();
      }
      return null;
    }
    if (hasLiveFraming ||
        (anns.isNotEmpty && !item.annotationsNeedConversion)) {
      try {
        Color? edgeColor = item.id == _activeCapture?.id
            ? _activeSampledEdgeColor
            : null;
        if (edgeColor == null && hasLiveFraming && item.framing!.inset > 0) {
          final decoded = await RenderService.decodeImageFile(item.filePath);
          if (decoded != null) {
            try {
              edgeColor = await FramingEdgeSampler.sampleFromUiImage(decoded);
            } finally {
              decoded.dispose();
            }
          }
        }
        final rendered = await RenderService.renderFlattenedPng(
          imagePath: item.filePath,
          annotations: item.annotationsNeedConversion ? const [] : anns,
          canvasSize: _canvasSize,
          framing: hasLiveFraming ? item.framing : null,
          autoEdgeColor: edgeColor,
        );
        if (rendered != null) return rendered;
      } catch (e) {
        debugPrint('SnipSnap quick-access render fallback: $e');
      }
    }
    if (File(item.filePath).existsSync()) {
      return File(item.filePath).readAsBytes();
    }
    return null;
  }

  Future<void> _handleQuickAccessAction(
    String id,
    QuickAccessAction action,
  ) async {
    switch (action) {
      case QuickAccessAction.copy:
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null) return;
        if (item.isVideo) {
          final ok = await ClipboardService.copyFileToClipboard(item.filePath);
          if (ok) {
            unawaited(_quickAccessOverlayService.showFeedback(id, 'Copied'));
          }
          return;
        }
        final bytes = await _renderBytesForQuickAccess(item);
        if (!mounted || bytes == null || bytes.isEmpty) return;
        final ok = await ClipboardService.copyImageBytesToClipboard(bytes);
        if (ok) {
          unawaited(_quickAccessOverlayService.showFeedback(id, 'Copied'));
        }
      case QuickAccessAction.edit:
        unawaited(_quickAccessOverlayService.dismissCard(id));
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null) return;
        _selectCaptureItem(item);
        await _captureService.setMainWindowVisible(true);
      case QuickAccessAction.pin:
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null || item.isVideo) return;
        final bytes = await _renderBytesForQuickAccess(item);
        if (!mounted || bytes == null || bytes.isEmpty) return;
        await _captureService.pinImageToScreen(
          pngBytes: bytes,
          title: item.title,
        );
        if (!mounted) return;
        unawaited(_quickAccessOverlayService.dismissCard(id));
      case QuickAccessAction.ocr:
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null || item.isVideo) return;
        final result = await _ocrService.extractText(item.filePath);
        if (!mounted) return;
        if (!result.hasError) {
          final text = result.plainText.trim();
          if (_lastPersist != null) {
            await _lastPersist;
          }
          await DatabaseService.updateCaptureOcrText(item.id, text);
          _handleCaptureOcrIndexed(item.id, text);
          if (text.isNotEmpty) {
            await Clipboard.setData(ClipboardData(text: text));
            unawaited(
              _quickAccessOverlayService.showFeedback(id, 'Text copied'),
            );
          } else {
            unawaited(
              _quickAccessOverlayService.showFeedback(id, 'No text found'),
            );
          }
        } else {
          unawaited(
            _quickAccessOverlayService.showFeedback(id, 'OCR unavailable'),
          );
        }
      case QuickAccessAction.save:
        unawaited(_quickAccessOverlayService.dismissCard(id));
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null) return;
        _selectCaptureItem(item);
        await _captureService.setMainWindowVisible(true);
        if (!mounted) return;
        await _handleSaveAs();
      case QuickAccessAction.dismissed:
        break;
    }
  }

  Future<void> _handleToggleQuickAccessOverlay(bool next) async {
    await _quickAccessOverlayService.setEnabled(next);
    if (!mounted) return;
    setState(() {});
    _showToast(
      next ? 'Quick-Access Overlay enabled' : 'Quick-Access Overlay disabled',
    );
  }

  Future<void> _handleCycleQuickAccessAutoDismiss() async {
    final nextSeconds = _quickAccessOverlayService.nextAutoDismissSeconds();
    await _quickAccessOverlayService.setAutoDismissSeconds(nextSeconds);
    if (!mounted) return;
    setState(() {});
    _showToast(
      'Overlay auto-dismiss: ${_quickAccessOverlayService.autoDismissLabel}',
    );
  }

  // Gene - Nov, 13, 2026: Parse extended Snagit pre-recording overlay config, auto-hide/restore SnipSnap window, run 3-2-1 countdown, and support in-place Cut/Trim + Undo/Save Copy + Animated GIF export.
  // Old implementation:
  // Future<void> _startRecordingFromOverlayString(String recordSpec) async {
  //   final parts = recordSpec.substring('record:'.length).split(':');
  //   if (parts.length == 4) {
  //     final x = double.tryParse(parts[0]) ?? 0.0;
  //     final y = double.tryParse(parts[1]) ?? 0.0;
  //     final w = double.tryParse(parts[2]) ?? 0.0;
  //     final h = double.tryParse(parts[3]) ?? 0.0;
  //     if (w <= 4 || h <= 4) {
  //       final started = await _recordingController.startFullScreenRecording();
  //       if (!started && mounted) {
  //         _showToast('Could not start full screen recording');
  //       }
  //     } else {
  //       final started = await _recordingController.startAreaRecording(
  //         Rect.fromLTWH(x, y, w, h),
  //       );
  //       if (!started && mounted) {
  //         _showToast('Could not start area screen recording');
  //       }
  //     }
  //   }
  // }
  //
  // Future<void> _handleRecordArea() async {
  //   if (_recordingController.isRecording) {
  //     await _recordingController.stopRecording();
  //     return;
  //   }
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive(
  //     initialMode: 'record',
  //   );
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('record:')) {
  //       await _startRecordingFromOverlayString(path);
  //     } else if (!path.startsWith('scrolling:')) {
  //       await _addCaptureFromPath(path);
  //     }
  //   }
  // }
  //
  // Future<void> _handleRecordFullScreen() async {
  //   if (_recordingController.isRecording) {
  //     await _recordingController.stopRecording();
  //     return;
  //   }
  //   if (!await _ensureCapturePermission()) return;
  //   final started = await _recordingController.startFullScreenRecording();
  //   if (!started && mounted) {
  //     _showToast('Could not start full screen recording');
  //   }
  // }
  Future<void> _startRecordingFromOverlayString(String recordSpec) async {
    final req = OverlayRecordRequest.tryParse(recordSpec);
    if (req == null) {
      await _captureService.setMainWindowVisible(true);
      return;
    }
    if (req.fps != null) _recordingController.setFps(req.fps!);
    if (req.recordMicrophone != null) {
      _recordingController.setRecordMicrophone(req.recordMicrophone!);
    }
    if (req.microphoneDeviceId != null) {
      _recordingController.setSelectedMicrophoneId(req.microphoneDeviceId);
    }
    if (req.recordSystemAudio != null) {
      _recordingController.setRecordSystemAudio(req.recordSystemAudio!);
    }
    if (req.recordCursor != null) {
      _recordingController.setRecordCursor(req.recordCursor!);
    }
    if (req.highlightClicks != null) {
      _recordingController.setHighlightClicks(req.highlightClicks!);
    }
    if (_recordingController.recordMicrophone) {
      final hasMic = await _captureService.hasMicrophonePermission();
      if (!hasMic) {
        final granted = await _captureService.requestMicrophonePermission();
        if (!granted && mounted) {
          _showToast(
            'Microphone access denied — continuing with system audio/mute',
          );
          _recordingController.setRecordMicrophone(false);
        }
      }
    }

    // Gene - Nov, 13, 2026: Pass the selected display's Quartz region to startFullScreenRecording so secondary-monitor full-screen recordings stay on the chosen display.
    // Old implementation:
    // final bool started;
    // if (req.fullScreen) {
    //   started = await _recordingController.startFullScreenRecording(
    //     countdownSeconds: 3,
    //   );
    // } else {
    //   started = await _recordingController.startAreaRecording(
    //     Rect.fromLTWH(req.x, req.y, req.width, req.height),
    //     countdownSeconds: 3,
    //   );
    // }
    final bool started;
    if (req.fullScreen) {
      final displayRegion = (req.width >= 10 && req.height >= 10)
          ? Rect.fromLTWH(req.x, req.y, req.width, req.height)
          : null;
      started = await _recordingController.startFullScreenRecording(
        countdownSeconds: 3,
        displayRegion: displayRegion,
      );
    } else {
      started = await _recordingController.startAreaRecording(
        Rect.fromLTWH(req.x, req.y, req.width, req.height),
        countdownSeconds: 3,
      );
    }
    if (!started) {
      await _captureService.setMainWindowVisible(true);
      if (mounted) {
        _showToast(
          req.fullScreen
              ? 'Could not start full screen recording'
              : 'Could not start area screen recording',
        );
      }
    }
  }

  // Gene - Nov, 24, 2026: Guard against overlapping captures and avoid blocking recording overlay launch on audio device enumeration.
  Future<void> _handleRecordArea() async {
    if (_recordingController.isRecording) {
      await _recordingController.stopRecording();
      return;
    }
    // Gene - Dec, 02, 2026: Inform Linux users cleanly instead of falling through to a still screenshot, and handle Record->Snip->Scroll transitions without stranding the hidden main window.
    if (Platform.isLinux) {
      if (mounted) {
        _showToast(
          'Screen recording is currently available on macOS and Windows.',
        );
      }
      return;
    }
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    // unawaited(_recordingController.refreshAudioDevices()); replaces blocking await _recordingController.refreshAudioDevices();
    unawaited(_recordingController.refreshAudioDevices());
    await _captureService.setMainWindowVisible(false);
    // Gene - Nov, 13, 2026: Use minimal 30ms DWM settle on Windows where ShowWindow(SW_HIDE) is synchronous, keeping 120ms on macOS for WindowServer hide animation.
    // await Future<void>.delayed(const Duration(milliseconds: 120));
    await Future<void>.delayed(
      Duration(milliseconds: Platform.isWindows ? 30 : 120),
    );
    if (mounted) setState(() => _isCapturing = true);
    final path = await _captureService.captureInteractive(
      initialMode: 'record',
      initialFps: _recordingController.fps,
      initialRecordMic: _recordingController.recordMicrophone,
      initialMicDeviceId: _recordingController.selectedMicrophoneId,
      initialRecordSystemAudio: _recordingController.recordSystemAudio,
      initialRecordCursor: _recordingController.recordCursor,
      initialHighlightClicks: _recordingController.highlightClicks,
    );
    if (mounted) setState(() => _isCapturing = false);
    if (path == null) {
      await _captureService.setMainWindowVisible(true);
      return;
    }
    // Old implementation:
    // if (path.startsWith('record:')) {
    //   await _startRecordingFromOverlayString(path);
    // } else if (!path.startsWith('scrolling:')) {
    //   await _captureService.setMainWindowVisible(true);
    //   await _addCaptureFromPath(path);
    // }
    if (path.startsWith('record:')) {
      await _startRecordingFromOverlayString(path);
    } else if (path.startsWith('scrolling:')) {
      final parts = path.substring('scrolling:'.length).split(':');
      if (parts.length == 4) {
        final x = double.tryParse(parts[0]) ?? 0.0;
        final y = double.tryParse(parts[1]) ?? 0.0;
        final w = double.tryParse(parts[2]) ?? 800.0;
        final h = double.tryParse(parts[3]) ?? 600.0;
        await _handleScrollingCapture(Rect.fromLTWH(x, y, w, h));
      } else {
        await _captureService.setMainWindowVisible(true);
      }
    } else {
      await _captureService.setMainWindowVisible(true);
      await _addCaptureFromPath(path);
    }
  }

  // Gene - Nov, 24, 2026: Guard against overlapping captures in _handleRecordFullScreen.
  // Gene - Dec, 02, 2026: Show clear platform availability message on Linux.
  Future<void> _handleRecordFullScreen() async {
    if (Platform.isLinux) {
      if (mounted) {
        _showToast(
          'Screen recording is currently available on macOS and Windows.',
        );
      }
      return;
    }
    if (_recordingController.isRecording) {
      await _recordingController.stopRecording();
      return;
    }
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (_recordingController.recordMicrophone) {
      final hasMic = await _captureService.hasMicrophonePermission();
      if (!hasMic) {
        final granted = await _captureService.requestMicrophonePermission();
        if (!granted && mounted) {
          _recordingController.setRecordMicrophone(false);
        }
      }
    }
    await _captureService.setMainWindowVisible(false);
    // Gene - Nov, 13, 2026: Use minimal 30ms DWM settle on Windows where ShowWindow(SW_HIDE) is synchronous, keeping 120ms on macOS for WindowServer hide animation.
    // await Future<void>.delayed(const Duration(milliseconds: 120));
    await Future<void>.delayed(
      Duration(milliseconds: Platform.isWindows ? 30 : 120),
    );
    final started = await _recordingController.startFullScreenRecording(
      countdownSeconds: 3,
    );
    if (!started) {
      await _captureService.setMainWindowVisible(true);
      if (mounted) {
        _showToast('Could not start full screen recording');
      }
    }
  }

  // Gene - Nov, 13, 2026: Verify recorded MP4 exists and is non-empty before inserting into library history.
  // Old implementation:
  // void _handleRecordingCompleted(ScreenRecordingResult result) {
  //   unawaited(_captureService.setMainWindowVisible(true));
  //   if (!mounted) return;
  //   _syncCurrentCaptureAnnotations();
  // Gene - Nov, 13, 2026: Verify recorded MP4 exists and is non-empty before inserting into library history.
  // Gene - Dec, 26, 2026: generate auto-zoom segments and save Video Studio sidecar before selecting recorded video
  // Old implementation:
  // void _handleRecordingCompleted(ScreenRecordingResult result) {
  //   unawaited(_captureService.setMainWindowVisible(true));
  //   if (!mounted) return;
  //   final videoFile = File(result.filePath);
  //   if (!videoFile.existsSync() || videoFile.lengthSync() == 0) {
  //     _showToast('Could not save screen recording');
  //     return;
  //   }
  //   _syncCurrentCaptureAnnotations();
  //   final now = DateTime.now();
  //   final newItem = result.toCaptureItem(
  //     customTitle:
  //         'Rec ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
  //   );
  //   setState(() {
  //     _resetOcr();
  //     _captures.insert(0, newItem);
  //     // Gene - Nov, 20, 2026: Advance pagination DB offset when inserting a new recording at the top.
  //     _historyDbOffset++;
  //     _activeCapture = newItem;
  //     _annotations = [];
  //     _undoStack.clear();
  //     _redoStack.clear();
  //     _stepCounter = 1;
  //     // Gene - Nov, 20, 2026: Reset zoom bounds when switching to a newly added capture.
  //     _zoomScale = 1.0;
  //     _maxZoomScale = 4.0;
  //   });
  //   // Gene - Nov, 13, 2026: Persist only the newly recorded capture item instead of rewriting the entire _captures library (which caused O(N) SQLite churn and concurrent iteration races).
  //   // unawaited(StorageService.saveHistory(_captures));
  //   _lastPersist = StorageService.saveCaptureItem(newItem);
  //   unawaited(_lastPersist);
  //   unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
  //   final secs = (result.durationMs / 1000).toStringAsFixed(1);
  //   _showToast('Saved screen recording (${secs}s)');
  //   if (_autoCopyAfterCapture) {
  //     unawaited(ClipboardService.copyFileToClipboard(newItem.filePath));
  //   }
  // }
  Future<void> _handleRecordingCompleted(ScreenRecordingResult result) async {
    unawaited(_captureService.setMainWindowVisible(true));
    if (!mounted) return;
    final videoFile = File(result.filePath);
    if (!videoFile.existsSync() || videoFile.lengthSync() == 0) {
      _showToast('Could not save screen recording');
      return;
    }
    _syncCurrentCaptureAnnotations();
    _flushPendingFramingBeforeSwitch();
    await _flushPendingVideoStudioSave();
    if (!mounted) return;

    // Gene - Dec, 26, 2026: preserve webcam PiP defaults on recording stop when a companion cam file is present
    // var initialConfig = VideoStudioConfig.empty;
    // if (result.clickEvents.isNotEmpty || result.keystrokeEvents.isNotEmpty) {
    //   final segments = VideoZoomEngine.generateAutoZoomSegments(
    //     result.clickEvents,
    //     durationMs: result.durationMs,
    //   );
    //   initialConfig = VideoStudioConfig(
    //     autoZoomEnabled: segments.isNotEmpty,
    //     keystrokeHudEnabled: result.keystrokeEvents.isNotEmpty,
    //     clickEvents: result.clickEvents,
    //     keystrokeEvents: result.keystrokeEvents,
    //     zoomSegments: segments,
    //   );
    //   await VideoStudioStorage.save(result.filePath, initialConfig);
    //   if (!mounted) return;
    // }
    final camPath = (result.webcamPath != null && result.webcamPath!.isNotEmpty)
        ? result.webcamPath
        : await VideoStudioStorage.existingWebcamPath(result.filePath);
    if (!mounted) return;

    var initialConfig = VideoStudioConfig.empty;
    if (result.clickEvents.isNotEmpty ||
        result.keystrokeEvents.isNotEmpty ||
        camPath != null) {
      final segments = VideoZoomEngine.generateAutoZoomSegments(
        result.clickEvents,
        durationMs: result.durationMs,
      );
      initialConfig = VideoStudioConfig(
        autoZoomEnabled: segments.isNotEmpty,
        keystrokeHudEnabled: result.keystrokeEvents.isNotEmpty,
        clickEvents: result.clickEvents,
        keystrokeEvents: result.keystrokeEvents,
        zoomSegments: segments,
        webcam: camPath != null
            ? WebcamPipConfig.defaults.copyWith(enabled: true)
            : WebcamPipConfig.defaults,
      );
      await VideoStudioStorage.save(result.filePath, initialConfig);
      if (!mounted) return;
    }

    _cancelActiveVideoExportOnSwitch();
    final now = DateTime.now();
    final newItem = result.toCaptureItem(
      customTitle:
          'Rec ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
    );
    setState(() {
      _resetOcr();
      _activeSampledEdgeColor = null;
      _backdropImageMissing = false;
      _selectedAnnotationId = null;
      _selectedAnnotationIds = <String>{};
      _activeVideoStudioConfig = initialConfig;
      _activeVideoWebcamPath = camPath;
      _selectedZoomSegmentId = null;
      _activeVideoPositionMs = 0;
      _captures.insert(0, newItem);
      // Gene - Nov, 20, 2026: Advance pagination DB offset when inserting a new recording at the top.
      _historyDbOffset++;
      _activeCapture = newItem;
      _annotations = [];
      _undoStack.clear();
      _redoStack.clear();
      _stepCounter = 1;
      // Gene - Nov, 20, 2026: Reset zoom bounds when switching to a newly added capture.
      _zoomScale = 1.0;
      _maxZoomScale = 4.0;
    });
    unawaited(_syncVideoBackdropImage(newItem));
    // Gene - Nov, 13, 2026: Persist only the newly recorded capture item instead of rewriting the entire _captures library (which caused O(N) SQLite churn and concurrent iteration races).
    // unawaited(StorageService.saveHistory(_captures));
    _lastPersist = StorageService.saveCaptureItem(newItem);
    unawaited(_lastPersist);
    unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
    final secs = (result.durationMs / 1000).toStringAsFixed(1);
    _showToast('Saved screen recording (${secs}s)');
    if (_autoCopyAfterCapture) {
      unawaited(ClipboardService.copyFileToClipboard(newItem.filePath));
    }
  }

  // Gene - Nov, 27, 2026: Refactored _handlePasteFromClipboard to overlay onto the active image canvas (or create a new capture when empty) and added _handlePasteImageOntoCanvas, _handleInsertImageFromFile, and _handleInsertCaptureItemOnCanvas.
  // Old implementation:
  // Future<void> _handlePasteFromClipboard() async {
  //   final targetPath = await _captureService.generateNewMediaPath(
  //     prefix: 'paste',
  //     extension: 'png',
  //   );
  //   final savedPath = await ClipboardService.pasteImageFromClipboard(
  //     targetPath,
  //   );
  //   if (savedPath == null || !File(savedPath).existsSync()) {
  //     _showToast('No image found on clipboard');
  //     return;
  //   }
  //   await _addCaptureFromPath(savedPath);
  //   _showToast('Pasted image from clipboard');
  // }
  bool get _canInsertImageOnActiveCanvas {
    final capture = _activeCapture;
    return capture != null &&
        !capture.isVideo &&
        File(capture.filePath).existsSync();
  }

  Future<void> _handlePasteFromClipboard() async {
    if (_canInsertImageOnActiveCanvas) {
      await _handlePasteImageOntoCanvas();
      return;
    }
    await _handlePasteAsNewCapture();
  }

  Future<void> _handlePasteAsNewCapture() async {
    final targetPath = await _captureService.generateNewMediaPath(
      prefix: 'paste',
      extension: 'png',
    );
    final savedPath = await ClipboardService.pasteImageFromClipboard(
      targetPath,
    );
    if (savedPath == null || !File(savedPath).existsSync()) {
      _showToast('No image found on clipboard');
      return;
    }
    await _addCaptureFromPath(savedPath);
    _showToast('Pasted image from clipboard');
  }

  Future<void> _handlePasteImageOntoCanvas() async {
    if (!_canInsertImageOnActiveCanvas) {
      await _handlePasteAsNewCapture();
      return;
    }
    final targetCaptureId = _activeCapture!.id;
    final bytes = await ClipboardService.readClipboardImageBytes();
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      _showToast('No image found on clipboard');
      return;
    }
    await _insertImageBytesOnCanvas(
      bytes,
      expectedCaptureId: targetCaptureId,
      successMessage: 'Pasted image onto canvas',
    );
  }

  Future<void> _handleInsertImageFromFile() async {
    if (!_canInsertImageOnActiveCanvas) {
      await _handleImportImage();
      return;
    }
    final targetCaptureId = _activeCapture!.id;
    try {
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before picking an image to insert
      // Old implementation:
      // final result = await FilePicker.pickFile(
      //   type: FileType.image,
      //   dialogTitle: 'Insert Image onto Canvas',
      // );
      await StorageService.ensureFilePickerReady();
      final result = await FilePicker.pickFile(
        type: FileType.image,
        dialogTitle: 'Insert Image onto Canvas',
      );
      if (result == null || result.path == null) return;
      final file = File(result.path!);
      if (!await file.exists()) {
        if (mounted) _showToast('Selected image file was not found');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        _showToast('Selected image file is empty');
        return;
      }
      await _insertImageBytesOnCanvas(
        bytes,
        expectedCaptureId: targetCaptureId,
        successMessage: 'Inserted image onto canvas',
      );
    } catch (e) {
      debugPrint('SnipSnap insert image onto canvas error: $e');
      if (mounted) {
        _showToast('Failed to insert image file: ${e.toString()}');
      }
    }
  }

  Future<void> _handleInsertCaptureItemOnCanvas(CaptureItem sourceItem) async {
    if (sourceItem.isVideo || !_canInsertImageOnActiveCanvas) return;
    if (!File(sourceItem.filePath).existsSync()) {
      _showToast('Source image file not found');
      return;
    }
    final targetCaptureId = _activeCapture!.id;
    Uint8List? bytes;
    if (sourceItem.annotations.isNotEmpty && !_canvasSize.isEmpty) {
      try {
        bytes = await RenderService.renderFlattenedPng(
          imagePath: sourceItem.filePath,
          annotations: sourceItem.annotations,
          canvasSize: _canvasSize,
        );
      } catch (e) {
        debugPrint('SnipSnap source flatten fallback error: $e');
      }
    }
    bytes ??= await File(sourceItem.filePath).readAsBytes();
    if (!mounted) return;
    if (bytes.isEmpty) {
      _showToast('Could not read source image');
      return;
    }
    await _insertImageBytesOnCanvas(
      bytes,
      expectedCaptureId: targetCaptureId,
      successMessage: 'Inserted "${sourceItem.title}" onto canvas',
    );
  }

  Future<void> _insertImageBytesOnCanvas(
    Uint8List rawBytes, {
    String? expectedCaptureId,
    required String successMessage,
  }) async {
    if (!_canInsertImageOnActiveCanvas) return;
    if (_blockedByPendingConversion('insert image')) return;
    // Gene - Dec, 8, 2026: wait for any in-flight canvas expansion before reading base dimensions
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }
    if (!mounted || !_canInsertImageOnActiveCanvas) return;

    final capture = _activeCapture!;
    final targetId = expectedCaptureId ?? capture.id;

    Size? baseSize;
    final decoded = _decodedImage;
    if (decoded != null &&
        decoded.path == capture.filePath &&
        !decoded.size.isEmpty) {
      baseSize = decoded.size;
    } else if (capture.width > 0 && capture.height > 0) {
      baseSize = Size(capture.width.toDouble(), capture.height.toDouble());
    } else {
      final dims = await ImageHeaderParser.readDimensions(capture.filePath);
      if (dims != null && dims.width > 0 && dims.height > 0) {
        baseSize = Size(dims.width.toDouble(), dims.height.toDouble());
      }
    }

    if (!mounted || _activeCapture?.id != targetId) return;
    if (baseSize == null || baseSize.isEmpty) {
      _showToast('Cannot insert image until the canvas finishes loading');
      return;
    }

    final prepared = await CanvasImageInsert.prepareImageBytes(rawBytes);
    if (!mounted || _activeCapture?.id != targetId) return;
    if (prepared == null) {
      _showToast('Could not read image');
      return;
    }

    // Gene - Dec, 8, 2026: paste at native size and auto-expand the base canvas if the new image overflows
    // Old implementation:
    // final patch = CanvasImageInsert.buildPatchAnnotation(
    //   id: const Uuid().v4(),
    //   imageBytes: prepared.bytes,
    //   baseSize: baseSize,
    //   overlaySize: prepared.size,
    //   existingAnnotations: _annotations,
    // );
    //
    // _onAnnotationAdded(patch);
    // setState(() {
    //   _activeTool = CanvasTool.select;
    //   _selectedAnnotationId = patch.id;
    // });
    // _showToast(successMessage);
    final patch = CanvasImageInsert.buildPatchAnnotation(
      id: const Uuid().v4(),
      imageBytes: prepared.bytes,
      baseSize: baseSize,
      overlaySize: prepared.size,
      existingAnnotations: _annotations,
      preserveNativeSize: true,
    );

    final expansion = CanvasImageInsert.computeRequiredExpansion(
      baseSize: baseSize,
      annotations: [..._annotations, patch],
    );

    if (expansion == null) {
      _onAnnotationAdded(patch);
      setState(() {
        _activeTool = CanvasTool.select;
        // Gene - Dec, 26, 2026: sync multi-select IDs when inserting a patch
        _selectedAnnotationId = patch.id;
        _selectedAnnotationIds = <String>{patch.id};
      });
      _showToast(successMessage);
      return;
    }

    final originalBytes = await File(capture.filePath).readAsBytes();
    final expandedBytes = await RenderService.expandBaseImagePng(
      imageBytes: originalBytes,
      targetLeft: expansion.targetLeft,
      targetTop: expansion.targetTop,
      width: expansion.width,
      height: expansion.height,
    );
    if (!mounted || _activeCapture?.id != targetId) return;

    if (expandedBytes == null) {
      _onAnnotationAdded(patch);
      setState(() {
        _activeTool = CanvasTool.select;
        // Gene - Dec, 26, 2026: sync multi-select IDs when inserting a patch
        _selectedAnnotationId = patch.id;
        _selectedAnnotationIds = <String>{patch.id};
      });
      _showToast(successMessage);
      return;
    }

    await _pushUndoState(imageBytes: originalBytes);
    await _replaceActiveImageBytes(expandedBytes, targetPath: capture.filePath);
    if (!mounted || _activeCapture?.id != targetId) return;

    final shift = expansion.shift;
    final shiftedPatch = shift == Offset.zero ? patch : patch.translated(shift);
    final nextAnnotations = <Annotation>[
      for (final a in _annotations)
        shift == Offset.zero ? a : a.translated(shift),
      shiftedPatch,
    ];

    setState(() {
      _bumpImageRevision();
      _decodedImage = (
        path: capture.filePath,
        size: Size(expansion.width.toDouble(), expansion.height.toDouble()),
      );
      _annotations = nextAnnotations;
      _activeCapture = capture.copyWith(
        width: expansion.width,
        height: expansion.height,
      );
      _activeTool = CanvasTool.select;
      // Gene - Dec, 26, 2026: sync multi-select IDs when inserting a shifted patch
      _selectedAnnotationId = shiftedPatch.id;
      _selectedAnnotationIds = <String>{shiftedPatch.id};
    });
    _syncCurrentCaptureAnnotations();
    _showToast(successMessage);
  }

  // Gene - Dec, 8, 2026: serialize and apply base-canvas expansion when an image patch is moved/resized past bounds
  Future<void> _scheduleCanvasExpansionForPatches({
    required bool attachToLatestUndo,
  }) {
    final prev = _pendingCanvasExpansion;
    late final Future<void> run;
    run = (() async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      await _expandCanvasIfNeededForPatches(
        attachToLatestUndo: attachToLatestUndo,
      );
    })();
    _pendingCanvasExpansion = run.whenComplete(() {
      if (identical(_pendingCanvasExpansion, run)) {
        _pendingCanvasExpansion = null;
      }
    });
    return _pendingCanvasExpansion!;
  }

  Future<void> _expandCanvasIfNeededForPatches({
    required bool attachToLatestUndo,
  }) async {
    final capture = _activeCapture;
    if (capture == null ||
        capture.isVideo ||
        capture.annotationsNeedConversion ||
        !File(capture.filePath).existsSync()) {
      return;
    }

    Size? baseSize;
    final decoded = _decodedImage;
    if (decoded != null &&
        decoded.path == capture.filePath &&
        !decoded.size.isEmpty) {
      baseSize = decoded.size;
    } else if (capture.width > 0 && capture.height > 0) {
      baseSize = Size(capture.width.toDouble(), capture.height.toDouble());
    } else {
      final dims = await ImageHeaderParser.readDimensions(capture.filePath);
      if (dims != null && dims.width > 0 && dims.height > 0) {
        baseSize = Size(dims.width.toDouble(), dims.height.toDouble());
      }
    }

    if (!mounted || _activeCapture?.id != capture.id) return;
    if (baseSize == null || baseSize.isEmpty) return;

    var expansion = CanvasImageInsert.computeRequiredExpansion(
      baseSize: baseSize,
      annotations: _annotations,
    );
    if (expansion == null) return;

    final originalBytes = await File(capture.filePath).readAsBytes();
    var expandedBytes = await RenderService.expandBaseImagePng(
      imageBytes: originalBytes,
      targetLeft: expansion.targetLeft,
      targetTop: expansion.targetTop,
      width: expansion.width,
      height: expansion.height,
    );
    if (!mounted || _activeCapture?.id != capture.id) return;

    final latestExpansion = CanvasImageInsert.computeRequiredExpansion(
      baseSize: baseSize,
      annotations: _annotations,
    );
    if (latestExpansion == null) return;
    if (latestExpansion != expansion) {
      expansion = latestExpansion;
      expandedBytes = await RenderService.expandBaseImagePng(
        imageBytes: originalBytes,
        targetLeft: expansion.targetLeft,
        targetTop: expansion.targetTop,
        width: expansion.width,
        height: expansion.height,
      );
      if (!mounted || _activeCapture?.id != capture.id) return;
    }
    if (expandedBytes == null) return;

    if (attachToLatestUndo &&
        _undoStack.isNotEmpty &&
        _undoStack.last.imageBytes == null) {
      _undoStack[_undoStack.length - 1] = CanvasSnapshot(
        imageBytes: originalBytes,
        annotations: _undoStack.last.annotations,
      );
      _trimUndoStack();
    } else {
      await _pushUndoState(imageBytes: originalBytes);
    }

    await _replaceActiveImageBytes(expandedBytes, targetPath: capture.filePath);
    if (!mounted || _activeCapture?.id != capture.id) return;

    final shift = expansion.shift;
    final shiftedAnnotations = shift == Offset.zero
        ? List<Annotation>.of(_annotations)
        : _annotations.map((a) => a.translated(shift)).toList();
    final currentCapture = _activeCapture!;
    setState(() {
      _bumpImageRevision();
      _decodedImage = (
        path: capture.filePath,
        size: Size(expansion!.width.toDouble(), expansion.height.toDouble()),
      );
      _annotations = shiftedAnnotations;
      _activeCapture = currentCapture.copyWith(
        width: expansion.width,
        height: expansion.height,
      );
    });
    _syncCurrentCaptureAnnotations();
  }

  Future<void> _handleGrabVideoFrame(int timestampMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    await _runBusy('Extracting video frame\u2026', () async {
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'frame',
        extension: 'png',
      );
      final savedPath = await _captureService.extractVideoFrame(
        videoPath: capture.filePath,
        targetPath: targetPath,
        timestampMs: timestampMs,
      );
      if (savedPath != null && File(savedPath).existsSync()) {
        await _addCaptureFromPath(savedPath);
        _showToast('Extracted frame as screenshot! Ready for markup.');
      } else if (mounted &&
          capture.thumbnailPath != null &&
          File(capture.thumbnailPath!).existsSync()) {
        // Fallback to copying thumbnail if native frame grab at arbitrary timestamp is unavailable
        await File(capture.thumbnailPath!).copy(targetPath);
        await _addCaptureFromPath(targetPath);
        _showToast('Extracted frame as screenshot!');
      } else {
        _showToast('Could not extract frame from video');
      }
    });
  }

  // Gene - Nov, 13, 2026: Added non-destructive in-place Cut/Trim + Undo/Restore Original, Save Copy, and Animated GIF export.
  // Old implementation:
  // Future<void> _handleTrimVideo(int startMs, int endMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (endMs <= startMs + 200) {
  //     _showToast('Trimmed range must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Trimming video\u2026', () async {
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_trim',
  //       extension: 'mp4',
  //     );
  //     final thumbPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_thumb',
  //       extension: 'png',
  //     );
  //     final savedPath = await _captureService.trimVideo(
  //       videoPath: capture.filePath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //     );
  //     if (savedPath != null && File(savedPath).existsSync()) {
  //       await _captureService.extractVideoFrame(
  //         videoPath: savedPath,
  //         targetPath: thumbPath,
  //         timestampMs: 0,
  //       );
  //       final durationMs = endMs - startMs;
  //       final result = ScreenRecordingResult(
  //         filePath: savedPath,
  //         thumbnailPath: File(thumbPath).existsSync()
  //             ? thumbPath
  //             : capture.thumbnailPath,
  //         durationMs: durationMs,
  //         width: capture.width,
  //         height: capture.height,
  //         hasAudio: capture.hasAudio,
  //       );
  //       _handleRecordingCompleted(result);
  //     } else {
  //       _showToast('Failed to trim video clip');
  //     }
  //   });
  // }
  Future<void> _ensureOriginalVideoBackup(CaptureItem capture) async {
    final backupPath = await _captureService.getOriginalBackupPath(capture.id);
    if (!File(backupPath).existsSync() && File(capture.filePath).existsSync()) {
      await File(capture.filePath).copy(backupPath);
    }
  }

  Future<void> _applyInPlaceVideoEdit({
    required CaptureItem capture,
    required String newFilePath,
    required int newDurationMs,
  }) async {
    await _ensureOriginalVideoBackup(capture);
    final stack = _videoEditUndoStacks.putIfAbsent(capture.id, () => []);
    stack.add((filePath: capture.filePath, durationMs: capture.durationMs));

    final thumbPath = await _captureService.generateNewThumbnailPath(
      prefix: 'rec_thumb',
    );
    await _captureService.extractVideoFrame(
      videoPath: newFilePath,
      targetPath: thumbPath,
      timestampMs: 0,
    );
    final updatedThumb = File(thumbPath).existsSync()
        ? thumbPath
        : capture.thumbnailPath;
    if (updatedThumb != capture.thumbnailPath &&
        capture.thumbnailPath != null &&
        File(capture.thumbnailPath!).existsSync()) {
      try {
        await File(capture.thumbnailPath!).delete();
      } catch (_) {}
    }

    final updated = capture.copyWith(
      filePath: newFilePath,
      durationMs: newDurationMs,
      thumbnailPath: updatedThumb,
    );
    if (!mounted) return;
    setState(() {
      final idx = _captures.indexWhere((c) => c.id == capture.id);
      if (idx != -1) _captures[idx] = updated;
      if (_activeCapture?.id == capture.id) _activeCapture = updated;
    });
    unawaited(StorageService.saveCaptureItem(updated));
  }

  // Gene - Dec, 26, 2026: load recording prefs and refresh camera devices when webcam PiP is enabled
  Future<void> _initRecordingPreferences() async {
    await _recordingController.loadPreferences();
    if (!mounted) return;
    if (_recordingController.recordWebcam) {
      unawaited(_recordingController.refreshVideoDevices());
    }
  }

  // Gene - Dec, 26, 2026: check/request camera access before enabling Webcam PiP
  Future<void> _handleToggleRecordWebcam(bool enabled) async {
    if (!enabled) {
      await _recordingController.setRecordWebcam(false);
      return;
    }
    var authorized = await _captureService.cameraAuthorized();
    if (!authorized) {
      authorized = await _captureService.requestCameraAccess();
    }
    if (!mounted) return;
    if (!authorized) {
      _showToast('Camera access is required for Webcam PiP.');
      return;
    }
    await _recordingController.setRecordWebcam(true);
    unawaited(_recordingController.refreshVideoDevices());
  }

  Future<void> _replaceFileSafely(File tempFile, String destPath) async {
    final destFile = File(destPath);
    if (!await destFile.parent.exists()) {
      await destFile.parent.create(recursive: true);
    }
    try {
      await tempFile.rename(destPath);
    } on FileSystemException {
      if (await destFile.exists()) {
        await destFile.delete();
      }
      try {
        await tempFile.rename(destPath);
      } on FileSystemException {
        await tempFile.copy(destPath);
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    }
  }

  // Gene - Dec, 26, 2026: sync sidecar timestamps on trim/cut/undo and wire Video Studio exports
  // Gene - Dec, 26, 2026: load companion webcam path alongside studio sidecar
  // Future<void> _loadVideoStudioForCapture(CaptureItem capture) async {
  //   final loaded = await VideoStudioStorage.load(capture.filePath);
  //   if (!mounted || _activeCapture?.id != capture.id) return;
  //   setState(() {
  //     _activeVideoStudioConfig = loaded;
  //     _selectedZoomSegmentId = null;
  //   });
  // }
  Future<void> _loadVideoStudioForCapture(CaptureItem capture) async {
    final loadedFuture = VideoStudioStorage.load(capture.filePath);
    final webcamFuture = VideoStudioStorage.existingWebcamPath(
      capture.filePath,
    );
    final loaded = await loadedFuture;
    final camPath = await webcamFuture;
    if (!mounted || _activeCapture?.id != capture.id) return;
    setState(() {
      _activeVideoStudioConfig = loaded;
      _activeVideoWebcamPath = camPath;
      _selectedZoomSegmentId = null;
    });
  }

  Future<void> _flushPendingVideoStudioSave() async {
    if (_videoStudioSaveDebounce?.isActive ?? false) {
      _videoStudioSaveDebounce!.cancel();
      final capture = _activeCapture;
      if (capture != null && capture.isVideo) {
        await VideoStudioStorage.save(
          capture.filePath,
          _activeVideoStudioConfig,
        );
      }
    }
  }

  void _cancelActiveVideoExportOnSwitch() {
    if (_videoExportProgress != null) {
      _videoExportCancelled = true;
      _videoExportGeneration++;
      _videoExportProgress = null;
      unawaited(_videoStudioExportService.cancelExport());
    }
  }

  Future<void> _syncVideoBackdropImage(CaptureItem? capture) async {
    final framing = capture?.framing;
    final path = framing?.backgroundImagePath;
    if (capture == null ||
        !capture.isVideo ||
        framing == null ||
        framing.backdropKind != FramingBackdropKind.image ||
        path == null ||
        path.isEmpty) {
      _videoBackdropLoadToken++;
      _videoBackdropImage?.dispose();
      _videoBackdropImage = null;
      _videoBackdropImagePath = null;
      if (mounted && _backdropImageMissing) {
        setState(() => _backdropImageMissing = false);
      }
      return;
    }

    if (_videoBackdropImagePath == path && _videoBackdropImage != null) {
      if (mounted && _backdropImageMissing) {
        setState(() => _backdropImageMissing = false);
      }
      return;
    }

    final token = ++_videoBackdropLoadToken;
    _videoBackdropImagePath = path;
    final decoded = await RenderService.decodeImageFile(path);
    if (!mounted ||
        token != _videoBackdropLoadToken ||
        _activeCapture?.id != capture.id) {
      decoded?.dispose();
      return;
    }
    if (decoded == null) {
      _videoBackdropImage?.dispose();
      _videoBackdropImage = null;
      setState(() => _backdropImageMissing = true);
      return;
    }
    setState(() {
      _videoBackdropImage?.dispose();
      _videoBackdropImage = decoded;
      _backdropImageMissing = false;
    });
  }

  void _handleVideoStudioConfigChanged(VideoStudioConfig next) {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    setState(() {
      _activeVideoStudioConfig = next;
      if (_selectedZoomSegmentId != null &&
          !next.zoomSegments.any((s) => s.id == _selectedZoomSegmentId)) {
        _selectedZoomSegmentId = null;
      }
    });
    _videoStudioSaveDebounce?.cancel();
    final targetPath = capture.filePath;
    _videoStudioSaveDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      unawaited(VideoStudioStorage.save(targetPath, next));
    });
  }

  void _handleCancelVideoExport() {
    if (_videoExportProgress == null) return;
    _videoExportCancelled = true;
    unawaited(_videoStudioExportService.cancelExport());
  }

  // Gene - Dec, 26, 2026: route studio video/GIF save dialog through StorageService.saveFileBytes
  // Future<String?> _saveVideoExportWithPicker({
  //   required String tempPath,
  //   required String dialogTitle,
  //   required String fileName,
  // }) async {
  //   final bytes = await File(tempPath).readAsBytes();
  //   Uri? savedUri;
  //   if (StorageService.debugSaveFileOverride != null) {
  //     savedUri = await StorageService.debugSaveFileOverride!(
  //       dialogTitle: dialogTitle,
  //       fileName: fileName,
  //       bytes: bytes,
  //     );
  //     if (savedUri != null) {
  //       final destPath = savedUri.toFilePath();
  //       if (destPath != tempPath) {
  //         await File(destPath).writeAsBytes(bytes, flush: true);
  //       }
  //     }
  //   } else {
  //     await StorageService.ensureFilePickerReady();
  //     savedUri = await FilePicker.saveFile(
  //       dialogTitle: dialogTitle,
  //       fileName: fileName,
  //       bytes: bytes,
  //     );
  //   }
  //   return savedUri?.toFilePath();
  // }
  Future<String?> _saveVideoExportWithPicker({
    required String tempPath,
    required String dialogTitle,
    required String fileName,
  }) async {
    final bytes = await File(tempPath).readAsBytes();
    return StorageService.saveFileBytes(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: bytes,
    );
  }

  Future<void> _handleSaveVideoStudioCopy(
    int startMs,
    int endMs, {
    required bool bakeStudio,
  }) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Selected range must be at least 0.2 seconds');
      return;
    }
    if (_videoExportProgress != null) return;

    final exportGen = ++_videoExportGeneration;
    _videoExportCancelled = false;
    setState(() => _videoExportProgress = 0.0);

    final tempPath = p.join(
      Directory.systemTemp.path,
      'snipsnap_studio_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    try {
      final sourceSize = Size(
        capture.width > 0 ? capture.width.toDouble() : 1280.0,
        capture.height > 0 ? capture.height.toDouble() : 720.0,
      );
      final exportedPath = await _videoStudioExportService.exportMp4(
        videoPath: capture.filePath,
        targetPath: tempPath,
        startMs: startMs,
        endMs: endMs,
        sourceVideoSize: sourceSize,
        framing: _activeFraming,
        studioConfig: _activeVideoStudioConfig,
        // Gene - Dec, 26, 2026: include companion webcam track in studio MP4 export
        webcamPath: _activeVideoWebcamPath,
        bakeStudio: bakeStudio,
        isDark: _theme.isDark,
        autoEdgeColor: _activeSampledEdgeColor,
        onProgress: (progress) {
          if (!mounted || exportGen != _videoExportGeneration) return;
          setState(() => _videoExportProgress = progress.clamp(0.0, 1.0));
        },
      );
      if (!mounted || exportGen != _videoExportGeneration) return;
      if (_videoExportCancelled) {
        _showToast('Video export cancelled');
        return;
      }
      if (exportedPath == null || !File(exportedPath).existsSync()) {
        _showToast('Failed to export video');
        return;
      }
      setState(() => _videoExportProgress = null);

      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final baseName = sanitized.isEmpty ? 'recording' : sanitized;
      final suffix = bakeStudio ? '_studio' : '_raw';
      final savedPath = await _saveVideoExportWithPicker(
        tempPath: exportedPath,
        dialogTitle: bakeStudio ? 'Export Studio MP4' : 'Export Raw MP4',
        fileName: '$baseName$suffix.mp4',
      );
      if (!mounted) return;
      if (savedPath != null) {
        _showToast('Exported MP4: ${p.basename(savedPath)}');
      }
    } catch (e) {
      debugPrint('SnipSnap studio MP4 export error: $e');
      if (mounted && exportGen == _videoExportGeneration) {
        _showToast(
          _videoExportCancelled
              ? 'Video export cancelled'
              : 'Failed to export video',
        );
      }
    } finally {
      if (mounted &&
          exportGen == _videoExportGeneration &&
          _videoExportProgress != null) {
        setState(() => _videoExportProgress = null);
      }
      try {
        final f = File(tempPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  Future<void> _handleExportVideoStudioGif(
    int startMs,
    int endMs,
    int fps,
    int maxWidth, {
    required bool bakeStudio,
  }) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Selected range must be at least 0.2 seconds');
      return;
    }
    if (_videoExportProgress != null) return;

    final exportGen = ++_videoExportGeneration;
    _videoExportCancelled = false;
    setState(() => _videoExportProgress = 0.0);

    final tempPath = p.join(
      Directory.systemTemp.path,
      'snipsnap_studio_${DateTime.now().millisecondsSinceEpoch}.gif',
    );
    try {
      final sourceSize = Size(
        capture.width > 0 ? capture.width.toDouble() : 1280.0,
        capture.height > 0 ? capture.height.toDouble() : 720.0,
      );
      final exportedPath = await _videoStudioExportService.exportGif(
        videoPath: capture.filePath,
        targetPath: tempPath,
        startMs: startMs,
        endMs: endMs,
        sourceVideoSize: sourceSize,
        framing: _activeFraming,
        studioConfig: _activeVideoStudioConfig,
        // Gene - Dec, 26, 2026: include companion webcam track in studio GIF export
        webcamPath: _activeVideoWebcamPath,
        fps: fps,
        maxWidth: maxWidth,
        bakeStudio: bakeStudio,
        isDark: _theme.isDark,
        autoEdgeColor: _activeSampledEdgeColor,
        onProgress: (progress) {
          if (!mounted || exportGen != _videoExportGeneration) return;
          setState(() => _videoExportProgress = progress.clamp(0.0, 1.0));
        },
      );
      if (!mounted || exportGen != _videoExportGeneration) return;
      if (_videoExportCancelled) {
        _showToast('GIF export cancelled');
        return;
      }
      if (exportedPath == null || !File(exportedPath).existsSync()) {
        _showToast('Failed to export animated GIF');
        return;
      }
      setState(() => _videoExportProgress = null);

      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final savedPath = await _saveVideoExportWithPicker(
        tempPath: exportedPath,
        dialogTitle: 'Export Animated GIF',
        fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.gif',
      );
      if (!mounted) return;
      if (savedPath != null) {
        _showToast('Exported GIF: ${p.basename(savedPath)}');
      }
    } catch (e) {
      debugPrint('SnipSnap studio GIF export error: $e');
      if (mounted && exportGen == _videoExportGeneration) {
        _showToast(
          _videoExportCancelled
              ? 'GIF export cancelled'
              : 'Failed to export animated GIF',
        );
      }
    } finally {
      if (mounted &&
          exportGen == _videoExportGeneration &&
          _videoExportProgress != null) {
        setState(() => _videoExportProgress = null);
      }
      try {
        final f = File(tempPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  // Future<void> _handleTrimVideo(int startMs, int endMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (endMs <= startMs + 200) {
  //     _showToast('Trimmed range must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Trimming video\u2026', () async {
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_trim',
  //       extension: 'mp4',
  //     );
  //     final savedPath = await _captureService.trimVideo(
  //       videoPath: capture.filePath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //     );
  //     if (savedPath != null && File(savedPath).existsSync()) {
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: savedPath,
  //         newDurationMs: endMs - startMs,
  //       );
  //       _showToast('Trimmed clip in-place (Undo available)');
  //     } else {
  //       _showToast('Failed to trim video clip');
  //     }
  //   });
  // }
  //
  // Future<void> _handleCutVideo(int cutStartMs, int cutEndMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (cutEndMs <= cutStartMs + 200) {
  //     _showToast('Cut selection must be at least 0.2 seconds');
  //     return;
  //   }
  //   if (capture.durationMs - (cutEndMs - cutStartMs) < 200) {
  //     _showToast('Remaining video must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Cutting selection\u2026', () async {
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_cut',
  //       extension: 'mp4',
  //     );
  //     final res = await _captureService.cutVideo(
  //       videoPath: capture.filePath,
  //       cutStartMs: cutStartMs,
  //       cutEndMs: cutEndMs,
  //       targetPath: targetPath,
  //     );
  //     if (res != null && File(res.filePath).existsSync()) {
  //       final nextDur = res.durationMs > 0
  //           ? res.durationMs
  //           : (capture.durationMs - (cutEndMs - cutStartMs)).clamp(
  //               200,
  //               36000000,
  //             );
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: res.filePath,
  //         newDurationMs: nextDur,
  //       );
  //       _showToast('Removed selected segment (Undo available)');
  //     } else {
  //       _showToast('Could not cut selected segment');
  //     }
  //   });
  // }
  // Gene - Dec, 26, 2026: trim/cut companion webcam track in sync after backup and player release
  // Future<void> _handleTrimVideo(int startMs, int endMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (endMs <= startMs + 200) {
  //     _showToast('Trimmed range must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Trimming video\u2026', () async {
  //     await _flushPendingVideoStudioSave();
  //     await VideoStudioStorage.backupForUndo(capture.filePath);
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_trim',
  //       extension: 'mp4',
  //     );
  //     final savedPath = await _captureService.trimVideo(
  //       videoPath: capture.filePath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //     );
  //     if (savedPath != null && File(savedPath).existsSync()) {
  //       final remapped = VideoStudioStorage.remapAfterTrim(
  //         _activeVideoStudioConfig,
  //         startMs: startMs,
  //         endMs: endMs,
  //       );
  //       await VideoStudioStorage.save(savedPath, remapped);
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: savedPath,
  //         newDurationMs: endMs - startMs,
  //       );
  //       if (!mounted) return;
  //       if (_activeCapture?.id == capture.id) {
  //         setState(() {
  //           _activeVideoStudioConfig = remapped;
  //           _selectedZoomSegmentId = null;
  //           _activeVideoPositionMs = 0;
  //         });
  //       }
  //       _showToast('Trimmed clip in-place (Undo available)');
  //     } else {
  //       _showToast('Failed to trim video clip');
  //     }
  //   });
  // }
  //
  // Future<void> _handleCutVideo(int cutStartMs, int cutEndMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (cutEndMs <= cutStartMs + 200) {
  //     _showToast('Cut selection must be at least 0.2 seconds');
  //     return;
  //   }
  //   if (capture.durationMs - (cutEndMs - cutStartMs) < 200) {
  //     _showToast('Remaining video must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Cutting selection\u2026', () async {
  //     await _flushPendingVideoStudioSave();
  //     await VideoStudioStorage.backupForUndo(capture.filePath);
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_cut',
  //       extension: 'mp4',
  //     );
  //     final res = await _captureService.cutVideo(
  //       videoPath: capture.filePath,
  //       cutStartMs: cutStartMs,
  //       cutEndMs: cutEndMs,
  //       targetPath: targetPath,
  //     );
  //     if (res != null && File(res.filePath).existsSync()) {
  //       final nextDur = res.durationMs > 0
  //           ? res.durationMs
  //           : (capture.durationMs - (cutEndMs - cutStartMs)).clamp(
  //               200,
  //               36000000,
  //             );
  //       final remapped = VideoStudioStorage.remapAfterCut(
  //         _activeVideoStudioConfig,
  //         cutStartMs: cutStartMs,
  //         cutEndMs: cutEndMs,
  //       );
  //       await VideoStudioStorage.save(res.filePath, remapped);
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: res.filePath,
  //         newDurationMs: nextDur,
  //       );
  //       if (!mounted) return;
  //       if (_activeCapture?.id == capture.id) {
  //         setState(() {
  //           _activeVideoStudioConfig = remapped;
  //           _selectedZoomSegmentId = null;
  //           _activeVideoPositionMs = 0;
  //         });
  //       }
  //       _showToast('Removed selected segment (Undo available)');
  //     } else {
  //       _showToast('Could not cut selected segment');
  //     }
  //   });
  // }
  Future<void> _handleTrimVideo(int startMs, int endMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Trimmed range must be at least 0.2 seconds');
      return;
    }
    await _runBusy('Trimming video\u2026', () async {
      await _flushPendingVideoStudioSave();
      final camPath =
          _activeVideoWebcamPath ??
          await VideoStudioStorage.existingWebcamPath(capture.filePath);
      await VideoStudioStorage.backupForUndo(capture.filePath);
      await _captureService.releaseVideoPlayersForPath(capture.filePath);
      if (camPath != null) {
        await _captureService.releaseVideoPlayersForPath(camPath);
      }
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'rec_trim',
        extension: 'mp4',
      );
      final savedPath = await _captureService.trimVideo(
        videoPath: capture.filePath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
      );
      if (savedPath != null && File(savedPath).existsSync()) {
        String? nextWebcamPath = camPath;
        if (camPath != null && File(camPath).existsSync()) {
          final tempCamPath = '$camPath.tmp.mp4';
          try {
            final trimmedCam = await _captureService.trimVideo(
              videoPath: camPath,
              targetPath: tempCamPath,
              startMs: startMs,
              endMs: endMs,
            );
            if (trimmedCam != null && File(trimmedCam).existsSync()) {
              await _replaceFileSafely(File(trimmedCam), camPath);
              if (savedPath != capture.filePath) {
                final companionForSaved = VideoStudioStorage.webcamPathForVideo(
                  savedPath,
                );
                await File(camPath).copy(companionForSaved);
                nextWebcamPath = companionForSaved;
              }
            }
          } finally {
            try {
              final leftover = File(tempCamPath);
              if (await leftover.exists()) {
                await leftover.delete();
              }
            } catch (_) {}
          }
        }
        final remapped = VideoStudioStorage.remapAfterTrim(
          _activeVideoStudioConfig,
          startMs: startMs,
          endMs: endMs,
        );
        await VideoStudioStorage.save(savedPath, remapped);
        await _applyInPlaceVideoEdit(
          capture: capture,
          newFilePath: savedPath,
          newDurationMs: endMs - startMs,
        );
        if (!mounted) return;
        if (_activeCapture?.id == capture.id) {
          setState(() {
            _activeVideoStudioConfig = remapped;
            _activeVideoWebcamPath = nextWebcamPath;
            _selectedZoomSegmentId = null;
            _activeVideoPositionMs = 0;
          });
        }
        _showToast('Trimmed clip in-place (Undo available)');
      } else {
        _showToast('Failed to trim video clip');
      }
    });
  }

  Future<void> _handleCutVideo(int cutStartMs, int cutEndMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (cutEndMs <= cutStartMs + 200) {
      _showToast('Cut selection must be at least 0.2 seconds');
      return;
    }
    if (capture.durationMs - (cutEndMs - cutStartMs) < 200) {
      _showToast('Remaining video must be at least 0.2 seconds');
      return;
    }
    await _runBusy('Cutting selection\u2026', () async {
      await _flushPendingVideoStudioSave();
      final camPath =
          _activeVideoWebcamPath ??
          await VideoStudioStorage.existingWebcamPath(capture.filePath);
      await VideoStudioStorage.backupForUndo(capture.filePath);
      await _captureService.releaseVideoPlayersForPath(capture.filePath);
      if (camPath != null) {
        await _captureService.releaseVideoPlayersForPath(camPath);
      }
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'rec_cut',
        extension: 'mp4',
      );
      final res = await _captureService.cutVideo(
        videoPath: capture.filePath,
        cutStartMs: cutStartMs,
        cutEndMs: cutEndMs,
        targetPath: targetPath,
      );
      if (res != null && File(res.filePath).existsSync()) {
        String? nextWebcamPath = camPath;
        if (camPath != null && File(camPath).existsSync()) {
          final tempCamPath = '$camPath.tmp.mp4';
          try {
            final cutCam = await _captureService.cutVideo(
              videoPath: camPath,
              cutStartMs: cutStartMs,
              cutEndMs: cutEndMs,
              targetPath: tempCamPath,
            );
            if (cutCam != null && File(cutCam.filePath).existsSync()) {
              await _replaceFileSafely(File(cutCam.filePath), camPath);
              if (res.filePath != capture.filePath) {
                final companionForSaved = VideoStudioStorage.webcamPathForVideo(
                  res.filePath,
                );
                await File(camPath).copy(companionForSaved);
                nextWebcamPath = companionForSaved;
              }
            }
          } finally {
            try {
              final leftover = File(tempCamPath);
              if (await leftover.exists()) {
                await leftover.delete();
              }
            } catch (_) {}
          }
        }
        final nextDur = res.durationMs > 0
            ? res.durationMs
            : (capture.durationMs - (cutEndMs - cutStartMs)).clamp(
                200,
                36000000,
              );
        final remapped = VideoStudioStorage.remapAfterCut(
          _activeVideoStudioConfig,
          cutStartMs: cutStartMs,
          cutEndMs: cutEndMs,
        );
        await VideoStudioStorage.save(res.filePath, remapped);
        await _applyInPlaceVideoEdit(
          capture: capture,
          newFilePath: res.filePath,
          newDurationMs: nextDur,
        );
        if (!mounted) return;
        if (_activeCapture?.id == capture.id) {
          setState(() {
            _activeVideoStudioConfig = remapped;
            _activeVideoWebcamPath = nextWebcamPath;
            _selectedZoomSegmentId = null;
            _activeVideoPositionMs = 0;
          });
        }
        _showToast('Removed selected segment (Undo available)');
      } else {
        _showToast('Could not cut selected segment');
      }
    });
  }

  Future<void> _handleSaveTrimmedCopy(int startMs, int endMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Selected range must be at least 0.2 seconds');
      return;
    }
    await _runBusy('Saving clip copy\u2026', () async {
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'rec_copy',
        extension: 'mp4',
      );
      final thumbPath = await _captureService.generateNewThumbnailPath(
        prefix: 'rec_thumb',
      );
      final savedPath = await _captureService.trimVideo(
        videoPath: capture.filePath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
      );
      if (savedPath != null && File(savedPath).existsSync()) {
        await _captureService.extractVideoFrame(
          videoPath: savedPath,
          targetPath: thumbPath,
          timestampMs: 0,
        );
        final result = ScreenRecordingResult(
          filePath: savedPath,
          thumbnailPath: File(thumbPath).existsSync()
              ? thumbPath
              : capture.thumbnailPath,
          durationMs: endMs - startMs,
          width: capture.width,
          height: capture.height,
          hasAudio: capture.hasAudio,
        );
        await _handleRecordingCompleted(result);
      } else {
        _showToast('Failed to save clip copy');
      }
    });
  }

  // Gene - Dec, 26, 2026: restore sidecar config from undo backup alongside video file
  // Old implementation:
  // Future<void> _handleUndoOrRestoreVideo() async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   final stack = _videoEditUndoStacks[capture.id];
  //   String? restorePath;
  //   int restoreDuration = capture.durationMs;
  //   if (stack != null && stack.isNotEmpty) {
  //     final prev = stack.removeLast();
  //     if (File(prev.filePath).existsSync()) {
  //       restorePath = prev.filePath;
  //       restoreDuration = prev.durationMs;
  //     }
  //   }
  //   if (restorePath == null) {
  //     final backup = await _captureService.getOriginalBackupPath(capture.id);
  //     if (File(backup).existsSync()) {
  //       final target = await _captureService.generateNewMediaPath(
  //         prefix: 'rec_restored',
  //         extension: 'mp4',
  //       );
  //       await File(backup).copy(target);
  //       restorePath = target;
  //     }
  //   }
  //   if (restorePath == null) {
  //     _showToast('No previous version available to restore');
  //     return;
  //   }
  //   final thumbPath = await _captureService.generateNewThumbnailPath(
  //     prefix: 'rec_thumb',
  //   );
  //   await _captureService.extractVideoFrame(
  //     videoPath: restorePath,
  //     targetPath: thumbPath,
  //     timestampMs: 0,
  //   );
  //   final updated = capture.copyWith(
  //     filePath: restorePath,
  //     durationMs: restoreDuration,
  //     thumbnailPath: File(thumbPath).existsSync()
  //         ? thumbPath
  //         : capture.thumbnailPath,
  //   );
  //   if (!mounted) return;
  //   setState(() {
  //     final idx = _captures.indexWhere((c) => c.id == capture.id);
  //     if (idx != -1) _captures[idx] = updated;
  //     if (_activeCapture?.id == capture.id) _activeCapture = updated;
  //   });
  //   unawaited(StorageService.saveCaptureItem(updated));
  //   _showToast('Restored previous video version');
  // }
  // Gene - Dec, 26, 2026: release webcam players and restore companion webcam path on video undo
  // Future<void> _handleUndoOrRestoreVideo() async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   _videoStudioSaveDebounce?.cancel();
  //   final stack = _videoEditUndoStacks[capture.id];
  //   String? restorePath;
  //   int restoreDuration = capture.durationMs;
  //   if (stack != null && stack.isNotEmpty) {
  //     final prev = stack.removeLast();
  //     if (File(prev.filePath).existsSync()) {
  //       restorePath = prev.filePath;
  //       restoreDuration = prev.durationMs;
  //     }
  //   }
  //   if (restorePath == null) {
  //     final backup = await _captureService.getOriginalBackupPath(capture.id);
  //     if (File(backup).existsSync()) {
  //       final target = await _captureService.generateNewMediaPath(
  //         prefix: 'rec_restored',
  //         extension: 'mp4',
  //       );
  //       await File(backup).copy(target);
  //       restorePath = target;
  //     }
  //   }
  //   if (restorePath == null) {
  //     _showToast('No previous version available to restore');
  //     return;
  //   }
  //   final restoredStudio = await VideoStudioStorage.restoreFromUndo(
  //     restorePath,
  //   );
  //   if (!mounted) return;
  //   final thumbPath = await _captureService.generateNewThumbnailPath(
  //     prefix: 'rec_thumb',
  //   );
  //   await _captureService.extractVideoFrame(
  //     videoPath: restorePath,
  //     targetPath: thumbPath,
  //     timestampMs: 0,
  //   );
  //   final updated = capture.copyWith(
  //     filePath: restorePath,
  //     durationMs: restoreDuration,
  //     thumbnailPath: File(thumbPath).existsSync()
  //         ? thumbPath
  //         : capture.thumbnailPath,
  //   );
  //   if (!mounted) return;
  //   setState(() {
  //     final idx = _captures.indexWhere((c) => c.id == capture.id);
  //     if (idx != -1) _captures[idx] = updated;
  //     if (_activeCapture?.id == capture.id) {
  //       _activeCapture = updated;
  //       _activeVideoStudioConfig = restoredStudio;
  //       _selectedZoomSegmentId = null;
  //       _activeVideoPositionMs = 0;
  //     }
  //   });
  //   unawaited(StorageService.saveCaptureItem(updated));
  //   _showToast('Restored previous video version');
  // }
  Future<void> _handleUndoOrRestoreVideo() async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    _videoStudioSaveDebounce?.cancel();
    final stack = _videoEditUndoStacks[capture.id];
    String? restorePath;
    int restoreDuration = capture.durationMs;
    if (stack != null && stack.isNotEmpty) {
      final prev = stack.removeLast();
      if (File(prev.filePath).existsSync()) {
        restorePath = prev.filePath;
        restoreDuration = prev.durationMs;
      }
    }
    if (restorePath == null) {
      final backup = await _captureService.getOriginalBackupPath(capture.id);
      if (File(backup).existsSync()) {
        final target = await _captureService.generateNewMediaPath(
          prefix: 'rec_restored',
          extension: 'mp4',
        );
        await File(backup).copy(target);
        restorePath = target;
      }
    }
    if (restorePath == null) {
      _showToast('No previous version available to restore');
      return;
    }
    await _captureService.releaseVideoPlayersForPath(capture.filePath);
    if (_activeVideoWebcamPath != null) {
      await _captureService.releaseVideoPlayersForPath(_activeVideoWebcamPath!);
    }
    await _captureService.releaseVideoPlayersForPath(restorePath);
    await _captureService.releaseVideoPlayersForPath(
      VideoStudioStorage.webcamPathForVideo(restorePath),
    );
    final restoredStudio = await VideoStudioStorage.restoreFromUndo(
      restorePath,
    );
    if (capture.filePath != restorePath) {
      await VideoStudioStorage.delete(capture.filePath);
    }
    final restoredCamPath = await VideoStudioStorage.existingWebcamPath(
      restorePath,
    );
    if (!mounted) return;
    final thumbPath = await _captureService.generateNewThumbnailPath(
      prefix: 'rec_thumb',
    );
    await _captureService.extractVideoFrame(
      videoPath: restorePath,
      targetPath: thumbPath,
      timestampMs: 0,
    );
    final updated = capture.copyWith(
      filePath: restorePath,
      durationMs: restoreDuration,
      thumbnailPath: File(thumbPath).existsSync()
          ? thumbPath
          : capture.thumbnailPath,
    );
    if (!mounted) return;
    setState(() {
      final idx = _captures.indexWhere((c) => c.id == capture.id);
      if (idx != -1) _captures[idx] = updated;
      if (_activeCapture?.id == capture.id) {
        _activeCapture = updated;
        _activeVideoStudioConfig = restoredStudio;
        _activeVideoWebcamPath = restoredCamPath;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
      }
    });
    unawaited(StorageService.saveCaptureItem(updated));
    _showToast('Restored previous video version');
  }

  Future<void> _handleExportVideoGif({
    required int startMs,
    required int endMs,
    required int fps,
    required int maxWidth,
    required bool copyToClipboard,
  }) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    await _runBusy('Exporting animated GIF\u2026', () async {
      final tempGifPath = await _captureService.generateNewMediaPath(
        prefix: 'export_gif',
        extension: 'gif',
      );
      final gifPath = await _captureService.exportVideoAsGif(
        videoPath: capture.filePath,
        targetPath: tempGifPath,
        startMs: startMs,
        endMs: endMs,
        fps: fps,
        maxWidth: maxWidth,
      );
      if (gifPath == null || !File(gifPath).existsSync()) {
        _showToast('Failed to export animated GIF');
        return;
      }
      if (copyToClipboard) {
        final ok = await ClipboardService.copyFileToClipboard(gifPath);
        _showToast(
          ok ? 'Copied animated GIF to clipboard!' : 'GIF copy failed',
        );
        return;
      }
      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final bytes = await File(gifPath).readAsBytes();
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before saving GIF
      // Old implementation:
      // final savedUri = await FilePicker.saveFile(
      //   dialogTitle: 'Export Animated GIF',
      //   fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.gif',
      //   bytes: bytes,
      // );
      await StorageService.ensureFilePickerReady();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export Animated GIF',
        fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.gif',
        bytes: bytes,
      );
      try {
        await File(gifPath).delete();
      } catch (_) {}
      if (savedUri != null) {
        _showToast('Exported GIF: ${p.basename(savedUri.toFilePath())}');
      }
    });
  }

  Future<void> _handleSaveVideoAs() async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    try {
      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final videoBytes = await File(capture.filePath).readAsBytes();
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before saving video
      // Old implementation:
      // final savedUri = await FilePicker.saveFile(
      //   dialogTitle: 'Save Video Recording As',
      //   fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.mp4',
      //   bytes: videoBytes,
      // );
      await StorageService.ensureFilePickerReady();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save Video Recording As',
        fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.mp4',
        bytes: videoBytes,
      );
      if (savedUri != null) {
        final finalPath = savedUri.toFilePath();
        _showToast('Saved video to: ${p.basename(finalPath)}');
      }
    } catch (e) {
      debugPrint('SnipSnap save video error: $e');
      _showToast('Failed to save video file');
    }
  }

  void _handleRenameCaptureItem(CaptureItem item, String newTitle) {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty || trimmed == item.title) return;
    final updated = item.copyWith(title: trimmed);
    setState(() {
      final idx = _captures.indexWhere((c) => c.id == item.id);
      if (idx != -1) {
        _captures[idx] = updated;
      }
      if (_activeCapture?.id == item.id) {
        _activeCapture = updated;
      }
    });
    unawaited(StorageService.saveCaptureItem(updated));
    _showToast('Renamed to "$trimmed"');
  }

  // Gene - Nov, 24, 2026: Guard against overlapping captures and surface main window on Windows after full-screen capture completes.
  // Old implementation:
  // Future<void> _handleFullScreenCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureFullScreen();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Dec, 26, 2026: route full-screen and timer captures through still presentation helper
  // Old implementation:
  // Future<void> _handleFullScreenCapture() async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   // Gene - Dec, 01, 2026: Record capture flow breadcrumbs in memory / native ring buffer.
  //   CrashLogService.recordBreadcrumb('fullScreenCapture:start');
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureFullScreen();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture');
  //     await _addCaptureFromPath(path);
  //     CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture_done');
  //     if (Platform.isWindows) {
  //       CrashLogService.recordBreadcrumb('fullScreenCapture:showWindow');
  //       unawaited(_captureService.setMainWindowVisible(true));
  //     }
  //   } else {
  //     CrashLogService.recordBreadcrumb('fullScreenCapture:failed');
  //   }
  // }
  //
  // Future<void> _handleTimerCapture() async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //   setState(() => _isCapturing = true);
  //   final t = _theme;
  //   _scaffoldMessengerKey.currentState?.showSnackBar(
  //     SnackBar(
  //       content: Text(
  //         'Capturing in 3 seconds... Prepare your screen!',
  //         style: TextStyle(color: t.onActive, fontWeight: FontWeight.bold),
  //       ),
  //       duration: const Duration(seconds: 3),
  //       backgroundColor: t.activeFill,
  //     ),
  //   );
  //   final path = await _captureService.captureTimer(3);
  //   if (mounted) setState(() => _isCapturing = false);
  //   if (path != null) {
  //     await _addCaptureFromPath(path);
  //     if (Platform.isWindows) {
  //       unawaited(_captureService.setMainWindowVisible(true));
  //     }
  //   }
  // }
  Future<void> _handleFullScreenCapture() async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    final wasFrontmost = await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    CrashLogService.recordBreadcrumb('fullScreenCapture:start');
    setState(() => _isCapturing = true);
    final path = await _captureService.captureFullScreen();
    if (mounted) setState(() => _isCapturing = false);
    if (!mounted) return;
    if (path != null) {
      CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture');
      final created = await _addCaptureFromPath(
        path,
        selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
      );
      CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture_done');
      await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
    } else {
      CrashLogService.recordBreadcrumb('fullScreenCapture:failed');
    }
  }

  Future<void> _handleTimerCapture() async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    final wasFrontmost = await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    setState(() => _isCapturing = true);
    final t = _theme;
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          'Capturing in 3 seconds... Prepare your screen!',
          style: TextStyle(color: t.onActive, fontWeight: FontWeight.bold),
        ),
        duration: const Duration(seconds: 3),
        backgroundColor: t.activeFill,
      ),
    );
    final path = await _captureService.captureTimer(3);
    if (mounted) setState(() => _isCapturing = false);
    if (!mounted) return;
    if (path != null) {
      final created = await _addCaptureFromPath(
        path,
        selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
      );
      await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
    }
  }

  // Gene - Oct, 27, 2026: Added panoramic scrolling capture handler with native HUD integration.
  // Old implementation:
  // Future<void> _handleScrollingCapture([
  //   Rect? initialRect,
  //   ScrollingCaptureController? customController,
  // ]) async {
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //   setState(() => _isCapturing = true);
  //
  //   final rect =
  //       initialRect ??
  //       (_canvasSize.isEmpty
  //           ? const Rect.fromLTWH(0, 0, 800, 600)
  //           : Offset.zero & _canvasSize);
  //
  //   final controller =
  //       customController ??
  //       ScrollingCaptureController(captureService: _captureService);
  //   _scrollingController = controller;
  //
  //   try {
  //     final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  //     await controller.startCapture(viewportRect: rect, devicePixelRatio: dpr);
  //
  //     if (controller.status == ScrollingCaptureStatus.cancelled) {
  //       return;
  //     }
  //
  //     final completer = Completer<String?>();
  //     _scrollingCompleter = completer;
  //
  //     final path = await completer.future;
  //     if (path != null) {
  //       await _addCaptureFromPath(path);
  //     }
  //   } catch (e) {
  //     debugPrint('SnipSnap scrolling capture error: $e');
  //   } finally {
  //     controller.dispose();
  //     if (mounted) {
  //       setState(() {
  //         _scrollingController = null;
  //         _scrollingCompleter = null;
  //         _isCapturing = false;
  //       });
  //     }
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off panoramic scrolling capture methods for beta testing.
  // Old implementation:
  // Future<void> _handleScrollingCapture([
  //   Rect? initialRect,
  //   ScrollingCaptureController? customController,
  // ]) async {
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //   setState(() => _isCapturing = true);
  //
  //   final rect =
  //       initialRect ??
  //       (_canvasSize.isEmpty
  //           ? const Rect.fromLTWH(0, 0, 800, 600)
  //           : Offset.zero & _canvasSize);
  //
  //   final controller =
  //       customController ??
  //       ScrollingCaptureController(captureService: _captureService);
  //   _scrollingController = controller;
  //
  //   final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  //
  //   await _captureService.showScrollingHud(rect);
  //
  //   void onControllerUpdate() {
  //     _captureService.updateScrollingHud(
  //       controller.cumulativeHeight,
  //       controller.frameCount,
  //     );
  //   }
  //   controller.addListener(onControllerUpdate);
  //
  //   try {
  //     await controller.startCapture(viewportRect: rect, devicePixelRatio: dpr);
  //
  //     if (controller.status == ScrollingCaptureStatus.cancelled) {
  //       return;
  //     }
  //
  //     final completer = Completer<String?>();
  //     _scrollingCompleter = completer;
  //
  //     final path = await completer.future;
  //     if (path != null) {
  //       await _addCaptureFromPath(path);
  //     }
  //   } catch (e) {
  //     debugPrint('SnipSnap scrolling capture error: $e');
  //   } finally {
  //     controller.removeListener(onControllerUpdate);
  //     controller.dispose();
  //     await _captureService.closeScrollingHud();
  //     if (mounted) {
  //       setState(() {
  //         _scrollingController = null;
  //         _scrollingCompleter = null;
  //         _isCapturing = false;
  //       });
  //     }
  //   }
  // }
  //
  // Future<void> _finishScrollingCapture() async {
  //   final controller = _scrollingController;
  //   if (controller != null) {
  //     final path = await controller.finishCapture();
  //     if (!(_scrollingCompleter?.isCompleted ?? true)) {
  //       _scrollingCompleter?.complete(path);
  //     }
  //   }
  // }
  //
  // void _cancelScrollingCapture() {
  //   _scrollingController?.cancelCapture();
  //   if (!(_scrollingCompleter?.isCompleted ?? true)) {
  //     _scrollingCompleter?.complete(null);
  //   }
  // }

  // Gene - Nov, 20, 2026: Production scrolling capture orchestration (native Rust engine on macOS/Windows, O(N) strip session on Linux/fallback).
  // Gene - Dec, 26, 2026: accept and route wasFrontmost into still capture presentation on scrolling completion
  // Old implementation:
  // Future<void> _handleScrollingCapture([
  //   Rect? initialRect,
  //   ScrollingCaptureController? customController,
  // ]) async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //
  //   Rect? region = initialRect;
  //   if (region == null) {
  //     setState(() => _isCapturing = true);
  //     final overlayResult = await _captureService.captureInteractive(
  //       initialMode: 'scrolling',
  //       initialFps: _recordingController.fps,
  //       initialRecordMic: _recordingController.recordMicrophone,
  //       initialMicDeviceId: _recordingController.selectedMicrophoneId,
  //       initialRecordSystemAudio: _recordingController.recordSystemAudio,
  //       initialRecordCursor: _recordingController.recordCursor,
  //       initialHighlightClicks: _recordingController.highlightClicks,
  //     );
  //     if (mounted) setState(() => _isCapturing = false);
  //     if (overlayResult == null) return;
  //
  //     if (overlayResult.startsWith('scrolling:')) {
  //       final parts = overlayResult.substring('scrolling:'.length).split(':');
  //       if (parts.length == 4) {
  //         final x = double.tryParse(parts[0]) ?? 0.0;
  //         final y = double.tryParse(parts[1]) ?? 0.0;
  //         final w = double.tryParse(parts[2]) ?? 800.0;
  //         final h = double.tryParse(parts[3]) ?? 600.0;
  //         region = Rect.fromLTWH(x, y, w, h);
  //         await _captureService.setMainWindowVisible(false);
  //         await Future<void>.delayed(
  //           Duration(milliseconds: Platform.isWindows ? 30 : 80),
  //         );
  //       }
  //     } else if (overlayResult.startsWith('record:')) {
  //       await _captureService.setMainWindowVisible(false);
  //       await Future<void>.delayed(
  //         Duration(milliseconds: Platform.isWindows ? 30 : 120),
  //       );
  //       await _startRecordingFromOverlayString(overlayResult);
  //       return;
  //     } else {
  //       await _addCaptureFromPath(overlayResult);
  //       if (Platform.isWindows) {
  //         unawaited(_captureService.setMainWindowVisible(true));
  //       }
  //       return;
  //     }
  //   }
  //
  //   if (region == null || !mounted) return;
  //
  //   final useNative =
  //       customController == null &&
  //       ScrollingCaptureController.supportsNativeRustEngine;
  //   final controller =
  //       customController ??
  //       ScrollingCaptureController(
  //         captureService: _captureService,
  //         useNativeEngine: useNative,
  //       );
  //   setState(() {
  //     _scrollingController = controller;
  //     _isCapturing = true;
  //   });
  //
  //   try {
  //     final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  //     await controller.startCapture(
  //       viewportRect: region,
  //       devicePixelRatio: dpr,
  //       maxDimension: 16000,
  //       axisMode: 0,
  //     );
  //
  //     if (controller.status == ScrollingCaptureStatus.cancelled) {
  //       if (useNative) {
  //         await _captureService.setMainWindowVisible(true);
  //       }
  //       if (mounted && controller.warningMessage != null) {
  //         _showToast(controller.warningMessage!);
  //       }
  //       return;
  //     }
  //
  //     String? resultPath;
  //     if (useNative) {
  //       resultPath = await controller.waitForNativeCompletion();
  //       await _captureService.setMainWindowVisible(true);
  //     } else {
  //       final completer = Completer<String?>();
  //       _scrollingCompleter = completer;
  //       resultPath = await completer.future;
  //     }
  //
  //     if (resultPath != null && mounted) {
  //       if (controller.warningMessage != null) {
  //         _showToast(controller.warningMessage!);
  //       }
  //       await _addCaptureFromPath(resultPath);
  //     } else if (mounted && controller.warningMessage != null) {
  //       _showToast(controller.warningMessage!);
  //     }
  //   } catch (e) {
  //     debugPrint('SnipSnap scrolling capture error: $e');
  //     if (useNative) {
  //       await _captureService.setMainWindowVisible(true);
  //     }
  //   } finally {
  //     controller.dispose();
  //     if (mounted) {
  //       setState(() {
  //         if (identical(_scrollingController, controller)) {
  //           _scrollingController = null;
  //         }
  //         _scrollingCompleter = null;
  //         _isCapturing = false;
  //       });
  //     }
  //   }
  // }
  Future<void> _handleScrollingCapture([
    Rect? initialRect,
    ScrollingCaptureController? customController,
    bool? wasFrontmost,
  ]) async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;

    final effectiveWasFrontmost =
        wasFrontmost ?? await _captureService.isMainWindowFrontmost();
    if (!mounted) return;

    Rect? region = initialRect;
    if (region == null) {
      setState(() => _isCapturing = true);
      final overlayResult = await _captureService.captureInteractive(
        initialMode: 'scrolling',
        initialFps: _recordingController.fps,
        initialRecordMic: _recordingController.recordMicrophone,
        initialMicDeviceId: _recordingController.selectedMicrophoneId,
        initialRecordSystemAudio: _recordingController.recordSystemAudio,
        initialRecordCursor: _recordingController.recordCursor,
        initialHighlightClicks: _recordingController.highlightClicks,
        keepMainWindowHidden:
            !effectiveWasFrontmost && _quickAccessOverlayService.enabled,
      );
      if (mounted) setState(() => _isCapturing = false);
      if (!mounted || overlayResult == null) return;

      if (overlayResult.startsWith('scrolling:')) {
        final parts = overlayResult.substring('scrolling:'.length).split(':');
        if (parts.length == 4) {
          final x = double.tryParse(parts[0]) ?? 0.0;
          final y = double.tryParse(parts[1]) ?? 0.0;
          final w = double.tryParse(parts[2]) ?? 800.0;
          final h = double.tryParse(parts[3]) ?? 600.0;
          region = Rect.fromLTWH(x, y, w, h);
          await _captureService.setMainWindowVisible(false);
          await Future<void>.delayed(
            Duration(milliseconds: Platform.isWindows ? 30 : 80),
          );
        }
      } else if (overlayResult.startsWith('record:')) {
        await _captureService.setMainWindowVisible(false);
        await Future<void>.delayed(
          Duration(milliseconds: Platform.isWindows ? 30 : 120),
        );
        await _startRecordingFromOverlayString(overlayResult);
        return;
      } else {
        final created = await _addCaptureFromPath(
          overlayResult,
          selectInEditor:
              effectiveWasFrontmost || !_quickAccessOverlayService.enabled,
        );
        await _routeStillCapturePresentation(
          created,
          wasFrontmost: effectiveWasFrontmost,
        );
        return;
      }
    }

    if (region == null || !mounted) return;

    final useNative =
        customController == null &&
        ScrollingCaptureController.supportsNativeRustEngine;
    final controller =
        customController ??
        ScrollingCaptureController(
          captureService: _captureService,
          useNativeEngine: useNative,
        );
    setState(() {
      _scrollingController = controller;
      _isCapturing = true;
    });

    try {
      final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
      await controller.startCapture(
        viewportRect: region,
        devicePixelRatio: dpr,
        maxDimension: 16000,
        axisMode: 0,
      );

      if (controller.status == ScrollingCaptureStatus.cancelled) {
        if (useNative && effectiveWasFrontmost) {
          await _captureService.setMainWindowVisible(true);
        }
        if (mounted && controller.warningMessage != null) {
          _showToast(controller.warningMessage!);
        }
        return;
      }

      String? resultPath;
      if (useNative) {
        resultPath = await controller.waitForNativeCompletion();
      } else {
        final completer = Completer<String?>();
        _scrollingCompleter = completer;
        resultPath = await completer.future;
      }

      if (resultPath != null && mounted) {
        if (controller.warningMessage != null) {
          _showToast(controller.warningMessage!);
        }
        final created = await _addCaptureFromPath(
          resultPath,
          selectInEditor:
              effectiveWasFrontmost || !_quickAccessOverlayService.enabled,
        );
        await _routeStillCapturePresentation(
          created,
          wasFrontmost: effectiveWasFrontmost,
        );
      } else {
        if (useNative && effectiveWasFrontmost) {
          await _captureService.setMainWindowVisible(true);
        }
        if (mounted && controller.warningMessage != null) {
          _showToast(controller.warningMessage!);
        }
      }
    } catch (e) {
      debugPrint('SnipSnap scrolling capture error: $e');
      if (useNative && effectiveWasFrontmost) {
        await _captureService.setMainWindowVisible(true);
      }
    } finally {
      controller.dispose();
      if (mounted) {
        setState(() {
          if (identical(_scrollingController, controller)) {
            _scrollingController = null;
          }
          _scrollingCompleter = null;
          _isCapturing = false;
        });
      }
    }
  }

  Future<void> _finishScrollingCapture() async {
    final controller = _scrollingController;
    if (controller != null) {
      final path = await controller.finishCapture();
      if (!(_scrollingCompleter?.isCompleted ?? true)) {
        _scrollingCompleter?.complete(path);
      }
    }
  }

  void _cancelScrollingCapture() {
    _scrollingController?.cancelCapture();
    if (!(_scrollingCompleter?.isCompleted ?? true)) {
      _scrollingCompleter?.complete(null);
    }
  }

  Future<void> _handleImportImage() async {
    try {
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before opening image picker
      // Old implementation:
      // final result = await FilePicker.pickFile(
      //   type: FileType.image,
      //   dialogTitle: 'Select Image File',
      // );
      await StorageService.ensureFilePickerReady();
      final result = await FilePicker.pickFile(
        type: FileType.image,
        dialogTitle: 'Select Image File',
      );
      if (result != null && result.path != null) {
        final path = await _captureService.importImage(result.path!);
        if (path != null) {
          await _addCaptureFromPath(path);
        }
      }
    } catch (e) {
      debugPrint('SnipSnap import image error: $e');
      _showToast('Failed to pick image file: ${e.toString()}');
    }
  }

  // Gene - Dec, 26, 2026: return created CaptureItem and allow adding background captures without replacing active editor state
  // Old implementation:
  // Future<void> _addCaptureFromPath(String path) async {
  //   CrashLogService.recordBreadcrumb('addCapture:enter');
  //   _syncCurrentCaptureAnnotations();
  //   _flushPendingFramingBeforeSwitch();
  //   int width = 0;
  //   int height = 0;
  //   try {
  //     final dims = await ImageHeaderParser.readDimensions(path);
  //     if (dims != null) {
  //       width = dims.width;
  //       height = dims.height;
  //     }
  //     CrashLogService.recordBreadcrumb('addCapture:dims_${width}x$height');
  //   } catch (e) {
  //     debugPrint('SnipSnap dimension read error: $e');
  //   }
  //   final now = DateTime.now();
  //   final newItem = CaptureItem(
  //     id: '${now.millisecondsSinceEpoch}_${_captures.length}',
  //     filePath: path,
  //     title:
  //         'Snap ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
  //     createdAt: now,
  //     width: width,
  //     height: height,
  //     framing: _applyDefaultFramingToNewCaptures
  //         ? _defaultCaptureFraming
  //         : null,
  //   );
  //   CrashLogService.recordBreadcrumb('addCapture:setState');
  //   setState(() {
  //     _resetOcr();
  //     _activeSampledEdgeColor = null;
  //     _backdropImageMissing = false;
  //     _captures.insert(0, newItem);
  //     _historyDbOffset++;
  //     _activeCapture = newItem;
  //     _annotations = [];
  //     _undoStack.clear();
  //     _redoStack.clear();
  //     _stepCounter = 1;
  //     _zoomScale = 1.0;
  //     _maxZoomScale = 4.0;
  //   });
  //   CrashLogService.recordBreadcrumb('addCapture:saveDb');
  //   _lastPersist = StorageService.saveCaptureItem(newItem);
  //   unawaited(_lastPersist);
  //   unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
  //   _ocrIndexer.enqueueCapture(newItem, onIndexed: _handleCaptureOcrIndexed);
  Future<CaptureItem?> _addCaptureFromPath(
    String path, {
    bool selectInEditor = true,
  }) async {
    // Gene - Dec, 01, 2026: Record lightweight post-capture milestones for crash diagnostics.
    CrashLogService.recordBreadcrumb('addCapture:enter');
    // Gene - Dec, 26, 2026: flush pending framing/annotation saves, attach default framing, and reset backdrop transient state
    // Old implementation:
    // _syncCurrentCaptureAnnotations();
    _syncCurrentCaptureAnnotations();
    _flushPendingFramingBeforeSwitch();

    int width = 0;
    int height = 0;
    try {
      final dims = await ImageHeaderParser.readDimensions(path);
      if (dims != null) {
        width = dims.width;
        height = dims.height;
      }
      CrashLogService.recordBreadcrumb('addCapture:dims_${width}x$height');
    } catch (e) {
      debugPrint('SnipSnap dimension read error: $e');
    }

    if (!mounted) return null;
    final now = DateTime.now();
    final newItem = CaptureItem(
      id: '${now.millisecondsSinceEpoch}_${_captures.length}',
      filePath: path,
      title:
          'Snap ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
      createdAt: now,
      width: width,
      height: height,
      framing: _applyDefaultFramingToNewCaptures
          ? _defaultCaptureFraming
          : null,
    );

    CrashLogService.recordBreadcrumb('addCapture:setState');
    // Gene - Dec, 26, 2026: clear video studio state when switching editor to a newly captured image
    if (selectInEditor) {
      unawaited(_flushPendingVideoStudioSave());
      _cancelActiveVideoExportOnSwitch();
    }
    setState(() {
      _captures.insert(0, newItem);
      // Gene - Nov, 20, 2026: Advance pagination DB offset when inserting a new capture at the top.
      _historyDbOffset++;
      if (selectInEditor) {
        _resetOcr();
        _activeSampledEdgeColor = null;
        _backdropImageMissing = false;
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeVideoStudioConfig = VideoStudioConfig.empty;
        // Gene - Dec, 26, 2026: clear companion webcam path when opening a new image capture
        _activeVideoWebcamPath = null;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
        _activeCapture = newItem;
        _annotations = [];
        _undoStack.clear();
        _redoStack.clear();
        _stepCounter = 1;
        // Gene - Nov, 20, 2026: Reset zoom bounds when switching to a newly added capture.
        _zoomScale = 1.0;
        _maxZoomScale = 4.0;
      }
    });
    if (selectInEditor) {
      unawaited(_syncVideoBackdropImage(null));
    }
    // Persisted in the background: the capture is already on screen and usable,
    // and blocking on SQLite here would stall the frame that shows it.
    CrashLogService.recordBreadcrumb('addCapture:saveDb');
    _lastPersist = StorageService.saveCaptureItem(newItem);
    unawaited(_lastPersist);
    if (selectInEditor) {
      unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
    }
    // Gene - Dec, 26, 2026: queue newly added image captures for background OCR indexing
    _ocrIndexer.enqueueCapture(newItem, onIndexed: _handleCaptureOcrIndexed);
    // if (_autoCopyAfterCapture) {
    //   CrashLogService.recordBreadcrumb('addCapture:autoCopy');
    //   unawaited(ClipboardService.copyImageToClipboard(path));
    // }
    if (_autoCopyAfterCapture) {
      CrashLogService.recordBreadcrumb('addCapture:autoCopy');
      if (newItem.framing?.enabled == true) {
        unawaited(() async {
          Uint8List? framedBytes;
          // Gene - Dec, 26, 2026: sample edge color before framed auto-copy when inset > 0
          // try {
          //   framedBytes = await RenderService.renderFlattenedPng(
          //     imagePath: path,
          //     annotations: const [],
          //     canvasSize: _canvasSize,
          //     framing: newItem.framing,
          //   );
          // } catch (e) {
          try {
            Color? edgeColor;
            if (newItem.framing!.inset > 0) {
              final decoded = await RenderService.decodeImageFile(path);
              if (decoded != null) {
                try {
                  edgeColor = await FramingEdgeSampler.sampleFromUiImage(
                    decoded,
                  );
                } finally {
                  decoded.dispose();
                }
              }
            }
            framedBytes = await RenderService.renderFlattenedPng(
              imagePath: path,
              annotations: const [],
              canvasSize: _canvasSize,
              framing: newItem.framing,
              autoEdgeColor: edgeColor,
            );
          } catch (e) {
            debugPrint('SnipSnap framed auto-copy error: $e');
          }
          if (framedBytes != null) {
            await ClipboardService.copyImageBytesToClipboard(framedBytes);
          } else {
            await ClipboardService.copyImageToClipboard(path);
          }
        }());
      } else {
        unawaited(ClipboardService.copyImageToClipboard(path));
      }
    }
    return newItem;
  }

  /// Size of the editor canvas the annotations were laid out against, or
  /// [Size.zero] before it has been laid out. Mirrors `EditorCanvas._canvasSize`
  /// — both read the same render box through the same key, and both report the
  /// degenerate case rather than substituting a made-up default.
  Size get _canvasSize {
    final renderObj = _repaintKey.currentContext?.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) return renderObj.size;
    return Size.zero;
  }

  /// The image <-> canvas mapping for the active capture as it is laid out
  /// right now, or null when nothing can be mapped (nothing decoded yet, the
  /// decode belongs to a different file, or a canvas that has not been laid
  /// out yet).
  ///
  /// The image size comes from the decoded bitmap the editor is actually
  /// showing, never from [CaptureItem.width]/[CaptureItem.height]. The
  /// recorded dimensions are a persisted copy that any operation rewriting the
  /// file can leave behind — undo after a crop restores the pre-crop bitmap
  /// without restoring the row — and a projection built from a stale size
  /// silently rescales every later edit. Reading the decode makes staleness
  /// impossible instead of merely unlikely, and keeps this in exact agreement
  /// with `EditorCanvas`, which projects through the same bitmap.
  CanvasProjection? get _activeProjection {
    final capture = _activeCapture;
    final decoded = _decodedImage;
    // The path check rejects a decode left over from a capture the user has
    // since switched away from.
    if (capture == null ||
        decoded == null ||
        decoded.path != capture.filePath) {
      return null;
    }
    final projection = CanvasProjection(
      imageSize: decoded.size,
      canvasSize: _canvasSize,
    );
    return projection.isValid ? projection : null;
  }

  /// Native pixel size of the bitmap the editor canvas currently has decoded,
  /// tagged with the file it came from. Reported by [EditorCanvas] every time
  /// it (re)loads, which covers capture switches and every `_imageRevision`
  /// bump — crop, flatten, undo, redo and flood fill alike.
  void _handleImageSizeResolved(String imagePath, Size imageSize) {
    if (imageSize.isEmpty) return;
    if (_decodedImage?.path == imagePath && _decodedImage?.size == imageSize) {
      return;
    }

    final capture = _activeCapture;
    // The file on disk is the authority, so a recorded size that disagrees
    // with it is repaired here rather than left to rot. This is what makes an
    // undo that restores a pre-crop bitmap also restore the recorded row.
    final isActive = capture != null && capture.filePath == imagePath;
    final needsRepair =
        isActive &&
        (capture.width != imageSize.width.round() ||
            capture.height != imageSize.height.round());

    setState(() {
      _decodedImage = (path: imagePath, size: imageSize);
      if (needsRepair) {
        _activeCapture = capture.copyWith(
          width: imageSize.width.round(),
          height: imageSize.height.round(),
        );
      }
    });

    if (needsRepair) _syncCurrentCaptureAnnotations();
  }

  /// True when the active capture's annotations are still pre-v4 viewport
  /// numbers, i.e. its post-frame conversion has not run (or could not run,
  /// because the canvas was not laid out yet).
  ///
  /// Everything that burns markup into the bitmap — export, flatten, crop —
  /// treats `_annotations` as image pixels and would place every mark at the
  /// wrong coordinates and weight. Flatten and crop rewrite the capture file,
  /// so that mistake is not recoverable. Refuse loudly, matching the
  /// "the editor is not ready" contract the export and crop paths already use
  /// for a degenerate canvas.
  bool _blockedByPendingConversion(String action) {
    if (!(_activeCapture?.annotationsNeedConversion ?? false)) return false;
    _showToast(
      'Cannot $action yet: this capture is still being upgraded. '
      'Try again in a moment.',
    );
    return true;
  }

  /// Renders the active capture with its annotations burned in, at the source
  /// image's native resolution and with no editor chrome.
  // Gene - Dec, 26, 2026: support optional live framing when rendering export/clipboard bytes
  // Old implementation:
  // Future<Uint8List?> _renderAnnotatedBytes() async {
  //   if (_pendingCanvasExpansion != null) {
  //     await _pendingCanvasExpansion;
  //   }
  //   final capture = _activeCapture;
  //   if (capture == null) return null;
  //   if (_blockedByPendingConversion('export')) return null;
  //   try {
  //     final bytes = await RenderService.renderFlattenedPng(
  //       imagePath: capture.filePath,
  //       annotations: _annotations,
  //       canvasSize: _canvasSize,
  //     );
  //     if (bytes != null) return bytes;
  //   } on StateError catch (e) {
  //     debugPrint('SnipSnap export error: $e');
  //     _showToast('Could not export: the editor is not ready. Try again.');
  //     return null;
  //   }
  //   if (File(capture.filePath).existsSync()) {
  //     return await File(capture.filePath).readAsBytes();
  //   }
  //   return null;
  // }
  Future<Uint8List?> _renderAnnotatedBytes({
    bool includeFraming = false,
  }) async {
    // Gene - Dec, 8, 2026: finish any pending patch expansion before exporting or copying
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }
    final capture = _activeCapture;
    if (capture == null) return null;
    // Covers copy-to-clipboard and Save As, and is the second line of defence
    // for flatten and crop, which check before touching the undo stack.
    if (_blockedByPendingConversion('export')) return null;

    final applyFraming = includeFraming && capture.framing?.enabled == true;

    try {
      final bytes = await RenderService.renderFlattenedPng(
        imagePath: capture.filePath,
        annotations: _annotations,
        canvasSize: _canvasSize,
        framing: applyFraming ? capture.framing : null,
        autoEdgeColor: applyFraming ? _activeSampledEdgeColor : null,
      );
      if (bytes != null) return bytes;
    } on StateError catch (e) {
      // The canvas has no size, so the annotations cannot be placed. Say so
      // instead of handing back a file that quietly lost its markup.
      debugPrint('SnipSnap export error: $e');
      _showToast('Could not export: the editor is not ready. Try again.');
      return null;
    }

    // Fall back to the untouched source file rather than failing the export.
    if (File(capture.filePath).existsSync()) {
      return await File(capture.filePath).readAsBytes();
    }
    return null;
  }

  // Gene - Nov, 08, 2026: Fast clipboard copy supporting video files, un-annotated image fast path, and direct byte copy.
  // Old implementation:
  // Future<void> _handleCopyToClipboard() async {
  //   if (_activeCapture == null) {
  //     _showToast('No screenshot to copy!');
  //     return;
  //   }
  //
  //   await _runBusy('Copying\u2026', () async {
  //     final bytes = await _renderAnnotatedBytes();
  //     if (bytes != null) {
  //       final tempPath = await StorageService.saveTempImage(bytes);
  //       final success = await ClipboardService.copyImageToClipboard(tempPath);
  //       if (success) {
  //         _showToast('Copied screenshot to clipboard!');
  //       } else {
  //         _showToast('Failed to copy image');
  //       }
  //     }
  //   });
  // }
  Future<void> _handleCopyToClipboard() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No capture to copy!');
      return;
    }

    if (capture.isVideo) {
      final success = await ClipboardService.copyFileToClipboard(
        capture.filePath,
      );
      _showToast(
        success
            ? 'Copied MP4 video file to clipboard!'
            : 'Failed to copy video file',
      );
      return;
    }

    // Gene - Dec, 8, 2026: copy active marquee region before falling back to full canvas copy
    if (await (_editorCanvasKey.currentState
            ?.copyActiveSelectionToClipboard() ??
        Future<bool>.value(false))) {
      return;
    }
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }

    // Gene - Dec, 26, 2026: bypass raw-file fast path when live framing is active and include framing in copy render
    // Old implementation:
    // if (_annotations.isEmpty && File(capture.filePath).existsSync()) {
    //   final success = await ClipboardService.copyImageToClipboard(
    //     capture.filePath,
    //   );
    //   _showToast(
    //     success ? 'Copied screenshot to clipboard!' : 'Failed to copy image',
    //   );
    //   return;
    // }
    // await _runBusy('Copying\u2026', () async {
    //   final bytes = await _renderAnnotatedBytes();
    //   if (bytes != null) {
    //     final success = await ClipboardService.copyImageBytesToClipboard(bytes);
    //     if (success) {
    //       _showToast('Copied screenshot to clipboard!');
    //     } else {
    //       _showToast('Failed to copy image');
    //     }
    //   }
    // });
    // Fast path: when there are no annotations and no active framing, copy directly from the existing PNG file without re-rendering or temp file I/O.
    if (!_hasActiveFraming &&
        _annotations.isEmpty &&
        File(capture.filePath).existsSync()) {
      final success = await ClipboardService.copyImageToClipboard(
        capture.filePath,
      );
      _showToast(
        success ? 'Copied screenshot to clipboard!' : 'Failed to copy image',
      );
      return;
    }

    await _runBusy('Copying\u2026', () async {
      final bytes = await _renderAnnotatedBytes(includeFraming: true);
      if (bytes != null) {
        final success = await ClipboardService.copyImageBytesToClipboard(bytes);
        if (success) {
          _showToast(
            _hasActiveFraming
                ? 'Copied framed screenshot to clipboard!'
                : 'Copied screenshot to clipboard!',
          );
        } else {
          _showToast('Failed to copy image');
        }
      }
    });
  }

  // Gene - Dec, 26, 2026: copy unframed screenshot to clipboard while keeping live backdrop active
  Future<void> _handleCopyRawToClipboard() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No capture to copy!');
      return;
    }
    if (capture.isVideo) {
      await _handleCopyToClipboard();
      return;
    }
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }
    if (_annotations.isEmpty && File(capture.filePath).existsSync()) {
      final success = await ClipboardService.copyImageToClipboard(
        capture.filePath,
      );
      _showToast(
        success
            ? 'Copied raw screenshot to clipboard!'
            : 'Failed to copy image',
      );
      return;
    }
    await _runBusy('Copying\u2026', () async {
      final bytes = await _renderAnnotatedBytes(includeFraming: false);
      if (bytes != null) {
        final success = await ClipboardService.copyImageBytesToClipboard(bytes);
        if (success) {
          _showToast('Copied raw screenshot to clipboard!');
        } else {
          _showToast('Failed to copy image');
        }
      }
    });
  }

  // Gene - Dec, 20, 2026: open the current capture in a native always-on-top pin window
  Future<void> _handlePinToScreen() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No capture to pin!');
      return;
    }
    if (capture.isVideo) {
      _showToast('Video recordings cannot be pinned.');
      return;
    }
    if (!(Platform.isMacOS || Platform.isWindows)) {
      _showToast('Pin to Screen is available on macOS and Windows.');
      return;
    }

    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }

    // Gene - Dec, 26, 2026: bypass raw-file fast path when live framing is enabled
    // Old implementation:
    // if (_annotations.isEmpty && File(capture.filePath).existsSync()) {
    //   try {
    //     final rawBytes = await File(capture.filePath).readAsBytes();
    //     final pinId = await _captureService.pinImageToScreen(
    //       pngBytes: rawBytes,
    //       title: capture.title,
    //     );
    //     _showToast(
    //       pinId != null ? 'Pinned capture to screen!' : 'Failed to pin capture',
    //     );
    //   } catch (e) {
    //     debugPrint('SnipSnap pin error: $e');
    //     _showToast('Failed to pin capture');
    //   }
    //   return;
    // }
    // await _runBusy('Pinning\u2026', () async {
    //   final bytes = await _renderAnnotatedBytes();
    if (!_hasActiveFraming &&
        _annotations.isEmpty &&
        File(capture.filePath).existsSync()) {
      try {
        final rawBytes = await File(capture.filePath).readAsBytes();
        final pinId = await _captureService.pinImageToScreen(
          pngBytes: rawBytes,
          title: capture.title,
        );
        _showToast(
          pinId != null ? 'Pinned capture to screen!' : 'Failed to pin capture',
        );
      } catch (e) {
        debugPrint('SnipSnap pin error: $e');
        _showToast('Failed to pin capture');
      }
      return;
    }

    await _runBusy('Pinning\u2026', () async {
      final bytes = await _renderAnnotatedBytes(includeFraming: true);
      if (bytes == null) {
        _showToast('Failed to render screenshot bytes');
        return;
      }
      final pinId = await _captureService.pinImageToScreen(
        pngBytes: bytes,
        title: capture.title,
      );
      _showToast(
        pinId != null ? 'Pinned capture to screen!' : 'Failed to pin capture',
      );
    });
  }

  Future<void> _handleSaveAs() async {
    // Bound once, up front. The dialog opened below can outlive the selection
    // by minutes: deleting the last capture while it sits open used to make
    // every `_activeCapture!` inside the confirm callback throw a null-check
    // error from an async callback, which is an unhandled crash rather than a
    // caught failure.
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No screenshot to save!');
      return;
    }
    // Gene - Nov, 08, 2026: Delegate video recordings to _handleSaveVideoAs().
    if (capture.isVideo) {
      await _handleSaveVideoAs();
      return;
    }

    Uint8List? bytes;
    await _runBusy('Preparing export\u2026', () async {
      bytes = await _renderAnnotatedBytes();
    });
    if (bytes == null) {
      _showToast('Failed to render screenshot bytes');
      return;
    }

    if (!mounted) return;

    // Not awaited: the confirm callback owns everything that happens next.
    // Gene - Dec, 26, 2026: pass activeFraming to SaveAsDialog and export with live framing when requested
    // Old implementation:
    // unawaited(
    //   showDialog<void>(
    //     context: _dialogContext!,
    //     builder: (ctx) => SaveAsDialog(
    //       initialName: capture.title,
    //       onConfirm: (options) async {
    //         await Future<void>.delayed(const Duration(milliseconds: 150));
    //         await _runBusy('Saving\u2026', () async {
    //           final gradient =
    //               (options.gradientIndex != null &&
    //                   options.gradientIndex! >= 0 &&
    //                   options.gradientIndex! <
    //                       AppColors.framingGradients.length)
    //               ? AppColors.framingGradients[options.gradientIndex!]
    //               : null;
    //           final wantsFraming =
    //               options.framingPadding > 0 ||
    //               options.cornerRadius > 0 ||
    //               options.shadowBlur > 0 ||
    //               gradient != null;
    //           Uint8List exportBytes = bytes!;
    //           if (wantsFraming) {
    //             try {
    //               exportBytes =
    //                   await RenderService.renderFlattenedPng(
    //                     imagePath: capture.filePath,
    //                     annotations: _annotations,
    //                     canvasSize: _canvasSize,
    //                     framingPadding: options.framingPadding,
    //                     cornerRadius: options.cornerRadius,
    //                     shadowBlur: options.shadowBlur,
    //                     framingGradient: gradient,
    //                   ) ??
    //                   bytes!;
    //             } on StateError catch (e) {
    //               debugPrint('SnipSnap export error: $e');
    //               _showToast(
    //                 'Could not export: the editor is not ready. Try again.',
    //               );
    //               return;
    //             }
    //           }
    unawaited(
      showDialog<void>(
        context: _dialogContext!,
        builder: (ctx) => SaveAsDialog(
          initialName: capture.title,
          activeFraming: capture.framing,
          onConfirm: (options) async {
            await Future<void>.delayed(const Duration(milliseconds: 150));
            await _runBusy('Saving\u2026', () async {
              Uint8List exportBytes = bytes!;
              if (options.useLiveFraming && capture.framing?.enabled == true) {
                try {
                  exportBytes =
                      await RenderService.renderFlattenedPng(
                        imagePath: capture.filePath,
                        annotations: _annotations,
                        canvasSize: _canvasSize,
                        framing: capture.framing,
                        autoEdgeColor: _activeSampledEdgeColor,
                      ) ??
                      bytes!;
                } on StateError catch (e) {
                  debugPrint('SnipSnap export error: $e');
                  _showToast(
                    'Could not export: the editor is not ready. Try again.',
                  );
                  return;
                }
              } else {
                final gradient =
                    (options.gradientIndex != null &&
                        options.gradientIndex! >= 0 &&
                        options.gradientIndex! <
                            AppColors.framingGradients.length)
                    ? AppColors.framingGradients[options.gradientIndex!]
                    : null;

                final wantsFraming =
                    options.framingPadding > 0 ||
                    options.cornerRadius > 0 ||
                    options.shadowBlur > 0 ||
                    gradient != null;

                if (wantsFraming) {
                  // Re-renders from scratch because framing changes the output
                  // dimensions. The canvas can have gone away since the dialog
                  // opened, so this call carries the same loud-failure contract as
                  // the one in _renderAnnotatedBytes.
                  try {
                    exportBytes =
                        await RenderService.renderFlattenedPng(
                          imagePath: capture.filePath,
                          annotations: _annotations,
                          canvasSize: _canvasSize,
                          framingPadding: options.framingPadding,
                          cornerRadius: options.cornerRadius,
                          shadowBlur: options.shadowBlur,
                          framingGradient: gradient,
                        ) ??
                        bytes!;
                  } on StateError catch (e) {
                    debugPrint('SnipSnap export error: $e');
                    _showToast(
                      'Could not export: the editor is not ready. Try again.',
                    );
                    return;
                  }
                }
              }

              // Gene - Oct, 22, 2026: If PDF format is requested, convert export bytes into a PDF document and pass isPdf flag.
              /*
              final savedPath =
                  await StorageService.exportImageDialogWithFormat(
                    bytes: exportBytes,
                    fileName: options.fileName,
                    isJpg: options.format == SaveFormat.jpg,
                    jpgQuality: options.quality,
                    customFolderPath: options.customFolderPath,
                  );
              */
              if (options.format == SaveFormat.pdf) {
                exportBytes = await PdfExportService.generatePdf(
                  imageBytes: exportBytes,
                  pageSize: options.pdfPageSize,
                  margin: options.pdfMargin,
                );
              }

              final savedPath =
                  await StorageService.exportImageDialogWithFormat(
                    bytes: exportBytes,
                    fileName: options.fileName,
                    isJpg: options.format == SaveFormat.jpg,
                    isPdf: options.format == SaveFormat.pdf,
                    jpgQuality: options.quality,
                    customFolderPath: options.customFolderPath,
                  );
              if (savedPath != null) {
                _showToast('Saved screenshot to: ${p.basename(savedPath)}');
              } else {
                _showToast('Save cancelled');
              }
            });
          },
        ),
      ),
    );
  }

  /// Writes [bytes] over the active capture's file and evicts that file's
  /// cached bitmap so the gallery thumbnail re-reads it.
  ///
  /// Deliberately *not* a global `imageCache.clear()`: that forced every
  /// thumbnail in the gallery to re-decode at full resolution on every crop,
  /// flatten, fill and undo — the app-wide flicker. The editor canvas itself
  /// no longer reads through the image cache at all (it decodes and swaps its
  /// own `ui.Image`), so the targeted evict is all that is needed.
  /// [targetPath] is passed in rather than read from `_activeCapture` because
  /// every caller reaches this after several awaits, by which point the
  /// selection may have moved on — writing into whatever is selected *now*
  /// would rewrite the wrong capture's file.
  Future<void> _replaceActiveImageBytes(
    Uint8List bytes, {
    required String targetPath,
  }) async {
    await File(targetPath).writeAsBytes(bytes);
    await evictImageFileFromCaches(targetPath);
  }

  Future<void> _handleFlattenCanvas() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No screenshot to flatten!');
      return;
    }
    if (_annotations.isEmpty) {
      _showToast('No annotations to flatten!');
      return;
    }
    // Before the undo push, not after: flatten rewrites the capture file, and
    // an aborted flatten should leave no orphan undo entry behind.
    if (_blockedByPendingConversion('flatten')) return;

    await _runBusy('Flattening\u2026', () async {
      // Render before the undo push, not after: rendering does not touch the
      // file, and pushing first left an orphan checkpoint behind whenever the
      // render came back null — an undo step that restores exactly what is
      // already on screen.
      final bytes = await _renderAnnotatedBytes();
      if (bytes == null) {
        _showToast('Failed to flatten canvas');
        return;
      }

      // The render above can take seconds on a large capture. Anything that
      // changed the selection in the meantime makes this flatten meaningless.
      if (!mounted || _activeCapture?.id != capture.id) return;

      await _pushUndoState(captureImage: true);
      await _replaceActiveImageBytes(bytes, targetPath: capture.filePath);

      // Gene - Dec, 8, 2026: keep stored capture dimensions aligned after flatten in case overhanging patches grew the output
      final dims = await ImageHeaderParser.readDimensions(capture.filePath);
      if (!mounted || _activeCapture?.id != capture.id) return;
      setState(() {
        _bumpImageRevision();
        _annotations = [];
        // Gene - Dec, 26, 2026: clear selection IDs on flatten
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _stepCounter = 1;
        // Gene - Dec, 26, 2026: clear stale OCR text after flattening annotations into bitmap
        // Old implementation:
        // if (dims != null && dims.width > 0 && dims.height > 0) {
        //   _decodedImage = (
        //     path: capture.filePath,
        //     size: Size(dims.width.toDouble(), dims.height.toDouble()),
        //   );
        //   _activeCapture = capture.copyWith(
        //     width: dims.width,
        //     height: dims.height,
        //   );
        // }
        if (dims != null && dims.width > 0 && dims.height > 0) {
          _decodedImage = (
            path: capture.filePath,
            size: Size(dims.width.toDouble(), dims.height.toDouble()),
          );
          _activeCapture = capture.copyWith(
            width: dims.width,
            height: dims.height,
            ocrText: null,
          );
        } else {
          _activeCapture = capture.copyWith(ocrText: null);
        }
        _clearInMemoryOcrText(capture.id);
      });
      _syncCurrentCaptureAnnotations();
      _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);

      _showToast('Canvas flattened! Annotations baked into image.');
    });
  }

  void _handleSampleColor(Color color) {
    final targetTool =
        _selectedAnnotation?.tool ??
        (_previousToolBeforeEyedropper != CanvasTool.colorPicker &&
                _previousToolBeforeEyedropper != CanvasTool.select
            ? _previousToolBeforeEyedropper
            : CanvasTool.pen);

    setState(() {
      final t = _theme;
      final currentProps =
          _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);

      _toolPropertiesMap[targetTool] = currentProps.copyWith(
        activeColor: color,
      );
      _toolPropertiesMap[CanvasTool.colorPicker] =
          (_toolPropertiesMap[CanvasTool.colorPicker] ??
                  ToolProperties(activeColor: t.ink))
              .copyWith(activeColor: color);

      _activeTool = targetTool;

      if (_selectedAnnotationId != null) {
        final idx = _annotations.indexWhere(
          (a) => a.id == _selectedAnnotationId,
        );
        if (idx != -1 && !_annotations[idx].isLocked) {
          _annotations = List<Annotation>.of(_annotations);
          _annotations[idx] = _annotations[idx].copyWith(color: color);
        }
      }
    });

    if (_selectedAnnotationId != null) {
      _syncCurrentCaptureAnnotations();
    }

    _showToast(
      'Sampled colour #${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
    );
  }

  // Gene - Nov, 08, 2026: Accelerated _handleApplyCrop using single-pass GPU RenderService.renderCroppedOrExpandedPng with fallback.
  // Old implementation:
  // Future<void> _handleApplyCrop(Rect cropRect) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !File(capture.filePath).existsSync()) return;
  //   if (_blockedByPendingConversion('crop')) return;
  //
  //   await _runBusy('Cropping\u2026', () async {
  //     try {
  //       final canvasSize = _canvasSize;
  //       final originalBytes = await File(capture.filePath).readAsBytes();
  //       await _pushUndoState(imageBytes: originalBytes);
  //       final sourceBytes = _annotations.isEmpty
  //           ? originalBytes
  //           : (await _renderAnnotatedBytes() ?? originalBytes);
  //       final decoded = await compute(img.decodeImage, sourceBytes);
  //       if (decoded == null) return;
  //       final imageRect = RenderService.imageRectInCanvas(
  //         imageSize: Size(decoded.width.toDouble(), decoded.height.toDouble()),
  //         canvasSize: canvasSize,
  //       );
  //       if (imageRect.isEmpty) {
  //         _showToast('Could not crop: the editor is not ready. Try again.');
  //         return;
  //       }
  //       final scaleX = decoded.width / imageRect.width;
  //       final scaleY = decoded.height / imageRect.height;
  //       final relLeft = cropRect.left - imageRect.left;
  //       final relTop = cropRect.top - imageRect.top;
  //       final relRight = cropRect.right - imageRect.left;
  //       final relBottom = cropRect.bottom - imageRect.top;
  //       if (relRight - relLeft <= 5 || relBottom - relTop <= 5) return;
  //       final targetLeft = (relLeft * scaleX).round();
  //       final targetTop = (relTop * scaleY).round();
  //       final targetWidth = ((relRight - relLeft) * scaleX).round();
  //       final targetHeight = ((relBottom - relTop) * scaleY).round();
  //       final result = ImageOperations.expandOrCropCanvas(
  //         sourceImage: decoded,
  //         targetLeft: targetLeft,
  //         targetTop: targetTop,
  //         targetWidth: targetWidth,
  //         targetHeight: targetHeight,
  //       );
  //       final encoded = await compute(img.encodePng, result);
  //       if (!mounted || _activeCapture?.id != capture.id) return;
  //       await _replaceActiveImageBytes(encoded, targetPath: capture.filePath);
  //       if (!mounted || _activeCapture?.id != capture.id) return;
  //       setState(() {
  //         _bumpImageRevision();
  //         _annotations = [];
  //         _selectedAnnotationId = null;
  //         _activeTool = CanvasTool.select;
  //         _activeCapture = capture.copyWith(
  //           width: result.width,
  //           height: result.height,
  //         );
  //       });
  //       _syncCurrentCaptureAnnotations();
  //       final isExpanded =
  //           targetLeft < 0 ||
  //           targetTop < 0 ||
  //           targetLeft + targetWidth > decoded.width ||
  //           targetTop + targetHeight > decoded.height;
  //       _showToast(
  //         isExpanded
  //             ? 'Canvas expanded to ${result.width} × ${result.height} px (Cmd+Z to undo)'
  //             : 'Cropped to ${result.width} × ${result.height} px (Cmd+Z to undo)',
  //       );
  //     } catch (e) {
  //       debugPrint('SnipSnap crop error: $e');
  //       _showToast('Failed to crop image');
  //     }
  //   });
  // }
  Future<void> _handleApplyCrop(Rect cropRect) async {
    final capture = _activeCapture;
    if (capture == null || !File(capture.filePath).existsSync()) return;
    if (_blockedByPendingConversion('crop')) return;

    await _runBusy('Cropping\u2026', () async {
      try {
        final canvasSize = _canvasSize;
        final originalBytes = await File(capture.filePath).readAsBytes();

        // Push the pre-crop image *and* annotations so a single undo restores both.
        await _pushUndoState(imageBytes: originalBytes);

        // Read dimensions rapidly from header or active decoded size.
        final dims = _decodedImage?.path == capture.filePath
            ? (
                width: _decodedImage!.size.width.round(),
                height: _decodedImage!.size.height.round(),
              )
            : await ImageHeaderParser.readDimensions(capture.filePath);
        if (dims == null || dims.width <= 0 || dims.height <= 0) return;

        final imageRect = RenderService.imageRectInCanvas(
          imageSize: Size(dims.width.toDouble(), dims.height.toDouble()),
          canvasSize: canvasSize,
        );
        if (imageRect.isEmpty) {
          _showToast('Could not crop: the editor is not ready. Try again.');
          return;
        }

        final scaleX = dims.width / imageRect.width;
        final scaleY = dims.height / imageRect.height;

        final relLeft = cropRect.left - imageRect.left;
        final relTop = cropRect.top - imageRect.top;
        final relRight = cropRect.right - imageRect.left;
        final relBottom = cropRect.bottom - imageRect.top;
        if (relRight - relLeft <= 5 || relBottom - relTop <= 5) return;

        final targetLeft = (relLeft * scaleX).round();
        final targetTop = (relTop * scaleY).round();
        final targetWidth = ((relRight - relLeft) * scaleX).round();
        final targetHeight = ((relBottom - relTop) * scaleY).round();

        // Single-pass GPU crop/expand + annotation bake via RenderService:
        final gpuCropped = await RenderService.renderCroppedOrExpandedPng(
          imagePath: capture.filePath,
          annotations: _annotations,
          canvasSize: canvasSize,
          cropRectInCanvas: cropRect,
        );

        Uint8List encoded;
        int finalWidth = targetWidth;
        int finalHeight = targetHeight;

        if (gpuCropped != null) {
          encoded = gpuCropped.bytes;
          finalWidth = gpuCropped.width;
          finalHeight = gpuCropped.height;
        } else {
          // Fallback to CPU path if GPU pass returned null:
          final sourceBytes = _annotations.isEmpty
              ? originalBytes
              : (await _renderAnnotatedBytes() ?? originalBytes);
          final decoded = await compute(img.decodeImage, sourceBytes);
          if (decoded == null) return;
          final result = ImageOperations.expandOrCropCanvas(
            sourceImage: decoded,
            targetLeft: targetLeft,
            targetTop: targetTop,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
          );
          finalWidth = result.width;
          finalHeight = result.height;
          encoded = await compute(
            (img.Image im) => Uint8List.fromList(img.encodePng(im, level: 1)),
            result,
          );
        }

        if (!mounted || _activeCapture?.id != capture.id) return;
        await _replaceActiveImageBytes(encoded, targetPath: capture.filePath);
        if (!mounted || _activeCapture?.id != capture.id) return;

        setState(() {
          _bumpImageRevision();
          _annotations = [];
          // Gene - Dec, 26, 2026: clear multi-select IDs alongside primary selection on crop
          _selectedAnnotationId = null;
          _selectedAnnotationIds = <String>{};
          _activeTool = CanvasTool.select;
          // Gene - Dec, 26, 2026: clear stale OCR text after cropping/expanding bitmap
          // Old implementation:
          // _activeCapture = capture.copyWith(
          //   width: finalWidth,
          //   height: finalHeight,
          // );
          _activeCapture = capture.copyWith(
            width: finalWidth,
            height: finalHeight,
            ocrText: null,
          );
          _clearInMemoryOcrText(capture.id);
        });
        _syncCurrentCaptureAnnotations();
        _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);

        final isExpanded =
            targetLeft < 0 ||
            targetTop < 0 ||
            targetLeft + targetWidth > dims.width ||
            targetTop + targetHeight > dims.height;
        // Gene - Dec, 20, 2026: show the active undo shortcut or Ctrl+Z off macOS
        // _showToast(
        //   isExpanded
        //       ? 'Canvas expanded to $finalWidth × $finalHeight px (Cmd+Z to undo)'
        //       : 'Cropped to $finalWidth × $finalHeight px (Cmd+Z to undo)',
        // );
        final undoLabel =
            _shortcuts[AppShortcutAction.undo]?.toDisplayString() ??
            (Platform.isMacOS ? 'Cmd+Z' : 'Ctrl+Z');
        _showToast(
          isExpanded
              ? 'Canvas expanded to $finalWidth × $finalHeight px ($undoLabel to undo)'
              : 'Cropped to $finalWidth × $finalHeight px ($undoLabel to undo)',
        );
      } catch (e) {
        debugPrint('SnipSnap crop error: $e');
        _showToast('Failed to crop image');
      }
    });
  }

  /// How long a long-running operation may take before the overlay appears.
  ///
  /// Withheld rather than shown immediately because on a small capture these
  /// operations finish in a fraction of a second, and a full-canvas scrim that
  /// flashes for 80ms reads as a glitch — worse than the silence it replaces.
  /// Past this point the wait is long enough that the user needs telling.
  static const Duration _busyGrace = Duration(milliseconds: 180);

  /// Runs [action] behind the canvas progress overlay, captioned [message].
  ///
  /// Crop, flatten, export and copy each run a full render -> decode -> encode
  /// cycle — "seconds of work on a large capture", as `_handleApplyCrop`'s own
  /// comment puts it. None of them said anything while it ran: the canvas sat
  /// unchanged, the button looked dead, and then the result appeared all at
  /// once. This is the one place that tells the user otherwise.
  ///
  /// Re-entrant calls are dropped. These handlers already carry
  /// `_activeCapture?.id != capture.id` guards because the selection can move
  /// under them, and a second crop started on top of a running one is the same
  /// hazard from the other direction — the overlay makes it look impossible,
  /// so this makes it actually impossible rather than relying on the user not
  /// reaching the header buttons the overlay does not cover.
  Future<void> _runBusy(String message, Future<void> Function() action) async {
    if (_busyTimer != null || _busyMessage != null) return;

    _busyTimer = Timer(_busyGrace, () {
      if (mounted) setState(() => _busyMessage = message);
    });
    try {
      await action();
    } finally {
      _busyTimer?.cancel();
      _busyTimer = null;
      if (mounted && _busyMessage != null) {
        setState(() => _busyMessage = null);
      } else {
        _busyMessage = null;
      }
    }
  }

  void _showToast(
    String message, {
    Duration duration = const Duration(seconds: 2),
    SnackBarAction? action,
  }) {
    final t = _theme;
    final toastBg = t.surfaceRaised;
    final textColor = t.ink;
    final borderColor = t.border;

    _scaffoldMessengerKey.currentState?.hideCurrentSnackBar();
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: textColor, fontWeight: FontWeight.w600),
        ),
        backgroundColor: toastBg,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: borderColor),
        ),
        duration: duration,
        action: action,
      ),
    );
  }

  // Gene - Nov, 08, 2026: Extracted _buildEditorCanvas so EditorCanvas arguments stay on single lines and main build() stays readable.
  Widget _buildEditorCanvas() {
    return EditorCanvas(
      // Gene - Dec, 8, 2026: attach key and message callback for non-destructive marquee copy
      key: _editorCanvasKey,
      imagePath: _activeCapture?.filePath,
      annotations: _annotations,
      activeTool: _activeTool,
      onToolSelected: _setActiveTool,
      // Gene - Nov, 23, 2026: Wire bidirectional selection ID and unified delete/z-order handlers between MainScreen and EditorCanvas.
      // Gene - Dec, 26, 2026: wire multi-select IDs and spotlight/magnifier defaults to EditorCanvas
      selectedAnnotationId: _selectedAnnotationId,
      selectedAnnotationIds: _selectedAnnotationIds,
      onSelectedAnnotationIdsChanged: (ids) {
        setState(() {
          _selectedAnnotationIds = Set<String>.from(ids);
          if (_selectedAnnotationIds.isEmpty) {
            _selectedAnnotationId = null;
          } else if (_selectedAnnotationId == null ||
              !_selectedAnnotationIds.contains(_selectedAnnotationId)) {
            _selectedAnnotationId = _selectedAnnotationIds.last;
          }
          if (_selectedAnnotationIds.isNotEmpty) {
            _isPropertiesOpen = true;
          }
        });
      },
      magnification: _currentToolProperties.magnification,
      dimOpacity: _currentToolProperties.dimOpacity,
      // Old: onDeleteSelected: _deleteSelectedAnnotation,
      onDeleteSelected: _handleDeleteSelectedAnnotations,
      onBringToFront: () => _reorderSelectedAnnotation(toFront: true),
      onSendToBack: () => _reorderSelectedAnnotation(toFront: false),
      onSelectAnnotation: (ann) {
        setState(() {
          _selectedAnnotationId = ann?.id;
          // Gene - Dec, 26, 2026: keep multi-select IDs in sync with single-select notifications
          if (ann == null) {
            _selectedAnnotationIds = <String>{};
          } else {
            if (!_selectedAnnotationIds.contains(ann.id)) {
              _selectedAnnotationIds = <String>{ann.id};
            }
            _isPropertiesOpen = true;
          }
        });
        if (ann != null) {
          // Adopt the item's style into the tool defaults
          // without rewriting the item or logging undo.
          _updateActiveToolProperty(
            syncOnly: true,
            activeColor: ann.color,
            textBackgroundColor: ann.backgroundColor,
            fillColor: ann.fillColor,
            strokeWidth: ann.strokeWidth,
            fontSize: ann.fontSize,
            opacity: ann.opacity,
            isFilled: ann.fill,
            borderRadius: ann.borderRadius,
            shapeKind: ann.shapeKind,
            lineStyle: ann.lineStyle,
            blurType: ann.blurType,
            blurStrength: ann.blurStrength,
            hasShadow: ann.hasShadow,
            isDoubleArrow: ann.isDoubleArrow,
            magnification: ann.magnification,
            dimOpacity: ann.dimOpacity,
          );
        }
      },
      activeColor: _currentToolProperties.activeColor,
      textBackgroundColor: _currentToolProperties.textBackgroundColor,
      fillColor: _currentToolProperties.fillColor,
      strokeWidth: _currentToolProperties.strokeWidth,
      opacity: _currentToolProperties.opacity,
      fontSize: _currentToolProperties.fontSize,
      isFilled: _currentToolProperties.isFilled,
      borderRadius: _currentToolProperties.borderRadius,
      shapeKind: _currentToolProperties.shapeKind,
      lineStyle: _currentToolProperties.lineStyle,
      blurType: _currentToolProperties.blurType,
      blurStrength: _currentToolProperties.blurStrength,
      hasShadow: _currentToolProperties.hasShadow,
      isDoubleArrow: _currentToolProperties.isDoubleArrow,
      fillTolerance: _currentToolProperties.fillTolerance,
      isGlobalFill: _currentToolProperties.isGlobalFill,
      stepCounter: _stepCounter,
      onAnnotationAdded: _onAnnotationAdded,
      onAnnotationsUpdated: _onAnnotationsUpdated,
      onAnnotationsLiveUpdated: _onAnnotationsLiveUpdated,
      onStepCounterIncremented: (nextVal) =>
          setState(() => _stepCounter = nextVal),
      onApplyCrop: _handleApplyCrop,
      onSampleColor: _handleSampleColor,
      // Snapshot the bitmap *before* the flood fill
      // overwrites the file, otherwise undo would restore
      // the already-filled image.
      onBeforeCanvasFill: () => _pushUndoState(captureImage: true),
      onImageSizeResolved: _handleImageSizeResolved,
      onExtractText: _handleExtractText,
      // Gene - Dec, 26, 2026: invalidate cached OCR text when canvas flood fill or pixel edits rewrite the file
      // Old implementation:
      // onPerformCanvasFill: (pos) {
      //   setState(_bumpImageRevision);
      // },
      // // Cut, move and delete rewrite the file in place
      // // from inside the canvas, at the same path and the
      // // same size, so nothing else here would notice.
      // onImageBytesChanged: () {
      //   setState(_bumpImageRevision);
      // },
      onPerformCanvasFill: _handlePerformCanvasFill,
      onImageBytesChanged: () {
        _handleActiveBitmapMutated();
      },
      // The canvas drops writes it cannot map into image
      // pixels. Silently losing a stroke is its own bug,
      // so say it out loud; the canvas throttles this so
      // a drag cannot flood the toast.
      onEditUnplaceable: () => _showToast(
        'Could not apply that edit: the image has not '
        'loaded. Try reselecting this capture.',
      ),
      // Gene - Dec, 8, 2026: surface region copy/cut feedback in main toast banner
      onShowMessage: _showToast,
      repaintBoundaryKey: _repaintKey,
      zoomScale: _zoomScale,
      onZoomScaleChanged: (val) => setState(() => _zoomScale = val),
      // Gene - Nov, 20, 2026: Keep header & sidebar zoom bounds synchronized with active capture resolution.
      onMaxZoomChanged: (maxZoom) {
        if ((_maxZoomScale - maxZoom).abs() > 0.01) {
          setState(() => _maxZoomScale = maxZoom);
        }
      },
      imageRevision: _imageRevision,
      historyRevision: _historyRevision,
      onQuickSnipArea: _handleInteractiveCapture,
      onQuickSnipFull: _handleFullScreenCapture,
      onQuickRecordArea: _handleRecordArea,
      onQuickRecordFull: _handleRecordFullScreen,
      onQuickOpenFile: _handleImportImage,
      // Gene - Nov, 27, 2026: Empty-state Quick Launchpad explicitly opens clipboard image as a new capture.
      // Old: onQuickPasteClipboard: _handlePasteFromClipboard,
      onQuickPasteClipboard: _handlePasteAsNewCapture,
      // Gene - Dec, 26, 2026: pass live framing, sampled edge color, and missing-image callback to EditorCanvas
      framing: _activeCapture?.framing,
      sampledEdgeColor: _activeSampledEdgeColor,
      onEdgeColorSampled: (c) {
        if (mounted && _activeSampledEdgeColor != c) {
          setState(() => _activeSampledEdgeColor = c);
        }
      },
      onBackdropImageMissingChanged: (missing) {
        if (mounted && _backdropImageMissing != missing) {
          setState(() => _backdropImageMissing = missing);
        }
      },
    );
  }

  // Gene - Nov, 25, 2026: Extracted capture selection, deletion, folder open/reveal, and date-grouped archive dialog helpers for both GallerySidebar and CaptureHistoryDialog.
  // Gene - Dec, 26, 2026: sync Video Studio sidecar, cancel in-flight studio export, and manage video backdrop image on capture switch and deletion
  void _selectCaptureItem(CaptureItem item) {
    // Gene - Dec, 26, 2026: flush pending framing/annotation writes and reset transient backdrop state on capture switch
    _syncCurrentCaptureAnnotations();
    _flushPendingFramingBeforeSwitch();
    final switched = _activeCapture?.id != item.id;
    if (switched) {
      unawaited(_flushPendingVideoStudioSave());
      _cancelActiveVideoExportOnSwitch();
    }
    setState(() {
      // A different bitmap: nothing cached for the old one can
      // describe it, and the open panel is about the old one.
      _resetOcr();
      if (switched) {
        _activeSampledEdgeColor = null;
        _backdropImageMissing = false;
        // Gene - Dec, 26, 2026: clear selection IDs when switching captures
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeVideoStudioConfig = VideoStudioConfig.empty;
        // Gene - Dec, 26, 2026: clear companion webcam path synchronously on capture switch
        _activeVideoWebcamPath = null;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
      }
      _activeCapture = item;
      _annotations = List.from(item.annotations);
      _undoStack.clear();
      _redoStack.clear();
      _stepCounter = _findMaxStepNumber(item.annotations) + 1;
      // Gene - Nov, 20, 2026: Reset zoom state when selecting a different capture.
      if (switched) {
        _zoomScale = 1.0;
        _maxZoomScale = 4.0;
      }
    });
    if (switched) {
      if (item.isVideo) {
        unawaited(_loadVideoStudioForCapture(item));
        unawaited(_syncVideoBackdropImage(item));
      } else {
        unawaited(_syncVideoBackdropImage(null));
      }
    }
    DatabaseService.setSetting('active_capture_id', item.id);
    if (item.annotationsNeedConversion) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _convertActiveCaptureAnnotations();
      });
    }
  }

  Future<void> _removeCaptureFromStateAndDisk(CaptureItem item) async {
    // Gene - Dec, 26, 2026: dismiss any active quick-access card when removing a capture
    unawaited(_quickAccessOverlayService.dismissCard(item.id));
    // Read before the setState below reassigns _activeCapture.
    final wasActive = _activeCapture?.id == item.id;
    if (wasActive) {
      _syncCurrentCaptureAnnotations();
      _videoStudioSaveDebounce?.cancel();
      _cancelActiveVideoExportOnSwitch();
    }
    final wasInRecent = _captures.any((c) => c.id == item.id);
    setState(() {
      if (wasInRecent) {
        _captures.removeWhere((c) => c.id == item.id);
        // Gene - Nov, 20, 2026: Keep DB pagination offset aligned after item deletion.
        if (_historyDbOffset > 0) _historyDbOffset--;
      } else if (item.createdAt.isBefore(_recentHistoryCutoff) &&
          _olderCapturesCount > 0) {
        _olderCapturesCount--;
      }
      if (_activeCapture?.id == item.id) {
        _resetOcr();
        // Gene - Dec, 26, 2026: reset transient backdrop state and selection when active capture is deleted
        _activeSampledEdgeColor = null;
        _backdropImageMissing = false;
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeVideoStudioConfig = VideoStudioConfig.empty;
        // Gene - Dec, 26, 2026: clear companion webcam path when active capture is removed
        _activeVideoWebcamPath = null;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
        _activeCapture = _captures.isNotEmpty ? _captures.first : null;
        _annotations = _activeCapture != null
            ? List.from(_activeCapture!.annotations)
            : [];
        _undoStack.clear();
        _redoStack.clear();
        _stepCounter = _activeCapture != null
            ? _findMaxStepNumber(_annotations) + 1
            : 1;
        // Gene - Nov, 20, 2026: Reset zoom state when active capture is deleted.
        _zoomScale = 1.0;
        _maxZoomScale = 4.0;
      }
    });
    if (wasActive) {
      if (_activeCapture != null && _activeCapture!.isVideo) {
        unawaited(_loadVideoStudioForCapture(_activeCapture!));
        unawaited(_syncVideoBackdropImage(_activeCapture));
      } else {
        unawaited(_syncVideoBackdropImage(null));
      }
    }
    if (_activeCapture != null) {
      unawaited(
        DatabaseService.setSetting('active_capture_id', _activeCapture!.id),
      );
    }
    if (wasActive && (_activeCapture?.annotationsNeedConversion ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _convertActiveCaptureAnnotations();
      });
    }
    try {
      // Gene - Nov, 24, 2026: Release open Windows Media Foundation player file handles before deleting MP4 captures.
      // Gene - Dec, 26, 2026: also release companion webcam video players before deleting
      // if (Platform.isWindows && item.isVideo) {
      //   await _captureService.releaseVideoPlayersForPath(item.filePath);
      // }
      if (item.isVideo) {
        await _captureService.releaseVideoPlayersForPath(item.filePath);
        await _captureService.releaseVideoPlayersForPath(
          VideoStudioStorage.webcamPathForVideo(item.filePath),
        );
      }
      final file = File(item.filePath);
      if (file.existsSync()) {
        await file.delete();
      }
      if (item.thumbnailPath != null) {
        final thumb = File(item.thumbnailPath!);
        if (thumb.existsSync()) {
          await thumb.delete();
        }
      }
      if (item.isVideo) {
        // Gene - Dec, 26, 2026: delete studio sidecar files alongside deleted video capture
        await VideoStudioStorage.delete(item.filePath);
        final backupPath = await _captureService.getOriginalBackupPath(item.id);
        final backupFile = File(backupPath);
        if (backupFile.existsSync()) {
          await backupFile.delete();
        }
        final undoEntries = _videoEditUndoStacks.remove(item.id) ?? const [];
        for (final entry in undoEntries) {
          await _captureService.releaseVideoPlayersForPath(entry.filePath);
          await _captureService.releaseVideoPlayersForPath(
            VideoStudioStorage.webcamPathForVideo(entry.filePath),
          );
          await VideoStudioStorage.delete(entry.filePath);
          final f = File(entry.filePath);
          if (f.existsSync()) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _deleteCaptureItem(CaptureItem item) async {
    // Gene - Dec, 26, 2026: dismiss any active quick-access card when a capture is deleted
    unawaited(_quickAccessOverlayService.dismissCard(item.id));
    await _removeCaptureFromStateAndDisk(item);
    await _flushPersist();
    await StorageService.deleteCaptureItem(item.id);
  }

  // Gene - Dec, 26, 2026: OCR index updates, favorites, tags, and batch operations for Phase 2A
  void _handleCaptureOcrIndexed(String captureId, String ocrText) {
    if (!mounted) return;
    setState(() {
      final idx = _captures.indexWhere((c) => c.id == captureId);
      if (idx != -1) {
        _captures[idx] = _captures[idx].copyWith(ocrText: ocrText);
      }
      if (_activeCapture?.id == captureId) {
        _activeCapture = _activeCapture!.copyWith(ocrText: ocrText);
      }
    });
  }

  void _persistOcrIndexResult(String captureId, String text) {
    unawaited(DatabaseService.updateCaptureOcrText(captureId, text));
    _handleCaptureOcrIndexed(captureId, text);
  }

  void _clearInMemoryOcrText(String captureId) {
    final idx = _captures.indexWhere((c) => c.id == captureId);
    if (idx != -1 && _captures[idx].ocrText != null) {
      _captures[idx] = _captures[idx].copyWith(ocrText: null);
    }
    if (_activeCapture?.id == captureId && _activeCapture!.ocrText != null) {
      _activeCapture = _activeCapture!.copyWith(ocrText: null);
    }
  }

  void _invalidateCaptureOcr(String captureId, {CaptureItem? refreshedItem}) {
    final target =
        refreshedItem ??
        (_activeCapture?.id == captureId ? _activeCapture : null);
    unawaited(
      _ocrIndexer.invalidateCapture(
        captureId,
        refreshedItem: target,
        reEnqueue: _autoIndexNewCaptures,
        onIndexed: _handleCaptureOcrIndexed,
      ),
    );
  }

  void _handlePerformCanvasFill(Offset pos) {
    _handleActiveBitmapMutated();
  }

  void _handleActiveBitmapMutated() {
    final capture = _activeCapture;
    setState(() {
      _bumpImageRevision();
      if (capture != null) {
        _clearInMemoryOcrText(capture.id);
      }
    });
    if (capture != null) {
      _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);
    }
  }

  void _handleToggleFavorite(CaptureItem item) {
    final idx = _captures.indexWhere((c) => c.id == item.id);
    final current = idx != -1
        ? _captures[idx]
        : (_activeCapture?.id == item.id ? _activeCapture! : item);
    final next = !current.isFavorite;
    setState(() {
      if (idx != -1) {
        _captures[idx] = _captures[idx].copyWith(isFavorite: next);
      }
      if (_activeCapture?.id == item.id) {
        _activeCapture = _activeCapture!.copyWith(isFavorite: next);
      }
    });
    unawaited(
      DatabaseService.updateCaptureMetadata(id: item.id, isFavorite: next),
    );
  }

  Future<void> _handleEditTags(CaptureItem item) async {
    if (_isEditingTags) return;
    _isEditingTags = true;
    try {
      final tagCounts = await DatabaseService.listDistinctTagsWithCounts();
      if (!mounted) return;
      final dialogCtx = _dialogContext;
      if (dialogCtx == null || !dialogCtx.mounted) return;

      final idx = _captures.indexWhere((c) => c.id == item.id);
      // Gene - Dec, 26, 2026: reload older captures from DB and wait for the metadata write before returning
      // Old implementation:
      // final current = idx != -1
      //     ? _captures[idx]
      //     : (_activeCapture?.id == item.id ? _activeCapture! : item);
      // final suggestions = [for (final entry in tagCounts) entry.tag];
      //
      // await showDialog<void>(
      //   context: dialogCtx,
      //   builder: (_) => TagEditorDialog.single(
      //     title: current.title,
      //     initialTags: current.tags,
      //     suggestions: suggestions,
      //     onSave: (updatedTags) {
      //       if (!mounted) return;
      //       setState(() {
      //         final liveIdx = _captures.indexWhere((c) => c.id == item.id);
      //         if (liveIdx != -1) {
      //           _captures[liveIdx] = _captures[liveIdx].copyWith(
      //             tags: updatedTags,
      //           );
      //         }
      //         if (_activeCapture?.id == item.id) {
      //           _activeCapture = _activeCapture!.copyWith(tags: updatedTags);
      //         }
      //       });
      //       unawaited(
      //         DatabaseService.updateCaptureMetadata(
      //           id: item.id,
      //           tags: updatedTags,
      //         ),
      //       );
      //     },
      //   ),
      // );
      final CaptureItem current;
      if (idx != -1) {
        current = _captures[idx];
      } else if (_activeCapture?.id == item.id) {
        current = _activeCapture!;
      } else {
        current = await DatabaseService.loadCaptureByIdFromDb(item.id) ?? item;
        if (!mounted || !dialogCtx.mounted) return;
      }
      final suggestions = [for (final entry in tagCounts) entry.tag];

      Future<void>? pendingSave;
      await showDialog<void>(
        context: dialogCtx,
        builder: (_) => TagEditorDialog.single(
          title: current.title,
          initialTags: current.tags,
          suggestions: suggestions,
          onSave: (updatedTags) {
            if (!mounted) return;
            setState(() {
              final liveIdx = _captures.indexWhere((c) => c.id == item.id);
              if (liveIdx != -1) {
                _captures[liveIdx] = _captures[liveIdx].copyWith(
                  tags: updatedTags,
                );
              }
              if (_activeCapture?.id == item.id) {
                _activeCapture = _activeCapture!.copyWith(tags: updatedTags);
              }
            });
            pendingSave = DatabaseService.updateCaptureMetadata(
              id: item.id,
              tags: updatedTags,
            );
          },
        ),
      );
      if (pendingSave != null) {
        await pendingSave;
      }
    } finally {
      _isEditingTags = false;
    }
  }

  Future<void> _handleBatchUpdateMetadata(
    List<String> ids, {
    bool? isFavorite,
    List<String> addTags = const [],
    List<String> removeTags = const [],
  }) async {
    if (ids.isEmpty) return;
    await DatabaseService.batchUpdateCaptureMetadata(
      ids: ids,
      isFavorite: isFavorite,
      addTags: addTags,
      removeTags: removeTags,
    );
    if (!mounted) return;

    final idSet = ids.toSet();
    final normalizedAdd = CaptureTags.normalizeAll(addTags);
    final normalizedRemove = CaptureTags.normalizeAll(removeTags).toSet();
    final hasTagChanges =
        normalizedAdd.isNotEmpty || normalizedRemove.isNotEmpty;

    CaptureItem applyMetadata(CaptureItem item) {
      var nextTags = item.tags;
      if (hasTagChanges) {
        nextTags = [
          for (final tag in item.tags)
            if (!normalizedRemove.contains(tag)) tag,
        ];
        for (final tagToAdd in normalizedAdd) {
          if (!nextTags.contains(tagToAdd)) {
            nextTags.add(tagToAdd);
          }
        }
      }
      return item.copyWith(
        isFavorite: isFavorite ?? item.isFavorite,
        tags: nextTags,
      );
    }

    setState(() {
      for (var i = 0; i < _captures.length; i++) {
        if (idSet.contains(_captures[i].id)) {
          _captures[i] = applyMetadata(_captures[i]);
        }
      }
      if (_activeCapture != null && idSet.contains(_activeCapture!.id)) {
        _activeCapture = applyMetadata(_activeCapture!);
      }
    });
  }

  Future<void> _handleBatchDeleteCaptures(List<CaptureItem> items) async {
    if (_isBatchDeleting || items.isEmpty) return;
    _isBatchDeleting = true;
    try {
      var deletedCount = 0;
      for (final item in items) {
        if (!mounted) return;
        // Gene - Dec, 26, 2026: dismiss quick-access overlay card for each batch-deleted item
        unawaited(_quickAccessOverlayService.dismissCard(item.id));
        await _deleteCaptureItem(item);
        deletedCount++;
      }
      if (!mounted) return;
      if (deletedCount > 0) {
        _showToast('Deleted $deletedCount capture(s).');
      }
    } finally {
      _isBatchDeleting = false;
    }
  }

  Future<void> _handleBatchExport(
    List<CaptureItem> items,
    BatchExportMode mode,
  ) async {
    final dialogCtx = _dialogContext;
    if (dialogCtx == null || !dialogCtx.mounted || items.isEmpty) return;
    _syncCurrentCaptureAnnotations();
    final active = _activeCapture;
    final resolvedItems = active == null
        ? items
        : [for (final item in items) item.id == active.id ? active : item];

    await showDialog<void>(
      context: dialogCtx,
      builder: (_) => BatchExportDialog(
        items: resolvedItems,
        editorCanvasSize: _canvasSize,
        initialMode: mode,
        onRevealPath: (path) => StorageService.revealFileInFolder(path),
      ),
    );
  }

  void _handleToggleAutoIndexNewCaptures(bool enabled) {
    setState(() {
      _autoIndexNewCaptures = enabled;
    });
    _ocrIndexer.autoIndexEnabled = enabled;
    unawaited(OcrIndexerService.saveAutoIndexEnabled(enabled));
  }

  Future<void> _openLibraryLocation() async {
    final opened = await StorageService.openLibraryFolder();
    if (!opened) {
      _showToast('Could not open screenshots folder');
    }
  }

  Future<void> _revealCaptureInFolder(CaptureItem item) async {
    final revealed = await StorageService.revealFileInFolder(item.filePath);
    if (!revealed) {
      _showToast('Could not reveal file in folder');
    }
  }

  @override
  Widget build(BuildContext context) {
    // This State's own `context` sits above the SnipThemeScope built below,
    // so `_theme` (SnipTheme.forMode, not .of(context)) is the only option
    // here too — see `_theme`'s doc comment for why.
    final theme = _theme;

    // The MaterialApp below is the app's ONLY one, and SnipThemeScope must
    // stay above it: `showDialog` defaults to `useRootNavigator: true`, so
    // every dialog route is pushed onto this app's navigator. Put another
    // MaterialApp above this widget (as `main.dart` once did) and that root
    // navigator moves above the scope — SnipThemeScope is an InheritedWidget,
    // not an InheritedTheme, so `InheritedTheme.capture` will not carry it
    // across the route either, and every dialog that calls
    // `SnipTheme.of(context)` throws on open. See `main.dart`'s doc comment
    // and `test/dialog_route_theme_test.dart`.
    return SnipThemeScope(
      theme: theme,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _scaffoldMessengerKey,
        title: 'SnipSnap - Screen Capture & Markup',
        debugShowCheckedModeBanner: false,
        theme: snipThemeData(theme),
        // UpdateGate sits inside the `home` route — under this MaterialApp's
        // Navigator, which its `showDialog` needs — and MainScreen is handed
        // to `runApp` directly, so this mount is never pushReplaced away.
        home: UpdateGate(
          controller: _updateController,
          child: Scaffold(
            backgroundColor: theme.canvas,
            body: CallbackShortcuts(
              bindings: _buildShortcutBindings(),
              child: Focus(
                autofocus: true,
                child: Column(
                  children: [
                    // Top Header Bar
                    // Gene - Oct, 30, 2026: Switched off onSnipScrolling in HeaderBar for beta testing.
                    // Old implementation:
                    // HeaderBar(
                    //   onSnipInteractive: _handleInteractiveCapture,
                    //   onSnipScrolling: _handleScrollingCapture,
                    //   onSnipFullScreen: _handleFullScreenCapture,
                    //   onSnipTimer: _handleTimerCapture,
                    //   onImportImage: _handleImportImage,
                    // Gene - Nov, 20, 2026: Isolate _recordingController updates to HeaderBar via ListenableBuilder so timer ticks never trigger root MainScreen rebuilds.
                    ListenableBuilder(
                      listenable: _recordingController,
                      builder: (context, _) => HeaderBar(
                        onSnipInteractive: _handleInteractiveCapture,
                        // Gene - Dec, 26, 2026: wire repeat last region and quick-access overlay controls into HeaderBar
                        onRepeatLastRegion: _handleRepeatLastRegion,
                        lastRegionDimensionsLabel:
                            _lastRegionService.current?.dimensionsLabel,
                        quickAccessOverlayEnabled:
                            _quickAccessOverlayService.enabled,
                        onToggleQuickAccessOverlay:
                            _handleToggleQuickAccessOverlay,
                        quickAccessAutoDismissSeconds:
                            _quickAccessOverlayService.autoDismissSeconds,
                        onCycleQuickAccessAutoDismiss:
                            _handleCycleQuickAccessAutoDismiss,
                        // Gene - Nov, 20, 2026: Re-enabled onSnipScrolling dropdown action in HeaderBar.
                        // Old: onSnipScrolling: null,
                        onSnipScrolling: _handleScrollingCapture,
                        onSnipFullScreen: _handleFullScreenCapture,
                        onSnipTimer: _handleTimerCapture,
                        onRecordArea: _handleRecordArea,
                        onRecordFullScreen: _handleRecordFullScreen,
                        onImportImage: _handleImportImage,
                        // Gene - Nov, 27, 2026: Wire Paste onto Canvas, Insert Image onto Canvas, and Paste as New Capture into HeaderBar.
                        // Old: onPasteFromClipboard: _handlePasteFromClipboard,
                        onPasteFromClipboard: _handlePasteAsNewCapture,
                        onPasteOntoCanvas: _canInsertImageOnActiveCanvas
                            ? _handlePasteImageOntoCanvas
                            : null,
                        onInsertImageOnCanvas: _canInsertImageOnActiveCanvas
                            ? _handleInsertImageFromFile
                            : null,
                        isRecording: _recordingController.isRecording,
                        isRecordingPaused: _recordingController.isPaused,
                        recordingElapsedText:
                            _recordingController.formattedElapsed,
                        onTogglePauseRecording:
                            _recordingController.togglePause,
                        onStopRecording: _recordingController.stopRecording,
                        recordMicrophone: _recordingController.recordMicrophone,
                        onToggleRecordMicrophone: (val) =>
                            _recordingController.setRecordMicrophone(val),
                        // Gene - Nov, 13, 2026: Wired System Audio toggle, live mic mute, and restart recording into HeaderBar.
                        recordSystemAudio:
                            _recordingController.recordSystemAudio,
                        onToggleRecordSystemAudio: (val) =>
                            _recordingController.setRecordSystemAudio(val),
                        isMicrophoneMuted:
                            _recordingController.isMicrophoneMuted,
                        onToggleMicrophoneMute:
                            _recordingController.toggleMicrophoneMute,
                        onRestartRecording: () =>
                            unawaited(_recordingController.restartRecording()),
                        // Gene - Dec, 26, 2026: wire opt-in shortcut keystrokes toggle into HeaderBar
                        recordKeystrokes: _recordingController.recordKeystrokes,
                        onToggleRecordKeystrokes: (val) => unawaited(
                          _recordingController.setRecordKeystrokes(val),
                        ),
                        // Gene - Dec, 26, 2026: wire Webcam PiP toggle and camera picker into HeaderBar
                        recordWebcam: _recordingController.recordWebcam,
                        onToggleRecordWebcam: (val) =>
                            unawaited(_handleToggleRecordWebcam(val)),
                        availableCameras: _recordingController.availableCameras,
                        selectedCameraId: _recordingController.selectedCameraId,
                        onSelectCamera: (camId) => unawaited(
                          _recordingController.setSelectedCamera(camId),
                        ),
                        autoCopyAfterCapture: _autoCopyAfterCapture,
                        onToggleAutoCopy: (_) => _toggleAutoCopyAfterCapture(),
                        onUndo: _undo,
                        onRedo: _redo,
                        onClear: _clearAnnotations,
                        onCopyToClipboard: _handleCopyToClipboard,
                        onSaveAs: _handleSaveAs,
                        onFlattenCanvas: _annotations.isNotEmpty
                            ? _handleFlattenCanvas
                            : null,
                        onPinToScreen: _handlePinToScreen,
                        onToggleSidebar: () =>
                            setState(() => _isSidebarOpen = !_isSidebarOpen),
                        onToggleProperties: () => setState(
                          () => _isPropertiesOpen = !_isPropertiesOpen,
                        ),
                        isPropertiesOpen: _isPropertiesOpen,
                        // Gene - Dec, 26, 2026: wire backdrop toggle and copy raw action into HeaderBar
                        isBackdropActive: _hasActiveFraming,
                        onToggleBackdrop:
                            (_activeCapture != null && !_activeCapture!.isVideo)
                            ? _toggleBackdropFromHeader
                            : null,
                        onCopyRawToClipboard: _hasActiveFraming
                            ? _handleCopyRawToClipboard
                            : null,
                        // Gene - Dec, 26, 2026: wire Smart Auto-Redact callback into HeaderBar
                        onAutoRedact:
                            (_activeCapture != null && !_activeCapture!.isVideo)
                            ? _handleAutoRedact
                            : null,
                        onOpenShortcutSettings: _openShortcutSettingsDialog,
                        onToggleThemeMode: _toggleThemeMode,
                        onOpenAboutDialog: _openAboutDialog,
                        onOpenUserManual: _openUserManualDialog,
                        canUndo: _undoStack.isNotEmpty,
                        canRedo: _redoStack.isNotEmpty,
                        canClear: _annotations.isNotEmpty,
                        hasCapture: _activeCapture != null,
                        isSidebarOpen: _isSidebarOpen,
                        shortcuts: _shortcuts,
                        zoomScale: _zoomScale,
                        onZoomScaleChanged: (val) =>
                            setState(() => _zoomScale = val),
                        // Gene - Nov, 20, 2026: Propagate dynamic upper zoom limit to header controls.
                        maxZoom: _maxZoomScale,
                        // updateController: _updateController,
                        // Gene - Oct, 14, 2026: Hide the GitHub update button
                        // in Microsoft Store builds (Store handles updates).
                        updateController: AppInfo.isStoreBuild
                            ? null
                            : _updateController,
                      ),
                    ),

                    // Main Work Area (Canvas + Right Properties Sidebar)
                    Expanded(
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Gene - Dec, 26, 2026: wrap main work row in LayoutBuilder to gate VideoStudioPanel on >= 720px viewports
                          LayoutBuilder(
                            builder: (context, workConstraints) {
                              final showVideoStudioPanel =
                                  _activeCapture != null &&
                                  _activeCapture!.isVideo &&
                                  _isVideoStudioPanelOpen &&
                                  workConstraints.maxWidth >= 720;

                              return Row(
                                children: [
                                  // Slim Left Sidebar Tools (shown for image captures and empty state)
                                  if (_activeCapture == null ||
                                      !_activeCapture!.isVideo)
                                    ToolSidebar(
                                      activeTool: _activeTool,
                                      onToolSelected: _setActiveTool,
                                      shapeKind:
                                          _currentToolProperties.shapeKind,
                                      onShapeKindSelected: (kind) =>
                                          _updateActiveToolProperty(
                                            shapeKind: kind,
                                          ),
                                      isSidebarOpen: _isSidebarOpen,
                                      // Gene - Nov, 27, 2026: Wire Insert Image action into ToolSidebar.
                                      onInsertImage: _handleInsertImageFromFile,
                                      // Gene - Oct, 27, 2026: Removed onToggleSidebar from ToolSidebar so the tool rail
                                      // doesn't show a redundant screen icon button; the gallery is toggled from its own header bar.
                                      // onToggleSidebar: () => setState(
                                      //   () => _isSidebarOpen = !_isSidebarOpen,
                                      // ),
                                    ),

                                  // Gene - Nov, 13, 2026: Wire in-place cut, save-trimmed-copy, undo/restore, and GIF export callbacks to VideoCapturePlayerView.
                                  /*
                                  // Editor Canvas or Video Capture Player View
                                  Expanded(
                                    child: (_activeCapture != null &&
                                            _activeCapture!.isVideo)
                                        ? VideoCapturePlayerView(
                                            key: ValueKey(_activeCapture!.id),
                                            capture: _activeCapture!,
                                            captureService: _captureService,
                                            onGrabFrameAsScreenshot:
                                                _handleGrabVideoFrame,
                                            onTrimVideo: _handleTrimVideo,
                                            onCopyVideo: _handleCopyToClipboard,
                                            onSaveVideoAs: _handleSaveVideoAs,
                                            onRevealInFolder: () async {
                                              final revealed =
                                                  await StorageService.revealFileInFolder(
                                                    _activeCapture!.filePath,
                                                  );
                                              if (!revealed) {
                                                _showToast(
                                                  'Could not reveal file in folder',
                                                );
                                              }
                                            },
                                          )
                                        : _buildEditorCanvas(),
                                  ),
                                  */
                                  // Editor Canvas or Video Capture Player View
                                  // Gene - Dec, 26, 2026: pass Video Studio config, framing, backdrop image, progress, and drawer toggle into VideoCapturePlayerView
                                  Expanded(
                                    child:
                                        (_activeCapture != null &&
                                            _activeCapture!.isVideo)
                                        ? VideoCapturePlayerView(
                                            key: ValueKey(_activeCapture!.id),
                                            capture: _activeCapture!,
                                            captureService: _captureService,
                                            onGrabFrameAsScreenshot:
                                                _handleGrabVideoFrame,
                                            onTrimVideo: _handleTrimVideo,
                                            onCutVideo: _handleCutVideo,
                                            onSaveTrimmedCopy:
                                                _handleSaveTrimmedCopy,
                                            canRestoreOriginal:
                                                (_videoEditUndoStacks[_activeCapture!
                                                        .id]
                                                    ?.isNotEmpty ??
                                                false),
                                            onRestoreOriginal:
                                                _handleUndoOrRestoreVideo,
                                            onExportGif: _handleExportVideoGif,
                                            onCopyVideo: _handleCopyToClipboard,
                                            onSaveVideoAs: _handleSaveVideoAs,
                                            onRevealInFolder: () async {
                                              final revealed =
                                                  await StorageService.revealFileInFolder(
                                                    _activeCapture!.filePath,
                                                  );
                                              if (!revealed) {
                                                _showToast(
                                                  'Could not reveal file in folder',
                                                );
                                              }
                                            },
                                            framing: _activeFraming,
                                            backdropImage: _videoBackdropImage,
                                            autoEdgeColor:
                                                _activeSampledEdgeColor,
                                            studioConfig:
                                                _activeVideoStudioConfig,
                                            onStudioConfigChanged:
                                                _handleVideoStudioConfigChanged,
                                            selectedZoomSegmentId:
                                                _selectedZoomSegmentId,
                                            onSelectZoomSegment: (id) =>
                                                setState(
                                                  () => _selectedZoomSegmentId =
                                                      id,
                                                ),
                                            onSaveStudioCopy:
                                                _handleSaveVideoStudioCopy,
                                            onExportStudioGif:
                                                _handleExportVideoStudioGif,
                                            exportProgress:
                                                _videoExportProgress,
                                            onCancelExport:
                                                _handleCancelVideoExport,
                                            isStudioPanelOpen:
                                                _isVideoStudioPanelOpen,
                                            onToggleStudioPanel: () => setState(
                                              () => _isVideoStudioPanelOpen =
                                                  !_isVideoStudioPanelOpen,
                                            ),
                                            // Gene - Dec, 26, 2026: pass companion webcam path to player view
                                            webcamFilePath:
                                                _activeVideoWebcamPath,
                                            onPositionChanged: (ms) {
                                              if (_activeVideoPositionMs ==
                                                  ms) {
                                                return;
                                              }
                                              if (_isVideoStudioPanelOpen) {
                                                setState(
                                                  () => _activeVideoPositionMs =
                                                      ms,
                                                );
                                              } else {
                                                _activeVideoPositionMs = ms;
                                              }
                                            },
                                          )
                                        : _buildEditorCanvas(),
                                  ),

                                  // Gene - Dec, 26, 2026: mount VideoStudioPanel in the 250px right slot for video captures
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 250),
                                    curve: Curves.easeInOut,
                                    width: showVideoStudioPanel ? 250 : 0,
                                    height: double.infinity,
                                    child: ClipRect(
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        child: SizedBox(
                                          width: 250,
                                          height: double.infinity,
                                          child: showVideoStudioPanel
                                              ? VideoStudioPanel(
                                                  width: 250,
                                                  framing: _activeFraming,
                                                  onFramingChanged:
                                                      _updateActiveFraming,
                                                  customPresets:
                                                      _customFramingPresets,
                                                  onSavePreset:
                                                      _handleSaveCustomFramingPreset,
                                                  onDeletePreset:
                                                      _handleDeleteCustomFramingPreset,
                                                  backdropImageMissing:
                                                      _backdropImageMissing,
                                                  // Gene - Dec, 26, 2026: expose Cam controls when a companion webcam track exists
                                                  hasWebcamTrack:
                                                      _activeVideoWebcamPath !=
                                                      null,
                                                  studioConfig:
                                                      _activeVideoStudioConfig,
                                                  onStudioConfigChanged:
                                                      _handleVideoStudioConfigChanged,
                                                  durationMs: _activeCapture!
                                                      .durationMs,
                                                  positionMs:
                                                      _activeVideoPositionMs,
                                                  selectedZoomSegmentId:
                                                      _selectedZoomSegmentId,
                                                  onSelectZoomSegment: (id) =>
                                                      setState(
                                                        () =>
                                                            _selectedZoomSegmentId =
                                                                id,
                                                      ),
                                                  onClose: () => setState(
                                                    () =>
                                                        _isVideoStudioPanelOpen =
                                                            false,
                                                  ),
                                                )
                                              : const SizedBox.shrink(),
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Right Properties Sidebar Panel (Full Height & Collapsible Side Drawer)
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 250),
                                    curve: Curves.easeInOut,
                                    width:
                                        (_activeCapture != null &&
                                            !_activeCapture!.isVideo &&
                                            _isPropertiesOpen)
                                        ? 250
                                        : 0,
                                    height: double.infinity,
                                    child: ClipRect(
                                      child: SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        child: SizedBox(
                                          width: 250,
                                          height: double.infinity,
                                          // Gene - Dec, 26, 2026: wrap StylePicker, BackdropPanel, and LayersPanel inside InspectorPanel
                                          child: InspectorPanel(
                                            activeTab: _inspectorTab,
                                            onTabChanged: (tab) => setState(
                                              () => _inspectorTab = tab,
                                            ),
                                            isBackdropEnabled:
                                                _hasActiveFraming,
                                            layerCount: _annotations.length,
                                            onCloseDrawer: () => setState(
                                              () => _isPropertiesOpen = false,
                                            ),
                                            styleChild: StylePicker(
                                              selectedColor:
                                                  _currentToolProperties
                                                      .activeColor,
                                              onColorChanged: (color) =>
                                                  _updateActiveToolProperty(
                                                    activeColor: color,
                                                  ),
                                              savedColors: _savedColors,
                                              onSaveColor: _handleSaveColor,
                                              onRemoveSavedColor:
                                                  _handleRemoveSavedColor,
                                              textBackgroundColor:
                                                  _currentToolProperties
                                                      .textBackgroundColor,
                                              onTextBackgroundColorChanged:
                                                  (c) =>
                                                      _updateActiveToolProperty(
                                                        textBackgroundColor: c,
                                                      ),
                                              fillColor: _currentToolProperties
                                                  .fillColor,
                                              onFillColorChanged: (c) =>
                                                  _updateActiveToolProperty(
                                                    fillColor: c,
                                                  ),
                                              shapeKind: _currentToolProperties
                                                  .shapeKind,
                                              onShapeKindChanged: (k) =>
                                                  _updateActiveToolProperty(
                                                    shapeKind: k,
                                                  ),
                                              blurStrength:
                                                  _currentToolProperties
                                                      .blurStrength,
                                              onBlurStrengthChanged: (v) =>
                                                  _updateActiveToolProperty(
                                                    blurStrength: v,
                                                  ),
                                              hasShadow: _currentToolProperties
                                                  .hasShadow,
                                              onShadowChanged: (v) =>
                                                  _updateActiveToolProperty(
                                                    hasShadow: v,
                                                  ),
                                              strokeWidth:
                                                  _currentToolProperties
                                                      .strokeWidth,
                                              onStrokeWidthChanged: (val) =>
                                                  _updateActiveToolProperty(
                                                    strokeWidth: val,
                                                  ),
                                              opacity: _currentToolProperties
                                                  .opacity,
                                              onOpacityChanged: (val) =>
                                                  _updateActiveToolProperty(
                                                    opacity: val,
                                                  ),
                                              fontSize: _currentToolProperties
                                                  .fontSize,
                                              onFontSizeChanged: (val) =>
                                                  _updateActiveToolProperty(
                                                    fontSize: val,
                                                  ),
                                              isFilled: _currentToolProperties
                                                  .isFilled,
                                              onFillChanged: (val) =>
                                                  _updateActiveToolProperty(
                                                    isFilled: val,
                                                  ),
                                              borderRadius:
                                                  _currentToolProperties
                                                      .borderRadius,
                                              onBorderRadiusChanged: (r) =>
                                                  _updateActiveToolProperty(
                                                    borderRadius: r,
                                                  ),
                                              lineStyle: _currentToolProperties
                                                  .lineStyle,
                                              onLineStyleChanged: (s) =>
                                                  _updateActiveToolProperty(
                                                    lineStyle: s,
                                                  ),
                                              blurType: _currentToolProperties
                                                  .blurType,
                                              onBlurTypeChanged: (b) =>
                                                  _updateActiveToolProperty(
                                                    blurType: b,
                                                  ),
                                              isDoubleArrow:
                                                  _currentToolProperties
                                                      .isDoubleArrow,
                                              onDoubleArrowChanged: (d) =>
                                                  _updateActiveToolProperty(
                                                    isDoubleArrow: d,
                                                  ),
                                              fillTolerance:
                                                  _currentToolProperties
                                                      .fillTolerance,
                                              onFillToleranceChanged: (t) =>
                                                  _updateActiveToolProperty(
                                                    fillTolerance: t,
                                                  ),
                                              isGlobalFill:
                                                  _currentToolProperties
                                                      .isGlobalFill,
                                              onGlobalFillChanged: (g) =>
                                                  _updateActiveToolProperty(
                                                    isGlobalFill: g,
                                                  ),
                                              magnification:
                                                  _currentToolProperties
                                                      .magnification,
                                              onMagnificationChanged: (v) =>
                                                  _updateActiveToolProperty(
                                                    magnification: v,
                                                  ),
                                              dimOpacity: _currentToolProperties
                                                  .dimOpacity,
                                              onDimOpacityChanged: (v) =>
                                                  _updateActiveToolProperty(
                                                    dimOpacity: v,
                                                  ),
                                              onResetMagnifierTarget:
                                                  _handleResetMagnifierTarget,
                                              onAutoRedact:
                                                  (_activeCapture != null &&
                                                      !_activeCapture!.isVideo)
                                                  ? _handleAutoRedact
                                                  : null,
                                              selectedCount:
                                                  _effectiveSelectedIds.length,
                                              onAlignSelected:
                                                  _handleAlignSelected,
                                              onDistributeSelected:
                                                  _handleDistributeSelected,
                                              activeTool: _activeTool,
                                              stepCounter: _stepCounter,
                                              onResetStepCounter: () =>
                                                  setState(
                                                    () => _stepCounter = 1,
                                                  ),
                                              onRenumberSteps:
                                                  _renumberStepMarkers,
                                              onActivateEyedropper: () =>
                                                  _setActiveTool(
                                                    CanvasTool.colorPicker,
                                                  ),
                                              onFlattenCanvas:
                                                  _annotations.isNotEmpty
                                                  ? _handleFlattenCanvas
                                                  : null,
                                              // Gene - Dec, 26, 2026: InspectorPanel renders the drawer-close button at the top of the panel
                                              // onCloseDrawer: () => setState(
                                              //   () => _isPropertiesOpen = false,
                                              // ),
                                              selectedAnnotation:
                                                  _selectedAnnotation,
                                              // Old: onDuplicateSelected: _duplicateSelectedAnnotation,
                                              // Old: onDeleteSelected: _deleteSelectedAnnotation,
                                              onDuplicateSelected:
                                                  _handleDuplicateSelectedAnnotations,
                                              onDeleteSelected:
                                                  _handleDeleteSelectedAnnotations,
                                              onBringToFront: () =>
                                                  _reorderSelectedAnnotation(
                                                    toFront: true,
                                                  ),
                                              onSendToBack: () =>
                                                  _reorderSelectedAnnotation(
                                                    toFront: false,
                                                  ),
                                              onDeselect: () {
                                                setState(() {
                                                  _selectedAnnotationId = null;
                                                  _selectedAnnotationIds =
                                                      <String>{};
                                                });
                                              },
                                            ),
                                            backdropChild: BackdropPanel(
                                              framing: _activeFraming,
                                              onFramingChanged:
                                                  _updateActiveFraming,
                                              autoEdgeColor:
                                                  _activeSampledEdgeColor,
                                              customPresets:
                                                  _customFramingPresets,
                                              onSavePreset:
                                                  _handleSaveCustomFramingPreset,
                                              onDeletePreset:
                                                  _handleDeleteCustomFramingPreset,
                                              applyDefaultToNewCaptures:
                                                  _applyDefaultFramingToNewCaptures,
                                              onToggleDefaultForNewCaptures:
                                                  _handleToggleDefaultFramingForNewCaptures,
                                              backdropImageMissing:
                                                  _backdropImageMissing,
                                            ),
                                            layersChild: LayersPanel(
                                              annotations: _annotations,
                                              selectedIds:
                                                  _effectiveSelectedIds,
                                              onSelectLayer: _handleSelectLayer,
                                              onReorderLayers:
                                                  _handleReorderLayers,
                                              onToggleVisibility:
                                                  _handleToggleLayerVisibility,
                                              onToggleLock:
                                                  _handleToggleLayerLock,
                                              onDeleteLayer: _handleDeleteLayer,
                                              onDuplicateSelected:
                                                  _handleDuplicateSelectedAnnotations,
                                              onDeleteSelected:
                                                  _handleDeleteSelectedAnnotations,
                                              onAlignSelected:
                                                  _handleAlignSelected,
                                              onDistributeSelected:
                                                  _handleDistributeSelected,
                                              onClearAll:
                                                  _annotations.isNotEmpty
                                                  ? _clearAnnotations
                                                  : null,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),

                          // Floating Properties Drawer Open Pill Button (when drawer is collapsed)
                          if (_activeCapture != null &&
                              !_activeCapture!.isVideo &&
                              !_isPropertiesOpen)
                            Positioned(
                              top: 12,
                              right: 12,
                              child: Tooltip(
                                message: 'Show Tool Properties Drawer',
                                child: Material(
                                  color: theme.surface,
                                  elevation: 6,
                                  borderRadius: BorderRadius.circular(20),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(20),
                                    onTap: () => setState(
                                      () => _isPropertiesOpen = true,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(20),
                                        // CTA emphasis, not the exclusive active
                                        // control -- theme.emphasis, not activeFill.
                                        border: Border.all(
                                          color: theme.emphasis,
                                          width: 1.2,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.tune_rounded,
                                            size: 16,
                                            color: theme.emphasis,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Properties',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              color: theme.emphasis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                          // Extracted-text panel. Bottom-left keeps it clear of the
                          // properties drawer and its collapsed pill on the right.
                          if (_ocrResult != null)
                            Positioned(
                              left: 84,
                              bottom: 16,
                              child: OcrResultPanel(
                                result: _ocrResult!,
                                isLoading: _isOcrRunning,
                                unavailableReason: _ocrUnavailableReason,
                                onClose: () => setState(() {
                                  _ocrRequestToken++;
                                  _ocrResult = null;
                                  _isOcrRunning = false;
                                  _ocrUnavailableReason = null;
                                }),
                                onInsertAsText: _insertExtractedText,
                                // Gene - Dec, 7, 2026: show toast confirmation when Copy is clicked in the OCR panel
                                onCopied: () => _showToast(
                                  'Copied extracted text to clipboard',
                                ),
                              ),
                            ),

                          // Capturing Overlay Spinner
                          //
                          // SnipTheme.scrim, not a per-mode token: this dims
                          // whatever was on screen the instant before a real
                          // OS-level capture, in both chrome modes, the same way a
                          // modal barrier would. A per-mode token would flip
                          // polarity in dark mode (a light wash instead of a dim)
                          // and risk the white spinner/caption vanishing against it
                          // — see SnipTheme.scrim's own doc comment.
                          // Gene - Oct, 27, 2026: Show CanvasBusyOverlay only when not showing scrolling capture HUD.
                          // Old implementation:
                          // if (_isCapturing)
                          //   const Positioned.fill(
                          //     child: CanvasBusyOverlay(
                          //       message: 'Waiting for screen capture...',
                          //     ),
                          //   ),
                          // Gene - Oct, 30, 2026: Switched off ScrollingCaptureHud mounting for beta testing.
                          // Old implementation:
                          // if (_isCapturing && _scrollingController == null)
                          //   const Positioned.fill(
                          //     child: CanvasBusyOverlay(
                          //       message: 'Waiting for screen capture...',
                          //     ),
                          //   ),
                          //
                          // // Gene - Oct, 27, 2026: Mount ScrollingCaptureHud when a scrolling capture session is active.
                          // if (_scrollingController != null)
                          //   Positioned(
                          //     bottom: 24,
                          //     left: 0,
                          //     right: 0,
                          //     child: Center(
                          //       child: ScrollingCaptureHud(
                          //         controller: _scrollingController!,
                          //         onDone: _finishScrollingCapture,
                          //         onCancel: _cancelScrollingCapture,
                          //       ),
                          //     ),
                          //   ),
                          // Gene - Nov, 20, 2026: Mount fallback ScrollingCaptureHud on non-native platforms and hide busy overlay while native HUD runs.
                          // Old implementation:
                          // if (_isCapturing)
                          //   const Positioned.fill(
                          //     child: CanvasBusyOverlay(
                          //       message: 'Waiting for screen capture...',
                          //     ),
                          //   ),
                          if (_isCapturing && _scrollingController == null)
                            const Positioned.fill(
                              child: CanvasBusyOverlay(
                                message: 'Waiting for screen capture...',
                              ),
                            ),

                          if (_scrollingController != null &&
                              !ScrollingCaptureController
                                  .supportsNativeRustEngine)
                            Positioned(
                              bottom: 24,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: ScrollingCaptureHud(
                                  controller: _scrollingController!,
                                  onDone: _finishScrollingCapture,
                                  onCancel: _cancelScrollingCapture,
                                ),
                              ),
                            ),

                          // Long image operations: crop, flatten, export,
                          // copy. Same scrim as the capture overlay above and
                          // for the same reason — see [_runBusy], which is the
                          // only thing that sets this.
                          if (_busyMessage != null && !_isCapturing)
                            Positioned.fill(
                              child: CanvasBusyOverlay(message: _busyMessage!),
                            ),
                        ],
                      ),
                    ),

                    // Bottom Gallery History Bar
                    // Gene - Oct, 27, 2026: Kept GallerySidebar always rendered at the bottom so its header bar
                    // remains visible when collapsed. _isSidebarOpen controls isOpen.
                    // Old implementation:
                    // if (_isSidebarOpen)
                    //   GallerySidebar(
                    //     items: _captures,
                    //     activeItem: _activeCapture,
                    //     imageRevision: _imageRevision,
                    //     zoomScale: _zoomScale,
                    //     onZoomScaleChanged: (val) =>
                    //         setState(() => _zoomScale = val),
                    //     onSelectItem: (item) {
                    GallerySidebar(
                      items: _captures,
                      activeItem: _activeCapture,
                      imageRevision: _imageRevision,
                      zoomScale: _zoomScale,
                      onZoomScaleChanged: (val) =>
                          setState(() => _zoomScale = val),
                      // Gene - Nov, 20, 2026: Propagate dynamic upper zoom limit to sidebar slider.
                      maxZoom: _maxZoomScale,
                      isOpen: _isSidebarOpen,
                      // Gene - Nov, 20, 2026: Wire paginated DB loading when GallerySidebar scrolls near the end.
                      onLoadMore: _hasMoreHistory ? _loadMoreHistory : null,
                      // Gene - Nov, 25, 2026: Wire 7-day older count and date-grouped archive dialog alongside shared selection/delete/folder handlers.
                      olderCount: _olderCapturesCount,
                      // Gene - Dec, 26, 2026: wire favorites, tag editing, and archive search callbacks into GallerySidebar
                      // Old implementation:
                      // onBrowseArchive: _openHistoryArchiveDialog,
                      onBrowseArchive: _openCaptureHistoryDialog,
                      onToggleFavorite: _handleToggleFavorite,
                      onEditTags: _handleEditTags,
                      onBrowseArchiveWithQuery: (q) =>
                          _openCaptureHistoryDialog(initialQuery: q),
                      onToggleCollapse: () =>
                          setState(() => _isSidebarOpen = !_isSidebarOpen),
                      // Old implementation: inline onSelectItem, onDeleteItem, onOpenLibraryLocation, onRevealItemInFolder callbacks.
                      onSelectItem: _selectCaptureItem,
                      // Gene - Dec, 26, 2026: keep inline onDeleteItem wrapper for coordinate_space_guard_test while dismissing quick-access card in _removeCaptureFromStateAndDisk
                      onDeleteItem: (item) async {
                        await _removeCaptureFromStateAndDisk(item);
                        await _flushPersist();
                        await StorageService.deleteCaptureItem(item.id);
                      },
                      onRenameItem: _handleRenameCaptureItem,
                      // Gene - Nov, 27, 2026: Allow inserting another image from the gallery tray onto the active image canvas.
                      onInsertItemOnCanvas: _canInsertImageOnActiveCanvas
                          ? _handleInsertCaptureItemOnCanvas
                          : null,
                      // Gene - Dec, 20, 2026: pass current toggleHistory shortcut label to tray tooltip
                      toggleHistoryShortcutLabel:
                          _shortcuts[AppShortcutAction.toggleHistory]
                              ?.toDisplayString(),
                      onOpenLibraryLocation: _openLibraryLocation,
                      onRevealItemInFolder: _revealCaptureInFolder,
                      onClose: () => setState(() => _isSidebarOpen = false),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Gene - Dec, 26, 2026: pass smart library query, metadata, batch export, and OCR indexing callbacks into CaptureHistoryDialog
  // Old implementation:
  // Future<void> _openHistoryArchiveDialog() async {
  //   // Gene - Nov, 27, 2026: Route archive dialog through _dialogContext inside MainScreen's MaterialApp and SnipThemeScope.
  //   if (_dialogContext == null) return;
  //   await showDialog<void>(
  //     // context: context,
  //     context: _dialogContext!,
  //     builder: (_) => CaptureHistoryDialog(
  //       recentCutoff: _recentHistoryCutoff,
  //       olderCount: _olderCapturesCount,
  //       activeItem: _activeCapture,
  //       imageRevision: _imageRevision,
  //       onSelectItem: _selectCaptureItem,
  //       onDeleteItem: _deleteCaptureItem,
  //       // Gene - Nov, 27, 2026: Allow inserting archived screenshots onto the active image canvas.
  //       onInsertItemOnCanvas: _canInsertImageOnActiveCanvas
  //           ? _handleInsertCaptureItemOnCanvas
  //           : null,
  //       onOpenLibraryLocation: _openLibraryLocation,
  //       onRevealItemInFolder: _revealCaptureInFolder,
  //     ),
  //   );
  // }
  Future<void> _openCaptureHistoryDialog({String initialQuery = ''}) async {
    if (_isOpeningHistoryDialog) return;
    _isOpeningHistoryDialog = true;
    try {
      final unindexed = await DatabaseService.countUnindexedImageCaptures();
      if (!mounted) return;
      if (_dialogContext == null || !_dialogContext!.mounted) return;

      await showDialog<void>(
        context: _dialogContext!,
        builder: (_) => CaptureHistoryDialog(
          recentCutoff: _recentHistoryCutoff,
          olderCount: _olderCapturesCount,
          activeItem: _activeCapture,
          imageRevision: _imageRevision,
          onSelectItem: _selectCaptureItem,
          onDeleteItem: _deleteCaptureItem,
          onInsertItemOnCanvas: _canInsertImageOnActiveCanvas
              ? _handleInsertCaptureItemOnCanvas
              : null,
          onOpenLibraryLocation: _openLibraryLocation,
          onRevealItemInFolder: _revealCaptureInFolder,
          initialQuery: initialQuery,
          onToggleFavorite: _handleToggleFavorite,
          onEditTags: _handleEditTags,
          onBatchUpdateMetadata: _handleBatchUpdateMetadata,
          onBatchDelete: _handleBatchDeleteCaptures,
          onBatchExport: _handleBatchExport,
          unindexedImageCount: unindexed,
          autoIndexNewCaptures: _autoIndexNewCaptures,
          onToggleAutoIndexNewCaptures: _handleToggleAutoIndexNewCaptures,
          onIndexOlderCaptures: (onProgress, isCancelled) async {
            if (isCancelled()) return;
            Timer? cancelPoll;
            cancelPoll = Timer.periodic(const Duration(milliseconds: 50), (_) {
              if (isCancelled()) {
                _ocrIndexer.cancelBatch();
                cancelPoll?.cancel();
              }
            });
            try {
              await _ocrIndexer.indexUnindexedCaptures(
                onProgress: (progress) {
                  if (isCancelled()) {
                    _ocrIndexer.cancelBatch();
                  }
                  onProgress(progress);
                },
                onIndexed: _handleCaptureOcrIndexed,
              );
            } finally {
              cancelPoll.cancel();
            }
          },
        ),
      );
    } finally {
      _isOpeningHistoryDialog = false;
    }
  }
}
