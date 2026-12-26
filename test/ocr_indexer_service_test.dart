// Gene - Dec, 26, 2026: unit tests for hybrid background and batch OCR indexing

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/ocr_service.dart';
import 'package:snipsnap/services/ocr_indexer_service.dart';

class _TrackingOcrEngine implements OcrEngine {
  OcrAvailability availabilityResult = const OcrAvailability(
    available: true,
    languages: ['en-US'],
  );

  int recognizeCalls = 0;
  int activeCalls = 0;
  int maxConcurrentCalls = 0;
  Duration delay = Duration.zero;
  Completer<void>? gate;
  void Function()? onRecognizeStarted;

  OcrResult Function(int callIndex, Uint8List bytes)? resultBuilder;

  @override
  Future<OcrAvailability> availability() async => availabilityResult;

  @override
  Future<OcrResult> recognize(Uint8List pngBytes) async {
    recognizeCalls++;
    final currentCall = recognizeCalls;
    activeCalls++;
    if (activeCalls > maxConcurrentCalls) {
      maxConcurrentCalls = activeCalls;
    }
    onRecognizeStarted?.call();

    try {
      if (gate != null) {
        await gate!.future;
      } else if (delay > Duration.zero) {
        await Future<void>.delayed(delay);
      }
      if (resultBuilder != null) {
        return resultBuilder!(currentCall, pngBytes);
      }
      return const OcrResult(
        imageSize: Size(100, 50),
        lines: [
          OcrLine(
            text: '  Hello World  ',
            boundsPx: Rect.fromLTWH(0, 0, 50, 12),
            confidence: 0.95,
          ),
        ],
      );
    } finally {
      activeCalls--;
    }
  }
}

Future<String> _writeTempPng(Directory dir, String name) async {
  final image = img.Image(width: 32, height: 32);
  img.fill(image, color: img.ColorRgb8(240, 240, 240));
  final path = '${dir.path}/$name';
  await File(path).writeAsBytes(img.encodePng(image));
  return path;
}

CaptureItem _makeCapture({
  required String id,
  required String filePath,
  CaptureMediaType mediaType = CaptureMediaType.image,
  String? ocrText,
  DateTime? createdAt,
}) {
  return CaptureItem(
    id: id,
    filePath: filePath,
    title: 'Capture $id',
    createdAt: createdAt ?? DateTime(2026, 12, 26, 10, 0),
    width: 32,
    height: 32,
    mediaType: mediaType,
    ocrText: ocrText,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late _TrackingOcrEngine engine;
  late OcrService ocrService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_ocr_indexer_');
    db = AppDatabase(NativeDatabase.memory());
    DatabaseService.db = db;
    engine = _TrackingOcrEngine();
    ocrService = OcrService(engine: engine);
  });

  tearDown(() async {
    await db.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('OcrIndexProgress supports value equality, hashCode, and idle', () {
    const a = OcrIndexProgress(
      processed: 2,
      total: 5,
      indexed: 1,
      failed: 1,
      isRunning: true,
    );
    const b = OcrIndexProgress(
      processed: 2,
      total: 5,
      indexed: 1,
      failed: 1,
      isRunning: true,
    );
    const c = OcrIndexProgress(
      processed: 3,
      total: 5,
      indexed: 2,
      failed: 1,
      isRunning: true,
    );

    expect(a, equals(b));
    expect(a.hashCode, equals(b.hashCode));
    expect(a, isNot(equals(c)));
    expect(OcrIndexProgress.idle.processed, 0);
    expect(OcrIndexProgress.idle.total, 0);
    expect(OcrIndexProgress.idle.indexed, 0);
    expect(OcrIndexProgress.idle.failed, 0);
    expect(OcrIndexProgress.idle.isRunning, isFalse);
  });

  test('loadAutoIndexEnabled defaults to true and persists updates', () async {
    expect(await OcrIndexerService.loadAutoIndexEnabled(), isTrue);

    await OcrIndexerService.saveAutoIndexEnabled(false);
    expect(
      await DatabaseService.getSetting(OcrIndexerService.autoIndexSettingKey),
      'false',
    );
    expect(await OcrIndexerService.loadAutoIndexEnabled(), isFalse);

    await OcrIndexerService.saveAutoIndexEnabled(true);
    expect(await OcrIndexerService.loadAutoIndexEnabled(), isTrue);
  });

  test(
    'enqueueCapture filters videos, empty paths, disabled auto-index, and deduplicates',
    () async {
      final imgPath = await _writeTempPng(tempDir, 'c1.png');
      final videoPath = '${tempDir.path}/v1.mp4';
      await File(videoPath).writeAsBytes([1, 2, 3]);

      final imageItem = _makeCapture(id: 'c1', filePath: imgPath);
      final videoItem = _makeCapture(
        id: 'v1',
        filePath: videoPath,
        mediaType: CaptureMediaType.video,
      );
      final emptyPathItem = _makeCapture(id: 'e1', filePath: '');
      await DatabaseService.saveAllCapturesToDb([imageItem, videoItem]);

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 20),
        batchYield: Duration.zero,
      );
      addTearDown(indexer.dispose);

      final indexedEvents = <(String, String)>[];

      // Disabled auto-index ignores enqueue.
      indexer.autoIndexEnabled = false;
      indexer.enqueueCapture(imageItem);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(engine.recognizeCalls, 0);

      // Re-enable and enqueue invalid + duplicate items.
      indexer.autoIndexEnabled = true;
      indexer.enqueueCapture(videoItem);
      indexer.enqueueCapture(emptyPathItem);
      indexer.enqueueCapture(
        imageItem,
        onIndexed: (id, text) => indexedEvents.add((id, text)),
      );
      indexer.enqueueCapture(
        imageItem,
        onIndexed: (id, text) => indexedEvents.add((id, text)),
      );

      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(engine.recognizeCalls, 1);
      expect(indexedEvents, [('c1', 'Hello World')]);
      final loaded = await DatabaseService.loadCaptureByIdFromDb('c1');
      expect(loaded?.ocrText, 'Hello World');

      final searchHits = await DatabaseService.searchCaptures(query: 'hello');
      expect(searchHits.hits.map((h) => h.item.id), ['c1']);
    },
  );

  test(
    'enqueueCapture persists empty string for blank OCR and skips persist on error',
    () async {
      final blankPath = await _writeTempPng(tempDir, 'blank.png');
      final errPath = await _writeTempPng(tempDir, 'err.png');
      final blankItem = _makeCapture(id: 'blank', filePath: blankPath);
      final errItem = _makeCapture(id: 'err', filePath: errPath);
      await DatabaseService.saveAllCapturesToDb([blankItem, errItem]);

      engine.resultBuilder = (callIndex, _) {
        if (callIndex == 1) {
          return OcrResult.empty;
        }
        return const OcrResult.error('engine failure');
      };

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: Duration.zero,
      );
      addTearDown(indexer.dispose);

      final callbacks = <String>[];
      indexer.enqueueCapture(
        blankItem,
        onIndexed: (id, _) => callbacks.add(id),
      );
      indexer.enqueueCapture(errItem, onIndexed: (id, _) => callbacks.add(id));

      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(callbacks, ['blank']);
      final blankLoaded = await DatabaseService.loadCaptureByIdFromDb('blank');
      final errLoaded = await DatabaseService.loadCaptureByIdFromDb('err');
      expect(blankLoaded?.ocrText, '');
      expect(errLoaded?.ocrText, isNull);
      expect(await DatabaseService.countUnindexedImageCaptures(), 1);
    },
  );

  test(
    'indexUnindexedCaptures processes unindexed images, handles missing files, and emits progress',
    () async {
      final path1 = await _writeTempPng(tempDir, 'i1.png');
      final path2 = await _writeTempPng(tempDir, 'i2.png');
      final missingPath = '${tempDir.path}/missing.png';

      await DatabaseService.saveAllCapturesToDb([
        _makeCapture(
          id: 'i1',
          filePath: path1,
          createdAt: DateTime(2026, 12, 26, 10, 3),
        ),
        _makeCapture(
          id: 'missing',
          filePath: missingPath,
          createdAt: DateTime(2026, 12, 26, 10, 2),
        ),
        _makeCapture(
          id: 'i2',
          filePath: path2,
          createdAt: DateTime(2026, 12, 26, 10, 1),
        ),
        _makeCapture(
          id: 'already',
          filePath: path1,
          ocrText: 'cached',
          createdAt: DateTime(2026, 12, 26, 10, 0),
        ),
      ]);

      engine.resultBuilder = (callIndex, _) => OcrResult(
        imageSize: const Size(32, 32),
        lines: [
          OcrLine(
            text: 'Text $callIndex',
            boundsPx: const Rect.fromLTWH(0, 0, 10, 10),
            confidence: 1.0,
          ),
        ],
      );

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: const Duration(milliseconds: 5),
      );
      addTearDown(indexer.dispose);

      final progressEvents = <OcrIndexProgress>[];
      final indexedIds = <String>[];

      final finalProgress = await indexer.indexUnindexedCaptures(
        onProgress: progressEvents.add,
        onIndexed: (id, _) => indexedIds.add(id),
      );

      expect(indexer.isBatchRunning, isFalse);
      expect(finalProgress.total, 3);
      expect(finalProgress.processed, 3);
      expect(finalProgress.indexed, 2);
      expect(finalProgress.failed, 1);
      expect(finalProgress.isRunning, isFalse);
      expect(progressEvents.last, finalProgress);
      expect(indexedIds, ['i1', 'i2']);
      expect(await DatabaseService.countUnindexedImageCaptures(), 1);
    },
  );

  test(
    'indexUnindexedCaptures handles empty queue and unavailable engine',
    () async {
      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: Duration.zero,
      );
      addTearDown(indexer.dispose);

      final emptyEvents = <OcrIndexProgress>[];
      final emptyResult = await indexer.indexUnindexedCaptures(
        onProgress: emptyEvents.add,
      );
      expect(emptyResult, OcrIndexProgress.idle);
      expect(emptyEvents, [OcrIndexProgress.idle]);

      final p1 = await _writeTempPng(tempDir, 'u1.png');
      await DatabaseService.saveCaptureToDb(
        _makeCapture(id: 'u1', filePath: p1),
      );
      engine.availabilityResult = const OcrAvailability.unavailable('no ocr');
      ocrService.resetAvailability();

      final unavailResult = await indexer.indexUnindexedCaptures();
      expect(unavailResult, OcrIndexProgress.idle);
      expect(engine.recognizeCalls, 0);
    },
  );

  test(
    'cancelBatch stops remaining items and re-entrant calls do not overlap',
    () async {
      final p1 = await _writeTempPng(tempDir, 'b1.png');
      final p2 = await _writeTempPng(tempDir, 'b2.png');
      final p3 = await _writeTempPng(tempDir, 'b3.png');

      await DatabaseService.saveAllCapturesToDb([
        _makeCapture(
          id: 'b1',
          filePath: p1,
          createdAt: DateTime(2026, 12, 26, 10, 3),
        ),
        _makeCapture(
          id: 'b2',
          filePath: p2,
          createdAt: DateTime(2026, 12, 26, 10, 2),
        ),
        _makeCapture(
          id: 'b3',
          filePath: p3,
          createdAt: DateTime(2026, 12, 26, 10, 1),
        ),
      ]);

      final firstStarted = Completer<void>();
      engine.gate = Completer<void>();
      engine.onRecognizeStarted = () {
        if (!firstStarted.isCompleted) {
          firstStarted.complete();
        }
      };

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: const Duration(milliseconds: 10),
      );
      addTearDown(indexer.dispose);

      final batchFuture = indexer.indexUnindexedCaptures();
      await firstStarted.future;
      expect(indexer.isBatchRunning, isTrue);

      // Concurrent call returns immediately without starting a second batch.
      final secondFuture = await indexer.indexUnindexedCaptures();
      expect(secondFuture.isRunning, isTrue);
      expect(secondFuture.total, 3);

      indexer.cancelBatch();
      engine.gate!.complete();

      final result = await batchFuture;
      expect(result.isRunning, isFalse);
      expect(result.processed, 1);
      expect(result.indexed, 1);
      expect(result.total, 3);
      expect(engine.recognizeCalls, 1);
    },
  );

  test(
    'background queue and manual batch enforce single concurrency',
    () async {
      final bgPath = await _writeTempPng(tempDir, 'bg.png');
      final batchPath = await _writeTempPng(tempDir, 'batch.png');
      final bgItem = _makeCapture(id: 'bg', filePath: bgPath);
      final batchItem = _makeCapture(id: 'batch', filePath: batchPath);
      await DatabaseService.saveAllCapturesToDb([bgItem, batchItem]);

      final bgStarted = Completer<void>();
      final releaseBg = Completer<void>();
      engine.onRecognizeStarted = () {
        if (!bgStarted.isCompleted) {
          bgStarted.complete();
        }
      };
      engine.gate = releaseBg;

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: Duration.zero,
      );
      addTearDown(indexer.dispose);

      indexer.enqueueCapture(bgItem);
      await bgStarted.future;

      // Start manual batch while background OCR is still running.
      final batchFuture = indexer.indexUnindexedCaptures();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(engine.activeCalls, 1);
      expect(engine.maxConcurrentCalls, 1);

      // Release background gate and clear gate for remaining calls.
      engine.gate = null;
      releaseBg.complete();

      final progress = await batchFuture;
      expect(progress.isRunning, isFalse);
      expect(engine.maxConcurrentCalls, 1);
    },
  );

  test(
    'invalidateCapture clears cached OCR and optionally re-enqueues',
    () async {
      final path = await _writeTempPng(tempDir, 'inv.png');
      final item = _makeCapture(id: 'inv', filePath: path);
      await DatabaseService.saveCaptureToDb(item);

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: Duration.zero,
      );
      addTearDown(indexer.dispose);

      var scanNum = 0;
      engine.resultBuilder = (_, _) {
        scanNum++;
        return OcrResult(
          imageSize: const Size(32, 32),
          lines: [
            OcrLine(
              text: 'Version $scanNum',
              boundsPx: const Rect.fromLTWH(0, 0, 10, 10),
              confidence: 1.0,
            ),
          ],
        );
      };

      indexer.enqueueCapture(item);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(
        (await DatabaseService.loadCaptureByIdFromDb('inv'))?.ocrText,
        'Version 1',
      );

      // Invalidate without re-enqueue clears DB text.
      await indexer.invalidateCapture('inv', refreshedItem: item);
      expect(
        (await DatabaseService.loadCaptureByIdFromDb('inv'))?.ocrText,
        isNull,
      );

      // Invalidate with reEnqueue clears cache and re-scans.
      final reIndexed = <String>[];
      await indexer.invalidateCapture(
        'inv',
        refreshedItem: item,
        reEnqueue: true,
        onIndexed: (_, text) => reIndexed.add(text),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(reIndexed, ['Version 2']);
      expect(
        (await DatabaseService.loadCaptureByIdFromDb('inv'))?.ocrText,
        'Version 2',
      );
    },
  );

  test(
    'invalidateCapture while in-flight discards stale OCR and indexes refreshed item',
    () async {
      final path = await _writeTempPng(tempDir, 'inflight.png');
      final item = _makeCapture(id: 'inflight', filePath: path);
      await DatabaseService.saveCaptureToDb(item);

      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      var callCount = 0;

      engine.onRecognizeStarted = () {
        if (callCount == 0 && !firstStarted.isCompleted) {
          firstStarted.complete();
        }
      };
      engine.resultBuilder = (callIndex, _) {
        callCount = callIndex;
        final text = callIndex == 1
            ? 'Stale PreEditText'
            : 'Fresh PostEditText';
        return OcrResult(
          imageSize: const Size(32, 32),
          lines: [
            OcrLine(
              text: text,
              boundsPx: const Rect.fromLTWH(0, 0, 10, 10),
              confidence: 1.0,
            ),
          ],
        );
      };
      engine.gate = releaseFirst;

      final indexer = OcrIndexerService(
        ocrService: ocrService,
        settleDelay: const Duration(milliseconds: 10),
        batchYield: Duration.zero,
      );
      addTearDown(indexer.dispose);

      final notifications = <(String, String)>[];
      indexer.enqueueCapture(
        item,
        onIndexed: (id, text) => notifications.add((id, text)),
      );
      await firstStarted.future;

      // Invalidate and re-enqueue while the first recognizeCapture is suspended.
      engine.gate = null;
      await indexer.invalidateCapture(
        'inflight',
        refreshedItem: item,
        reEnqueue: true,
        onIndexed: (id, text) => notifications.add((id, text)),
      );

      // Release the suspended first scan and wait for the re-enqueued scan.
      releaseFirst.complete();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(engine.recognizeCalls, 2);
      expect(notifications, [('inflight', 'Fresh PostEditText')]);
      expect(
        (await DatabaseService.loadCaptureByIdFromDb('inflight'))?.ocrText,
        'Fresh PostEditText',
      );
      expect(
        (await DatabaseService.searchCaptures(query: 'PreEditText')).hits,
        isEmpty,
      );
      expect(
        (await DatabaseService.searchCaptures(
          query: 'PostEditText',
        )).hits.map((h) => h.item.id),
        ['inflight'],
      );
    },
  );

  test('dispose cancels pending queue before settle timer fires', () async {
    final path = await _writeTempPng(tempDir, 'disp.png');
    final item = _makeCapture(id: 'disp', filePath: path);
    await DatabaseService.saveCaptureToDb(item);

    final indexer = OcrIndexerService(
      ocrService: ocrService,
      settleDelay: const Duration(milliseconds: 50),
      batchYield: Duration.zero,
    );

    indexer.enqueueCapture(item);
    indexer.dispose();

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(engine.recognizeCalls, 0);
  });
}
