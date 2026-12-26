// Gene - Dec, 26, 2026: hybrid background queue and manual batch OCR indexer

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/capture_item.dart';
import 'database_service.dart';
import 'ocr/ocr_service.dart';

typedef OcrIndexedCallback = void Function(String captureId, String ocrText);

@immutable
class OcrIndexProgress {
  final int processed;
  final int total;
  final int indexed;
  final int failed;
  final bool isRunning;

  const OcrIndexProgress({
    required this.processed,
    required this.total,
    required this.indexed,
    required this.failed,
    required this.isRunning,
  });

  static const OcrIndexProgress idle = OcrIndexProgress(
    processed: 0,
    total: 0,
    indexed: 0,
    failed: 0,
    isRunning: false,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OcrIndexProgress &&
          other.processed == processed &&
          other.total == total &&
          other.indexed == indexed &&
          other.failed == failed &&
          other.isRunning == isRunning;

  @override
  int get hashCode => Object.hash(processed, total, indexed, failed, isRunning);
}

class _QueuedCapture {
  final CaptureItem item;
  final OcrIndexedCallback? onIndexed;

  const _QueuedCapture({required this.item, this.onIndexed});
}

/// Runs single-concurrency background and batch OCR indexing over captures.
class OcrIndexerService {
  static const String autoIndexSettingKey = 'auto_index_ocr_new_captures';

  final OcrService ocrService;
  final Duration settleDelay;
  final Duration batchYield;

  bool autoIndexEnabled;
  bool _isBatchRunning = false;
  bool _batchCancelled = false;
  bool _disposed = false;
  bool _isDrainingQueue = false;

  Timer? _settleTimer;
  final Map<String, _QueuedCapture> _pendingQueue = <String, _QueuedCapture>{};
  final Map<String, Set<String>> _cacheKeysByCaptureId =
      <String, Set<String>>{};
  // Gene - Dec, 26, 2026: track per-capture revisions so in-flight OCR won't overwrite invalidated captures
  final Map<String, int> _captureRevision = <String, int>{};
  Future<void> _serialChain = Future<void>.value();
  OcrIndexProgress _currentProgress = OcrIndexProgress.idle;

  OcrIndexerService({
    required this.ocrService,
    this.settleDelay = const Duration(milliseconds: 600),
    this.batchYield = const Duration(milliseconds: 50),
    this.autoIndexEnabled = true,
  });

  bool get isBatchRunning => _isBatchRunning;

  static Future<bool> loadAutoIndexEnabled() async {
    final raw = await DatabaseService.getSetting(autoIndexSettingKey);
    if (raw == null || raw.isEmpty) return true;
    return raw == 'true';
  }

  static Future<void> saveAutoIndexEnabled(bool enabled) {
    return DatabaseService.setSetting(
      autoIndexSettingKey,
      enabled ? 'true' : 'false',
    );
  }

  static String _cacheKeyFor(String captureId, String filePath) =>
      'index_${captureId}_$filePath';

  void _rememberCacheKey(String captureId, String cacheKey) {
    _cacheKeysByCaptureId
        .putIfAbsent(captureId, () => <String>{})
        .add(cacheKey);
  }

  /// Serializes all OCR scans across the background queue and manual batches.
  Future<T> _runSerial<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialChain = _serialChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void enqueueCapture(CaptureItem item, {OcrIndexedCallback? onIndexed}) {
    if (_disposed ||
        !autoIndexEnabled ||
        item.isVideo ||
        item.filePath.isEmpty) {
      return;
    }

    final existing = _pendingQueue[item.id];
    _pendingQueue[item.id] = _QueuedCapture(
      item: item,
      onIndexed: onIndexed ?? existing?.onIndexed,
    );

    if (_isDrainingQueue) return;
    _settleTimer?.cancel();
    _settleTimer = Timer(settleDelay, _drainPendingQueue);
  }

  Future<void> _drainPendingQueue() async {
    if (_isDrainingQueue || _disposed || !autoIndexEnabled) return;
    _isDrainingQueue = true;
    try {
      while (_pendingQueue.isNotEmpty && !_disposed && autoIndexEnabled) {
        final nextKey = _pendingQueue.keys.first;
        final entry = _pendingQueue.remove(nextKey)!;
        await _runSerial(() => _processQueuedCapture(entry));
      }
    } finally {
      _isDrainingQueue = false;
      if (_pendingQueue.isNotEmpty && !_disposed && autoIndexEnabled) {
        _settleTimer?.cancel();
        _settleTimer = Timer(settleDelay, _drainPendingQueue);
      }
    }
  }

  /// Runs OCR for one existing image file and persists non-error results.
  Future<bool> _indexSingleImage(
    CaptureItem item,
    OcrIndexedCallback? onIndexed,
  ) async {
    // Gene - Dec, 26, 2026: bail out and drop cache if invalidateCapture ran mid-flight
    // final cacheKey = _cacheKeyFor(item.id, item.filePath);
    // _rememberCacheKey(item.id, cacheKey);
    //
    // final result = await ocrService.recognizeCapture(
    //   imagePath: item.filePath,
    //   cacheKey: cacheKey,
    // );
    // if (_disposed || result.hasError) return false;
    //
    // final text = result.plainText.trim();
    // await DatabaseService.updateCaptureOcrText(item.id, text);
    // if (!_disposed) {
    //   onIndexed?.call(item.id, text);
    // }
    // return true;
    final rev = _captureRevision[item.id] ?? 0;
    final cacheKey = _cacheKeyFor(item.id, item.filePath);
    _rememberCacheKey(item.id, cacheKey);

    final result = await ocrService.recognizeCapture(
      imagePath: item.filePath,
      cacheKey: cacheKey,
    );
    if (_disposed || (_captureRevision[item.id] ?? 0) != rev) {
      ocrService.invalidate(cacheKey);
      return false;
    }
    if (result.hasError) return false;

    final text = result.plainText.trim();
    await DatabaseService.updateCaptureOcrText(item.id, text);
    if (!_disposed && (_captureRevision[item.id] ?? 0) == rev) {
      onIndexed?.call(item.id, text);
    }
    return true;
  }

  Future<void> _processQueuedCapture(_QueuedCapture entry) async {
    if (_disposed || !autoIndexEnabled) return;
    try {
      final avail = await ocrService.availability();
      if (!avail.available || _disposed) return;

      final item = entry.item;
      if (!File(item.filePath).existsSync()) return;

      await _indexSingleImage(item, entry.onIndexed);
    } catch (e) {
      debugPrint('SnipSnap background OCR error (${entry.item.id}): $e');
    }
  }

  Future<OcrIndexProgress> indexUnindexedCaptures({
    void Function(OcrIndexProgress progress)? onProgress,
    OcrIndexedCallback? onIndexed,
    int limit = 200,
  }) async {
    if (_disposed) return OcrIndexProgress.idle;
    if (_isBatchRunning) return _currentProgress;

    _isBatchRunning = true;
    _batchCancelled = false;
    try {
      final avail = await ocrService.availability();
      if (!avail.available || _disposed) {
        return OcrIndexProgress.idle;
      }

      final items = await DatabaseService.getUnindexedImageCaptures(
        limit: limit,
      );
      if (_disposed) return OcrIndexProgress.idle;

      if (items.isEmpty) {
        const done = OcrIndexProgress.idle;
        onProgress?.call(done);
        return done;
      }

      final total = items.length;
      var processed = 0;
      var indexed = 0;
      var failed = 0;

      _currentProgress = OcrIndexProgress(
        processed: 0,
        total: total,
        indexed: 0,
        failed: 0,
        isRunning: true,
      );
      onProgress?.call(_currentProgress);

      await _runSerial(() async {
        for (var i = 0; i < items.length; i++) {
          if (_batchCancelled || _disposed) break;
          final item = items[i];

          if (item.filePath.isEmpty || !File(item.filePath).existsSync()) {
            failed++;
            processed++;
          } else {
            try {
              final ok = await _indexSingleImage(item, onIndexed);
              if (_disposed) break;
              if (ok) {
                // Gene - Dec, 26, 2026: drop any duplicate pending entry already indexed by the batch
                _pendingQueue.remove(item.id);
                indexed++;
              } else {
                failed++;
              }
            } catch (e) {
              debugPrint('SnipSnap batch OCR error (${item.id}): $e');
              failed++;
            }
            processed++;
          }

          if (_disposed) break;
          _currentProgress = OcrIndexProgress(
            processed: processed,
            total: total,
            indexed: indexed,
            failed: failed,
            isRunning: true,
          );
          onProgress?.call(_currentProgress);

          if (i + 1 < items.length &&
              !_batchCancelled &&
              !_disposed &&
              batchYield > Duration.zero) {
            await Future<void>.delayed(batchYield);
          }
        }
      });

      final finalProgress = OcrIndexProgress(
        processed: processed,
        total: total,
        indexed: indexed,
        failed: failed,
        isRunning: false,
      );
      _currentProgress = finalProgress;
      if (!_disposed) {
        onProgress?.call(finalProgress);
      }
      return finalProgress;
    } finally {
      _isBatchRunning = false;
      _currentProgress = OcrIndexProgress.idle;
    }
  }

  void cancelBatch() {
    _batchCancelled = true;
  }

  Future<void> invalidateCapture(
    String captureId, {
    CaptureItem? refreshedItem,
    bool reEnqueue = false,
    OcrIndexedCallback? onIndexed,
  }) async {
    // Gene - Dec, 26, 2026: bump revision before awaiting DB so active scans discard stale results
    _captureRevision[captureId] = (_captureRevision[captureId] ?? 0) + 1;
    _pendingQueue.remove(captureId);

    final keys = _cacheKeysByCaptureId.remove(captureId);
    if (keys != null) {
      for (final key in keys) {
        ocrService.invalidate(key);
      }
    }
    if (refreshedItem != null) {
      ocrService.invalidate(_cacheKeyFor(captureId, refreshedItem.filePath));
    }

    await DatabaseService.updateCaptureOcrText(captureId, null);

    if (!_disposed && reEnqueue && refreshedItem != null && autoIndexEnabled) {
      enqueueCapture(refreshedItem, onIndexed: onIndexed);
    }
  }

  void dispose() {
    _disposed = true;
    _batchCancelled = true;
    _settleTimer?.cancel();
    _settleTimer = null;
    _pendingQueue.clear();
  }
}
