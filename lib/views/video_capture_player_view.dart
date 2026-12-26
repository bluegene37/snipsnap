// Gene - Nov, 08, 2026: Created VideoCapturePlayerView for in-app video playback, timeline scrubbing, frame extraction as editable screenshot, and start/end clip trimming.
// Gene - Nov, 13, 2026: Upgraded to 60fps native FlutterTexture playback with audio controls, keyboard shortcuts, Snagit Cut/Trim + Undo/Restore + Save Copy, and animated GIF export bar.
import 'dart:async';
import 'dart:io';
// Gene - Dec, 26, 2026: add math and ui imports for VideoStudioViewport and responsive controls
import 'dart:math' as math;
import 'dart:ui' as ui;

// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/canvas_framing.dart';
import '../models/capture_item.dart';
import '../models/video_studio_config.dart';
import '../services/capture_service.dart';
import '../services/video_studio_export_service.dart';
import '../utils/snip_theme.dart';
import 'components/video_studio_viewport.dart';
import 'components/video_zoom_track.dart';

class VideoCapturePlayerView extends StatefulWidget {
  final CaptureItem capture;
  final CaptureService captureService;
  final Future<void> Function(int timestampMs) onGrabFrameAsScreenshot;
  final Future<void> Function(int startMs, int endMs) onTrimVideo;
  // Gene - Nov, 13, 2026: Added optional callbacks for Snagit Cut Selection, Save Copy, Undo/Restore Original, and Animated GIF export.
  final Future<void> Function(int cutStartMs, int cutEndMs)? onCutVideo;
  final Future<void> Function(int startMs, int endMs)? onSaveTrimmedCopy;
  final Future<void> Function()? onRestoreOriginal;
  final bool canRestoreOriginal;
  final Future<void> Function({
    required int startMs,
    required int endMs,
    required int fps,
    required int maxWidth,
    required bool copyToClipboard,
  })?
  onExportGif;
  final VoidCallback onCopyVideo;
  final VoidCallback onSaveVideoAs;
  final VoidCallback onRevealInFolder;
  // Gene - Dec, 26, 2026: add optional Studio viewport, zoom track, export, and drawer props
  final CanvasFraming framing;
  final ui.Image? backdropImage;
  final Color? autoEdgeColor;
  final VideoStudioConfig studioConfig;
  final ValueChanged<VideoStudioConfig>? onStudioConfigChanged;
  final String? selectedZoomSegmentId;
  final ValueChanged<String?>? onSelectZoomSegment;
  final Future<void> Function(
    int startMs,
    int endMs, {
    required bool bakeStudio,
  })?
  onSaveStudioCopy;
  final Future<void> Function(
    int startMs,
    int endMs,
    int fps,
    int maxWidth, {
    required bool bakeStudio,
  })?
  onExportStudioGif;
  final double? exportProgress;
  final VoidCallback? onCancelExport;
  final bool isStudioPanelOpen;
  final VoidCallback? onToggleStudioPanel;
  final ValueChanged<int>? onPositionChanged;
  // Gene - Dec, 26, 2026: optional companion webcam mp4 path for dual-texture preview
  final String? webcamFilePath;

  // Gene - Dec, 26, 2026: keep previous constructor commented while adding webcamFilePath
  // const VideoCapturePlayerView({
  //   super.key,
  //   required this.capture,
  //   required this.captureService,
  //   required this.onGrabFrameAsScreenshot,
  //   required this.onTrimVideo,
  //   this.onCutVideo,
  //   this.onSaveTrimmedCopy,
  //   this.onRestoreOriginal,
  //   this.canRestoreOriginal = false,
  //   this.onExportGif,
  //   required this.onCopyVideo,
  //   required this.onSaveVideoAs,
  //   required this.onRevealInFolder,
  //   this.framing = CanvasFraming.defaults,
  //   this.backdropImage,
  //   this.autoEdgeColor,
  //   this.studioConfig = VideoStudioConfig.empty,
  //   this.onStudioConfigChanged,
  //   this.selectedZoomSegmentId,
  //   this.onSelectZoomSegment,
  //   this.onSaveStudioCopy,
  //   this.onExportStudioGif,
  //   this.exportProgress,
  //   this.onCancelExport,
  //   this.isStudioPanelOpen = false,
  //   this.onToggleStudioPanel,
  //   this.onPositionChanged,
  // });
  const VideoCapturePlayerView({
    super.key,
    required this.capture,
    required this.captureService,
    required this.onGrabFrameAsScreenshot,
    required this.onTrimVideo,
    this.onCutVideo,
    this.onSaveTrimmedCopy,
    this.onRestoreOriginal,
    this.canRestoreOriginal = false,
    this.onExportGif,
    required this.onCopyVideo,
    required this.onSaveVideoAs,
    required this.onRevealInFolder,
    this.framing = CanvasFraming.defaults,
    this.backdropImage,
    this.autoEdgeColor,
    this.studioConfig = VideoStudioConfig.empty,
    this.onStudioConfigChanged,
    this.selectedZoomSegmentId,
    this.onSelectZoomSegment,
    this.onSaveStudioCopy,
    this.onExportStudioGif,
    this.exportProgress,
    this.onCancelExport,
    this.isStudioPanelOpen = false,
    this.onToggleStudioPanel,
    this.onPositionChanged,
    this.webcamFilePath,
  });

  @override
  State<VideoCapturePlayerView> createState() => _VideoCapturePlayerViewState();
}

class _VideoCapturePlayerViewState extends State<VideoCapturePlayerView> {
  bool _isPlaying = false;
  int _currentMs = 0;
  double _playbackSpeed = 1.0;
  double _volume = 1.0;
  bool _isMuted = false;
  bool _showTrimControls = false;
  bool _showGifControls = false;
  int _gifFps = 15;
  int _gifMaxWidth = 720;
  bool _gifSelectionOnly = false;
  bool _isExportingGif = false;
  late double _trimStartMs;
  late double _trimEndMs;
  bool _isTrimming = false;
  bool _isCutting = false;
  bool _isSavingCopy = false;
  bool _isGrabbingFrame = false;

  int? _textureId;
  int _nativeDurationMs = 0;
  int _nativeWidth = 0;
  int _nativeHeight = 0;
  bool _nativeHasAudio = false;
  int _playerInitToken = 0;
  // Gene - Dec, 26, 2026: synchronized muted second player state for companion webcam mp4
  int? _webcamTextureId;
  Size? _webcamNativeSize;
  int _webcamInitEpoch = 0;
  int _lastWebcamSyncedMs = 0;

  String? _previewFramePath;
  bool _extractingPreview = false;
  Timer? _playTimer;
  final FocusNode _focusNode = FocusNode();
  // Gene - Dec, 26, 2026: track last reported playhead timestamp for throttled parent updates
  int _lastNotifiedPositionMs = -1;
  DateTime _lastPositionNotifyTime = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _hasWebcamTrack =>
      widget.webcamFilePath != null && widget.webcamFilePath!.isNotEmpty;

  bool get _shouldPlayWebcam =>
      _hasWebcamTrack && widget.studioConfig.webcam.enabled;

  int get _totalDurationMs {
    final candidate = _nativeDurationMs > 0
        ? _nativeDurationMs
        : (widget.capture.durationMs > 0 ? widget.capture.durationMs : 5000);
    return candidate.clamp(500, 36000000);
  }

  @override
  void initState() {
    super.initState();
    _resetForCapture();
    unawaited(_initNativePlayer());
    // Gene - Dec, 26, 2026: open companion webcam player if enabled
    if (_shouldPlayWebcam) {
      unawaited(_initWebcamPlayer());
    }
  }

  @override
  void didUpdateWidget(covariant VideoCapturePlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Gene - Dec, 26, 2026: reload companion webcam player on main capture reload, path change, or toggle change
    final mainVideoReloaded =
        oldWidget.capture.id != widget.capture.id ||
        oldWidget.capture.filePath != widget.capture.filePath ||
        oldWidget.capture.durationMs != widget.capture.durationMs;
    if (mainVideoReloaded) {
      _stopPlayback();
      _disposeNativePlayer();
      _disposeWebcamPlayer();
      _resetForCapture();
      // Gene - Dec, 26, 2026: reset throttled position tracker and notify parent after build
      _lastNotifiedPositionMs = -1;
      if (widget.onPositionChanged != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _notifyPositionChanged(_currentMs, force: true);
          }
        });
      }
      unawaited(_initNativePlayer());
      if (_shouldPlayWebcam) {
        unawaited(_initWebcamPlayer());
      }
    } else if (oldWidget.webcamFilePath != widget.webcamFilePath ||
        oldWidget.studioConfig.webcam.enabled !=
            widget.studioConfig.webcam.enabled) {
      _disposeWebcamPlayer();
      if (_shouldPlayWebcam) {
        unawaited(_initWebcamPlayer());
      }
    }
  }

  void _resetForCapture() {
    _currentMs = 0;
    _nativeDurationMs = 0;
    _nativeWidth = 0;
    _nativeHeight = 0;
    _nativeHasAudio = widget.capture.hasAudio;
    _trimStartMs = 0;
    _trimEndMs = _totalDurationMs.toDouble();
    _previewFramePath = widget.capture.thumbnailPath;
  }

  Future<void> _initNativePlayer() async {
    final token = ++_playerInitToken;
    final info = await widget.captureService.createVideoPlayer(
      widget.capture.filePath,
    );
    if (!mounted || token != _playerInitToken) {
      if (info != null) {
        unawaited(widget.captureService.disposeVideoPlayer(info.textureId));
      }
      return;
    }
    if (info == null) return;
    widget.captureService.registerVideoPlayerListener(
      info.textureId,
      VideoPlayerListener(
        onProgress: (posMs, isPlaying) {
          if (!mounted || _textureId != info.textureId) return;
          final wasPlaying = _isPlaying;
          final clampedPos = posMs.clamp(0, _totalDurationMs);
          setState(() {
            _currentMs = clampedPos;
            _isPlaying = isPlaying;
          });
          if (wasPlaying && !isPlaying && _webcamTextureId != null) {
            unawaited(widget.captureService.pauseVideo(_webcamTextureId!));
          }
          _notifyPositionChanged(clampedPos);
        },
        onCompleted: () {
          if (!mounted || _textureId != info.textureId) return;
          // Gene - Dec, 26, 2026: pause companion webcam player when main clip ends
          if (_webcamTextureId != null) {
            unawaited(widget.captureService.pauseVideo(_webcamTextureId!));
          }
          setState(() {
            _isPlaying = false;
            _currentMs = _totalDurationMs;
          });
          _notifyPositionChanged(_totalDurationMs, force: true);
        },
      ),
    );
    setState(() {
      _textureId = info.textureId;
      if (info.durationMs > 0) {
        _nativeDurationMs = info.durationMs;
        if (_trimEndMs <= 0 ||
            (_trimEndMs - widget.capture.durationMs).abs() < 250 ||
            _trimEndMs > info.durationMs) {
          _trimEndMs = _totalDurationMs.toDouble();
        }
      }
      if (info.width > 0) _nativeWidth = info.width;
      if (info.height > 0) _nativeHeight = info.height;
      _nativeHasAudio = info.hasAudio || widget.capture.hasAudio;
    });
  }

  void _disposeNativePlayer() {
    _playerInitToken++;
    final tid = _textureId;
    _textureId = null;
    if (tid != null) {
      unawaited(widget.captureService.disposeVideoPlayer(tid));
    }
  }

  // Gene - Dec, 26, 2026: open and dispose muted companion webcam player with epoch guard
  Future<void> _initWebcamPlayer() async {
    if (!_shouldPlayWebcam) return;
    final webcamPath = widget.webcamFilePath!;
    final epoch = ++_webcamInitEpoch;
    final info = await widget.captureService.createVideoPlayer(webcamPath);
    if (!mounted || epoch != _webcamInitEpoch || !_shouldPlayWebcam) {
      if (info != null) {
        unawaited(widget.captureService.disposeVideoPlayer(info.textureId));
      }
      return;
    }
    if (info == null) return;
    final camTexId = info.textureId;
    unawaited(widget.captureService.setVideoMuted(camTexId, true));
    if (_playbackSpeed != 1.0) {
      unawaited(widget.captureService.setVideoSpeed(camTexId, _playbackSpeed));
    }
    if (_currentMs > 0) {
      _lastWebcamSyncedMs = _currentMs;
      unawaited(widget.captureService.seekVideo(camTexId, _currentMs));
    } else {
      _lastWebcamSyncedMs = 0;
    }
    if (_isPlaying) {
      unawaited(widget.captureService.playVideo(camTexId));
    }
    final nextSize = (info.width > 0 && info.height > 0)
        ? Size(info.width.toDouble(), info.height.toDouble())
        : null;
    setState(() {
      _webcamTextureId = camTexId;
      _webcamNativeSize = nextSize;
    });
  }

  void _disposeWebcamPlayer() {
    _webcamInitEpoch++;
    final tid = _webcamTextureId;
    _webcamTextureId = null;
    _webcamNativeSize = null;
    _lastWebcamSyncedMs = 0;
    if (tid != null) {
      unawaited(widget.captureService.disposeVideoPlayer(tid));
    }
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    _disposeNativePlayer();
    _disposeWebcamPlayer();
    _focusNode.dispose();
    super.dispose();
  }

  void _togglePlay() {
    if (_isPlaying) {
      _stopPlayback();
    } else {
      _startPlayback();
    }
  }

  void _syncWebcamPlay(int targetMs, {required bool forceSeek}) {
    final camTexId = _webcamTextureId;
    if (camTexId == null) return;
    if (forceSeek || (targetMs - _lastWebcamSyncedMs).abs() > 150) {
      _lastWebcamSyncedMs = targetMs;
      unawaited(widget.captureService.seekVideo(camTexId, targetMs));
    }
    unawaited(widget.captureService.setVideoSpeed(camTexId, _playbackSpeed));
    unawaited(widget.captureService.setVideoMuted(camTexId, true));
    unawaited(widget.captureService.playVideo(camTexId));
  }

  void _startPlayback() {
    if (_textureId != null) {
      final startTarget = _currentMs >= _trimEndMs.round() - 50
          ? _trimStartMs.round()
          : _currentMs;
      if (startTarget != _currentMs) {
        unawaited(widget.captureService.seekVideo(_textureId!, startTarget));
      }
      unawaited(
        widget.captureService.setVideoSpeed(_textureId!, _playbackSpeed),
      );
      unawaited(widget.captureService.setVideoMuted(_textureId!, _isMuted));
      unawaited(widget.captureService.setVideoVolume(_textureId!, _volume));
      unawaited(widget.captureService.playVideo(_textureId!));
      _syncWebcamPlay(startTarget, forceSeek: startTarget != _currentMs);
      setState(() {
        _currentMs = startTarget;
        _isPlaying = true;
      });
      _notifyPositionChanged(startTarget, force: true);
      return;
    }

    var restarted = false;
    if (_currentMs >= _trimEndMs.round()) {
      _currentMs = _trimStartMs.round();
      restarted = true;
    }
    _syncWebcamPlay(_currentMs, forceSeek: restarted);
    setState(() => _isPlaying = true);
    const tickMs = 150;
    _playTimer?.cancel();
    _playTimer = Timer.periodic(const Duration(milliseconds: tickMs), (_) {
      if (!mounted || !_isPlaying) return;
      final step = (tickMs * _playbackSpeed).round();
      final nextMs = _currentMs + step;
      if (nextMs >= _trimEndMs.round()) {
        if (_webcamTextureId != null) {
          unawaited(widget.captureService.pauseVideo(_webcamTextureId!));
        }
        setState(() {
          _currentMs = _trimEndMs.round();
          _isPlaying = false;
        });
        _notifyPositionChanged(_currentMs, force: true);
        _playTimer?.cancel();
        _requestPreviewFrame(_currentMs);
        return;
      }
      setState(() {
        _currentMs = nextMs;
      });
      _notifyPositionChanged(nextMs);
      _requestPreviewFrame(_currentMs);
    });
  }

  void _stopPlayback() {
    _playTimer?.cancel();
    _playTimer = null;
    if (_textureId != null && _isPlaying) {
      unawaited(widget.captureService.pauseVideo(_textureId!));
    }
    if (_webcamTextureId != null && _isPlaying) {
      unawaited(widget.captureService.pauseVideo(_webcamTextureId!));
    }
    if (mounted && _isPlaying) {
      setState(() => _isPlaying = false);
    }
  }

  void _seekTo(int targetMs) {
    final clamped = targetMs.clamp(0, _totalDurationMs);
    setState(() => _currentMs = clamped);
    _notifyPositionChanged(clamped, force: true);
    if (_textureId != null) {
      unawaited(widget.captureService.seekVideo(_textureId!, clamped));
    } else {
      _requestPreviewFrame(clamped);
    }
    if (_webcamTextureId != null) {
      _lastWebcamSyncedMs = clamped;
      unawaited(widget.captureService.seekVideo(_webcamTextureId!, clamped));
    }
  }

  // Gene - Dec, 26, 2026: notify parent of playhead changes with 50ms throttle unless forced
  void _notifyPositionChanged(int ms, {bool force = false}) {
    final cb = widget.onPositionChanged;
    if (cb == null) return;
    if (ms == _lastNotifiedPositionMs) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastPositionNotifyTime).inMilliseconds < 50) {
      return;
    }
    _lastNotifiedPositionMs = ms;
    _lastPositionNotifyTime = now;
    cb(ms);
  }

  // Gene - Dec, 26, 2026: update focusX/focusY on the selected zoom segment when user clicks the viewport
  void _handleRefocusSelectedZoom(Offset focus) {
    final targetId = widget.selectedZoomSegmentId;
    final onChanged = widget.onStudioConfigChanged;
    if (targetId == null || onChanged == null) return;
    var updated = false;
    final nextSegments = widget.studioConfig.zoomSegments
        .map((seg) {
          if (seg.id != targetId) return seg;
          updated = true;
          return seg.copyWith(
            focusX: focus.dx.clamp(0.0, 1.0),
            focusY: focus.dy.clamp(0.0, 1.0),
          );
        })
        .toList(growable: false);
    if (!updated) return;
    onChanged(
      widget.studioConfig.copyWith(
        zoomSegments: List<VideoZoomSegment>.unmodifiable(nextSegments),
      ),
    );
  }

  Future<void> _requestPreviewFrame(int timestampMs) async {
    if (_webcamTextureId != null) {
      _lastWebcamSyncedMs = timestampMs;
      unawaited(
        widget.captureService.seekVideo(_webcamTextureId!, timestampMs),
      );
    }
    if (_textureId != null) {
      await widget.captureService.seekVideo(_textureId!, timestampMs);
      return;
    }
    if (_extractingPreview) return;
    _extractingPreview = true;
    try {
      final tempDir = Directory.systemTemp;
      final outPath =
          '${tempDir.path}/snipsnap_vframe_${widget.capture.id}.png';
      final extracted = await widget.captureService.extractVideoFrame(
        videoPath: widget.capture.filePath,
        timestampMs: timestampMs,
        targetPath: outPath,
      );
      if (mounted && extracted != null) {
        await FileImage(File(extracted)).evict();
        setState(() {
          _previewFramePath = extracted;
        });
      }
    } finally {
      _extractingPreview = false;
    }
  }

  String _formatDuration(int ms) {
    final totalSecs = (ms / 1000).floor().clamp(0, 359999);
    final mins = (totalSecs ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSecs % 60).toString().padLeft(2, '0');
    final tenths = ((ms % 1000) ~/ 100).clamp(0, 9);
    return '$mins:$secs.$tenths';
  }

  Future<void> _handleGrabFrame() async {
    if (_isGrabbingFrame) return;
    _stopPlayback();
    setState(() => _isGrabbingFrame = true);
    try {
      await widget.onGrabFrameAsScreenshot(_currentMs);
    } finally {
      if (mounted) setState(() => _isGrabbingFrame = false);
    }
  }

  Future<void> _handleApplyTrim() async {
    if (_isTrimming) return;
    _stopPlayback();
    final start = _trimStartMs.round();
    final end = _trimEndMs.round();
    if (end - start < 200) return;
    setState(() => _isTrimming = true);
    try {
      await widget.onTrimVideo(start, end);
      if (mounted) {
        setState(() => _showTrimControls = false);
      }
    } finally {
      if (mounted) setState(() => _isTrimming = false);
    }
  }

  Future<void> _handleCutSelection() async {
    if (_isCutting || widget.onCutVideo == null) return;
    _stopPlayback();
    final start = _trimStartMs.round();
    final end = _trimEndMs.round();
    if (end - start < 200) return;
    setState(() => _isCutting = true);
    try {
      await widget.onCutVideo!(start, end);
      if (mounted) {
        setState(() => _showTrimControls = false);
      }
    } finally {
      if (mounted) setState(() => _isCutting = false);
    }
  }

  // Gene - Dec, 26, 2026: keep old _handleSaveTrimmedCopy and _handleExportGif commented out; route Studio exports when wired
  // Future<void> _handleSaveTrimmedCopy() async {
  //   if (_isSavingCopy || widget.onSaveTrimmedCopy == null) return;
  //   _stopPlayback();
  //   final start = _trimStartMs.round();
  //   final end = _trimEndMs.round();
  //   if (end - start < 200) return;
  //   setState(() => _isSavingCopy = true);
  //   try {
  //     await widget.onSaveTrimmedCopy!(start, end);
  //   } finally {
  //     if (mounted) setState(() => _isSavingCopy = false);
  //   }
  // }
  //
  // Future<void> _handleExportGif({required bool copyToClipboard}) async {
  //   if (_isExportingGif || widget.onExportGif == null) return;
  //   _stopPlayback();
  //   final start = _gifSelectionOnly ? _trimStartMs.round() : 0;
  //   final end = _gifSelectionOnly ? _trimEndMs.round() : _totalDurationMs;
  //   if (end - start < 200) return;
  //   setState(() => _isExportingGif = true);
  //   try {
  //     await widget.onExportGif!(
  //       startMs: start,
  //       endMs: end,
  //       fps: _gifFps,
  //       maxWidth: _gifMaxWidth,
  //       copyToClipboard: copyToClipboard,
  //     );
  //   } finally {
  //     if (mounted) setState(() => _isExportingGif = false);
  //   }
  // }
  Future<void> _handleSaveTrimmedCopy() async {
    if (_isSavingCopy || widget.onSaveTrimmedCopy == null) return;
    _stopPlayback();
    final start = _trimStartMs.round();
    final end = _trimEndMs.round();
    if (end - start < 200) return;
    setState(() => _isSavingCopy = true);
    try {
      await widget.onSaveTrimmedCopy!(start, end);
    } finally {
      if (mounted) setState(() => _isSavingCopy = false);
    }
  }

  Future<void> _handleSaveStudioCopy({required bool bakeStudio}) async {
    if (_isSavingCopy || widget.onSaveStudioCopy == null) return;
    _stopPlayback();
    final start = _trimStartMs.round();
    final end = _trimEndMs.round();
    if (end - start < 200) return;
    setState(() => _isSavingCopy = true);
    try {
      await widget.onSaveStudioCopy!(start, end, bakeStudio: bakeStudio);
    } finally {
      if (mounted) setState(() => _isSavingCopy = false);
    }
  }

  Future<void> _handleExportGif({
    required bool copyToClipboard,
    required bool hasStudio,
  }) async {
    if (_isExportingGif ||
        (widget.onExportStudioGif == null && widget.onExportGif == null)) {
      return;
    }
    _stopPlayback();
    final start = _gifSelectionOnly ? _trimStartMs.round() : 0;
    final end = _gifSelectionOnly ? _trimEndMs.round() : _totalDurationMs;
    if (end - start < 200) return;
    setState(() => _isExportingGif = true);
    try {
      if (widget.onExportStudioGif != null) {
        await widget.onExportStudioGif!(
          start,
          end,
          _gifFps,
          _gifMaxWidth,
          bakeStudio: hasStudio,
        );
      } else {
        await widget.onExportGif!(
          startMs: start,
          endMs: end,
          fps: _gifFps,
          maxWidth: _gifMaxWidth,
          copyToClipboard: copyToClipboard,
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingGif = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final hasPreview =
        _previewFramePath != null && File(_previewFramePath!).existsSync();
    final displayW = _nativeWidth > 0 ? _nativeWidth : widget.capture.width;
    final displayH = _nativeHeight > 0 ? _nativeHeight : widget.capture.height;
    // Gene - Dec, 26, 2026: check active studio effects including webcam track, export lock, and zoom refocus state
    // final hasStudio = VideoStudioExportService.hasStudioEffects(
    //   widget.framing,
    //   widget.studioConfig,
    // );
    final hasStudio = VideoStudioExportService.hasStudioEffects(
      widget.framing,
      widget.studioConfig,
      hasWebcamTrack: _hasWebcamTrack,
    );
    final isExporting = widget.exportProgress != null;
    final canRefocus =
        widget.selectedZoomSegmentId != null &&
        widget.onStudioConfigChanged != null &&
        widget.studioConfig.zoomSegments.any(
          (s) => s.id == widget.selectedZoomSegmentId,
        );
    // Gene - Dec, 26, 2026: aspect ratio is now handled inside VideoStudioViewport
    // final aspect = (displayW > 0 && displayH > 0)
    //     ? displayW / displayH
    //     : 16 / 9;

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.space) {
            _togglePlay();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _stopPlayback();
            _seekTo(_currentMs - 33);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _stopPlayback();
            _seekTo(_currentMs + 33);
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: ColoredBox(
        color: t.canvas,
        child: Column(
          children: [
            // Top Video Info & Quick Actions Bar
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: t.surface,
                border: Border(
                  bottom: BorderSide(color: t.border, width: t.hairline),
                ),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  // Gene - Dec, 26, 2026: use Wrap instead of Row so badge and title wrap on narrow viewports
                  // Row(
                  //   mainAxisSize: MainAxisSize.min,
                  //   children: [
                  //     Container(
                  //       padding: const EdgeInsets.symmetric(
                  //         horizontal: 8,
                  //         vertical: 4,
                  //       ),
                  //       decoration: t.controlDecoration(
                  //         active: true,
                  //         exclusive: false,
                  //       ),
                  //       child: Row(
                  //         mainAxisSize: MainAxisSize.min,
                  //         children: [
                  //           Icon(
                  //             Icons.videocam_rounded,
                  //             size: 15,
                  //             color: t.ink,
                  //           ),
                  //           const SizedBox(width: 6),
                  //           Text(
                  //             'MP4 VIDEO • $displayW×$displayH',
                  //             style: TextStyle(
                  //               fontSize: 11.5,
                  //               fontWeight: FontWeight.w600,
                  //               color: t.ink,
                  //             ),
                  //           ),
                  //         ],
                  //       ),
                  //     ),
                  //     const SizedBox(width: 10),
                  //     ConstrainedBox(
                  //       constraints: const BoxConstraints(maxWidth: 260),
                  //       child: Text(
                  //         widget.capture.title,
                  //         maxLines: 1,
                  //         overflow: TextOverflow.ellipsis,
                  //         style: TextStyle(
                  //           fontSize: 13,
                  //           fontWeight: FontWeight.w600,
                  //           color: t.ink,
                  //         ),
                  //       ),
                  //     ),
                  //   ],
                  // ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: t.controlDecoration(
                          active: true,
                          exclusive: false,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.videocam_rounded,
                              size: 15,
                              color: t.ink,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'MP4 VIDEO • $displayW×$displayH',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: t.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 260),
                        child: Text(
                          widget.capture.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: t.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  // Gene - Dec, 26, 2026: keep old top action buttons commented out; add Studio toggle and Studio/Raw MP4 actions
                  // Wrap(
                  //   spacing: 8,
                  //   runSpacing: 6,
                  //   children: [
                  //     _ActionButton(
                  //       key: const ValueKey('video-grab-frame-btn'),
                  //       icon: Icons.add_a_photo_outlined,
                  //       label: _isGrabbingFrame
                  //           ? 'Grabbing…'
                  //           : 'Grab Frame as Screenshot',
                  //       primary: true,
                  //       onTap: _isGrabbingFrame ? null : _handleGrabFrame,
                  //     ),
                  //     _ActionButton(
                  //       key: const ValueKey('video-toggle-trim-btn'),
                  //       icon: Icons.content_cut_rounded,
                  //       label: 'Trim',
                  //       active: _showTrimControls,
                  //       onTap: () => setState(() {
                  //         _showTrimControls = !_showTrimControls;
                  //         if (_showTrimControls) _showGifControls = false;
                  //       }),
                  //     ),
                  //     if (widget.canRestoreOriginal &&
                  //         widget.onRestoreOriginal != null)
                  //       _ActionButton(
                  //         key: const ValueKey('video-restore-original-btn'),
                  //         icon: Icons.undo_rounded,
                  //         label: 'Undo Edit',
                  //         onTap: () => unawaited(widget.onRestoreOriginal!()),
                  //       ),
                  //     if (widget.onExportGif != null)
                  //       _ActionButton(
                  //         key: const ValueKey('video-toggle-gif-btn'),
                  //         icon: Icons.gif_box_outlined,
                  //         label: 'Export GIF',
                  //         active: _showGifControls,
                  //         onTap: () => setState(() {
                  //           _showGifControls = !_showGifControls;
                  //           if (_showGifControls) _showTrimControls = false;
                  //         }),
                  //       ),
                  //     _ActionButton(
                  //       key: const ValueKey('video-copy-btn'),
                  //       icon: Icons.copy_rounded,
                  //       label: 'Copy MP4',
                  //       onTap: widget.onCopyVideo,
                  //     ),
                  //     _ActionButton(
                  //       key: const ValueKey('video-save-as-btn'),
                  //       icon: Icons.download_rounded,
                  //       label: 'Save MP4 As…',
                  //       onTap: widget.onSaveVideoAs,
                  //     ),
                  //     _ActionButton(
                  //       key: const ValueKey('video-reveal-btn'),
                  //       icon: Icons.folder_open_rounded,
                  //       label: 'Folder',
                  //       onTap: widget.onRevealInFolder,
                  //     ),
                  //   ],
                  // ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _ActionButton(
                        key: const ValueKey('video-grab-frame-btn'),
                        icon: Icons.add_a_photo_outlined,
                        label: _isGrabbingFrame
                            ? 'Grabbing…'
                            : 'Grab Frame as Screenshot',
                        primary: true,
                        onTap: _isGrabbingFrame ? null : _handleGrabFrame,
                      ),
                      _ActionButton(
                        key: const ValueKey('video-toggle-trim-btn'),
                        icon: Icons.content_cut_rounded,
                        label: 'Trim',
                        active: _showTrimControls,
                        onTap: () => setState(() {
                          _showTrimControls = !_showTrimControls;
                          if (_showTrimControls) _showGifControls = false;
                        }),
                      ),
                      if (widget.canRestoreOriginal &&
                          widget.onRestoreOriginal != null)
                        _ActionButton(
                          key: const ValueKey('video-restore-original-btn'),
                          icon: Icons.undo_rounded,
                          label: 'Undo Edit',
                          onTap: () => unawaited(widget.onRestoreOriginal!()),
                        ),
                      if (widget.onExportGif != null ||
                          widget.onExportStudioGif != null)
                        _ActionButton(
                          key: const ValueKey('video-toggle-gif-btn'),
                          icon: Icons.gif_box_outlined,
                          label: 'Export GIF',
                          active: _showGifControls,
                          onTap: () => setState(() {
                            _showGifControls = !_showGifControls;
                            if (_showGifControls) _showTrimControls = false;
                          }),
                        ),
                      if (widget.onToggleStudioPanel != null)
                        _ActionButton(
                          key: const Key('video-studio-drawer-toggle'),
                          icon: widget.isStudioPanelOpen
                              ? Icons.auto_awesome_rounded
                              : Icons.auto_awesome_outlined,
                          label: 'Studio',
                          active: widget.isStudioPanelOpen,
                          onTap: widget.onToggleStudioPanel,
                        ),
                      if (widget.onSaveStudioCopy != null && hasStudio) ...[
                        _ActionButton(
                          key: const ValueKey('video-export-studio-mp4'),
                          icon: Icons.movie_filter_outlined,
                          label: _isSavingCopy
                              ? 'Exporting…'
                              : 'Export Studio MP4',
                          primary: true,
                          onTap: (_isSavingCopy || isExporting)
                              ? null
                              : () => _handleSaveStudioCopy(bakeStudio: true),
                        ),
                        _ActionButton(
                          key: const Key('video-export-raw-mp4'),
                          icon: Icons.library_add_outlined,
                          label: 'Raw MP4',
                          onTap: (_isSavingCopy || isExporting)
                              ? null
                              : () => _handleSaveStudioCopy(bakeStudio: false),
                        ),
                      ],
                      _ActionButton(
                        key: const ValueKey('video-copy-btn'),
                        icon: Icons.copy_rounded,
                        label: 'Copy MP4',
                        onTap: isExporting ? null : widget.onCopyVideo,
                      ),
                      _ActionButton(
                        key: const ValueKey('video-save-as-btn'),
                        icon: Icons.download_rounded,
                        label: 'Save MP4 As…',
                        onTap: isExporting ? null : widget.onSaveVideoAs,
                      ),
                      _ActionButton(
                        key: const ValueKey('video-reveal-btn'),
                        icon: Icons.folder_open_rounded,
                        label: 'Folder',
                        onTap: widget.onRevealInFolder,
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Gene - Dec, 26, 2026: wrap video stage in VideoStudioViewport for framing, zoom, and keystroke HUD
            // Expanded(
            //   child: Center(
            //     child: Padding(
            //       padding: const EdgeInsets.all(24),
            //       child: GestureDetector(
            //         onTap: () {
            //           _focusNode.requestFocus();
            //           _togglePlay();
            //         },
            //         child: Container(
            //           decoration: BoxDecoration(
            //             color: t.surface,
            //             borderRadius: BorderRadius.circular(t.radius),
            //             border: Border.all(color: t.border, width: t.hairline),
            //           ),
            //           clipBehavior: Clip.antiAlias,
            //           child: Stack(
            //             alignment: Alignment.center,
            //             children: [
            //               if (_textureId != null)
            //                 AspectRatio(
            //                   aspectRatio: aspect,
            //                   child: Texture(textureId: _textureId!),
            //                 )
            //               else if (hasPreview)
            //                 Image.file(
            //                   File(_previewFramePath!),
            //                   fit: BoxFit.contain,
            //                   gaplessPlayback: true,
            //                 )
            //               else
            //                 SizedBox(
            //                   width: 560,
            //                   height: 340,
            //                   child: Column(
            //                     mainAxisAlignment: MainAxisAlignment.center,
            //                     children: [
            //                       Icon(
            //                         Icons.movie_creation_outlined,
            //                         size: 56,
            //                         color: t.inkMuted,
            //                       ),
            //                       const SizedBox(height: 12),
            //                       Text(
            //                         widget.capture.title,
            //                         style: TextStyle(
            //                           fontSize: 15,
            //                           fontWeight: FontWeight.w600,
            //                           color: t.ink,
            //                         ),
            //                       ),
            //                       const SizedBox(height: 4),
            //                       Text(
            //                         '$displayW×$displayH • ${_formatDuration(_totalDurationMs)}',
            //                         style: TextStyle(
            //                           fontSize: 12,
            //                           color: t.inkMuted,
            //                         ),
            //                       ),
            //                     ],
            //                   ),
            //                 ),
            //               if (!_isPlaying)
            //                 Container(
            //                   width: 60,
            //                   height: 60,
            //                   decoration: BoxDecoration(
            //                     color: t.activeFill,
            //                     shape: BoxShape.circle,
            //                     border: Border.all(
            //                       color: t.onActive,
            //                       width: t.activeBorderWidth,
            //                     ),
            //                   ),
            //                   child: Icon(
            //                     Icons.play_arrow_rounded,
            //                     size: 34,
            //                     color: t.onActive,
            //                   ),
            //                 ),
            //             ],
            //           ),
            //         ),
            //       ),
            //     ),
            //   ),
            // ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: canRefocus
                            ? null
                            : () {
                                _focusNode.requestFocus();
                                _togglePlay();
                              },
                        child: VideoStudioViewport(
                          videoChild: _textureId != null
                              ? Texture(textureId: _textureId!)
                              : hasPreview
                              ? Image.file(
                                  File(_previewFramePath!),
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                )
                              : ColoredBox(
                                  color: t.surface,
                                  child: Center(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.movie_creation_outlined,
                                              size: 56,
                                              color: t.inkMuted,
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              widget.capture.title,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w600,
                                                color: t.ink,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              '$displayW×$displayH • ${_formatDuration(_totalDurationMs)}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: t.inkMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                          videoSize: Size(
                            displayW > 0 ? displayW.toDouble() : 1280.0,
                            displayH > 0 ? displayH.toDouble() : 720.0,
                          ),
                          // Gene - Dec, 26, 2026: pass companion webcam texture and native size to viewport
                          webcamChild: _webcamTextureId != null
                              ? Texture(textureId: _webcamTextureId!)
                              : null,
                          webcamSize: _webcamNativeSize,
                          framing: widget.framing,
                          backdropImage: widget.backdropImage,
                          autoEdgeColor: widget.autoEdgeColor,
                          studioConfig: widget.studioConfig,
                          positionMs: _currentMs,
                          selectedZoomSegmentId: widget.selectedZoomSegmentId,
                          onRefocusSelectedZoom:
                              widget.onStudioConfigChanged != null
                              ? _handleRefocusSelectedZoom
                              : null,
                        ),
                      ),
                    ),
                    if (!_isPlaying && !canRefocus)
                      IgnorePointer(
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: t.activeFill,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: t.onActive,
                              width: t.activeBorderWidth,
                            ),
                          ),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 34,
                            color: t.onActive,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Optional Trim & Cut Range Bar (Snagit in-place Cut + Trim + Save Copy)
            if (_showTrimControls)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: t.surfaceRaised,
                  border: Border(
                    top: BorderSide(color: t.border, width: t.hairline),
                  ),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.content_cut_rounded, size: 16, color: t.ink),
                        const SizedBox(width: 8),
                        Text(
                          'Selection: ${_formatDuration(_trimStartMs.round())} – ${_formatDuration(_trimEndMs.round())}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: t.ink,
                          ),
                        ),
                      ],
                    ),
                    // Gene - Dec, 26, 2026: constrain RangeSlider width for narrow viewports and disable export actions while exporting
                    // SizedBox(
                    //   width: 320,
                    //   child: RangeSlider(
                    //     values: RangeValues(
                    //       _trimStartMs.clamp(0, _totalDurationMs.toDouble()),
                    //       _trimEndMs.clamp(0, _totalDurationMs.toDouble()),
                    //     ),
                    //     min: 0,
                    //     max: _totalDurationMs.toDouble(),
                    //     activeColor: t.ink,
                    //     inactiveColor: t.border,
                    //     onChanged: (values) {
                    //       if (values.end - values.start < 200) return;
                    //       _stopPlayback();
                    //       setState(() {
                    //         _trimStartMs = values.start;
                    //         _trimEndMs = values.end;
                    //         _currentMs = _currentMs.clamp(
                    //           _trimStartMs.round(),
                    //           _trimEndMs.round(),
                    //         );
                    //       });
                    //       unawaited(_requestPreviewFrame(_currentMs));
                    //     },
                    //   ),
                    // ),
                    // if (widget.onCutVideo != null)
                    //   _ActionButton(
                    //     key: const ValueKey('video-cut-selection-btn'),
                    //     icon: Icons.auto_fix_off_rounded,
                    //     label: _isCutting ? 'Cutting…' : 'Cut Selection',
                    //     onTap: _isCutting ? null : _handleCutSelection,
                    //   ),
                    // _ActionButton(
                    //   key: const ValueKey('video-apply-trim-btn'),
                    //   icon: Icons.check_rounded,
                    //   label: _isTrimming ? 'Trimming…' : 'Save Trimmed Clip',
                    //   primary: true,
                    //   onTap: _isTrimming ? null : _handleApplyTrim,
                    // ),
                    // if (widget.onSaveTrimmedCopy != null)
                    //   _ActionButton(
                    //     key: const ValueKey('video-save-copy-btn'),
                    //     icon: Icons.library_add_outlined,
                    //     label: _isSavingCopy ? 'Saving…' : 'Save Copy',
                    //     onTap: _isSavingCopy ? null : _handleSaveTrimmedCopy,
                    //   ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: RangeSlider(
                        values: RangeValues(
                          _trimStartMs.clamp(0, _totalDurationMs.toDouble()),
                          _trimEndMs.clamp(0, _totalDurationMs.toDouble()),
                        ),
                        min: 0,
                        max: _totalDurationMs.toDouble(),
                        activeColor: t.ink,
                        inactiveColor: t.border,
                        onChanged: (values) {
                          if (values.end - values.start < 200) return;
                          _stopPlayback();
                          setState(() {
                            _trimStartMs = values.start;
                            _trimEndMs = values.end;
                            _currentMs = _currentMs.clamp(
                              _trimStartMs.round(),
                              _trimEndMs.round(),
                            );
                          });
                          _notifyPositionChanged(_currentMs, force: true);
                          unawaited(_requestPreviewFrame(_currentMs));
                        },
                      ),
                    ),
                    if (widget.onCutVideo != null)
                      _ActionButton(
                        key: const ValueKey('video-cut-selection-btn'),
                        icon: Icons.auto_fix_off_rounded,
                        label: _isCutting ? 'Cutting…' : 'Cut Selection',
                        onTap: (_isCutting || isExporting)
                            ? null
                            : _handleCutSelection,
                      ),
                    _ActionButton(
                      key: const ValueKey('video-apply-trim-btn'),
                      icon: Icons.check_rounded,
                      label: _isTrimming ? 'Trimming…' : 'Save Trimmed Clip',
                      primary: true,
                      onTap: (_isTrimming || isExporting)
                          ? null
                          : _handleApplyTrim,
                    ),
                    if (widget.onSaveStudioCopy != null && !hasStudio)
                      _ActionButton(
                        key: const ValueKey('video-save-copy-btn'),
                        icon: Icons.library_add_outlined,
                        label: _isSavingCopy ? 'Saving…' : 'Save Copy',
                        onTap: (_isSavingCopy || isExporting)
                            ? null
                            : () => _handleSaveStudioCopy(bakeStudio: false),
                      )
                    else if (widget.onSaveStudioCopy == null &&
                        widget.onSaveTrimmedCopy != null)
                      _ActionButton(
                        key: const ValueKey('video-save-copy-btn'),
                        icon: Icons.library_add_outlined,
                        label: _isSavingCopy ? 'Saving…' : 'Save Copy',
                        onTap: (_isSavingCopy || isExporting)
                            ? null
                            : _handleSaveTrimmedCopy,
                      ),
                  ],
                ),
              ),

            // Optional Animated GIF Export Bar
            // Gene - Dec, 26, 2026: support Studio GIF export callback, export lock, inline progress strip, ZoomTrack, and responsive transport bar
            // if (_showGifControls && widget.onExportGif != null)
            //   Container(
            //     padding: const EdgeInsets.symmetric(
            //       horizontal: 20,
            //       vertical: 10,
            //     ),
            //     decoration: BoxDecoration(
            //       color: t.surfaceRaised,
            //       border: Border(
            //         top: BorderSide(color: t.border, width: t.hairline),
            //       ),
            //     ),
            //     child: Wrap(
            //       spacing: 10,
            //       runSpacing: 8,
            //       crossAxisAlignment: WrapCrossAlignment.center,
            //       children: [
            //         Row(
            //           mainAxisSize: MainAxisSize.min,
            //           children: [
            //             Icon(Icons.gif_box_outlined, size: 16, color: t.ink),
            //             const SizedBox(width: 6),
            //             Text(
            //               'Animated GIF:',
            //               style: TextStyle(
            //                 fontSize: 12,
            //                 fontWeight: FontWeight.w600,
            //                 color: t.ink,
            //               ),
            //             ),
            //           ],
            //         ),
            //         for (final fpsOpt in const [10, 15, 20])
            //           _SmallChoiceChip(
            //             label: '$fpsOpt FPS',
            //             selected: _gifFps == fpsOpt,
            //             onTap: () => setState(() => _gifFps = fpsOpt),
            //           ),
            //         for (final resOpt in const [
            //           (label: 'Original', width: 0),
            //           (label: '720p', width: 720),
            //           (label: '480p', width: 480),
            //         ])
            //           _SmallChoiceChip(
            //             label: resOpt.label,
            //             selected: _gifMaxWidth == resOpt.width,
            //             onTap: () =>
            //                 setState(() => _gifMaxWidth = resOpt.width),
            //           ),
            //         _SmallChoiceChip(
            //           label: _gifSelectionOnly
            //               ? 'Selected Range'
            //               : 'Full Video',
            //           selected: _gifSelectionOnly,
            //           onTap: () => setState(
            //             () => _gifSelectionOnly = !_gifSelectionOnly,
            //           ),
            //         ),
            //         _ActionButton(
            //           key: const ValueKey('video-export-gif-copy-btn'),
            //           icon: Icons.copy_rounded,
            //           label: _isExportingGif ? 'Exporting…' : 'Copy GIF',
            //           onTap: _isExportingGif
            //               ? null
            //               : () => _handleExportGif(copyToClipboard: true),
            //         ),
            //         _ActionButton(
            //           key: const ValueKey('video-export-gif-save-btn'),
            //           icon: Icons.download_rounded,
            //           label: _isExportingGif ? 'Exporting…' : 'Save GIF As…',
            //           primary: true,
            //           onTap: _isExportingGif
            //               ? null
            //               : () => _handleExportGif(copyToClipboard: false),
            //         ),
            //       ],
            //     ),
            //   ),
            //
            // // Bottom Transport & Scrubbing Controls
            // Container(
            //   padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            //   decoration: BoxDecoration(
            //     color: t.surface,
            //     border: Border(
            //       top: BorderSide(color: t.border, width: t.hairline),
            //     ),
            //   ),
            //   child: Row(
            //     children: [
            //       IconButton(
            //         key: const ValueKey('video-step-back-btn'),
            //         onPressed: () {
            //           _stopPlayback();
            //           _seekTo(_currentMs - 33);
            //         },
            //         tooltip: 'Previous Frame (←)',
            //         icon: Icon(
            //           Icons.skip_previous_rounded,
            //           size: 18,
            //           color: t.ink,
            //         ),
            //       ),
            //       IconButton(
            //         key: const ValueKey('video-play-pause-btn'),
            //         onPressed: _togglePlay,
            //         tooltip: _isPlaying ? 'Pause (Space)' : 'Play (Space)',
            //         icon: Icon(
            //           _isPlaying
            //               ? Icons.pause_rounded
            //               : Icons.play_arrow_rounded,
            //           color: t.ink,
            //         ),
            //       ),
            //       IconButton(
            //         key: const ValueKey('video-step-forward-btn'),
            //         onPressed: () {
            //           _stopPlayback();
            //           _seekTo(_currentMs + 33);
            //         },
            //         tooltip: 'Next Frame (→)',
            //         icon: Icon(Icons.skip_next_rounded, size: 18, color: t.ink),
            //       ),
            //       const SizedBox(width: 4),
            //       Text(
            //         _formatDuration(_currentMs),
            //         style: TextStyle(
            //           fontSize: 12,
            //           fontFeatures: const [FontFeature.tabularFigures()],
            //           fontWeight: FontWeight.w600,
            //           color: t.ink,
            //         ),
            //       ),
            //       const SizedBox(width: 8),
            //       Expanded(
            //         child: Slider(
            //           key: const ValueKey('video-scrub-slider'),
            //           value: _currentMs.toDouble().clamp(
            //             0,
            //             _totalDurationMs.toDouble(),
            //           ),
            //           min: 0,
            //           max: _totalDurationMs.toDouble(),
            //           activeColor: t.ink,
            //           inactiveColor: t.border,
            //           onChanged: (value) {
            //             _stopPlayback();
            //             _seekTo(value.round());
            //           },
            //         ),
            //       ),
            //       const SizedBox(width: 8),
            //       Text(
            //         _formatDuration(_totalDurationMs),
            //         style: TextStyle(
            //           fontSize: 12,
            //           fontFeatures: const [FontFeature.tabularFigures()],
            //           color: t.inkMuted,
            //         ),
            //       ),
            //       if (_nativeHasAudio) ...[
            //         const SizedBox(width: 10),
            //         IconButton(
            //           key: const ValueKey('video-mute-btn'),
            //           onPressed: () {
            //             setState(() => _isMuted = !_isMuted);
            //             if (_textureId != null) {
            //               unawaited(
            //                 widget.captureService.setVideoMuted(
            //                   _textureId!,
            //                   _isMuted,
            //                 ),
            //               );
            //             }
            //           },
            //           tooltip: _isMuted ? 'Unmute Audio' : 'Mute Audio',
            //           icon: Icon(
            //             _isMuted || _volume == 0
            //                 ? Icons.volume_off_rounded
            //                 : Icons.volume_up_rounded,
            //             size: 18,
            //             color: t.ink,
            //           ),
            //         ),
            //         SizedBox(
            //           width: 72,
            //           child: Slider(
            //             key: const ValueKey('video-volume-slider'),
            //             value: _isMuted ? 0.0 : _volume,
            //             min: 0.0,
            //             max: 1.0,
            //             activeColor: t.ink,
            //             inactiveColor: t.border,
            //             onChanged: (v) {
            //               setState(() {
            //                 _volume = v;
            //                 _isMuted = v == 0;
            //               });
            //               if (_textureId != null) {
            //                 unawaited(
            //                   widget.captureService.setVideoMuted(
            //                     _textureId!,
            //                     _isMuted,
            //                   ),
            //                 );
            //                 unawaited(
            //                   widget.captureService.setVideoVolume(
            //                     _textureId!,
            //                     v,
            //                   ),
            //                 );
            //               }
            //             },
            //           ),
            //         ),
            //       ],
            //       const SizedBox(width: 10),
            //       // Speed selector
            //       for (final speed in const [0.5, 1.0, 1.5, 2.0]) ...[
            //         Padding(
            //           padding: const EdgeInsets.only(left: 4),
            //           child: InkWell(
            //             borderRadius: BorderRadius.circular(t.radius),
            //             onTap: () {
            //               setState(() => _playbackSpeed = speed);
            //               if (_textureId != null) {
            //                 unawaited(
            //                   widget.captureService.setVideoSpeed(
            //                     _textureId!,
            //                     speed,
            //                   ),
            //                 );
            //               }
            //             },
            //             child: Container(
            //               padding: const EdgeInsets.symmetric(
            //                 horizontal: 7,
            //                 vertical: 4,
            //               ),
            //               decoration: t.controlDecoration(
            //                 active: _playbackSpeed == speed,
            //                 exclusive: true,
            //               ),
            //               child: Text(
            //                 '${speed}x',
            //                 style: TextStyle(
            //                   fontSize: 11,
            //                   fontWeight: FontWeight.w600,
            //                   color: t.controlForeground(
            //                     active: _playbackSpeed == speed,
            //                     exclusive: true,
            //                   ),
            //                 ),
            //               ),
            //             ),
            //           ),
            //         ),
            //       ],
            //     ],
            //   ),
            // ),
            if (_showGifControls &&
                (widget.onExportGif != null ||
                    widget.onExportStudioGif != null))
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: t.surfaceRaised,
                  border: Border(
                    top: BorderSide(color: t.border, width: t.hairline),
                  ),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.gif_box_outlined, size: 16, color: t.ink),
                        const SizedBox(width: 6),
                        Text(
                          'Animated GIF:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: t.ink,
                          ),
                        ),
                      ],
                    ),
                    for (final fpsOpt in const [10, 15, 20])
                      _SmallChoiceChip(
                        label: '$fpsOpt FPS',
                        selected: _gifFps == fpsOpt,
                        onTap: () => setState(() => _gifFps = fpsOpt),
                      ),
                    for (final resOpt in const [
                      (label: 'Original', width: 0),
                      (label: '720p', width: 720),
                      (label: '480p', width: 480),
                    ])
                      _SmallChoiceChip(
                        label: resOpt.label,
                        selected: _gifMaxWidth == resOpt.width,
                        onTap: () =>
                            setState(() => _gifMaxWidth = resOpt.width),
                      ),
                    _SmallChoiceChip(
                      label: _gifSelectionOnly
                          ? 'Selected Range'
                          : 'Full Video',
                      selected: _gifSelectionOnly,
                      onTap: () => setState(
                        () => _gifSelectionOnly = !_gifSelectionOnly,
                      ),
                    ),
                    if (widget.onExportGif != null &&
                        widget.onExportStudioGif == null)
                      _ActionButton(
                        key: const ValueKey('video-export-gif-copy-btn'),
                        icon: Icons.copy_rounded,
                        label: _isExportingGif ? 'Exporting…' : 'Copy GIF',
                        onTap: (_isExportingGif || isExporting)
                            ? null
                            : () => _handleExportGif(
                                copyToClipboard: true,
                                hasStudio: hasStudio,
                              ),
                      ),
                    _ActionButton(
                      key: const ValueKey('video-export-gif-save-btn'),
                      icon: Icons.download_rounded,
                      label: _isExportingGif ? 'Exporting…' : 'Save GIF As…',
                      primary: true,
                      onTap: (_isExportingGif || isExporting)
                          ? null
                          : () => _handleExportGif(
                              copyToClipboard: false,
                              hasStudio: hasStudio,
                            ),
                    ),
                  ],
                ),
              ),

            if (widget.exportProgress != null)
              Builder(
                builder: (context) {
                  final rawProgress = widget.exportProgress!;
                  final progress = rawProgress.isFinite
                      ? rawProgress.clamp(0.0, 1.0)
                      : 0.0;
                  return Container(
                    key: const Key('video-studio-export-progress-bar'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: t.surfaceRaised,
                      border: Border(
                        top: BorderSide(color: t.border, width: t.hairline),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: progress,
                              color: t.ink,
                              backgroundColor: t.border,
                              minHeight: 6,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'Exporting ${(progress * 100).round()}%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: t.ink,
                          ),
                        ),
                        const SizedBox(width: 10),
                        _ActionButton(
                          key: const Key('video-studio-cancel-export'),
                          icon: Icons.close_rounded,
                          label: 'Cancel',
                          onTap: widget.onCancelExport,
                        ),
                      ],
                    ),
                  );
                },
              ),

            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: t.surface,
                border: Border(
                  top: BorderSide(color: t.border, width: t.hairline),
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isNarrow = constraints.maxWidth < 680;
                  final stepBackBtn = IconButton(
                    key: const ValueKey('video-step-back-btn'),
                    onPressed: () {
                      _stopPlayback();
                      _seekTo(_currentMs - 33);
                    },
                    tooltip: 'Previous Frame (←)',
                    icon: Icon(
                      Icons.skip_previous_rounded,
                      size: 18,
                      color: t.ink,
                    ),
                  );
                  final playPauseBtn = IconButton(
                    key: const ValueKey('video-play-pause-btn'),
                    onPressed: _togglePlay,
                    tooltip: _isPlaying ? 'Pause (Space)' : 'Play (Space)',
                    icon: Icon(
                      _isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: t.ink,
                    ),
                  );
                  final stepForwardBtn = IconButton(
                    key: const ValueKey('video-step-forward-btn'),
                    onPressed: () {
                      _stopPlayback();
                      _seekTo(_currentMs + 33);
                    },
                    tooltip: 'Next Frame (→)',
                    icon: Icon(Icons.skip_next_rounded, size: 18, color: t.ink),
                  );
                  final currentLabel = Text(
                    _formatDuration(_currentMs),
                    style: TextStyle(
                      fontSize: 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: FontWeight.w600,
                      color: t.ink,
                    ),
                  );
                  final scrubSlider = Slider(
                    key: const ValueKey('video-scrub-slider'),
                    value: _currentMs.toDouble().clamp(
                      0,
                      _totalDurationMs.toDouble(),
                    ),
                    min: 0,
                    max: math.max(1.0, _totalDurationMs.toDouble()),
                    activeColor: t.ink,
                    inactiveColor: t.border,
                    onChanged: (value) {
                      _stopPlayback();
                      _seekTo(value.round());
                    },
                  );
                  final totalLabel = Text(
                    _formatDuration(_totalDurationMs),
                    style: TextStyle(
                      fontSize: 12,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: t.inkMuted,
                    ),
                  );
                  final muteBtn = IconButton(
                    key: const ValueKey('video-mute-btn'),
                    onPressed: () {
                      setState(() => _isMuted = !_isMuted);
                      if (_textureId != null) {
                        unawaited(
                          widget.captureService.setVideoMuted(
                            _textureId!,
                            _isMuted,
                          ),
                        );
                      }
                    },
                    tooltip: _isMuted ? 'Unmute Audio' : 'Mute Audio',
                    icon: Icon(
                      _isMuted || _volume == 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      size: 18,
                      color: t.ink,
                    ),
                  );
                  final volumeSlider = SizedBox(
                    width: 72,
                    child: Slider(
                      key: const ValueKey('video-volume-slider'),
                      value: _isMuted ? 0.0 : _volume,
                      min: 0.0,
                      max: 1.0,
                      activeColor: t.ink,
                      inactiveColor: t.border,
                      onChanged: (v) {
                        setState(() {
                          _volume = v;
                          _isMuted = v == 0;
                        });
                        if (_textureId != null) {
                          unawaited(
                            widget.captureService.setVideoMuted(
                              _textureId!,
                              _isMuted,
                            ),
                          );
                          unawaited(
                            widget.captureService.setVideoVolume(
                              _textureId!,
                              v,
                            ),
                          );
                        }
                      },
                    ),
                  );
                  final speedChips = [
                    for (final speed in const [0.5, 1.0, 1.5, 2.0])
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(t.radius),
                          onTap: () {
                            setState(() => _playbackSpeed = speed);
                            if (_textureId != null) {
                              unawaited(
                                widget.captureService.setVideoSpeed(
                                  _textureId!,
                                  speed,
                                ),
                              );
                            }
                            if (_webcamTextureId != null) {
                              unawaited(
                                widget.captureService.setVideoSpeed(
                                  _webcamTextureId!,
                                  speed,
                                ),
                              );
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            decoration: t.controlDecoration(
                              active: _playbackSpeed == speed,
                              exclusive: true,
                            ),
                            child: Text(
                              '${speed}x',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: t.controlForeground(
                                  active: _playbackSpeed == speed,
                                  exclusive: true,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ];

                  final zoomTrack = widget.onStudioConfigChanged != null
                      ? VideoZoomTrack(
                          durationMs: _totalDurationMs,
                          positionMs: _currentMs,
                          studioConfig: widget.studioConfig,
                          selectedSegmentId: widget.selectedZoomSegmentId,
                          onSelectSegment: widget.onSelectZoomSegment ?? (_) {},
                          onConfigChanged: widget.onStudioConfigChanged!,
                          onSeek: (targetMs) {
                            _stopPlayback();
                            _seekTo(targetMs);
                          },
                        )
                      : null;

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isNarrow)
                        Row(
                          children: [
                            stepBackBtn,
                            playPauseBtn,
                            stepForwardBtn,
                            const SizedBox(width: 4),
                            currentLabel,
                            const SizedBox(width: 8),
                            Expanded(child: scrubSlider),
                            const SizedBox(width: 8),
                            totalLabel,
                            if (_nativeHasAudio) ...[
                              const SizedBox(width: 10),
                              muteBtn,
                              volumeSlider,
                            ],
                            const SizedBox(width: 10),
                            ...speedChips,
                          ],
                        )
                      else
                        Row(
                          children: [
                            currentLabel,
                            const SizedBox(width: 8),
                            Expanded(child: scrubSlider),
                            const SizedBox(width: 8),
                            totalLabel,
                          ],
                        ),
                      if (zoomTrack != null) ...[
                        const SizedBox(height: 8),
                        zoomTrack,
                      ],
                      if (isNarrow) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 4,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                stepBackBtn,
                                playPauseBtn,
                                stepForwardBtn,
                              ],
                            ),
                            if (_nativeHasAudio)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [muteBtn, volumeSlider],
                              ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: speedChips,
                            ),
                          ],
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallChoiceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SmallChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(t.radius),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: t.controlDecoration(active: selected, exclusive: true),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: t.controlForeground(active: selected, exclusive: true),
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final bool active;
  final VoidCallback? onTap;

  const _ActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.active = false,
    this.onTap,
  });

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final isActive = widget.primary || widget.active;
    final enabled = widget.onTap != null;
    final fg = t.controlForeground(
      active: isActive,
      exclusive: widget.primary,
      enabled: enabled,
    );

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: t.controlDecoration(
            active: isActive,
            exclusive: widget.primary,
            hover: _hover,
            enabled: enabled,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
