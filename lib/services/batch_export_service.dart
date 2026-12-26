import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/annotation.dart';
import '../models/capture_item.dart';
import '../utils/framing_edge_sampler.dart';
import '../views/dialogs/save_as_dialog.dart';
import 'pdf_export_service.dart';
import 'render_service.dart';

enum BatchExportMode { multiPagePdf, folderImages }

@immutable
class BatchExportOptions {
  final BatchExportMode mode;
  final SaveFormat format;
  final int jpgQuality;
  final bool includeAnnotations;
  final bool includeFraming;
  final PdfPageSize pdfPageSize;
  final PdfMargin pdfMargin;
  final String outputDirectory;
  final String pdfFileName;

  BatchExportOptions({
    required this.mode,
    this.format = SaveFormat.png,
    int jpgQuality = 90,
    this.includeAnnotations = true,
    this.includeFraming = true,
    this.pdfPageSize = PdfPageSize.fitImage,
    this.pdfMargin = PdfMargin.none,
    required this.outputDirectory,
    this.pdfFileName = 'snipsnap_export',
  }) : jpgQuality = jpgQuality.clamp(30, 100);
}

@immutable
class BatchExportResult {
  final List<String> exportedPaths;
  final int skippedCount;
  final bool cancelled;
  final String? errorMessage;

  const BatchExportResult({
    required this.exportedPaths,
    required this.skippedCount,
    required this.cancelled,
    this.errorMessage,
  });

  bool get isSuccess =>
      errorMessage == null && !cancelled && exportedPaths.isNotEmpty;
}

Uint8List _encodeJpgBytes(({Uint8List bytes, int quality}) req) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) {
    throw ArgumentError('Invalid image bytes passed to JPEG encoder.');
  }
  return Uint8List.fromList(img.encodeJpg(decoded, quality: req.quality));
}

/// Exports multiple image captures sequentially into a multi-page PDF or
/// collision-safe folder of PNG/JPEG files.
class BatchExportService {
  const BatchExportService._();

  static final RegExp _illegalFileChars = RegExp(r'[\\/:*?"<>|]');
  static final RegExp _trailingImageOrPdfExt = RegExp(
    r'\.(png|jpe?g|pdf)$',
    caseSensitive: false,
  );
  static final RegExp _whitespaceRun = RegExp(r'\s+');
  static final RegExp _underscoreRun = RegExp(r'_+');
  static final RegExp _edgeUnderscores = RegExp(r'^_+|_+$');

  /// Cleans [raw] into a filesystem-safe base name without extension.
  static String sanitizeFileBaseName(
    String raw, {
    String fallback = 'screenshot',
  }) {
    var cleaned = raw.trim();
    cleaned = cleaned.replaceAll(_illegalFileChars, '');
    cleaned = cleaned.replaceAll(_trailingImageOrPdfExt, '');
    cleaned = cleaned.replaceAll(_whitespaceRun, '_');
    cleaned = cleaned.replaceAll(_underscoreRun, '_');
    cleaned = cleaned.replaceAll(_edgeUnderscores, '');
    return cleaned.isEmpty ? fallback : cleaned;
  }

  /// Returns a non-colliding file path under [directory] for [baseName] and
  /// [extension], appending `_2`, `_3`, etc. when needed.
  static String uniqueFilePath(
    String directory,
    String baseName,
    String extension,
  ) {
    final ext = extension.startsWith('.') ? extension.substring(1) : extension;
    final first = p.join(directory, '$baseName.$ext');
    if (!File(first).existsSync()) return first;

    var suffix = 2;
    while (true) {
      final candidate = p.join(directory, '${baseName}_$suffix.$ext');
      if (!File(candidate).existsSync()) return candidate;
      suffix++;
    }
  }

  /// Exports [items] one at a time according to [options].
  static Future<BatchExportResult> exportCaptures({
    required List<CaptureItem> items,
    required BatchExportOptions options,
    required Size editorCanvasSize,
    void Function(int completed, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final outDir = Directory(options.outputDirectory);
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }

    final exportable = <CaptureItem>[];
    var skippedCount = 0;
    for (final item in items) {
      if (!item.isVideo && File(item.filePath).existsSync()) {
        exportable.add(item);
      } else {
        skippedCount++;
      }
    }

    if (exportable.isEmpty) {
      return BatchExportResult(
        exportedPaths: const [],
        skippedCount: skippedCount,
        cancelled: false,
        errorMessage: 'No exportable images selected.',
      );
    }

    final exportedPaths = <String>[];
    final pdfPages = <Uint8List>[];
    final total = exportable.length;

    try {
      for (var i = 0; i < total; i++) {
        if (isCancelled?.call() == true) {
          return BatchExportResult(
            exportedPaths: options.mode == BatchExportMode.multiPagePdf
                ? const []
                : List.unmodifiable(exportedPaths),
            skippedCount: skippedCount,
            cancelled: true,
          );
        }

        final item = exportable[i];
        final pngBytes = await _renderCaptureBytes(
          item: item,
          options: options,
          editorCanvasSize: editorCanvasSize,
        );
        if (pngBytes == null) {
          skippedCount++;
          // Gene - Dec, 26, 2026: report progress even when a capture fails to render
          onProgress?.call(i + 1, total);
          continue;
        }

        if (options.mode == BatchExportMode.folderImages) {
          final indexPrefix = (i + 1).toString().padLeft(2, '0');
          final base = '${indexPrefix}_${sanitizeFileBaseName(item.title)}';

          if (options.format == SaveFormat.jpg) {
            final jpgBytes = await compute(_encodeJpgBytes, (
              bytes: pngBytes,
              quality: options.jpgQuality,
            ));
            final targetPath = uniqueFilePath(
              options.outputDirectory,
              base,
              'jpg',
            );
            await File(targetPath).writeAsBytes(jpgBytes);
            exportedPaths.add(targetPath);
          } else {
            final targetPath = uniqueFilePath(
              options.outputDirectory,
              base,
              'png',
            );
            await File(targetPath).writeAsBytes(pngBytes);
            exportedPaths.add(targetPath);
          }
          onProgress?.call(i + 1, total);
        } else {
          pdfPages.add(pngBytes);
          onProgress?.call(i + 1, total);
        }
      }

      if (options.mode == BatchExportMode.multiPagePdf) {
        if (isCancelled?.call() == true) {
          return BatchExportResult(
            exportedPaths: const [],
            skippedCount: skippedCount,
            cancelled: true,
          );
        }
        if (pdfPages.isEmpty) {
          return BatchExportResult(
            exportedPaths: const [],
            skippedCount: skippedCount,
            cancelled: false,
            errorMessage: 'No exportable images selected.',
          );
        }
        final pdfBytes = await PdfExportService.generateMultiPagePdf(
          pageImageBytes: pdfPages,
          pageSize: options.pdfPageSize,
          margin: options.pdfMargin,
        );
        // Gene - Dec, 26, 2026: re-check cancellation after PDF generation before writing to disk
        if (isCancelled?.call() == true) {
          return BatchExportResult(
            exportedPaths: const [],
            skippedCount: skippedCount,
            cancelled: true,
          );
        }
        final pdfBase = sanitizeFileBaseName(
          options.pdfFileName,
          fallback: 'snipsnap_export',
        );
        final targetPath = uniqueFilePath(
          options.outputDirectory,
          pdfBase,
          'pdf',
        );
        await File(targetPath).writeAsBytes(pdfBytes);
        exportedPaths.add(targetPath);
      }

      return BatchExportResult(
        exportedPaths: List.unmodifiable(exportedPaths),
        skippedCount: skippedCount,
        cancelled: false,
      );
    } catch (e) {
      return BatchExportResult(
        exportedPaths: List.unmodifiable(exportedPaths),
        skippedCount: skippedCount,
        cancelled: false,
        errorMessage: e.toString(),
      );
    }
  }

  static Future<Uint8List?> _renderCaptureBytes({
    required CaptureItem item,
    required BatchExportOptions options,
    required Size editorCanvasSize,
  }) async {
    final annotations = options.includeAnnotations
        ? item.annotations
        : const <Annotation>[];
    final framing = (options.includeFraming && item.framing?.enabled == true)
        ? item.framing
        : null;

    if (annotations.isEmpty && framing == null) {
      return File(item.filePath).readAsBytes();
    }

    final Size effectiveCanvasSize;
    if (!editorCanvasSize.isEmpty) {
      effectiveCanvasSize = editorCanvasSize;
    } else if (item.hasDimensions) {
      effectiveCanvasSize = Size(item.width.toDouble(), item.height.toDouble());
    } else {
      effectiveCanvasSize = const Size(1200, 800);
    }

    Color? autoEdgeColor;
    if (framing != null && framing.inset > 0) {
      ui.Image? decoded;
      try {
        decoded = await RenderService.decodeImageFile(item.filePath);
        if (decoded != null) {
          autoEdgeColor = await FramingEdgeSampler.sampleFromUiImage(decoded);
        }
      } finally {
        decoded?.dispose();
      }
    }

    return RenderService.renderFlattenedPng(
      imagePath: item.filePath,
      annotations: annotations,
      canvasSize: effectiveCanvasSize,
      framing: framing,
      autoEdgeColor: autoEdgeColor,
    );
  }
}
