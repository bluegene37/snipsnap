import 'dart:io';
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/app_shortcut.dart';
// Gene - Dec, 26, 2026: import VideoInputDevice for webcam picker items in Capture Modes menu
import '../../services/capture_service.dart';
import '../../services/update/update_controller.dart';
import '../../utils/snip_theme.dart';
import 'update_check_button.dart';

/// Top application bar.
///
/// Laid out in three zones, following the convention used by Snagit, Shottr
/// and CleanShot:
///   * **Left**  — identity and *input*: capture modes and opening files.
///   * **Centre** — *editing*: undo/redo/clear and the zoom readout.
///   * **Right** — *output* (copy, save, flatten) then view and app settings.
///
/// Nothing is allowed to scroll out of reach: below [_compactBreakpoint] the
/// action buttons drop their text labels, and below [_iconOnlyBreakpoint] the
/// centre zone collapses so the export controls stay visible.
class HeaderBar extends StatelessWidget {
  // Gene - Dec, 20, 2026: allow tests to override OS checks for fallback shortcut labels
  @visibleForTesting
  static bool? debugIsMacOSOverride;

  // Gene - Dec, 26, 2026: raise compact and icon-only breakpoints so full controls fit cleanly at 1440px and compact widths
  // static const double _compactBreakpoint = 1180;
  // static const double _iconOnlyBreakpoint = 940;
  static const double _compactBreakpoint = 1340;
  static const double _iconOnlyBreakpoint = 1040;

  // Gene - Oct, 27, 2026: Added optional onSnipScrolling callback to HeaderBar.
  // Old implementation:
  // final VoidCallback onSnipInteractive;
  // final VoidCallback? onSnipFullScreen;
  // final VoidCallback? onSnipTimer;
  final VoidCallback onSnipInteractive;
  // Gene - Dec, 26, 2026: add repeat last region and quick-access overlay options
  final VoidCallback? onRepeatLastRegion;
  final String? lastRegionDimensionsLabel;
  final bool quickAccessOverlayEnabled;
  final ValueChanged<bool>? onToggleQuickAccessOverlay;
  final int quickAccessAutoDismissSeconds;
  final VoidCallback? onCycleQuickAccessAutoDismiss;
  final VoidCallback? onSnipFullScreen;
  final VoidCallback? onSnipTimer;
  final VoidCallback? onSnipScrolling;
  // Gene - Nov, 08, 2026: Added screen recording, clipboard paste, and auto-copy callbacks & state to HeaderBar.
  final VoidCallback? onRecordArea;
  final VoidCallback? onRecordFullScreen;
  final VoidCallback? onPasteFromClipboard;
  // Gene - Nov, 27, 2026: Added callbacks to paste clipboard image or insert image file onto the active canvas.
  final VoidCallback? onPasteOntoCanvas;
  final VoidCallback? onInsertImageOnCanvas;
  final bool recordMicrophone;
  final ValueChanged<bool>? onToggleRecordMicrophone;
  // Gene - Nov, 13, 2026: Added system audio toggle, live mic mute, and restart recording controls to HeaderBar.
  final bool recordSystemAudio;
  final ValueChanged<bool>? onToggleRecordSystemAudio;
  final bool isMicrophoneMuted;
  final VoidCallback? onToggleMicrophoneMute;
  final VoidCallback? onRestartRecording;
  // Gene - Dec, 26, 2026: add opt-in shortcut keystroke toggle for screen recordings
  final bool recordKeystrokes;
  final ValueChanged<bool>? onToggleRecordKeystrokes;
  // Gene - Dec, 26, 2026: add webcam PiP toggle and camera selection props
  final bool recordWebcam;
  final ValueChanged<bool>? onToggleRecordWebcam;
  final List<VideoInputDevice> availableCameras;
  final String? selectedCameraId;
  final ValueChanged<String?>? onSelectCamera;
  final bool autoCopyAfterCapture;
  final ValueChanged<bool>? onToggleAutoCopy;
  final bool isRecording;
  final bool isRecordingPaused;
  final String recordingElapsedText;
  final VoidCallback? onTogglePauseRecording;
  final VoidCallback? onStopRecording;
  final VoidCallback? onCancelRecording;
  final VoidCallback onImportImage;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onClear;
  final VoidCallback onCopyToClipboard;
  final VoidCallback onSaveAs;
  final VoidCallback? onFlattenCanvas;
  // Gene - Dec, 20, 2026: callback for floating the active capture as a pinned window
  final VoidCallback? onPinToScreen;
  final VoidCallback onToggleSidebar;
  final VoidCallback onOpenShortcutSettings;
  final VoidCallback onToggleThemeMode;
  final VoidCallback onOpenAboutDialog;
  final VoidCallback? onOpenUserManual;
  final bool canUndo;
  final bool canRedo;
  final bool canClear;
  final VoidCallback? onToggleProperties;
  final bool isPropertiesOpen;
  // Gene - Dec, 26, 2026: add backdrop toggle, unframed copy, and auto-redact callbacks
  final bool isBackdropActive;
  final VoidCallback? onToggleBackdrop;
  final VoidCallback? onCopyRawToClipboard;
  final VoidCallback? onAutoRedact;
  final bool isSidebarOpen;
  final bool hasCapture;
  final Map<AppShortcutAction, CustomShortcut>? shortcuts;
  final double zoomScale;
  final ValueChanged<double>? onZoomScaleChanged;
  // Gene - Nov, 20, 2026: Dynamic upper zoom bound for long panoramic captures.
  final double maxZoom;

  /// When set, a "Check for Updates" button appears next to the theme
  /// toggle. Null keeps the header updater-free (e.g. in isolated tests).
  final UpdateController? updateController;

  // Gene - Oct, 27, 2026: Added this.onSnipScrolling parameter.
  // Old implementation:
  // const HeaderBar({
  //   super.key,
  //   required this.onSnipInteractive,
  //   this.onSnipFullScreen,
  //   this.onSnipTimer,
  //   required this.onImportImage,
  const HeaderBar({
    super.key,
    required this.onSnipInteractive,
    // Gene - Dec, 26, 2026: accept repeat last region and quick-access overlay props
    this.onRepeatLastRegion,
    this.lastRegionDimensionsLabel,
    this.quickAccessOverlayEnabled = true,
    this.onToggleQuickAccessOverlay,
    this.quickAccessAutoDismissSeconds = 8,
    this.onCycleQuickAccessAutoDismiss,
    this.onSnipFullScreen,
    this.onSnipTimer,
    this.onSnipScrolling,
    // Gene - Nov, 08, 2026: Added screen recording, clipboard paste, and auto-copy parameters to HeaderBar constructor.
    this.onRecordArea,
    this.onRecordFullScreen,
    this.onPasteFromClipboard,
    // Gene - Nov, 27, 2026: Accept optional onPasteOntoCanvas and onInsertImageOnCanvas callbacks.
    this.onPasteOntoCanvas,
    this.onInsertImageOnCanvas,
    this.recordMicrophone = false,
    this.onToggleRecordMicrophone,
    // Gene - Nov, 13, 2026: Added optional system audio, live mic mute, and restart parameters.
    this.recordSystemAudio = true,
    this.onToggleRecordSystemAudio,
    this.isMicrophoneMuted = false,
    this.onToggleMicrophoneMute,
    this.onRestartRecording,
    this.recordKeystrokes = false,
    this.onToggleRecordKeystrokes,
    // Gene - Dec, 26, 2026: accept webcam PiP toggle and camera list props
    this.recordWebcam = false,
    this.onToggleRecordWebcam,
    this.availableCameras = const [],
    this.selectedCameraId,
    this.onSelectCamera,
    this.autoCopyAfterCapture = false,
    this.onToggleAutoCopy,
    this.isRecording = false,
    this.isRecordingPaused = false,
    this.recordingElapsedText = '00:00',
    this.onTogglePauseRecording,
    this.onStopRecording,
    this.onCancelRecording,
    required this.onImportImage,
    required this.onUndo,
    required this.onRedo,
    required this.onClear,
    required this.onCopyToClipboard,
    required this.onSaveAs,
    this.onFlattenCanvas,
    this.onPinToScreen,
    required this.onToggleSidebar,
    this.onToggleProperties,
    this.isPropertiesOpen = true,
    // Gene - Dec, 26, 2026: wire optional backdrop studio, raw copy, and auto-redact options
    this.isBackdropActive = false,
    this.onToggleBackdrop,
    this.onCopyRawToClipboard,
    this.onAutoRedact,
    required this.onOpenShortcutSettings,
    required this.onToggleThemeMode,
    required this.onOpenAboutDialog,
    this.onOpenUserManual,
    required this.canUndo,
    required this.canRedo,
    this.canClear = false,
    required this.isSidebarOpen,
    this.hasCapture = false,
    this.shortcuts,
    this.zoomScale = 1.0,
    this.onZoomScaleChanged,
    // Gene - Nov, 20, 2026: Dynamic upper zoom bound for long panoramic captures.
    this.maxZoom = 4.0,
    this.updateController,
  });

  // Gene - Dec, 20, 2026: switch fallback Cmd+ labels to Ctrl+ on non-macOS hosts
  // String _shortcut(AppShortcutAction action, String fallback) {
  //   final custom = shortcuts?[action];
  //   return custom?.toDisplayString() ?? fallback;
  // }
  String _shortcut(AppShortcutAction action, String fallback) {
    final custom = shortcuts?[action];
    if (custom != null) return custom.toDisplayString();
    final isMac = debugIsMacOSOverride ?? Platform.isMacOS;
    return isMac ? fallback : fallback.replaceAll('Cmd+', 'Ctrl+');
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);

    // Gene - Dec, 26, 2026: tighten horizontal padding and group spacing so all controls with labels fit at 1440px
    // Old implementation:
    // return Container(
    //   height: 64,
    //   width: double.infinity,
    //   padding: const EdgeInsets.symmetric(horizontal: 14),
    //   decoration: BoxDecoration(
    //     color: t.surface,
    //     border: Border(bottom: BorderSide(color: t.border)),
    //   ),
    //   child: LayoutBuilder(
    //     builder: (context, constraints) {
    //       final showLabels = constraints.maxWidth >= _compactBreakpoint;
    //       final showCentre = constraints.maxWidth >= _iconOnlyBreakpoint;
    //       final showBrandText = constraints.maxWidth >= 760;
    //
    //       return Row(
    //         children: [
    //           _buildBrand(t, showText: showBrandText),
    //           SizedBox(width: showBrandText ? 14 : 8),
    //           _buildCaptureGroup(t, showLabels),
    //           if (showCentre) ...[
    //             const Spacer(),
    //             _buildEditGroup(t),
    //             if (onZoomScaleChanged != null && hasCapture) ...[
    //               const SizedBox(width: 8),
    //               _divider(t.border),
    //               const SizedBox(width: 8),
    //               _buildZoomGroup(t),
    //             ],
    //             const Spacer(),
    //           ] else
    //             const Spacer(),
    //           _buildViewGroup(t, showLabels),
    //           const SizedBox(width: 10),
    //           _divider(t.border),
    //           const SizedBox(width: 6),
    //           _buildExportGroup(t, showLabels),
    //           if (updateController != null) ...[
    //             const SizedBox(width: 6),
    //             UpdateCheckButton(controller: updateController!),
    //           ],
    //           const SizedBox(width: 6),
    //           _HeaderButton(
    //             icon: t.isDark
    //                 ? Icons.light_mode_rounded
    //                 : Icons.dark_mode_rounded,
    //             tooltip: t.isDark
    //                 ? 'Switch to Light Mode'
    //                 : 'Switch to Dark Mode',
    //             onPressed: onToggleThemeMode,
    //           ),
    //           const SizedBox(width: 6),
    //           _buildOverflowMenu(t),
    //         ],
    //       );
    //     },
    //   ),
    // );
    return Container(
      height: 64,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showLabels = constraints.maxWidth >= _compactBreakpoint;
          final showCentre = constraints.maxWidth >= _iconOnlyBreakpoint;
          // Gene - Dec, 26, 2026: hide brand wordmark below 820px so all right-side controls fit at 800px
          // final showBrandText = constraints.maxWidth >= 760;
          final showBrandText = constraints.maxWidth >= 820;

          return Row(
            children: [
              _buildBrand(t, showText: showBrandText),
              SizedBox(width: showBrandText ? 10 : 6),
              _buildCaptureGroup(t, showLabels),

              // Centre: editing controls, kept optically centred by the two
              // flexible gaps on either side.
              if (showCentre) ...[
                const Spacer(),
                _buildEditGroup(t),
                if (onZoomScaleChanged != null && hasCapture) ...[
                  const SizedBox(width: 6),
                  _divider(t.border),
                  const SizedBox(width: 6),
                  _buildZoomGroup(t),
                ],
                const Spacer(),
              ] else
                const Spacer(),

              _buildViewGroup(t, showLabels),
              const SizedBox(width: 6),
              _divider(t.border),
              const SizedBox(width: 6),
              _buildExportGroup(t, showLabels),
              if (updateController != null) ...[
                const SizedBox(width: 4),
                UpdateCheckButton(controller: updateController!),
              ],
              const SizedBox(width: 4),
              _HeaderButton(
                icon: t.isDark
                    ? Icons.light_mode_rounded
                    : Icons.dark_mode_rounded,
                tooltip: t.isDark
                    ? 'Switch to Light Mode'
                    : 'Switch to Dark Mode',
                onPressed: onToggleThemeMode,
              ),
              const SizedBox(width: 4),
              _buildOverflowMenu(t),
            ],
          );
        },
      ),
    );
  }

  Widget _divider(Color color) => Container(height: 24, width: 1, color: color);

  // ---------------------------------------------------------------------------
  // Zones
  // ---------------------------------------------------------------------------

  Widget _buildBrand(SnipTheme t, {bool showText = true}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [
              BoxShadow(
                color: Colors.black38,
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/images/app_logo.png',
              fit: BoxFit.cover,
              errorBuilder: (ctx, err, stack) => ColoredBox(
                color: t.ink,
                child: Icon(Icons.camera_rounded, color: t.onActive, size: 18),
              ),
            ),
          ),
        ),
        // Gene - Dec, 26, 2026: tighten brand title spacing and size slightly to gain headroom
        // if (showText) ...[
        //   const SizedBox(width: 9),
        //   Text(
        //     'SnipSnap',
        //     style: TextStyle(
        //       color: t.ink,
        //       fontSize: 17,
        //       fontWeight: FontWeight.bold,
        //       letterSpacing: 0.4,
        //     ),
        //   ),
        // ],
        if (showText) ...[
          const SizedBox(width: 7),
          Text(
            'SnipSnap',
            style: TextStyle(
              color: t.ink,
              fontSize: 16,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCaptureGroup(SnipTheme t, bool showLabels) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 36,
          decoration: BoxDecoration(
            color: t.surfaceRaised,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: t.emphasis, width: 1.2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onSnipInteractive,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(7),
                    bottomLeft: Radius.circular(7),
                  ),
                  child: Tooltip(
                    // Gene - Nov, 03, 2026: Updated default fallback shortcut for interactiveSnip to Ctrl+Shift+X.
                    // Old implementation:
                    // message:
                    //     'Capture Area (${_shortcut(AppShortcutAction.interactiveSnip, 'Cmd+Shift+1')})',
                    message:
                        'Capture Area (${_shortcut(AppShortcutAction.interactiveSnip, 'Ctrl+Shift+X')})',
                    // Gene - Dec, 26, 2026: tighten Snip pill horizontal padding
                    // child: Padding(
                    //   padding: const EdgeInsets.symmetric(horizontal: 10),
                    //   child: Row(
                    //     mainAxisSize: MainAxisSize.min,
                    //     children: [
                    //       Icon(
                    //         Icons.crop_free_rounded,
                    //         color: t.emphasis,
                    //         size: 16,
                    //       ),
                    //       const SizedBox(width: 6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.crop_free_rounded,
                            color: t.emphasis,
                            size: 16,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Snip',
                            style: TextStyle(
                              color: t.emphasis,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Container(height: 24, width: t.hairline, color: t.border),
              // Gene - Oct, 27, 2026: Removed Panoramic button from top left bar as requested; panoramic capture is initiated directly from the interactive selection overlay.
              // Old implementation:
              // if (onSnipScrolling != null) ...[
              //   Material(
              //     color: Colors.transparent,
              //     child: InkWell(
              //       onTap: onSnipScrolling,
              //       child: Tooltip(
              //         message:
              //             'Panoramic Snip (${_shortcut(AppShortcutAction.scrollingSnip, 'Cmd+Shift+P')})',
              //         child: Padding(
              //           padding: const EdgeInsets.symmetric(horizontal: 10),
              //           child: Row(
              //             mainAxisSize: MainAxisSize.min,
              //             children: [
              //               Icon(
              //                 Icons.unfold_more_rounded,
              //                 color: t.emphasis,
              //                 size: 16,
              //               ),
              //               if (showLabels) ...[
              //                 const SizedBox(width: 6),
              //                 Text(
              //                   'Panoramic',
              //                   style: TextStyle(
              //                     color: t.emphasis,
              //                     fontWeight: FontWeight.bold,
              //                     fontSize: 13,
              //                   ),
              //                 ),
              //               ],
              //             ],
              //           ),
              //         ),
              //       ),
              //     ),
              //   ),
              //   Container(height: 24, width: t.hairline, color: t.border),
              // ],
              // Old implementation:
              // PopupMenuButton<String>(
              //   position: PopupMenuPosition.under,
              //   color: t.surfaceRaised,
              //   shape: RoundedRectangleBorder(
              //     borderRadius: BorderRadius.circular(10),
              //     side: BorderSide(color: t.border),
              //   ),
              //   onSelected: (val) => switch (val) {
              //     'area' => onSnipInteractive(),
              //     'full' => onSnipFullScreen?.call(),
              //     'timer' => onSnipTimer?.call(),
              //     _ => null,
              //   },
              //   itemBuilder: (ctx) => [
              //     _captureMenuItem(
              //       t,
              //       value: 'area',
              //       icon: Icons.crop_free_rounded,
              //       title: 'Capture Area',
              //       subtitle: _shortcut(
              //         AppShortcutAction.interactiveSnip,
              //         'Cmd+Shift+1',
              //       ),
              //     ),
              //     _captureMenuItem(
              //       t,
              //       value: 'full',
              //       icon: Icons.fullscreen_rounded,
              //       title: 'Capture Full Screen',
              //       subtitle: _shortcut(
              //         AppShortcutAction.fullScreenSnip,
              //         'Cmd+Shift+2',
              //       ),
              //     ),
              //     _captureMenuItem(
              //       t,
              //       value: 'timer',
              //       icon: Icons.timer_rounded,
              //       title: 'Timed Capture (3s)',
              //       subtitle: _shortcut(
              //         AppShortcutAction.timerSnip,
              //         'Cmd+Shift+5',
              //       ),
              //     ),
              //   ],
              //   child: Padding(
              PopupMenuButton<String>(
                tooltip: 'Capture Modes',
                position: PopupMenuPosition.under,
                color: t.surfaceRaised,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: t.border),
                ),
                // Gene - Nov, 08, 2026: Added Record Area, Record Full Screen, Microphone Audio toggle, and Paste from Clipboard to the Capture Modes dropdown.
                // Old implementation:
                // onSelected: (val) => switch (val) {
                //   'area' => onSnipInteractive(),
                //   'scroll' => onSnipScrolling?.call(),
                //   'full' => onSnipFullScreen?.call(),
                //   'timer' => onSnipTimer?.call(),
                //   _ => null,
                // },
                // Gene - Dec, 26, 2026: handle repeat_last_region in Capture Modes menu
                // onSelected: (val) => switch (val) {
                //   'area' => onSnipInteractive(),
                //   'scroll' => onSnipScrolling?.call(),
                //   'full' => onSnipFullScreen?.call(),
                //   'timer' => onSnipTimer?.call(),
                //   'record_area' => onRecordArea?.call(),
                //   'record_full' => onRecordFullScreen?.call(),
                //   'toggle_mic' => onToggleRecordMicrophone?.call(
                //     !recordMicrophone,
                //   ),
                //   'toggle_sys_audio' => onToggleRecordSystemAudio?.call(
                //     !recordSystemAudio,
                //   ),
                //   'paste_canvas' => onPasteOntoCanvas?.call(),
                //   'insert_image' => onInsertImageOnCanvas?.call(),
                //   'paste' => onPasteFromClipboard?.call(),
                //   _ => null,
                // },
                // Gene - Dec, 26, 2026: handle webcam PiP toggle and camera selection in Capture Modes menu
                // onSelected: (val) => switch (val) {
                //   'area' => onSnipInteractive(),
                //   'repeat_last_region' => onRepeatLastRegion?.call(),
                //   'scroll' => onSnipScrolling?.call(),
                //   'full' => onSnipFullScreen?.call(),
                //   'timer' => onSnipTimer?.call(),
                //   'record_area' => onRecordArea?.call(),
                //   'record_full' => onRecordFullScreen?.call(),
                //   'toggle_mic' => onToggleRecordMicrophone?.call(
                //     !recordMicrophone,
                //   ),
                //   'toggle_sys_audio' => onToggleRecordSystemAudio?.call(
                //     !recordSystemAudio,
                //   ),
                //   'toggle_keystrokes' => onToggleRecordKeystrokes?.call(
                //     !recordKeystrokes,
                //   ),
                //   'paste_canvas' => onPasteOntoCanvas?.call(),
                //   'insert_image' => onInsertImageOnCanvas?.call(),
                //   'paste' => onPasteFromClipboard?.call(),
                //   _ => null,
                // },
                onSelected: (val) {
                  if (val.startsWith('select_camera:')) {
                    final camId = val.substring('select_camera:'.length);
                    onSelectCamera?.call(camId.isEmpty ? null : camId);
                    return;
                  }
                  switch (val) {
                    case 'area':
                      onSnipInteractive();
                    case 'repeat_last_region':
                      onRepeatLastRegion?.call();
                    case 'scroll':
                      onSnipScrolling?.call();
                    case 'full':
                      onSnipFullScreen?.call();
                    case 'timer':
                      onSnipTimer?.call();
                    case 'record_area':
                      onRecordArea?.call();
                    case 'record_full':
                      onRecordFullScreen?.call();
                    case 'toggle_mic':
                      onToggleRecordMicrophone?.call(!recordMicrophone);
                    case 'toggle_sys_audio':
                      onToggleRecordSystemAudio?.call(!recordSystemAudio);
                    case 'toggle_keystrokes':
                      onToggleRecordKeystrokes?.call(!recordKeystrokes);
                    case 'toggle_record_webcam':
                      onToggleRecordWebcam?.call(!recordWebcam);
                    case 'paste_canvas':
                      onPasteOntoCanvas?.call();
                    case 'insert_image':
                      onInsertImageOnCanvas?.call();
                    case 'paste':
                      onPasteFromClipboard?.call();
                  }
                },
                itemBuilder: (ctx) => [
                  _captureMenuItem(
                    t,
                    value: 'area',
                    icon: Icons.crop_free_rounded,
                    title: 'Capture Area',
                    // Gene - Nov, 03, 2026: Updated default fallback shortcut for interactiveSnip to Ctrl+Shift+X.
                    // Old implementation:
                    // subtitle: _shortcut(
                    //   AppShortcutAction.interactiveSnip,
                    //   'Cmd+Shift+1',
                    // ),
                    subtitle: _shortcut(
                      AppShortcutAction.interactiveSnip,
                      'Ctrl+Shift+X',
                    ),
                  ),
                  // Gene - Dec, 26, 2026: show Repeat Last Region right after Interactive Area Snip
                  if (onRepeatLastRegion != null)
                    _captureMenuItem(
                      t,
                      value: 'repeat_last_region',
                      icon: Icons.replay_rounded,
                      title:
                          lastRegionDimensionsLabel != null &&
                              lastRegionDimensionsLabel!.isNotEmpty
                          ? 'Repeat Last Region ($lastRegionDimensionsLabel)'
                          : 'Repeat Last Region',
                      subtitle: _shortcut(
                        AppShortcutAction.repeatLastRegion,
                        'Cmd+Shift+L',
                      ),
                    ),
                  // Gene - Nov, 20, 2026: Re-enabled Scrolling Capture dropdown item inside Capture Modes menu when onSnipScrolling is wired.
                  // Old implementation:
                  // // Gene - Oct, 27, 2026: Removed Scrolling Capture dropdown option from top left bar as requested; panoramic capture is initiated from the interactive selection overlay.
                  // // if (onSnipScrolling != null)
                  // //   _captureMenuItem(
                  // //     t,
                  // //     value: 'scroll',
                  // //     icon: Icons.unfold_more_rounded,
                  // //     title: 'Scrolling Capture',
                  // //     subtitle: 'Panoramic',
                  // //   ),
                  if (onSnipScrolling != null)
                    _captureMenuItem(
                      t,
                      value: 'scroll',
                      icon: Icons.unfold_more_rounded,
                      title: 'Scrolling Capture',
                      subtitle: 'Panoramic',
                    ),
                  _captureMenuItem(
                    t,
                    value: 'full',
                    icon: Icons.fullscreen_rounded,
                    title: 'Capture Full Screen',
                    subtitle: _shortcut(
                      AppShortcutAction.fullScreenSnip,
                      'Cmd+Shift+2',
                    ),
                  ),
                  _captureMenuItem(
                    t,
                    value: 'timer',
                    icon: Icons.timer_rounded,
                    title: 'Timed Capture (3s)',
                    subtitle: _shortcut(
                      AppShortcutAction.timerSnip,
                      'Cmd+Shift+6',
                    ),
                  ),
                  const PopupMenuDivider(height: 8),
                  _captureMenuItem(
                    t,
                    value: 'record_area',
                    icon: Icons.videocam_rounded,
                    title: 'Record Area Video',
                    subtitle: _shortcut(
                      AppShortcutAction.recordArea,
                      'Cmd+Shift+R',
                    ),
                  ),
                  _captureMenuItem(
                    t,
                    value: 'record_full',
                    icon: Icons.fiber_manual_record_rounded,
                    title: 'Record Full Screen',
                    subtitle: _shortcut(
                      AppShortcutAction.recordFullScreen,
                      'Cmd+Shift+7',
                    ),
                  ),
                  if (onToggleRecordMicrophone != null)
                    _captureMenuItem(
                      t,
                      value: 'toggle_mic',
                      icon: recordMicrophone
                          ? Icons.mic_rounded
                          : Icons.mic_off_rounded,
                      title: recordMicrophone
                          ? 'Microphone Audio: ON'
                          : 'Microphone Audio: OFF',
                      subtitle: 'Include voice narration in recordings',
                    ),
                  // Gene - Nov, 13, 2026: Added System Audio toggle to Capture Modes dropdown.
                  if (onToggleRecordSystemAudio != null)
                    _captureMenuItem(
                      t,
                      value: 'toggle_sys_audio',
                      icon: recordSystemAudio
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                      title: recordSystemAudio
                          ? 'System Audio: ON'
                          : 'System Audio: OFF',
                      subtitle: 'Capture computer & browser audio',
                    ),
                  if (onToggleRecordKeystrokes != null)
                    _captureMenuItem(
                      t,
                      value: 'toggle_keystrokes',
                      icon: recordKeystrokes
                          ? Icons.keyboard_rounded
                          : Icons.keyboard_hide_rounded,
                      title: recordKeystrokes
                          ? 'Show Keystrokes (Shortcuts Only): ON'
                          : 'Show Keystrokes (Shortcuts Only): OFF',
                      subtitle: 'Show keyboard shortcuts during recording',
                    ),
                  // Gene - Dec, 26, 2026: add Webcam PiP toggle and multi-camera picker items
                  if (onToggleRecordWebcam != null)
                    _captureMenuItem(
                      t,
                      value: 'toggle_record_webcam',
                      icon: recordWebcam
                          ? Icons.videocam_rounded
                          : Icons.videocam_outlined,
                      title: recordWebcam
                          ? 'Webcam PiP: ON'
                          : 'Webcam PiP: OFF',
                      subtitle: 'Include camera bubble during recording',
                    ),
                  if (recordWebcam &&
                      availableCameras.length > 1 &&
                      onSelectCamera != null)
                    for (final cam in availableCameras)
                      _captureCameraItem(
                        t,
                        camera: cam,
                        isSelected: selectedCameraId != null
                            ? cam.id == selectedCameraId
                            : (cam.isDefault ||
                                  (availableCameras.every(
                                        (c) => !c.isDefault,
                                      ) &&
                                      cam == availableCameras.first)),
                      ),
                  // Gene - Nov, 27, 2026: Expose Paste onto Canvas and Insert Image onto Canvas alongside Paste as New Capture.
                  // Old implementation:
                  // if (onPasteFromClipboard != null) ...[
                  //   const PopupMenuDivider(height: 8),
                  //   _captureMenuItem(
                  //     t,
                  //     value: 'paste',
                  //     icon: Icons.content_paste_rounded,
                  //     title: 'Paste from Clipboard',
                  //     subtitle: _shortcut(
                  //       AppShortcutAction.pasteImage,
                  //       'Cmd+V',
                  //     ),
                  //   ),
                  // ],
                  if (onPasteOntoCanvas != null ||
                      onInsertImageOnCanvas != null ||
                      onPasteFromClipboard != null) ...[
                    const PopupMenuDivider(height: 8),
                    if (onPasteOntoCanvas != null)
                      _captureMenuItem(
                        t,
                        value: 'paste_canvas',
                        icon: Icons.content_paste_go_rounded,
                        title: 'Paste onto Canvas',
                        subtitle: _shortcut(
                          AppShortcutAction.pasteImage,
                          'Cmd+V',
                        ),
                      ),
                    if (onInsertImageOnCanvas != null)
                      _captureMenuItem(
                        t,
                        value: 'insert_image',
                        icon: Icons.add_photo_alternate_rounded,
                        title: 'Insert Image onto Canvas…',
                        subtitle: 'Overlay image file on current canvas',
                      ),
                    if (onPasteFromClipboard != null)
                      _captureMenuItem(
                        t,
                        value: 'paste',
                        icon: Icons.content_paste_rounded,
                        title: onPasteOntoCanvas != null
                            ? 'Paste as New Capture'
                            : 'Paste from Clipboard',
                        subtitle: onPasteOntoCanvas != null
                            ? 'Open clipboard image as a new capture'
                            : _shortcut(AppShortcutAction.pasteImage, 'Cmd+V'),
                      ),
                  ],
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(
                    Icons.arrow_drop_down_rounded,
                    color: t.emphasis,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
        ),
        // Gene - Dec, 26, 2026: tighten gap before Open button
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          icon: Icons.file_open_rounded,
          label: 'Open',
          showLabel: showLabels,
          tooltip:
              'Open Image File (${_shortcut(AppShortcutAction.openImage, 'Cmd+O')})',
          onPressed: onImportImage,
        ),
        // Gene - Nov, 08, 2026: Show active recording timer + Pause/Resume + Stop pill in HeaderBar when screen recording is running.
        if (isRecording) ...[
          const SizedBox(width: 6),
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: t.selectedFill,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: t.danger, width: 1.4),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.fiber_manual_record_rounded,
                  size: 13,
                  color: t.danger,
                ),
                const SizedBox(width: 5),
                Text(
                  recordingElapsedText,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: t.ink,
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: onTogglePauseRecording,
                  child: Tooltip(
                    message: isRecordingPaused
                        ? 'Resume Recording'
                        : 'Pause Recording',
                    child: Icon(
                      isRecordingPaused
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                      size: 16,
                      color: t.ink,
                    ),
                  ),
                ),
                // Gene - Nov, 13, 2026: Added live Mic Mute, Restart, and Stop controls to the active recording pill in HeaderBar.
                if (recordMicrophone && onToggleMicrophoneMute != null) ...[
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: onToggleMicrophoneMute,
                    child: Tooltip(
                      message: isMicrophoneMuted
                          ? 'Unmute Microphone'
                          : 'Mute Microphone',
                      child: Icon(
                        isMicrophoneMuted
                            ? Icons.mic_off_rounded
                            : Icons.mic_rounded,
                        size: 15,
                        color: isMicrophoneMuted ? t.danger : t.ink,
                      ),
                    ),
                  ),
                ],
                if (onRestartRecording != null) ...[
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: onRestartRecording,
                    child: Tooltip(
                      message: 'Restart Recording',
                      child: Icon(Icons.replay_rounded, size: 15, color: t.ink),
                    ),
                  ),
                ],
                const SizedBox(width: 6),
                InkWell(
                  onTap: onStopRecording,
                  child: Tooltip(
                    message: 'Stop & Save Recording',
                    child: Icon(
                      Icons.stop_circle_rounded,
                      size: 17,
                      color: t.danger,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  PopupMenuItem<String> _captureMenuItem(
    SnipTheme t, {
    required String value,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(icon, color: t.ink, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: t.ink,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11, color: t.inkMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Gene - Dec, 26, 2026: compact camera selector item under Webcam PiP toggle
  PopupMenuItem<String> _captureCameraItem(
    SnipTheme t, {
    required VideoInputDevice camera,
    required bool isSelected,
  }) {
    return PopupMenuItem<String>(
      value: 'select_camera:${camera.id}',
      height: 36,
      child: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.check_rounded : Icons.videocam_outlined,
              color: isSelected ? t.emphasis : t.inkMuted,
              size: 16,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                camera.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? t.ink : t.inkMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditGroup(SnipTheme t) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _HeaderButton(
          icon: Icons.undo_rounded,
          tooltip: 'Undo (${_shortcut(AppShortcutAction.undo, 'Cmd+Z')})',
          enabled: canUndo,
          onPressed: canUndo ? onUndo : null,
        ),
        // Gene - Dec, 26, 2026: tighten edit group gaps
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          icon: Icons.redo_rounded,
          tooltip: 'Redo (${_shortcut(AppShortcutAction.redo, 'Cmd+Shift+Z')})',
          enabled: canRedo,
          onPressed: canRedo ? onRedo : null,
        ),
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          icon: Icons.delete_outline_rounded,
          tooltip:
              'Clear All Annotations '
              '(${_shortcut(AppShortcutAction.clearAnnotations, 'Cmd+Shift+K')})',
          enabled: canClear,
          onPressed: canClear ? onClear : null,
        ),
      ],
    );
  }

  Widget _buildZoomGroup(SnipTheme t) {
    // Gene - Nov, 20, 2026: Use dynamic maxZoom and proportional steps above 400% for panoramic captures.
    // Old implementation:
    // final canZoomOut = zoomScale > 0.2;
    // final canZoomIn = zoomScale < 4.0;
    final effectiveMaxZoom = maxZoom >= 0.2 ? maxZoom : 4.0;
    final canZoomOut = zoomScale > 0.2;
    final canZoomIn = zoomScale < effectiveMaxZoom;
    final isDefaultZoom = (zoomScale - 1.0).abs() < 0.01;
    final outStep = zoomScale > 4.25 ? zoomScale * 0.2 : 0.25;
    final inStep = zoomScale >= 4.0 ? zoomScale * 0.25 : 0.25;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _HeaderButton(
          icon: Icons.remove_rounded,
          tooltip: 'Zoom Out',
          enabled: canZoomOut,
          // Old implementation:
          // onPressed: canZoomOut
          //     ? () => onZoomScaleChanged!((zoomScale - 0.25).clamp(0.2, 4.0))
          //     : null,
          onPressed: canZoomOut
              ? () => onZoomScaleChanged!(
                  (zoomScale - outStep).clamp(0.2, effectiveMaxZoom),
                )
              : null,
        ),
        // Gene - Dec, 26, 2026: tighten zoom stepper gaps
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          label: '${(zoomScale * 100).round()}%',
          isBold: !isDefaultZoom,
          tooltip: 'Reset Zoom to 100%',
          onPressed: () => onZoomScaleChanged!(1.0),
        ),
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          icon: Icons.add_rounded,
          tooltip: 'Zoom In',
          enabled: canZoomIn,
          // Old implementation:
          // onPressed: canZoomIn
          //     ? () => onZoomScaleChanged!((zoomScale + 0.25).clamp(0.2, 4.0))
          //     : null,
          onPressed: canZoomIn
              ? () => onZoomScaleChanged!(
                  (zoomScale + inStep).clamp(0.2, effectiveMaxZoom),
                )
              : null,
        ),
      ],
    );
  }

  Widget _buildExportGroup(SnipTheme t, bool showLabels) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _HeaderButton(
          icon: Icons.copy_rounded,
          label: 'Copy',
          showLabel: showLabels,
          tooltip:
              'Copy Image to Clipboard '
              '(${_shortcut(AppShortcutAction.copyToClipboard, 'Cmd+C')})',
          onPressed: onCopyToClipboard,
          enabled: hasCapture,
        ),
        // Gene - Dec, 26, 2026: tighten export group button gaps
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        // Gene - Dec, 20, 2026: pin button to float active capture above other windows
        _HeaderButton(
          icon: Icons.push_pin_outlined,
          label: 'Pin',
          showLabel: showLabels,
          tooltip:
              'Pin to Screen '
              '(${_shortcut(AppShortcutAction.pinToScreen, 'Cmd+Shift+T')})',
          onPressed: onPinToScreen,
          enabled: hasCapture && onPinToScreen != null,
        ),
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          icon: Icons.layers_clear_rounded,
          label: 'Flatten',
          showLabel: showLabels,
          tooltip:
              'Bake Annotations into the Image '
              '(${_shortcut(AppShortcutAction.flattenCanvas, 'Cmd+Shift+F')})',
          onPressed: onFlattenCanvas,
          enabled: onFlattenCanvas != null,
        ),
        // const SizedBox(width: 6),
        const SizedBox(width: 4),
        _HeaderButton(
          icon: Icons.download_rounded,
          label: 'Save As',
          showLabel: showLabels,
          tooltip:
              'Save Image to Disk (${_shortcut(AppShortcutAction.saveAs, 'Cmd+S')})',
          onPressed: onSaveAs,
          enabled: hasCapture,
          isPrimary: true,
        ),
      ],
    );
  }

  Widget _buildViewGroup(SnipTheme t, bool showLabels) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Gene - Oct, 27, 2026: Removed the Screen icon button (gallery toggle) from HeaderBar.
        // The gallery header bar is now permanently visible at the bottom and expandable via clicking its header.
        // Old implementation:
        // _HeaderButton(
        //   icon: isSidebarOpen
        //       ? Icons.photo_library_rounded
        //       : Icons.photo_library_outlined,
        //   isActive: isSidebarOpen,
        //   tooltip: isSidebarOpen
        //       ? 'Hide Screenshot Gallery (${_shortcut(AppShortcutAction.toggleHistory, 'Cmd+H')})'
        //       : 'Show Screenshot Gallery (${_shortcut(AppShortcutAction.toggleHistory, 'Cmd+H')})',
        //   onPressed: onToggleSidebar,
        // ),
        // if (onToggleProperties != null) ...[
        //   const SizedBox(width: 6),
        //   _HeaderButton(
        //     icon: isPropertiesOpen ? Icons.tune_rounded : Icons.tune_outlined,
        //     isActive: isPropertiesOpen,
        //     tooltip: isPropertiesOpen
        //         ? 'Hide Tool Properties'
        //         : 'Show Tool Properties',
        //     onPressed: onToggleProperties,
        //   ),
        // ],
        // Gene - Dec, 26, 2026: add compact Backdrop Studio toggle next to Properties
        // Old implementation:
        // if (onToggleProperties != null)
        //   _HeaderButton(
        //     icon: isPropertiesOpen ? Icons.tune_rounded : Icons.tune_outlined,
        //     isActive: isPropertiesOpen,
        //     tooltip: isPropertiesOpen
        //         ? 'Hide Tool Properties'
        //         : 'Show Tool Properties',
        //     onPressed: onToggleProperties,
        //   ),
        if (onToggleProperties != null)
          _HeaderButton(
            icon: isPropertiesOpen ? Icons.tune_rounded : Icons.tune_outlined,
            isActive: isPropertiesOpen,
            tooltip: isPropertiesOpen
                ? 'Hide Tool Properties'
                : 'Show Tool Properties',
            onPressed: onToggleProperties,
          ),
        if (onToggleBackdrop != null) ...[
          // Gene - Dec, 26, 2026: tighten gap between view group buttons
          // if (onToggleProperties != null) const SizedBox(width: 6),
          if (onToggleProperties != null) const SizedBox(width: 4),
          _HeaderButton(
            icon: isBackdropActive
                ? Icons.filter_frames_rounded
                : Icons.filter_frames_outlined,
            isActive: isBackdropActive,
            enabled: hasCapture,
            tooltip: 'Backdrop Studio',
            onPressed: onToggleBackdrop,
          ),
        ],
      ],
    );
  }

  Widget _buildOverflowMenu(SnipTheme t) {
    return PopupMenuButton<String>(
      tooltip: 'More Options',
      position: PopupMenuPosition.under,
      color: t.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: t.border),
      ),
      // Gene - Nov, 08, 2026: Added Auto-copy to clipboard after capture toggle to overflow menu.
      // Old implementation:
      // onSelected: (val) => switch (val) {
      //   'manual' => onOpenUserManual?.call(),
      //   'shortcuts' => onOpenShortcutSettings(),
      //   'theme' => onToggleThemeMode(),
      //   'about' => onOpenAboutDialog(),
      //   _ => null,
      // },
      // Gene - Dec, 26, 2026: add Copy Raw (Unframed) option when backdrop is active
      // Old implementation:
      // onSelected: (val) => switch (val) {
      //   'manual' => onOpenUserManual?.call(),
      //   'shortcuts' => onOpenShortcutSettings(),
      //   'auto_copy' => onToggleAutoCopy?.call(!autoCopyAfterCapture),
      //   'theme' => onToggleThemeMode(),
      //   'about' => onOpenAboutDialog(),
      //   _ => null,
      // },
      // Gene - Dec, 26, 2026: add Auto-Redact option alongside Copy Raw in overflow menu
      // Old:
      // onSelected: (val) => switch (val) {
      //   'copy_raw' => onCopyRawToClipboard?.call(),
      //   'manual' => onOpenUserManual?.call(),
      //   'shortcuts' => onOpenShortcutSettings(),
      //   'auto_copy' => onToggleAutoCopy?.call(!autoCopyAfterCapture),
      //   'theme' => onToggleThemeMode(),
      //   'about' => onOpenAboutDialog(),
      //   _ => null,
      // },
      // Gene - Dec, 26, 2026: handle quick-access overlay toggle and auto-dismiss items
      // onSelected: (val) => switch (val) {
      //   'copy_raw' => onCopyRawToClipboard?.call(),
      //   'auto_redact' => onAutoRedact?.call(),
      //   'manual' => onOpenUserManual?.call(),
      //   'shortcuts' => onOpenShortcutSettings(),
      //   'auto_copy' => onToggleAutoCopy?.call(!autoCopyAfterCapture),
      //   'theme' => onToggleThemeMode(),
      //   'about' => onOpenAboutDialog(),
      //   _ => null,
      // },
      onSelected: (val) => switch (val) {
        'copy_raw' => onCopyRawToClipboard?.call(),
        'auto_redact' => onAutoRedact?.call(),
        'manual' => onOpenUserManual?.call(),
        'shortcuts' => onOpenShortcutSettings(),
        'auto_copy' => onToggleAutoCopy?.call(!autoCopyAfterCapture),
        'quick_access_overlay' => onToggleQuickAccessOverlay?.call(
          !quickAccessOverlayEnabled,
        ),
        'quick_access_auto_dismiss' => onCycleQuickAccessAutoDismiss?.call(),
        'theme' => onToggleThemeMode(),
        'about' => onOpenAboutDialog(),
        _ => null,
      },
      itemBuilder: (ctx) => [
        if (isBackdropActive && onCopyRawToClipboard != null && hasCapture)
          _overflowItem(
            t,
            'copy_raw',
            Icons.filter_none_rounded,
            'Copy Raw (Unframed)',
          ),
        if (hasCapture && onAutoRedact != null)
          _overflowItem(
            t,
            'auto_redact',
            Icons.auto_fix_high_rounded,
            'Auto-Redact Sensitive Text (OCR)',
          ),
        if (onOpenUserManual != null)
          _overflowItem(
            t,
            'manual',
            Icons.menu_book_rounded,
            'User Guide & Manual (F1)',
          ),
        _overflowItem(
          t,
          'shortcuts',
          Icons.keyboard_rounded,
          'Keyboard Shortcuts…',
        ),
        if (onToggleAutoCopy != null)
          _overflowItem(
            t,
            'auto_copy',
            autoCopyAfterCapture
                ? Icons.check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            autoCopyAfterCapture
                ? 'Auto-Copy After Capture: ON'
                : 'Auto-Copy After Capture: OFF',
          ),
        // Gene - Dec, 26, 2026: add quick-access overlay toggle and auto-dismiss timer items
        if (onToggleQuickAccessOverlay != null)
          _overflowItem(
            t,
            'quick_access_overlay',
            quickAccessOverlayEnabled
                ? Icons.check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            quickAccessOverlayEnabled
                ? 'Quick-Access Overlay: ON'
                : 'Quick-Access Overlay: OFF',
          ),
        if (quickAccessOverlayEnabled && onCycleQuickAccessAutoDismiss != null)
          _overflowItem(
            t,
            'quick_access_auto_dismiss',
            Icons.timer_outlined,
            'Overlay Auto-Dismiss: ${quickAccessAutoDismissSeconds == 0 ? 'Off' : '${quickAccessAutoDismissSeconds}s'}',
          ),
        _overflowItem(
          t,
          'theme',
          t.isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
          t.isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
        ),
        _overflowItem(t, 'about', Icons.info_outline_rounded, 'About SnipSnap'),
      ],
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: t.border),
        ),
        child: Icon(Icons.more_vert_rounded, color: t.ink, size: 18),
      ),
    );
  }

  PopupMenuItem<String> _overflowItem(
    SnipTheme t,
    String value,
    IconData icon,
    String label,
  ) {
    return PopupMenuItem(
      value: value,
      height: 40,
      child: Row(
        children: [
          Icon(icon, size: 18, color: t.ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: t.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  final IconData? icon;
  final String? label;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool showLabel;
  final bool enabled;
  final bool isPrimary;
  final bool isActive;
  final bool isBold;

  const _HeaderButton({
    this.icon,
    this.label,
    required this.onPressed,
    required this.tooltip,
    this.showLabel = true,
    this.enabled = true,
    this.isPrimary = false,
    this.isActive = false,
    this.isBold = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);

    final bgColor = WidgetStateProperty.resolveWith((states) {
      if (!enabled) return Colors.transparent;
      if (isActive) return t.selectedFill;
      if (isPrimary) return t.surfaceRaised;
      return Colors.transparent;
    });

    final fgColor = WidgetStateProperty.resolveWith((states) {
      if (!enabled) return t.inkFaint;
      if (isPrimary) return t.emphasis;
      return t.ink;
    });

    final border = WidgetStateProperty.resolveWith((states) {
      if (!enabled) return BorderSide(color: t.border, width: t.hairline);
      if (isPrimary) return BorderSide(color: t.emphasis, width: 1.2);
      if (isActive) return BorderSide(color: t.selectedFill, width: t.hairline);
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.pressed)) {
        return BorderSide(color: t.borderStrong, width: t.hairline);
      }
      return BorderSide(color: t.border, width: t.hairline);
    });

    // Gene - Dec, 26, 2026: tighten labeled header button horizontal padding and icon-to-label gap
    // Old implementation:
    // final style =
    //     ElevatedButton.styleFrom(
    //       elevation: 0,
    //       padding: EdgeInsets.symmetric(
    //         horizontal: (showLabel && label != null) || icon == null ? 10 : 0,
    //         vertical: 8,
    //       ),
    //       minimumSize: const Size(36, 36),
    //       shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    //     ).copyWith(
    //       backgroundColor: bgColor,
    //       foregroundColor: fgColor,
    //       side: border,
    //     );
    //
    // Widget child;
    // if (icon != null && label != null && showLabel) {
    //   child = Row(
    //     mainAxisSize: MainAxisSize.min,
    //     children: [
    //       Icon(icon, size: 15),
    //       const SizedBox(width: 6),
    //       Text(
    //         label!,
    //         style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    //       ),
    //     ],
    //   );
    final style =
        ElevatedButton.styleFrom(
          elevation: 0,
          padding: EdgeInsets.symmetric(
            horizontal: (showLabel && label != null) || icon == null ? 8 : 0,
            vertical: 8,
          ),
          minimumSize: const Size(36, 36),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ).copyWith(
          backgroundColor: bgColor,
          foregroundColor: fgColor,
          side: border,
        );

    Widget child;
    if (icon != null && label != null && showLabel) {
      child = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15),
          const SizedBox(width: 4),
          Text(
            label!,
            style: const TextStyle(fontSize: 12.0, fontWeight: FontWeight.w600),
          ),
        ],
      );
    } else if (icon != null) {
      child = Icon(icon, size: 16);
    } else if (label != null) {
      child = Text(
        label!,
        style: TextStyle(
          fontSize: 12.0,
          fontWeight: isBold ? FontWeight.w800 : FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
    } else {
      child = const SizedBox.shrink();
    }

    return Tooltip(
      message: tooltip,
      child: ElevatedButton(
        style: style,
        onPressed: enabled ? onPressed : null,
        child: child,
      ),
    );
  }
}
