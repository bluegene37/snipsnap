// Gene - Dec, 26, 2026: Linux OCR engine backed by the tesseract CLI

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

import '../../utils/image_header_parser.dart';
import 'ocr_engine.dart';

typedef TesseractProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Runs OCR via the `tesseract` CLI on Linux hosts.
class TesseractOcrEngine implements OcrEngine {
  static const String _missingBinaryMessage =
      'Install tesseract-ocr to enable text recognition on Linux.';

  final String executable;
  final TesseractProcessRunner? processRunner;

  const TesseractOcrEngine({this.executable = 'tesseract', this.processRunner});

  Future<ProcessResult> _run(List<String> arguments) {
    final runner = processRunner;
    if (runner != null) {
      return runner(executable, arguments);
    }
    return Process.run(executable, arguments);
  }

  @override
  Future<OcrAvailability> availability() async {
    try {
      final result = await _run(const <String>['--list-langs']);
      if (result.exitCode != 0) {
        return const OcrAvailability.unavailable(_missingBinaryMessage);
      }
      final langs = result.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .map((line) => line.trim())
          .where(
            (line) =>
                line.isNotEmpty &&
                !line.toLowerCase().startsWith('list of available languages'),
          )
          .toList();
      return OcrAvailability(available: true, languages: langs);
    } on ProcessException {
      return const OcrAvailability.unavailable(_missingBinaryMessage);
    }
  }

  @override
  Future<OcrResult> recognize(Uint8List pngBytes) async {
    if (pngBytes.isEmpty) return OcrResult.empty;

    final imageSize = _resolveImageSize(pngBytes);
    final micros = DateTime.now().microsecondsSinceEpoch;
    final uniqueHash = Object().hashCode;
    final tempFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'snipsnap_ocr_${micros}_$uniqueHash.png',
    );

    try {
      await tempFile.writeAsBytes(pngBytes, flush: true);
      final result = await _run(<String>[
        tempFile.path,
        'stdout',
        '--psm',
        '3',
        'tsv',
      ]);
      if (result.exitCode != 0) {
        return OcrResult.error(
          'Tesseract OCR failed (exit ${result.exitCode}).',
        );
      }
      return parseTsv(result.stdout.toString(), imageSize);
    } on ProcessException {
      return const OcrResult.error(_missingBinaryMessage);
    } finally {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    }
  }

  static Size _resolveImageSize(Uint8List pngBytes) {
    final parsed = ImageHeaderParser.parseHeaderBytes(pngBytes);
    if (parsed != null) {
      return Size(parsed.width.toDouble(), parsed.height.toDouble());
    }
    final decoded = img.decodePng(pngBytes);
    if (decoded != null && decoded.width > 0 && decoded.height > 0) {
      return Size(decoded.width.toDouble(), decoded.height.toDouble());
    }
    return Size.zero;
  }

  /// Parses Tesseract TSV output into line and word boxes in document order.
  static OcrResult parseTsv(String tsv, Size imageSize) {
    var levelIdx = 0;
    var pageIdx = 1;
    var blockIdx = 2;
    var parIdx = 3;
    var lineIdx = 4;
    var leftIdx = 6;
    var topIdx = 7;
    var widthIdx = 8;
    var heightIdx = 9;
    var confIdx = 10;
    var textIdx = 11;
    var checkedHeader = false;

    final groups = <(int, int, int, int), List<OcrWord>>{};

    for (final rawLine in tsv.split(RegExp(r'\r?\n'))) {
      if (rawLine.trim().isEmpty) continue;
      final cols = rawLine.split('\t');

      if (!checkedHeader) {
        checkedHeader = true;
        final normalized = cols.map((c) => c.trim().toLowerCase()).toList();
        if (normalized.contains('level') && normalized.contains('text')) {
          int colIndex(String name, int fallback) {
            final idx = normalized.indexOf(name);
            return idx >= 0 ? idx : fallback;
          }

          levelIdx = colIndex('level', levelIdx);
          pageIdx = colIndex('page_num', pageIdx);
          blockIdx = colIndex('block_num', blockIdx);
          parIdx = colIndex('par_num', parIdx);
          lineIdx = colIndex('line_num', lineIdx);
          leftIdx = colIndex('left', leftIdx);
          topIdx = colIndex('top', topIdx);
          widthIdx = colIndex('width', widthIdx);
          heightIdx = colIndex('height', heightIdx);
          confIdx = colIndex('conf', confIdx);
          textIdx = colIndex('text', textIdx);
          continue;
        }
      }

      final maxIdx = <int>[
        levelIdx,
        pageIdx,
        blockIdx,
        parIdx,
        lineIdx,
        leftIdx,
        topIdx,
        widthIdx,
        heightIdx,
        confIdx,
        textIdx,
      ].reduce((a, b) => a > b ? a : b);
      if (cols.length <= maxIdx) continue;

      final level = int.tryParse(cols[levelIdx].trim());
      if (level != 5) continue;

      final text = cols[textIdx].trim();
      if (text.isEmpty) continue;

      final left = double.tryParse(cols[leftIdx].trim());
      final top = double.tryParse(cols[topIdx].trim());
      final width = double.tryParse(cols[widthIdx].trim());
      final height = double.tryParse(cols[heightIdx].trim());
      if (left == null || top == null || width == null || height == null) {
        continue;
      }
      if (width <= 0 || height <= 0) continue;

      final pageNum = int.tryParse(cols[pageIdx].trim());
      final blockNum = int.tryParse(cols[blockIdx].trim());
      final parNum = int.tryParse(cols[parIdx].trim());
      final lineNum = int.tryParse(cols[lineIdx].trim());
      if (pageNum == null ||
          blockNum == null ||
          parNum == null ||
          lineNum == null) {
        continue;
      }

      final rawConf = double.tryParse(cols[confIdx].trim()) ?? 0.0;
      final conf = (rawConf / 100.0).clamp(0.0, 1.0);

      final key = (pageNum, blockNum, parNum, lineNum);
      (groups[key] ??= <OcrWord>[]).add(
        OcrWord(
          text: text,
          boundsPx: Rect.fromLTWH(left, top, width, height),
          confidence: conf,
        ),
      );
    }

    final lines = <OcrLine>[];
    for (final words in groups.values) {
      var bounds = words.first.boundsPx;
      var confSum = words.first.confidence;
      for (var i = 1; i < words.length; i++) {
        bounds = bounds.expandToInclude(words[i].boundsPx);
        confSum += words[i].confidence;
      }
      lines.add(
        OcrLine(
          text: words.map((w) => w.text).join(' '),
          boundsPx: bounds,
          confidence: confSum / words.length,
          words: words,
        ),
      );
    }

    return OcrResult(lines: lines, imageSize: imageSize);
  }
}
