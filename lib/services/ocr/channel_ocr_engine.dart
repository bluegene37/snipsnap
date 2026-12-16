// Gene - Dec, 16, 2026: add recognizeRegion, channel timeout, and CrashLogService reporting for OCR errors
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../crash_log_service.dart';
import 'ocr_engine.dart';

/// Talks to the native OCR implementations over `snipsnap/ocr`.
///
/// macOS answers with Vision, Windows with Windows.Media.Ocr. Both emit
/// top-left-origin pixel coordinates, so this class does no geometry.
class ChannelOcrEngine implements OcrEngine {
  static const MethodChannel _channel = MethodChannel('snipsnap/ocr');
  static const Duration defaultTimeout = Duration(seconds: 45);

  final Duration timeout;

  // const ChannelOcrEngine();
  const ChannelOcrEngine({this.timeout = defaultTimeout});

  @override
  Future<OcrAvailability> availability() async {
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>(
        'availability',
      );
      if (result == null) {
        return const OcrAvailability.unavailable(
          'No response from the OCR engine.',
        );
      }
      return OcrAvailability(
        available: result['available'] as bool? ?? false,
        reason: result['reason'] as String?,
        languages: ((result['languages'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
    } on MissingPluginException {
      return const OcrAvailability.unavailable(
        'Text extraction is not available on this platform.',
      );
    } catch (e) {
      debugPrint('SnipSnap OCR availability error: $e');
      return OcrAvailability.unavailable('Could not reach the OCR engine: $e');
    }
  }

  // @override
  // Future<OcrResult> recognize(Uint8List pngBytes) async {
  //   try {
  //     final result = await _channel.invokeMethod<Map<Object?, Object?>>(
  //       'recognize',
  //       {'png': pngBytes},
  //     );
  //     if (result == null) return OcrResult.empty;
  //     return OcrResult.fromChannelMap(result);
  //   } catch (e) {
  //     debugPrint('SnipSnap OCR recognize error: $e');
  //     return OcrResult.empty;
  //   }
  // }
  @override
  Future<OcrResult> recognize(Uint8List pngBytes) =>
      _invokeRecognize(<String, Object?>{'png': pngBytes});

  Future<OcrResult> recognizeRegion(Uint8List pngBytes, Rect regionPx) =>
      _invokeRecognize(<String, Object?>{
        'png': pngBytes,
        'region': <String, double>{
          'x': regionPx.left,
          'y': regionPx.top,
          'w': regionPx.width,
          'h': regionPx.height,
        },
      });

  Future<OcrResult> _invokeRecognize(Map<String, Object?> args) async {
    try {
      final result = await _channel
          .invokeMethod<Map<Object?, Object?>>('recognize', args)
          .timeout(timeout);
      if (result == null) return OcrResult.empty;
      return OcrResult.fromChannelMap(result);
    } on TimeoutException catch (e, st) {
      debugPrint('SnipSnap OCR recognize timeout: $e');
      CrashLogService.recordBreadcrumb('ocr:recognize_timeout');
      unawaited(
        CrashLogService.recordError(
          e,
          st,
          source: 'ocr',
          context: 'recognize_timeout',
        ),
      );
      return const OcrResult.error('Text extraction timed out. Try again.');
    } catch (e, st) {
      debugPrint('SnipSnap OCR recognize error: $e');
      CrashLogService.recordBreadcrumb('ocr:recognize_error');
      unawaited(
        CrashLogService.recordError(e, st, source: 'ocr', context: 'recognize'),
      );
      return const OcrResult.error('Text extraction failed. Try again.');
    }
  }
}
