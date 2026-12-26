import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

// Gene - Dec, 16, 2026: log OCR exceptions and route region OCR natively on macOS
import '../crash_log_service.dart';
import '../native/rust_image_core.dart';
import '../render_service.dart';
import 'channel_ocr_engine.dart';
import 'ocr_engine.dart';
import 'tesseract_ocr_engine.dart';
import 'unavailable_ocr_engine.dart';

/// Runs OCR over a capture, cropping to a region when asked and caching
/// full-image results per capture revision.
class OcrService {
  /// Regions below this many pixels on a side are almost always accidental
  /// click-drags and are not worth a round trip.
  static const double minRegionSide = 8.0;

  final OcrEngine engine;
  final Map<String, OcrResult> _cache = {};
  OcrAvailability? _availability;

  // Gene - Dec, 16, 2026: let tests toggle native region cropping regardless of host OS
  @visibleForTesting
  bool? debugUseNativeRegionCropOverride;

  // Gene - Dec, 20, 2026: enable native region cropping on Windows as well as macOS
  @visibleForTesting
  static bool? debugIsMacOSOverride;

  @visibleForTesting
  static bool? debugIsWindowsOverride;

  // Gene - Dec, 26, 2026: let tests toggle Linux OCR engine selection on any host
  @visibleForTesting
  static bool? debugIsLinuxOverride;

  // bool get _useNativeRegionCrop =>
  //     debugUseNativeRegionCropOverride ??
  //     (Platform.isMacOS && engine is ChannelOcrEngine);
  bool get _useNativeRegionCrop =>
      debugUseNativeRegionCropOverride ??
      (((debugIsMacOSOverride ?? Platform.isMacOS) ||
              (debugIsWindowsOverride ?? Platform.isWindows)) &&
          engine is ChannelOcrEngine);

  OcrService({OcrEngine? engine}) : engine = engine ?? _engineForPlatform();

  // Gene - Dec, 26, 2026: route Linux to TesseractOcrEngine instead of UnavailableOcrEngine
  // static OcrEngine _engineForPlatform() {
  //   if (Platform.isMacOS || Platform.isWindows) return const ChannelOcrEngine();
  //   return const UnavailableOcrEngine(
  //     'Text extraction needs an OCR engine from the operating system, which '
  //     'Linux does not provide. Available on macOS and Windows.',
  //   );
  // }
  static OcrEngine _engineForPlatform() {
    final isMac = debugIsMacOSOverride ?? Platform.isMacOS;
    final isWin = debugIsWindowsOverride ?? Platform.isWindows;
    final isLinux =
        debugIsLinuxOverride ?? (Platform.isLinux && !isMac && !isWin);
    if (isMac || isWin) return const ChannelOcrEngine();
    if (isLinux) return const TesseractOcrEngine();
    return const UnavailableOcrEngine(
      'Text extraction is not available on this platform.',
    );
  }

  // Gene - Dec, 7, 2026: only cache available=true so transient failures or newly added language packs recover without restarting
  // Future<OcrAvailability> availability() async =>
  //     _availability ??= await engine.availability();
  Future<OcrAvailability> availability() async {
    final cached = _availability;
    if (cached != null && cached.available) return cached;
    final result = await engine.availability();
    if (result.available) {
      _availability = result;
    }
    return result;
  }

  /// Clears the memoised availability so the next [availability] call
  /// re-probes the engine.
  ///
  /// Availability is normally cached for the service's lifetime on the
  /// assumption it doesn't change mid-session. That assumption doesn't hold
  /// while the native OCR channel implementations are rolling out: a caller
  /// that holds a long-lived [OcrService] and calls [availability] before
  /// the platform plugin registers would otherwise pin "unavailable"
  /// forever, even after the channel comes up. This is the recovery path.
  void resetAvailability() => _availability = null;

  void invalidate(String cacheKey) => _cache.remove(cacheKey);

  void clearCache() => _cache.clear();

  // Gene - Dec, 26, 2026: run full-image OCR for quick-access cards and treat unavailable engines as errors
  Future<OcrResult> extractText(String imagePath) async {
    final avail = await availability();
    if (!avail.available) {
      return OcrResult.error(
        avail.reason ?? 'Text extraction is not available on this system.',
      );
    }
    final key = 'quick_access_$imagePath';
    _cache.remove(key);
    return recognizeCapture(imagePath: imagePath, cacheKey: key);
  }

  /// Recognises text in [imagePath], optionally limited to [regionPx] in
  /// native image pixels.
  ///
  /// Full-image results are cached under [cacheKey] — callers pass a key that
  /// changes when the bitmap changes. Region results are never cached, since
  /// the region differs on every call.
  Future<OcrResult> recognizeCapture({
    required String imagePath,
    required String cacheKey,
    Rect? regionPx,
  }) async {
    final availability = await this.availability();
    if (!availability.available) return OcrResult.empty;

    if (regionPx != null &&
        (regionPx.width < minRegionSide || regionPx.height < minRegionSide)) {
      return OcrResult.empty;
    }

    if (regionPx == null) {
      final cached = _cache[cacheKey];
      if (cached != null) return cached;
    }

    try {
      final file = File(imagePath);
      if (!await file.exists()) return OcrResult.empty;
      final sourceBytes = await file.readAsBytes();

      if (regionPx == null) {
        final result = await engine.recognize(sourceBytes);
        // Gene - Dec, 16, 2026: skip caching failed scans so retries can run again
        // _cache[cacheKey] = result;
        if (!result.hasError) {
          _cache[cacheKey] = result;
        }
        return result;
      }

      // Gene - Dec, 16, 2026: crop on the native macOS side instead of bouncing textures through Flutter GPU readback
      if (_useNativeRegionCrop && engine is ChannelOcrEngine) {
        return await (engine as ChannelOcrEngine).recognizeRegion(
          sourceBytes,
          regionPx,
        );
      }

      // Gene - Nov, 20, 2026: Fast native Skia decode + Rust FFI cropRgba path avoiding slow pure-Dart PNG decode/re-encode on large captures.
      // Old implementation:
      // final decoded = await compute(img.decodeImage, sourceBytes);
      // if (decoded == null) return OcrResult.empty;
      // final x = regionPx.left.round().clamp(0, decoded.width);
      // ...
      // final cropped = img.copyCrop(decoded, x: x, y: y, width: w, height: h);
      // final result = await engine.recognize(
      //   Uint8List.fromList(await compute(img.encodePng, cropped)),
      // );
      if (RustImageCore.isAvailable) {
        final uiImg = await RenderService.decodeImageBytes(sourceBytes);
        if (uiImg != null) {
          try {
            final fullW = uiImg.width;
            final fullH = uiImg.height;
            final x = regionPx.left.round().clamp(0, fullW);
            final y = regionPx.top.round().clamp(0, fullH);
            final right = regionPx.right.round().clamp(0, fullW);
            final bottom = regionPx.bottom.round().clamp(0, fullH);
            final w = right - x;
            final h = bottom - y;
            if (w < minRegionSide || h < minRegionSide) return OcrResult.empty;

            // Gene - Dec, 16, 2026: time out GPU readback/decode and fall back to CPU crop if it stalls or fails
            // final rawData = await uiImg.toByteData(
            //   format: ui.ImageByteFormat.rawRgba,
            // );
            // if (rawData != null) {
            //   // Gene - Nov, 22, 2026: Honor ByteData view bounds when slicing rawRgba/png buffers (rawRgba stays premultiplied to match ui.PixelFormat.rgba8888 below).
            //   // Old implementation:
            //   // final croppedRgba = RustImageCore.cropRgba(
            //   //   src: rawData.buffer.asUint8List(),
            //   //   srcWidth: fullW,
            //   //   srcHeight: fullH,
            //   //   cropX: x,
            //   //   cropY: y,
            //   //   cropWidth: w,
            //   //   cropHeight: h,
            //   // );
            //   final croppedRgba = RustImageCore.cropRgba(
            //     src: rawData.buffer.asUint8List(
            //       rawData.offsetInBytes,
            //       rawData.lengthInBytes,
            //     ),
            //     srcWidth: fullW,
            //     srcHeight: fullH,
            //     cropX: x,
            //     cropY: y,
            //     cropWidth: w,
            //     cropHeight: h,
            //   );
            //   if (croppedRgba != null) {
            //     final completer = Completer<ui.Image>();
            //     ui.decodeImageFromPixels(
            //       croppedRgba,
            //       w,
            //       h,
            //       ui.PixelFormat.rgba8888,
            //       completer.complete,
            //     );
            //     final croppedImg = await completer.future;
            //     try {
            //       final croppedPng = await croppedImg.toByteData(
            //         format: ui.ImageByteFormat.png,
            //       );
            //       if (croppedPng != null) {
            //         // Old implementation:
            //         // final result = await engine.recognize(
            //         //   croppedPng.buffer.asUint8List(),
            //         // );
            //         final result = await engine.recognize(
            //           croppedPng.buffer.asUint8List(
            //             croppedPng.offsetInBytes,
            //             croppedPng.lengthInBytes,
            //           ),
            //         );
            //         final fullImageSize = Size(
            //           fullW.toDouble(),
            //           fullH.toDouble(),
            //         );
            //         return _offset(
            //           result,
            //           Offset(x.toDouble(), y.toDouble()),
            //           fullImageSize,
            //         );
            //       }
            //     } finally {
            //       croppedImg.dispose();
            //     }
            //   }
            // }
            try {
              final rawData = await uiImg
                  .toByteData(format: ui.ImageByteFormat.rawRgba)
                  .timeout(const Duration(seconds: 5));
              if (rawData != null) {
                // Gene - Nov, 22, 2026: Honor ByteData view bounds when slicing rawRgba/png buffers (rawRgba stays premultiplied to match ui.PixelFormat.rgba8888 below).
                final croppedRgba = RustImageCore.cropRgba(
                  src: rawData.buffer.asUint8List(
                    rawData.offsetInBytes,
                    rawData.lengthInBytes,
                  ),
                  srcWidth: fullW,
                  srcHeight: fullH,
                  cropX: x,
                  cropY: y,
                  cropWidth: w,
                  cropHeight: h,
                );
                if (croppedRgba != null) {
                  final completer = Completer<ui.Image>();
                  var timedOut = false;
                  ui.decodeImageFromPixels(
                    croppedRgba,
                    w,
                    h,
                    ui.PixelFormat.rgba8888,
                    (imgFrame) {
                      if (timedOut) {
                        imgFrame.dispose();
                        return;
                      }
                      completer.complete(imgFrame);
                    },
                  );
                  final croppedImg = await completer.future.timeout(
                    const Duration(seconds: 5),
                    onTimeout: () {
                      timedOut = true;
                      throw TimeoutException('decodeImageFromPixels timed out');
                    },
                  );
                  try {
                    final croppedPng = await croppedImg
                        .toByteData(format: ui.ImageByteFormat.png)
                        .timeout(const Duration(seconds: 5));
                    if (croppedPng != null && croppedPng.lengthInBytes > 0) {
                      final result = await engine.recognize(
                        croppedPng.buffer.asUint8List(
                          croppedPng.offsetInBytes,
                          croppedPng.lengthInBytes,
                        ),
                      );
                      final fullImageSize = Size(
                        fullW.toDouble(),
                        fullH.toDouble(),
                      );
                      return _offset(
                        result,
                        Offset(x.toDouble(), y.toDouble()),
                        fullImageSize,
                      );
                    }
                  } finally {
                    croppedImg.dispose();
                  }
                }
              }
            } catch (e) {
              debugPrint('SnipSnap OCR fast crop fallback: $e');
            }
          } finally {
            uiImg.dispose();
          }
        }
      }

      final decoded = await compute(img.decodeImage, sourceBytes);
      if (decoded == null) return OcrResult.empty;

      // Intersect the requested region with the image bounds: clamp the
      // origin up to 0/left/top, clamp the far edge down to the image's
      // right/bottom, then derive width/height from the clamped edges. A
      // region that hangs off an edge (or off the origin entirely) crops to
      // exactly its true overlap with the image, never to a substitute
      // region of the same nominal size.
      final x = regionPx.left.round().clamp(0, decoded.width);
      final y = regionPx.top.round().clamp(0, decoded.height);
      final right = regionPx.right.round().clamp(0, decoded.width);
      final bottom = regionPx.bottom.round().clamp(0, decoded.height);
      final w = right - x;
      final h = bottom - y;

      if (w < minRegionSide || h < minRegionSide) return OcrResult.empty;

      final cropped = img.copyCrop(decoded, x: x, y: y, width: w, height: h);
      final result = await engine.recognize(
        Uint8List.fromList(await compute(img.encodePng, cropped)),
      );
      final fullImageSize = Size(
        decoded.width.toDouble(),
        decoded.height.toDouble(),
      );
      return _offset(result, Offset(x.toDouble(), y.toDouble()), fullImageSize);
      // Gene - Dec, 16, 2026: log service exceptions and return an error result instead of an empty one
      // } catch (e) {
      //   debugPrint('SnipSnap OCR service error: $e');
      //   return OcrResult.empty;
      // }
    } catch (e, st) {
      debugPrint('SnipSnap OCR service error: $e');
      unawaited(
        CrashLogService.recordError(
          e,
          st,
          source: 'ocr',
          context: 'recognizeCapture',
        ),
      );
      return const OcrResult.error('Text extraction failed. Try again.');
    }
  }

  /// Shifts a region result back into full-image coordinates and replaces
  /// its `imageSize` — which the engine reported as the crop's dimensions —
  /// with the full decoded image's size, so every field on the returned
  /// result agrees it describes full-image space.
  static OcrResult _offset(OcrResult result, Offset delta, Size imageSize) {
    return OcrResult(
      imageSize: imageSize,
      // Gene - Dec, 16, 2026: keep errorMessage intact when offsetting region results
      errorMessage: result.errorMessage,
      lines: result.lines
          .map(
            (l) => OcrLine(
              text: l.text,
              boundsPx: l.boundsPx.shift(delta),
              confidence: l.confidence,
              words: l.words
                  .map(
                    (w) => OcrWord(
                      text: w.text,
                      boundsPx: w.boundsPx.shift(delta),
                      confidence: w.confidence,
                    ),
                  )
                  .toList(),
            ),
          )
          .toList(),
    );
  }
}
