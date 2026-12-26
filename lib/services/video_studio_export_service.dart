import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models/canvas_framing.dart';
import '../models/video_studio_config.dart';
import '../utils/framing_layout.dart';
import '../views/components/framing_renderer.dart';
import 'capture_service.dart';
import 'render_service.dart';

/// Builds native studio export recipes, pre-renders static framing backdrop
/// plates, and routes video/GIF exports through [CaptureService].
class VideoStudioExportService {
  static final CanvasFraming _unframed = CanvasFraming(
    enabled: false,
    padding: 0,
    inset: 0,
    cornerRadius: 0,
    rimBorderWidth: 0,
    shadowPreset: FramingShadowPreset.none,
    windowChrome: FramingWindowChrome.none,
    aspectRatio: FramingAspectRatio.auto,
  );

  final CaptureService captureService;

  const VideoStudioExportService({required this.captureService});

  /// Whether any framing, zoom, or keystroke HUD studio effects need baking.
  // Gene - Dec, 26, 2026: include optional webcam track in studio effects check
  // static bool hasStudioEffects(
  //   CanvasFraming framing,
  //   VideoStudioConfig studioConfig,
  // ) {
  //   return framing.enabled ||
  //       studioConfig.hasActiveZoom ||
  //       studioConfig.hasActiveKeystrokes;
  // }
  static bool hasStudioEffects(
    CanvasFraming framing,
    VideoStudioConfig studioConfig, {
    bool hasWebcamTrack = false,
  }) {
    return framing.enabled ||
        studioConfig.hasActiveZoom ||
        studioConfig.hasActiveKeystrokes ||
        studioConfig.hasActiveWebcam(hasWebcamTrack);
  }

  /// Clamps [raw] to at least 16px per axis, caps the longest edge at
  /// [maxDimension], and rounds both dimensions to even H.264-compatible sizes.
  static Size alignEvenH264Size(Size raw, {int maxDimension = 3840}) {
    final effectiveMax = math.max(16, (maxDimension ~/ 2) * 2);
    var width = raw.width.isFinite ? math.max(16.0, raw.width) : 16.0;
    var height = raw.height.isFinite ? math.max(16.0, raw.height) : 16.0;

    final maxSide = math.max(width, height);
    if (maxSide > effectiveMax) {
      final scale = effectiveMax / maxSide;
      width *= scale;
      height *= scale;
    }

    final evenWidth = ((width / 2.0).round() * 2).clamp(16, effectiveMax);
    final evenHeight = ((height / 2.0).round() * 2).clamp(16, effectiveMax);
    return Size(evenWidth.toDouble(), evenHeight.toDouble());
  }

  /// Pre-renders the static backdrop, shadow, inset, and window chrome plate
  /// into PNG bytes scaled from [layout.outputSize] to [outputSize].
  Future<Uint8List?> renderBackdropPlatePng({
    required Size outputSize,
    required CanvasFraming framing,
    required FramingLayout layout,
    ui.Image? backdropImage,
    Color? autoEdgeColor,
  }) async {
    final outW = outputSize.width.round();
    final outH = outputSize.height.round();
    if (outW <= 0 || outH <= 0 || layout.outputSize.isEmpty) {
      return null;
    }

    final recorder = ui.PictureRecorder();
    ui.Picture? picture;
    ui.Image? image;
    try {
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      );

      final sx = outW / layout.outputSize.width;
      final sy = outH / layout.outputSize.height;
      canvas.save();
      canvas.scale(sx, sy);

      final layoutRect = Offset.zero & layout.outputSize;
      FramingRenderer.paintBackdrop(
        canvas,
        layoutRect,
        framing,
        backdropImage: backdropImage,
        autoEdgeColor: autoEdgeColor,
        drawTransparencyGrid: false,
      );
      FramingRenderer.paintCardUnderlay(
        canvas,
        layout,
        framing,
        autoEdgeColor: autoEdgeColor,
      );
      canvas.restore();

      picture = recorder.endRecording();
      image = await picture.toImage(outW, outH);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } finally {
      image?.dispose();
      (picture ??= recorder.endRecording()).dispose();
    }
  }

  /// Builds the MethodChannel payload for native studio video or GIF export.
  // Gene - Dec, 26, 2026: add optional webcamPath and webcamConfig fields to export recipe
  // Future<Map<String, dynamic>> buildExportRecipe({
  //   required String videoPath,
  //   required String targetPath,
  //   required int startMs,
  //   required int endMs,
  //   required Size sourceVideoSize,
  //   required CanvasFraming framing,
  //   required VideoStudioConfig studioConfig,
  //   bool isDark = false,
  //   ui.Image? backdropImage,
  //   Color? autoEdgeColor,
  //   int maxDimension = 3840,
  // }) async {
  Future<Map<String, dynamic>> buildExportRecipe({
    required String videoPath,
    required String targetPath,
    required int startMs,
    required int endMs,
    required Size sourceVideoSize,
    required CanvasFraming framing,
    required VideoStudioConfig studioConfig,
    String? webcamPath,
    bool isDark = false,
    ui.Image? backdropImage,
    Color? autoEdgeColor,
    int maxDimension = 3840,
  }) async {
    final effectiveFraming = framing.enabled ? framing : _unframed;
    final layout = FramingLayout.compute(
      imageSize: sourceVideoSize,
      framing: effectiveFraming,
    );
    final outputSize = alignEvenH264Size(
      layout.outputSize,
      maxDimension: maxDimension,
    );

    final sx = layout.outputSize.width > 0
        ? outputSize.width / layout.outputSize.width
        : 1.0;
    final sy = layout.outputSize.height > 0
        ? outputSize.height / layout.outputSize.height
        : 1.0;
    final radiusScale = math.min(sx, sy);

    final videoRectMap = <String, dynamic>{
      'x': layout.contentRect.left * sx,
      'y': layout.contentRect.top * sy,
      'width': layout.contentRect.width * sx,
      'height': layout.contentRect.height * sy,
      'cornerRadius': layout.scaledRadius * radiusScale,
    };

    Uint8List? backdropPngBytes;
    ui.Image? decodedBackdrop;
    try {
      var effectiveBackdrop = backdropImage;
      if (effectiveFraming.enabled &&
          effectiveBackdrop == null &&
          effectiveFraming.backdropKind == FramingBackdropKind.image &&
          effectiveFraming.backgroundImagePath != null) {
        decodedBackdrop = await RenderService.decodeImageFile(
          effectiveFraming.backgroundImagePath!,
        );
        effectiveBackdrop = decodedBackdrop;
      }

      if (effectiveFraming.enabled) {
        backdropPngBytes = await renderBackdropPlatePng(
          outputSize: outputSize,
          framing: effectiveFraming,
          layout: layout,
          backdropImage: effectiveBackdrop,
          autoEdgeColor: autoEdgeColor,
        );
      }
    } finally {
      decodedBackdrop?.dispose();
    }

    // Gene - Dec, 26, 2026: forward webcamPath and webcamConfig when webcam pip is active
    // return <String, dynamic>{
    //   'videoPath': videoPath,
    //   'targetPath': targetPath,
    //   'startMs': startMs,
    //   'endMs': endMs,
    //   'outputWidth': outputSize.width.round(),
    //   'outputHeight': outputSize.height.round(),
    //   'videoRect': videoRectMap,
    //   'backdropPngBytes': ?backdropPngBytes,
    //   'zoomEnabled': studioConfig.hasActiveZoom,
    //   'zoomSegments': studioConfig.zoomSegments.map((s) => s.toJson()).toList(),
    //   'clickEvents': studioConfig.clickEvents.map((c) => c.toJson()).toList(),
    //   'keystrokesEnabled': studioConfig.hasActiveKeystrokes,
    //   'keystrokePosition': studioConfig.keystrokeHudPosition.name,
    //   'keystrokeEvents': studioConfig.keystrokeEvents
    //       .map((k) => k.toJson())
    //       .toList(),
    //   'isDark': isDark,
    // };
    final hasWebcam =
        webcamPath != null &&
        webcamPath.isNotEmpty &&
        studioConfig.webcam.enabled;

    return <String, dynamic>{
      'videoPath': videoPath,
      'targetPath': targetPath,
      'startMs': startMs,
      'endMs': endMs,
      'outputWidth': outputSize.width.round(),
      'outputHeight': outputSize.height.round(),
      'videoRect': videoRectMap,
      'backdropPngBytes': ?backdropPngBytes,
      'zoomEnabled': studioConfig.hasActiveZoom,
      'zoomSegments': studioConfig.zoomSegments.map((s) => s.toJson()).toList(),
      'clickEvents': studioConfig.clickEvents.map((c) => c.toJson()).toList(),
      'keystrokesEnabled': studioConfig.hasActiveKeystrokes,
      'keystrokePosition': studioConfig.keystrokeHudPosition.name,
      'keystrokeEvents': studioConfig.keystrokeEvents
          .map((k) => k.toJson())
          .toList(),
      if (hasWebcam) 'webcamPath': webcamPath,
      if (hasWebcam) 'webcamConfig': studioConfig.webcam.toJson(),
      'isDark': isDark,
    };
  }

  // Gene - Dec, 26, 2026: route webcam-enabled exports through studio compositing
  // Future<String?> exportMp4({
  //   required String videoPath,
  //   required String targetPath,
  //   required int startMs,
  //   required int endMs,
  //   required Size sourceVideoSize,
  //   CanvasFraming framing = CanvasFraming.defaults,
  //   VideoStudioConfig studioConfig = VideoStudioConfig.empty,
  //   bool bakeStudio = true,
  //   bool isDark = false,
  //   Color? autoEdgeColor,
  //   ValueChanged<double>? onProgress,
  // }) async {
  //   if (!bakeStudio || !hasStudioEffects(framing, studioConfig)) {
  //     return captureService.trimVideo(
  //       videoPath: videoPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //       targetPath: targetPath,
  //     );
  //   }
  //
  //   if (onProgress != null) {
  //     captureService.setStudioExportProgressCallback(onProgress);
  //   }
  //   try {
  //     final recipe = await buildExportRecipe(
  //       videoPath: videoPath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //       sourceVideoSize: sourceVideoSize,
  //       framing: framing,
  //       studioConfig: studioConfig,
  //       isDark: isDark,
  //       autoEdgeColor: autoEdgeColor,
  //     );
  //     return await captureService.exportStudioVideo(recipe);
  //   } finally {
  //     if (onProgress != null) {
  //       captureService.setStudioExportProgressCallback(null);
  //     }
  //   }
  // }
  //
  // Future<String?> exportGif({
  //   required String videoPath,
  //   required String targetPath,
  //   required int startMs,
  //   required int endMs,
  //   required Size sourceVideoSize,
  //   CanvasFraming framing = CanvasFraming.defaults,
  //   VideoStudioConfig studioConfig = VideoStudioConfig.empty,
  //   int fps = 15,
  //   int maxWidth = 720,
  //   bool bakeStudio = true,
  //   bool isDark = false,
  //   Color? autoEdgeColor,
  //   ValueChanged<double>? onProgress,
  // }) async {
  //   if (!bakeStudio || !hasStudioEffects(framing, studioConfig)) {
  //     return captureService.exportVideoAsGif(
  //       videoPath: videoPath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //       fps: fps,
  //       maxWidth: maxWidth,
  //     );
  //   }
  //
  //   if (onProgress != null) {
  //     captureService.setStudioExportProgressCallback(onProgress);
  //   }
  //   try {
  //     final recipe = await buildExportRecipe(
  //       videoPath: videoPath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //       sourceVideoSize: sourceVideoSize,
  //       framing: framing,
  //       studioConfig: studioConfig,
  //       isDark: isDark,
  //       autoEdgeColor: autoEdgeColor,
  //     );
  //     recipe['fps'] = fps.clamp(5, 30);
  //     recipe['maxWidth'] = maxWidth;
  //     return await captureService.exportStudioGif(recipe);
  //   } finally {
  //     if (onProgress != null) {
  //       captureService.setStudioExportProgressCallback(null);
  //     }
  //   }
  // }
  Future<String?> exportMp4({
    required String videoPath,
    required String targetPath,
    required int startMs,
    required int endMs,
    required Size sourceVideoSize,
    CanvasFraming framing = CanvasFraming.defaults,
    VideoStudioConfig studioConfig = VideoStudioConfig.empty,
    String? webcamPath,
    bool bakeStudio = true,
    bool isDark = false,
    Color? autoEdgeColor,
    ValueChanged<double>? onProgress,
  }) async {
    final hasWebcamTrack = webcamPath != null && webcamPath.isNotEmpty;
    if (!bakeStudio ||
        !hasStudioEffects(
          framing,
          studioConfig,
          hasWebcamTrack: hasWebcamTrack,
        )) {
      return captureService.trimVideo(
        videoPath: videoPath,
        startMs: startMs,
        endMs: endMs,
        targetPath: targetPath,
      );
    }

    if (onProgress != null) {
      captureService.setStudioExportProgressCallback(onProgress);
    }
    try {
      final recipe = await buildExportRecipe(
        videoPath: videoPath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
        sourceVideoSize: sourceVideoSize,
        framing: framing,
        studioConfig: studioConfig,
        webcamPath: webcamPath,
        isDark: isDark,
        autoEdgeColor: autoEdgeColor,
      );
      return await captureService.exportStudioVideo(recipe);
    } finally {
      if (onProgress != null) {
        captureService.setStudioExportProgressCallback(null);
      }
    }
  }

  /// Exports GIF via fast passthrough or native studio compositing.
  Future<String?> exportGif({
    required String videoPath,
    required String targetPath,
    required int startMs,
    required int endMs,
    required Size sourceVideoSize,
    CanvasFraming framing = CanvasFraming.defaults,
    VideoStudioConfig studioConfig = VideoStudioConfig.empty,
    String? webcamPath,
    int fps = 15,
    int maxWidth = 720,
    bool bakeStudio = true,
    bool isDark = false,
    Color? autoEdgeColor,
    ValueChanged<double>? onProgress,
  }) async {
    final hasWebcamTrack = webcamPath != null && webcamPath.isNotEmpty;
    if (!bakeStudio ||
        !hasStudioEffects(
          framing,
          studioConfig,
          hasWebcamTrack: hasWebcamTrack,
        )) {
      return captureService.exportVideoAsGif(
        videoPath: videoPath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
        fps: fps,
        maxWidth: maxWidth,
      );
    }

    if (onProgress != null) {
      captureService.setStudioExportProgressCallback(onProgress);
    }
    try {
      final recipe = await buildExportRecipe(
        videoPath: videoPath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
        sourceVideoSize: sourceVideoSize,
        framing: framing,
        studioConfig: studioConfig,
        webcamPath: webcamPath,
        isDark: isDark,
        autoEdgeColor: autoEdgeColor,
      );
      recipe['fps'] = fps.clamp(5, 30);
      recipe['maxWidth'] = maxWidth;
      return await captureService.exportStudioGif(recipe);
    } finally {
      if (onProgress != null) {
        captureService.setStudioExportProgressCallback(null);
      }
    }
  }

  /// Cancels an active native studio export.
  Future<void> cancelExport() => captureService.cancelStudioExport();
}
