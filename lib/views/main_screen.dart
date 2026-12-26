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
// Gene - Dec, 26, 2026: import extracted CanvasHistoryStack and CanvasSnapshot
import '../services/canvas_history_stack.dart';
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
// Gene - Dec, 26, 2026: import extracted snipColorScheme
import '../utils/snip_color_scheme.dart';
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

// Gene - Dec, 26, 2026: re-export moved helpers so existing imports of main_screen.dart still resolve
export '../services/canvas_history_stack.dart' show CanvasSnapshot;
export '../utils/snip_color_scheme.dart' show snipColorScheme;

part 'main_screen/main_screen_capture.dart';
part 'main_screen/main_screen_video_studio.dart';
part 'main_screen/main_screen_shortcuts.dart';
part 'main_screen/main_screen_annotations.dart';
part 'main_screen/main_screen_library.dart';
part 'main_screen/main_screen_export.dart';

// Gene - Dec, 26, 2026: moved snipColorScheme to lib/utils/snip_color_scheme.dart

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

// Gene - Dec, 26, 2026: moved CanvasSnapshot to lib/services/canvas_history_stack.dart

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

  // Gene - Dec, 26, 2026: moved _setActiveTool to main_screen/main_screen_annotations.dart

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

  // Gene - Dec, 26, 2026: moved _updateActiveToolProperty to main_screen/main_screen_annotations.dart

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

  // Gene - Dec, 26, 2026: moved preference and saved colour helpers to main_screen/main_screen_export.dart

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

  // Gene - Dec, 26, 2026: moved toggles and app dialogs to main_screen/main_screen_shortcuts.dart

  // Gene - Dec, 26, 2026: moved annotation sync helpers to main_screen/main_screen_annotations.dart

  // Gene - Dec, 26, 2026: moved backdrop framing and preset handlers to main_screen/main_screen_export.dart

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

  // Gene - Dec, 26, 2026: moved history loading and orphan adoption to main_screen/main_screen_library.dart

  // Gene - Dec, 26, 2026: moved _convertActiveCaptureAnnotations to main_screen/main_screen_annotations.dart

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

  // Gene - Dec, 26, 2026: moved shortcut registration and handler dispatch to main_screen/main_screen_shortcuts.dart

  /// Cached so a rebuild does not reallocate the map and a closure per action.
  /// [build] runs on every pointer move of a live annotation drag, and
  /// `CallbackShortcuts` only needs a new map when the bindings really change.
  Map<ShortcutActivator, VoidCallback>? _shortcutBindingsCache;
  Object? _shortcutBindingsKey;

  // Gene - Dec, 26, 2026: moved _buildShortcutBindings to main_screen/main_screen_shortcuts.dart

  // Gene - Dec, 26, 2026: moved _pushUndoState and _trimUndoStack to main_screen/main_screen_annotations.dart

  static void _trimStack(List<CanvasSnapshot> stack) {
    // Gene - Dec, 26, 2026: delegate stack trimming to CanvasHistoryStack.trimStack
    // while (stack.length > _maxUndoSteps) {
    //   stack.removeAt(0);
    // }
    //
    // var bytes = 0;
    // for (final snapshot in stack) {
    //   bytes += snapshot.imageBytes?.lengthInBytes ?? 0;
    // }
    // if (bytes <= _maxUndoBytes) return;
    //
    // // Oldest first: the further back a step is, the less likely the user is to
    // // walk all the way to it, and dropping pixels there costs the least.
    // for (var i = 0; i < stack.length && bytes > _maxUndoBytes; i++) {
    //   final size = stack[i].imageBytes?.lengthInBytes ?? 0;
    //   if (size == 0) continue;
    //   stack[i] = CanvasSnapshot(annotations: stack[i].annotations);
    //   bytes -= size;
    // }
    CanvasHistoryStack.trimStack(
      stack,
      maxEntries: _maxUndoSteps,
      maxBitmapBytes: _maxUndoBytes,
    );
  }

  // Gene - Dec, 26, 2026: expose state mutation helper for part files without protected-member warnings
  void _mutate(VoidCallback fn) => setState(fn);

  // Gene - Dec, 26, 2026: moved OCR, layer, selection, and history handlers to main_screen/main_screen_annotations.dart

  // Gene - Dec, 26, 2026: moved capture, quick-access, and recording flows to main_screen/main_screen_capture.dart

  // Gene - Dec, 26, 2026: moved paste, insert, and patch expansion handlers to main_screen/main_screen_annotations.dart

  // Gene - Dec, 26, 2026: moved video frame grab and in-place edit helpers to main_screen/main_screen_video_studio.dart

  // Gene - Dec, 26, 2026: moved _initRecordingPreferences to main_screen/main_screen_capture.dart
  // Gene - Dec, 26, 2026: moved video studio, trim/cut, and export flows to main_screen/main_screen_video_studio.dart

  // Gene - Dec, 26, 2026: moved _handleRenameCaptureItem to main_screen/main_screen_library.dart
  // Gene - Dec, 26, 2026: moved full-screen, timer, and scrolling capture flows to main_screen/main_screen_capture.dart

  // Gene - Dec, 26, 2026: moved _handleImportImage to main_screen/main_screen_library.dart

  // Gene - Dec, 26, 2026: moved _addCaptureFromPath to main_screen/main_screen_capture.dart

  // Gene - Dec, 26, 2026: moved canvas sizing, projection, and conversion guard to main_screen/main_screen_annotations.dart

  // Gene - Dec, 26, 2026: moved export, clipboard, pin, and save-as handlers to main_screen/main_screen_export.dart

  // Gene - Dec, 26, 2026: moved flatten, eyedropper, and crop handlers to main_screen/main_screen_annotations.dart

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

  // Gene - Dec, 26, 2026: moved capture selection, deletion, and OCR index handlers to main_screen/main_screen_library.dart

  // Gene - Dec, 26, 2026: moved bitmap mutation hooks to main_screen/main_screen_annotations.dart

  // Gene - Dec, 26, 2026: moved favorites, tags, batch actions, and folder helpers to main_screen/main_screen_library.dart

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

  // Gene - Dec, 26, 2026: moved _openCaptureHistoryDialog to main_screen/main_screen_library.dart
}
