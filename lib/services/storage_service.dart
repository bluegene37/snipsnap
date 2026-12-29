import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/capture_item.dart';
// Gene - Nov, 08, 2026: Imported ImageHeaderParser for <0.1ms header-only dimension reading during history scan.
import '../utils/image_header_parser.dart';

import 'capture_service.dart';
import 'database_service.dart';
import 'render_service.dart';

/// `compute` entry point for the JPEG export transcode. Top-level because a
/// closure or instance method cannot cross an isolate boundary. Falls back to
/// the original bytes when the source will not decode, so a save never fails
/// outright on a format the `image` package cannot read.
Uint8List _transcodeToJpg(({Uint8List bytes, int quality}) req) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) return req.bytes;
  return Uint8List.fromList(img.encodeJpg(decoded, quality: req.quality));
}

class StorageService {
  static bool _filePickerEntitlementsSkipped = false;

  @visibleForTesting
  static void resetFilePickerReadyForTest() {
    _filePickerEntitlementsSkipped = false;
  }

  // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check in file_picker 13.4+ since SnipSnap runs unsandboxed
  static Future<void> ensureFilePickerReady() async {
    if (_filePickerEntitlementsSkipped) return;
    try {
      await FilePicker.skipEntitlementsChecks();
      _filePickerEntitlementsSkipped = true;
    } catch (_) {
      // Ignore missing channel in headless widget tests.
    }
  }

  // Gene - Nov, 24, 2026: Optional test override hook for FilePicker.saveFile.
  @visibleForTesting
  static Future<Uri?> Function({
    required String fileName,
    required Uint8List bytes,
    String? dialogTitle,
  })?
  debugSaveFileOverride;

  // Gene - Dec, 26, 2026: save pre-rendered file bytes through save dialog or test override
  static Future<String?> saveFileBytes({
    required String dialogTitle,
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (debugSaveFileOverride != null) {
      final savedUri = await debugSaveFileOverride!(
        dialogTitle: dialogTitle,
        fileName: fileName,
        bytes: bytes,
      );
      if (savedUri == null) return null;
      final destPath = savedUri.toFilePath();
      await File(destPath).writeAsBytes(bytes, flush: true);
      return destPath;
    }
    await ensureFilePickerReady();
    final savedUri = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: bytes,
    );
    return savedUri?.toFilePath();
  }

  // Gene - Oct, 22, 2026: Added isPdf flag to handle saving .pdf format captures.
  /*
  /// Save image bytes with specific format (.png or .jpg) to user selected location
  static Future<String?> exportImageDialogWithFormat({
    required List<int> bytes,
    required String fileName,
    required bool isJpg,
    int jpgQuality = 90,
    String? customFolderPath,
  }) async {
    final ext = isJpg ? 'jpg' : 'png';
  */
  /// Save image bytes with specific format (.png, .jpg, or .pdf) to user selected location
  static Future<String?> exportImageDialogWithFormat({
    required List<int> bytes,
    required String fileName,
    required bool isJpg,
    bool isPdf = false,
    int jpgQuality = 90,
    String? customFolderPath,
  }) async {
    final ext = isPdf ? 'pdf' : (isJpg ? 'jpg' : 'png');
    String cleanName = fileName
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')
        .replaceAll(' ', '_')
        .trim();
    if (cleanName.isEmpty) cleanName = 'screenshot';
    final targetFileName = cleanName.toLowerCase().endsWith('.$ext')
        ? cleanName
        : '$cleanName.$ext';

    List<int> bytesToSave = bytes;

    if (isJpg) {
      try {
        // Gene - Nov, 20, 2026: Prefer native OS ImageIO/WIC JPEG encoding when available on macOS/Windows, falling back to Dart isolate transcode.
        // Old implementation:
        // bytesToSave = await compute(_transcodeToJpg, (
        //   bytes: Uint8List.fromList(bytes),
        //   quality: jpgQuality,
        // ));
        Uint8List? nativeJpg;
        if (Platform.isMacOS || Platform.isWindows) {
          final decodedUi = await RenderService.decodeImageBytes(
            Uint8List.fromList(bytes),
          );
          if (decodedUi != null) {
            try {
              // Gene - Nov, 22, 2026: Request straight (un-premultiplied) RGBA bytes and slice exact ByteData bounds for native JPEG export.
              // Old implementation:
              // final rawRgba = await decodedUi.toByteData(
              //   format: ui.ImageByteFormat.rawRgba,
              // );
              // if (rawRgba != null) {
              //   nativeJpg = await CaptureService.encodeRgbaToJpg(
              //     rgba: rawRgba.buffer.asUint8List(),
              //     width: decodedUi.width,
              //     height: decodedUi.height,
              //     quality: jpgQuality,
              //   );
              // }
              final rawRgba = await decodedUi.toByteData(
                format: ui.ImageByteFormat.rawStraightRgba,
              );
              if (rawRgba != null) {
                nativeJpg = await CaptureService.encodeRgbaToJpg(
                  rgba: rawRgba.buffer.asUint8List(
                    rawRgba.offsetInBytes,
                    rawRgba.lengthInBytes,
                  ),
                  width: decodedUi.width,
                  height: decodedUi.height,
                  quality: jpgQuality,
                );
              }
            } finally {
              decodedUi.dispose();
            }
          }
        }
        bytesToSave =
            nativeJpg ??
            await compute(_transcodeToJpg, (
              bytes: Uint8List.fromList(bytes),
              quality: jpgQuality,
            ));
      } catch (e) {
        debugPrint('SnipSnap JPG encode error: $e');
      }
    }

    // Direct save if specific folder preset or custom directory is selected
    if (customFolderPath != null && customFolderPath.isNotEmpty) {
      try {
        Directory? targetDir;
        if (customFolderPath == 'downloads') {
          targetDir = await getDownloadsDirectory();
        } else if (customFolderPath == 'desktop') {
          // Gene - Nov, 24, 2026: Resolve Windows redirected Desktop (e.g. OneDrive) via FOLDERID_Desktop before USERPROFILE\Desktop fallback.
          // Old implementation:
          // final home =
          //     Platform.environment['HOME'] ??
          //     Platform.environment['USERPROFILE'];
          // if (home != null) targetDir = Directory(p.join(home, 'Desktop'));
          final knownDesktop = await CaptureService().getKnownDesktopPath();
          if (knownDesktop != null && knownDesktop.isNotEmpty) {
            targetDir = Directory(knownDesktop);
          } else {
            final home =
                Platform.environment['HOME'] ??
                Platform.environment['USERPROFILE'];
            if (home != null) targetDir = Directory(p.join(home, 'Desktop'));
          }
        } else if (customFolderPath == 'documents') {
          targetDir = await getApplicationDocumentsDirectory();
        } else {
          targetDir = Directory(customFolderPath);
        }

        if (targetDir != null && await targetDir.exists()) {
          final targetPath = p.join(targetDir.path, targetFileName);
          final file = File(targetPath);
          await file.writeAsBytes(bytesToSave);
          return targetPath;
        }
      } catch (e) {
        debugPrint('SnipSnap customFolderPath save error: $e');
      }
    }

    // Gene - Nov, 24, 2026: Only fall back to folder picker / Downloads when FilePicker.saveFile throws an exception, so user Cancel returns null cleanly without silently writing a file.
    // Old implementation:
    // // 1. Try native save file dialog with target filename
    // try {
    //   final savedUri = await FilePicker.saveFile(
    //     dialogTitle: 'Save Screenshot As',
    //     fileName: targetFileName,
    //     bytes: Uint8List.fromList(bytesToSave),
    //   );
    //   if (savedUri != null) {
    //     final finalPath = savedUri.toFilePath();
    //     return finalPath;
    //   }
    // } catch (e) {
    //   debugPrint('SnipSnap FilePicker.saveFile primary error: $e');
    // }
    // // 2. Secondary fallback: ...
    // // 3. Ultimate Fallback: ...
    try {
      // Gene - Oct, 27, 2026: Removed deprecated 'type' argument from FilePicker.saveFile as it has no effect in file_picker 13+.
      // Gene - Nov, 24, 2026: Allow unit tests to intercept saveFile cleanly without importing transitive platform_interface.
      // final savedUri = await FilePicker.saveFile(
      //   dialogTitle: 'Save Screenshot As',
      //   fileName: targetFileName,
      //   bytes: Uint8List.fromList(bytesToSave),
      // );
      final rawBytes = Uint8List.fromList(bytesToSave);
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before opening save dialog
      // Old implementation:
      // final savedUri = debugSaveFileOverride != null
      //     ? await debugSaveFileOverride!(
      //         dialogTitle: 'Save Screenshot As',
      //         fileName: targetFileName,
      //         bytes: rawBytes,
      //       )
      //     : await FilePicker.saveFile(
      //         dialogTitle: 'Save Screenshot As',
      //         fileName: targetFileName,
      //         bytes: rawBytes,
      //       );
      final Uri? savedUri;
      if (debugSaveFileOverride != null) {
        savedUri = await debugSaveFileOverride!(
          dialogTitle: 'Save Screenshot As',
          fileName: targetFileName,
          bytes: rawBytes,
        );
      } else {
        await ensureFilePickerReady();
        savedUri = await FilePicker.saveFile(
          dialogTitle: 'Save Screenshot As',
          fileName: targetFileName,
          bytes: rawBytes,
        );
      }

      if (savedUri != null) {
        final finalPath = savedUri.toFilePath();
        return finalPath;
      }
      return null;
    } catch (e) {
      debugPrint('SnipSnap FilePicker.saveFile primary error: $e');

      // 2. Secondary fallback: Prompt user to choose target folder when saveFile fails with an error
      // Gene - Dec, 02, 2026: Migrated from deprecated FilePicker.getDirectoryPath to FilePicker.pickDirectory (file_picker ^13.4.0).
      // Old implementation:
      // try {
      //   final dirPath = await FilePicker.getDirectoryPath(
      //     dialogTitle: 'Select Folder to Save Screenshot',
      //   );
      //   if (dirPath != null && dirPath.trim().isNotEmpty) {
      //     final targetPath = p.join(dirPath, targetFileName);
      //     final file = File(targetPath);
      //     await file.writeAsBytes(bytesToSave);
      //     return targetPath;
      //   }
      //   return null;
      // } catch (e2) {
      //   debugPrint('SnipSnap getDirectoryPath fallback error: $e2');
      // }
      try {
        // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before opening fallback folder picker
        // Old implementation:
        // final dirUri = await FilePicker.pickDirectory(
        //   dialogTitle: 'Select Folder to Save Screenshot',
        // );
        await ensureFilePickerReady();
        final dirUri = await FilePicker.pickDirectory(
          dialogTitle: 'Select Folder to Save Screenshot',
        );
        final dirPath = dirUri?.toFilePath();
        if (dirPath != null && dirPath.trim().isNotEmpty) {
          final targetPath = p.join(dirPath, targetFileName);
          final file = File(targetPath);
          await file.writeAsBytes(bytesToSave);
          return targetPath;
        }
        return null;
      } catch (e2) {
        debugPrint('SnipSnap pickDirectory fallback error: $e2');
      }

      // 3. Ultimate Fallback: Save directly to user's Downloads directory only if native file pickers throw
      try {
        final downloadsDir = await getDownloadsDirectory();
        if (downloadsDir != null && downloadsDir.existsSync()) {
          final targetPath = p.join(downloadsDir.path, targetFileName);
          final file = File(targetPath);
          await file.writeAsBytes(bytesToSave);
          return targetPath;
        }
      } catch (e3) {
        debugPrint('SnipSnap downloads directory fallback error: $e3');
      }
    }

    return null;
  }

  /// Write image bytes to temporary or cache file
  static Future<String> saveTempImage(List<int> bytes) async {
    final tempDir = await Directory.systemTemp.createTemp('snipsnap_');
    final file = File(
      p.join(
        tempDir.path,
        'edited_${DateTime.now().millisecondsSinceEpoch}.png',
      ),
    );
    await file.writeAsBytes(bytes);
    return file.path;
  }

  // Gene - Nov, 13, 2026: Detect unfinalized AVAssetWriter MP4 files whose mdat box still has size=0 (extending to EOF) and no moov atom.
  static Future<bool> _isFinalizedMp4File(File file) async {
    RandomAccessFile? raf;
    try {
      raf = await file.open();
      final fileLen = await raf.length();
      if (fileLen <= 0) return false;
      if (fileLen < 44) return true;

      var pos = 0;
      for (var i = 0; i < 32 && pos + 8 <= fileLen; i++) {
        await raf.setPosition(pos);
        final hdr = await raf.read(8);
        if (hdr.length < 8) break;
        final view = ByteData.sublistView(hdr);
        final len32 = view.getUint32(0, Endian.big);
        final fourcc = String.fromCharCodes(hdr.sublist(4, 8));
        if (fourcc == 'moov') return true;
        if (fourcc == 'mdat' && len32 == 0) return false;

        int boxLen = len32;
        if (len32 == 1) {
          if (pos + 16 > fileLen) break;
          final extHdr = await raf.read(8);
          if (extHdr.length < 8) break;
          boxLen = ByteData.sublistView(extHdr).getUint64(0, Endian.big);
        } else if (len32 == 0) {
          boxLen = fileLen - pos;
        }
        if (boxLen < 8 || pos + boxLen > fileLen) break;
        pos += boxLen;
      }
      return true;
    } catch (_) {
      return true;
    } finally {
      await raf?.close();
    }
  }

  // Gene - Nov, 20, 2026: Added paginated loadHistoryPage and adoptOrphanedFilesInDirectory for fast non-blocking startup; refactored loadHistory to reuse adoptOrphanedFilesInDirectory.
  // Gene - Nov, 25, 2026: Extracted _filterExistingCaptures helper and added loadRecentHistoryPage and loadArchiveHistoryPage.
  // Old implementation:
  // static Future<({List<CaptureItem> items, int dbCount, bool hasMore})>
  // loadHistoryPage({int limit = 30, int offset = 0}) async {
  //   final items = <CaptureItem>[];
  //   try {
  //     final dbItems = await DatabaseService.loadCapturesFromDb(
  //       limit: limit,
  //       offset: offset,
  //     );
  //     if (dbItems.isEmpty) {
  //       return (items: items, dbCount: 0, hasMore: false);
  //     }
  //     final existsList = await Future.wait(
  //       dbItems.map((item) => File(item.filePath).exists()),
  //     );
  //     for (var i = 0; i < dbItems.length; i++) {
  //       if (existsList[i]) {
  //         items.add(dbItems[i]);
  //       }
  //     }
  //     return (
  //       items: items,
  //       dbCount: dbItems.length,
  //       hasMore: dbItems.length >= limit,
  //     );
  //   } catch (e) {
  //     debugPrint('SnipSnap loadHistoryPage error: $e');
  //     return (items: items, dbCount: 0, hasMore: false);
  //   }
  // }
  static Future<({List<CaptureItem> items, int dbCount, bool hasMore})>
  loadHistoryPage({int limit = 30, int offset = 0}) async {
    final items = <CaptureItem>[];
    try {
      final dbItems = await DatabaseService.loadCapturesFromDb(
        limit: limit,
        offset: offset,
      );
      if (dbItems.isEmpty) {
        return (items: items, dbCount: 0, hasMore: false);
      }
      final existing = await _filterExistingCaptures(dbItems);
      return (
        items: existing,
        dbCount: dbItems.length,
        hasMore: dbItems.length >= limit,
      );
    } catch (e) {
      debugPrint('SnipSnap loadHistoryPage error: $e');
      return (items: items, dbCount: 0, hasMore: false);
    }
  }

  // Gene - Nov, 25, 2026: Added 7-day recent history and older-date archive paginated loaders plus shared existence filter helper.
  static Future<List<CaptureItem>> _filterExistingCaptures(
    List<CaptureItem> dbItems,
  ) async {
    if (dbItems.isEmpty) return <CaptureItem>[];
    final existsList = await Future.wait(
      dbItems.map((item) => File(item.filePath).exists()),
    );
    return [
      for (var i = 0; i < dbItems.length; i++)
        if (existsList[i]) dbItems[i],
    ];
  }

  static Future<
    ({List<CaptureItem> items, int dbCount, bool hasMore, int olderCount})
  >
  loadRecentHistoryPage({
    required DateTime since,
    int limit = 30,
    int offset = 0,
    bool includeOlderCount = true,
  }) async {
    try {
      final dbItemsFuture = DatabaseService.loadCapturesSinceFromDb(
        since,
        limit: limit,
        offset: offset,
      );
      final olderCountFuture = includeOlderCount
          ? DatabaseService.countCapturesBeforeFromDb(since)
          : Future<int>.value(0);
      final dbItems = await dbItemsFuture;
      final olderCount = await olderCountFuture;
      final existing = await _filterExistingCaptures(dbItems);
      return (
        items: existing,
        dbCount: dbItems.length,
        hasMore: dbItems.length >= limit,
        olderCount: olderCount,
      );
    } catch (e) {
      debugPrint('SnipSnap loadRecentHistoryPage error: $e');
      return (
        items: <CaptureItem>[],
        dbCount: 0,
        hasMore: false,
        olderCount: 0,
      );
    }
  }

  static Future<({List<CaptureItem> items, int dbCount, bool hasMore})>
  loadArchiveHistoryPage({
    DateTime? before,
    int limit = 60,
    int offset = 0,
  }) async {
    try {
      final dbItems = before != null
          ? await DatabaseService.loadCapturesBeforeFromDb(
              before,
              limit: limit,
              offset: offset,
            )
          : await DatabaseService.loadCapturesFromDb(
              limit: limit,
              offset: offset,
            );
      final existing = await _filterExistingCaptures(dbItems);
      return (
        items: existing,
        dbCount: dbItems.length,
        hasMore: dbItems.length >= limit,
      );
    } catch (e) {
      debugPrint('SnipSnap loadArchiveHistoryPage error: $e');
      return (items: <CaptureItem>[], dbCount: 0, hasMore: false);
    }
  }

  /// Scans the SnipSnap/Captures directory for image/video files not yet
  /// tracked in [knownPaths] (skipping hidden files and [knownThumbnails])
  /// and registers them in SQLite.
  static Future<List<CaptureItem>> adoptOrphanedFilesInDirectory({
    required Set<String> knownPaths,
    required Set<String> knownThumbnails,
  }) async {
    final adopted = <CaptureItem>[];
    try {
      // Gene - Dec, 29, 2026: normalize paths before lookup so mixed slashes on Windows don't re-adopt existing files
      final normalizedKnownPaths = knownPaths.map(p.normalize).toSet();
      final normalizedKnownThumbnails = knownThumbnails
          .map(p.normalize)
          .toSet();
      final docsDir = await getApplicationDocumentsDirectory();
      final snapDir = Directory(p.join(docsDir.path, 'SnipSnap', 'Captures'));
      if (!await snapDir.exists()) return adopted;

      final files = await snapDir.list().toList();
      for (final f in files) {
        // Gene - Dec, 02, 2026: Match media extensions case-insensitively so uppercase .PNG/.JPG/.MP4 files are adopted on Windows/macOS/Linux.
        // Old implementation:
        // if (f is File &&
        //     (f.path.endsWith('.png') ||
        //         f.path.endsWith('.jpg') ||
        //         f.path.endsWith('.jpeg') ||
        //         f.path.endsWith('.mp4'))) {
        final lowerPath = f.path.toLowerCase();
        // Gene - Dec, 26, 2026: skip companion webcam mp4 and backup files during orphan scan
        if (lowerPath.endsWith('.snipsnap.cam.mp4') ||
            lowerPath.endsWith('.snipsnap.cam.mp4.bak')) {
          continue;
        }
        if (f is File &&
            (lowerPath.endsWith('.png') ||
                lowerPath.endsWith('.jpg') ||
                lowerPath.endsWith('.jpeg') ||
                lowerPath.endsWith('.mp4'))) {
          final baseName = p.basename(f.path);
          final normalizedPath = p.normalize(f.path);
          // if (baseName.startsWith('.') ||
          //     baseName.startsWith('rec_thumb_') ||
          //     knownThumbnails.contains(f.path)) {
          //   continue;
          // }
          // if (!knownPaths.contains(f.path)) {
          if (baseName.startsWith('.') ||
              baseName.startsWith('rec_thumb_') ||
              normalizedKnownThumbnails.contains(normalizedPath)) {
            continue;
          }
          if (!normalizedKnownPaths.contains(normalizedPath)) {
            // final isVideo = f.path.endsWith('.mp4');
            final isVideo = lowerPath.endsWith('.mp4');
            if (isVideo && !await _isFinalizedMp4File(f)) {
              continue;
            }
            final stat = await f.stat();
            int w = 0;
            int h = 0;
            if (!isVideo) {
              final dims = await ImageHeaderParser.readDimensions(f.path);
              if (dims != null) {
                w = dims.width;
                h = dims.height;
              }
            }
            final prefix = isVideo ? 'Recording' : 'Snap';
            final newItem = CaptureItem(
              id: '${stat.modified.millisecondsSinceEpoch}_${p.basename(f.path)}',
              filePath: f.path,
              title:
                  '$prefix ${stat.modified.hour.toString().padLeft(2, '0')}:${stat.modified.minute.toString().padLeft(2, '0')}:${stat.modified.second.toString().padLeft(2, '0')}',
              createdAt: stat.modified,
              width: w,
              height: h,
              mediaType: isVideo
                  ? CaptureMediaType.video
                  : CaptureMediaType.image,
            );
            adopted.add(newItem);
            knownPaths.add(f.path);
            await DatabaseService.saveCaptureToDb(newItem);
          }
        }
      }
    } catch (e) {
      debugPrint('SnipSnap orphan scan error: $e');
    }
    return adopted;
  }

  /// Load persistent capture history from Drift SQLite local database
  // Old implementation:
  // static Future<List<CaptureItem>> loadHistory() async {
  //   ... full inline directory scan ...
  // }
  static Future<List<CaptureItem>> loadHistory() async {
    final items = <CaptureItem>[];
    try {
      // Gene - Nov, 17, 2026: Parallelize file-existence checks across all DB history items using Future.wait instead of sequential awaits.
      final dbItems = await DatabaseService.loadCapturesFromDb();
      final existsList = await Future.wait(
        dbItems.map((item) => File(item.filePath).exists()),
      );
      for (var i = 0; i < dbItems.length; i++) {
        if (existsList[i]) {
          items.add(dbItems[i]);
        }
      }

      // Also scan directory for any existing images not yet in Drift DB
      final existingPaths = items.map((i) => i.filePath).toSet();
      final knownThumbnails = items
          .map((i) => i.thumbnailPath)
          .whereType<String>()
          .toSet();
      final adopted = await adoptOrphanedFilesInDirectory(
        knownPaths: existingPaths,
        knownThumbnails: knownThumbnails,
      );
      items.addAll(adopted);

      items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } catch (e) {
      debugPrint('SnipSnap storage error: $e');
    }
    return items;
  }

  /// Save capture history to Drift SQLite local database
  static Future<void> saveHistory(List<CaptureItem> items) async {
    await DatabaseService.saveAllCapturesToDb(items);
  }

  /// Save single capture item to Drift SQLite local database
  static Future<void> saveCaptureItem(CaptureItem item) async {
    await DatabaseService.saveCaptureToDb(item);
  }

  /// Delete capture from Drift SQLite local database
  static Future<void> deleteCaptureItem(String id) async {
    await DatabaseService.deleteCaptureFromDb(id);
  }

  /// Returns the default screenshot captures library directory
  static Future<Directory> getLibraryDirectory() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final snapDir = Directory(p.join(docsDir.path, 'SnipSnap', 'Captures'));
    try {
      if (!await snapDir.exists()) {
        await snapDir.create(recursive: true);
      }
    } catch (e) {
      debugPrint('SnipSnap getLibraryDirectory create note: $e');
    }
    return snapDir;
  }

  /// Opens the screenshots library directory in the native file manager (Finder / Explorer / Files)
  static Future<bool> openLibraryFolder() async {
    try {
      final dir = await getLibraryDirectory();
      return await openFolder(dir.path);
    } catch (e) {
      debugPrint('SnipSnap openLibraryFolder error: $e');
      return false;
    }
  }

  /// Opens a folder path in the native file manager
  static Future<bool> openFolder(String folderPath) async {
    try {
      if (Platform.isMacOS) {
        final result = await Process.run('open', [folderPath]);
        return result.exitCode == 0;
      } else if (Platform.isWindows) {
        // Not gated on the exit code: `explorer.exe` routinely returns 1 even
        // when it opened the window, so checking it reported failure for a
        // folder the user was already looking at.
        await Process.run('explorer.exe', [folderPath.replaceAll('/', '\\')]);
        return true;
      } else if (Platform.isLinux) {
        final result = await Process.run('xdg-open', [folderPath]);
        return result.exitCode == 0;
      }
      return false;
    } catch (e) {
      debugPrint('SnipSnap openFolder error: $e');
      return false;
    }
  }

  /// Reveals/selects a specific file inside the native file manager
  static Future<bool> revealFileInFolder(String filePath) async {
    try {
      if (Platform.isMacOS) {
        final result = await Process.run('open', ['-R', filePath]);
        return result.exitCode == 0;
      } else if (Platform.isWindows) {
        // One argument, not two: `explorer /select,C:\path` is a single token
        // and splitting it left explorer opening Documents instead of
        // selecting the file. Exit code ignored for the reason above.
        await Process.run('explorer.exe', [
          '/select,${filePath.replaceAll('/', '\\')}',
        ]);
        return true;
      } else if (Platform.isLinux) {
        final dir = p.dirname(filePath);
        final result = await Process.run('xdg-open', [dir]);
        return result.exitCode == 0;
      }
      return false;
    } catch (e) {
      debugPrint('SnipSnap revealFileInFolder error: $e');
      return false;
    }
  }
}
