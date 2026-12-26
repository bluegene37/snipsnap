part of '../main_screen.dart';

// Gene - Dec, 26, 2026: video studio, trim/cut, and export flows extracted from main_screen.dart
extension _MainScreenVideoStudio on _MainScreenState {
  Future<void> _handleGrabVideoFrame(int timestampMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    await _runBusy('Extracting video frame\u2026', () async {
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'frame',
        extension: 'png',
      );
      final savedPath = await _captureService.extractVideoFrame(
        videoPath: capture.filePath,
        targetPath: targetPath,
        timestampMs: timestampMs,
      );
      if (savedPath != null && File(savedPath).existsSync()) {
        await _addCaptureFromPath(savedPath);
        _showToast('Extracted frame as screenshot! Ready for markup.');
      } else if (mounted &&
          capture.thumbnailPath != null &&
          File(capture.thumbnailPath!).existsSync()) {
        // Fallback to copying thumbnail if native frame grab at arbitrary timestamp is unavailable
        await File(capture.thumbnailPath!).copy(targetPath);
        await _addCaptureFromPath(targetPath);
        _showToast('Extracted frame as screenshot!');
      } else {
        _showToast('Could not extract frame from video');
      }
    });
  }

  // Gene - Nov, 13, 2026: Added non-destructive in-place Cut/Trim + Undo/Restore Original, Save Copy, and Animated GIF export.
  // Old implementation:
  // Future<void> _handleTrimVideo(int startMs, int endMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (endMs <= startMs + 200) {
  //     _showToast('Trimmed range must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Trimming video\u2026', () async {
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_trim',
  //       extension: 'mp4',
  //     );
  //     final thumbPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_thumb',
  //       extension: 'png',
  //     );
  //     final savedPath = await _captureService.trimVideo(
  //       videoPath: capture.filePath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //     );
  //     if (savedPath != null && File(savedPath).existsSync()) {
  //       await _captureService.extractVideoFrame(
  //         videoPath: savedPath,
  //         targetPath: thumbPath,
  //         timestampMs: 0,
  //       );
  //       final durationMs = endMs - startMs;
  //       final result = ScreenRecordingResult(
  //         filePath: savedPath,
  //         thumbnailPath: File(thumbPath).existsSync()
  //             ? thumbPath
  //             : capture.thumbnailPath,
  //         durationMs: durationMs,
  //         width: capture.width,
  //         height: capture.height,
  //         hasAudio: capture.hasAudio,
  //       );
  //       _handleRecordingCompleted(result);
  //     } else {
  //       _showToast('Failed to trim video clip');
  //     }
  //   });
  // }
  Future<void> _ensureOriginalVideoBackup(CaptureItem capture) async {
    final backupPath = await _captureService.getOriginalBackupPath(capture.id);
    if (!File(backupPath).existsSync() && File(capture.filePath).existsSync()) {
      await File(capture.filePath).copy(backupPath);
    }
  }

  Future<void> _applyInPlaceVideoEdit({
    required CaptureItem capture,
    required String newFilePath,
    required int newDurationMs,
  }) async {
    await _ensureOriginalVideoBackup(capture);
    final stack = _videoEditUndoStacks.putIfAbsent(capture.id, () => []);
    stack.add((filePath: capture.filePath, durationMs: capture.durationMs));

    final thumbPath = await _captureService.generateNewThumbnailPath(
      prefix: 'rec_thumb',
    );
    await _captureService.extractVideoFrame(
      videoPath: newFilePath,
      targetPath: thumbPath,
      timestampMs: 0,
    );
    final updatedThumb = File(thumbPath).existsSync()
        ? thumbPath
        : capture.thumbnailPath;
    if (updatedThumb != capture.thumbnailPath &&
        capture.thumbnailPath != null &&
        File(capture.thumbnailPath!).existsSync()) {
      try {
        await File(capture.thumbnailPath!).delete();
      } catch (_) {}
    }

    final updated = capture.copyWith(
      filePath: newFilePath,
      durationMs: newDurationMs,
      thumbnailPath: updatedThumb,
    );
    if (!mounted) return;
    _mutate(() {
      final idx = _captures.indexWhere((c) => c.id == capture.id);
      if (idx != -1) _captures[idx] = updated;
      if (_activeCapture?.id == capture.id) _activeCapture = updated;
    });
    unawaited(StorageService.saveCaptureItem(updated));
  }

  // Gene - Dec, 26, 2026: check/request camera access before enabling Webcam PiP
  Future<void> _handleToggleRecordWebcam(bool enabled) async {
    if (!enabled) {
      await _recordingController.setRecordWebcam(false);
      return;
    }
    var authorized = await _captureService.cameraAuthorized();
    if (!authorized) {
      authorized = await _captureService.requestCameraAccess();
    }
    if (!mounted) return;
    if (!authorized) {
      _showToast('Camera access is required for Webcam PiP.');
      return;
    }
    await _recordingController.setRecordWebcam(true);
    unawaited(_recordingController.refreshVideoDevices());
  }

  Future<void> _replaceFileSafely(File tempFile, String destPath) async {
    final destFile = File(destPath);
    if (!await destFile.parent.exists()) {
      await destFile.parent.create(recursive: true);
    }
    try {
      await tempFile.rename(destPath);
    } on FileSystemException {
      if (await destFile.exists()) {
        await destFile.delete();
      }
      try {
        await tempFile.rename(destPath);
      } on FileSystemException {
        await tempFile.copy(destPath);
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      }
    }
  }

  // Gene - Dec, 26, 2026: sync sidecar timestamps on trim/cut/undo and wire Video Studio exports
  // Gene - Dec, 26, 2026: load companion webcam path alongside studio sidecar
  // Future<void> _loadVideoStudioForCapture(CaptureItem capture) async {
  //   final loaded = await VideoStudioStorage.load(capture.filePath);
  //   if (!mounted || _activeCapture?.id != capture.id) return;
  //   setState(() {
  //     _activeVideoStudioConfig = loaded;
  //     _selectedZoomSegmentId = null;
  //   });
  // }
  Future<void> _loadVideoStudioForCapture(CaptureItem capture) async {
    final loadedFuture = VideoStudioStorage.load(capture.filePath);
    final webcamFuture = VideoStudioStorage.existingWebcamPath(
      capture.filePath,
    );
    final loaded = await loadedFuture;
    final camPath = await webcamFuture;
    if (!mounted || _activeCapture?.id != capture.id) return;
    _mutate(() {
      _activeVideoStudioConfig = loaded;
      _activeVideoWebcamPath = camPath;
      _selectedZoomSegmentId = null;
    });
  }

  Future<void> _flushPendingVideoStudioSave() async {
    if (_videoStudioSaveDebounce?.isActive ?? false) {
      _videoStudioSaveDebounce!.cancel();
      final capture = _activeCapture;
      if (capture != null && capture.isVideo) {
        await VideoStudioStorage.save(
          capture.filePath,
          _activeVideoStudioConfig,
        );
      }
    }
  }

  void _cancelActiveVideoExportOnSwitch() {
    if (_videoExportProgress != null) {
      _videoExportCancelled = true;
      _videoExportGeneration++;
      _videoExportProgress = null;
      unawaited(_videoStudioExportService.cancelExport());
    }
  }

  Future<void> _syncVideoBackdropImage(CaptureItem? capture) async {
    final framing = capture?.framing;
    final path = framing?.backgroundImagePath;
    if (capture == null ||
        !capture.isVideo ||
        framing == null ||
        framing.backdropKind != FramingBackdropKind.image ||
        path == null ||
        path.isEmpty) {
      _videoBackdropLoadToken++;
      _videoBackdropImage?.dispose();
      _videoBackdropImage = null;
      _videoBackdropImagePath = null;
      if (mounted && _backdropImageMissing) {
        _mutate(() => _backdropImageMissing = false);
      }
      return;
    }

    if (_videoBackdropImagePath == path && _videoBackdropImage != null) {
      if (mounted && _backdropImageMissing) {
        _mutate(() => _backdropImageMissing = false);
      }
      return;
    }

    final token = ++_videoBackdropLoadToken;
    _videoBackdropImagePath = path;
    final decoded = await RenderService.decodeImageFile(path);
    if (!mounted ||
        token != _videoBackdropLoadToken ||
        _activeCapture?.id != capture.id) {
      decoded?.dispose();
      return;
    }
    if (decoded == null) {
      _videoBackdropImage?.dispose();
      _videoBackdropImage = null;
      _mutate(() => _backdropImageMissing = true);
      return;
    }
    _mutate(() {
      _videoBackdropImage?.dispose();
      _videoBackdropImage = decoded;
      _backdropImageMissing = false;
    });
  }

  void _handleVideoStudioConfigChanged(VideoStudioConfig next) {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    _mutate(() {
      _activeVideoStudioConfig = next;
      if (_selectedZoomSegmentId != null &&
          !next.zoomSegments.any((s) => s.id == _selectedZoomSegmentId)) {
        _selectedZoomSegmentId = null;
      }
    });
    _videoStudioSaveDebounce?.cancel();
    final targetPath = capture.filePath;
    _videoStudioSaveDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      unawaited(VideoStudioStorage.save(targetPath, next));
    });
  }

  void _handleCancelVideoExport() {
    if (_videoExportProgress == null) return;
    _videoExportCancelled = true;
    unawaited(_videoStudioExportService.cancelExport());
  }

  // Gene - Dec, 26, 2026: route studio video/GIF save dialog through StorageService.saveFileBytes
  // Future<String?> _saveVideoExportWithPicker({
  //   required String tempPath,
  //   required String dialogTitle,
  //   required String fileName,
  // }) async {
  //   final bytes = await File(tempPath).readAsBytes();
  //   Uri? savedUri;
  //   if (StorageService.debugSaveFileOverride != null) {
  //     savedUri = await StorageService.debugSaveFileOverride!(
  //       dialogTitle: dialogTitle,
  //       fileName: fileName,
  //       bytes: bytes,
  //     );
  //     if (savedUri != null) {
  //       final destPath = savedUri.toFilePath();
  //       if (destPath != tempPath) {
  //         await File(destPath).writeAsBytes(bytes, flush: true);
  //       }
  //     }
  //   } else {
  //     await StorageService.ensureFilePickerReady();
  //     savedUri = await FilePicker.saveFile(
  //       dialogTitle: dialogTitle,
  //       fileName: fileName,
  //       bytes: bytes,
  //     );
  //   }
  //   return savedUri?.toFilePath();
  // }
  Future<String?> _saveVideoExportWithPicker({
    required String tempPath,
    required String dialogTitle,
    required String fileName,
  }) async {
    final bytes = await File(tempPath).readAsBytes();
    return StorageService.saveFileBytes(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: bytes,
    );
  }

  Future<void> _handleSaveVideoStudioCopy(
    int startMs,
    int endMs, {
    required bool bakeStudio,
  }) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Selected range must be at least 0.2 seconds');
      return;
    }
    if (_videoExportProgress != null) return;

    final exportGen = ++_videoExportGeneration;
    _videoExportCancelled = false;
    _mutate(() => _videoExportProgress = 0.0);

    final tempPath = p.join(
      Directory.systemTemp.path,
      'snipsnap_studio_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );
    try {
      final sourceSize = Size(
        capture.width > 0 ? capture.width.toDouble() : 1280.0,
        capture.height > 0 ? capture.height.toDouble() : 720.0,
      );
      final exportedPath = await _videoStudioExportService.exportMp4(
        videoPath: capture.filePath,
        targetPath: tempPath,
        startMs: startMs,
        endMs: endMs,
        sourceVideoSize: sourceSize,
        framing: _activeFraming,
        studioConfig: _activeVideoStudioConfig,
        // Gene - Dec, 26, 2026: include companion webcam track in studio MP4 export
        webcamPath: _activeVideoWebcamPath,
        bakeStudio: bakeStudio,
        isDark: _theme.isDark,
        autoEdgeColor: _activeSampledEdgeColor,
        onProgress: (progress) {
          if (!mounted || exportGen != _videoExportGeneration) return;
          _mutate(() => _videoExportProgress = progress.clamp(0.0, 1.0));
        },
      );
      if (!mounted || exportGen != _videoExportGeneration) return;
      if (_videoExportCancelled) {
        _showToast('Video export cancelled');
        return;
      }
      if (exportedPath == null || !File(exportedPath).existsSync()) {
        _showToast('Failed to export video');
        return;
      }
      _mutate(() => _videoExportProgress = null);

      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final baseName = sanitized.isEmpty ? 'recording' : sanitized;
      final suffix = bakeStudio ? '_studio' : '_raw';
      final savedPath = await _saveVideoExportWithPicker(
        tempPath: exportedPath,
        dialogTitle: bakeStudio ? 'Export Studio MP4' : 'Export Raw MP4',
        fileName: '$baseName$suffix.mp4',
      );
      if (!mounted) return;
      if (savedPath != null) {
        _showToast('Exported MP4: ${p.basename(savedPath)}');
      }
    } catch (e) {
      debugPrint('SnipSnap studio MP4 export error: $e');
      if (mounted && exportGen == _videoExportGeneration) {
        _showToast(
          _videoExportCancelled
              ? 'Video export cancelled'
              : 'Failed to export video',
        );
      }
    } finally {
      if (mounted &&
          exportGen == _videoExportGeneration &&
          _videoExportProgress != null) {
        _mutate(() => _videoExportProgress = null);
      }
      try {
        final f = File(tempPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  Future<void> _handleExportVideoStudioGif(
    int startMs,
    int endMs,
    int fps,
    int maxWidth, {
    required bool bakeStudio,
  }) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Selected range must be at least 0.2 seconds');
      return;
    }
    if (_videoExportProgress != null) return;

    final exportGen = ++_videoExportGeneration;
    _videoExportCancelled = false;
    _mutate(() => _videoExportProgress = 0.0);

    final tempPath = p.join(
      Directory.systemTemp.path,
      'snipsnap_studio_${DateTime.now().millisecondsSinceEpoch}.gif',
    );
    try {
      final sourceSize = Size(
        capture.width > 0 ? capture.width.toDouble() : 1280.0,
        capture.height > 0 ? capture.height.toDouble() : 720.0,
      );
      final exportedPath = await _videoStudioExportService.exportGif(
        videoPath: capture.filePath,
        targetPath: tempPath,
        startMs: startMs,
        endMs: endMs,
        sourceVideoSize: sourceSize,
        framing: _activeFraming,
        studioConfig: _activeVideoStudioConfig,
        // Gene - Dec, 26, 2026: include companion webcam track in studio GIF export
        webcamPath: _activeVideoWebcamPath,
        fps: fps,
        maxWidth: maxWidth,
        bakeStudio: bakeStudio,
        isDark: _theme.isDark,
        autoEdgeColor: _activeSampledEdgeColor,
        onProgress: (progress) {
          if (!mounted || exportGen != _videoExportGeneration) return;
          _mutate(() => _videoExportProgress = progress.clamp(0.0, 1.0));
        },
      );
      if (!mounted || exportGen != _videoExportGeneration) return;
      if (_videoExportCancelled) {
        _showToast('GIF export cancelled');
        return;
      }
      if (exportedPath == null || !File(exportedPath).existsSync()) {
        _showToast('Failed to export animated GIF');
        return;
      }
      _mutate(() => _videoExportProgress = null);

      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final savedPath = await _saveVideoExportWithPicker(
        tempPath: exportedPath,
        dialogTitle: 'Export Animated GIF',
        fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.gif',
      );
      if (!mounted) return;
      if (savedPath != null) {
        _showToast('Exported GIF: ${p.basename(savedPath)}');
      }
    } catch (e) {
      debugPrint('SnipSnap studio GIF export error: $e');
      if (mounted && exportGen == _videoExportGeneration) {
        _showToast(
          _videoExportCancelled
              ? 'GIF export cancelled'
              : 'Failed to export animated GIF',
        );
      }
    } finally {
      if (mounted &&
          exportGen == _videoExportGeneration &&
          _videoExportProgress != null) {
        _mutate(() => _videoExportProgress = null);
      }
      try {
        final f = File(tempPath);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }

  // Future<void> _handleTrimVideo(int startMs, int endMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (endMs <= startMs + 200) {
  //     _showToast('Trimmed range must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Trimming video\u2026', () async {
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_trim',
  //       extension: 'mp4',
  //     );
  //     final savedPath = await _captureService.trimVideo(
  //       videoPath: capture.filePath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //     );
  //     if (savedPath != null && File(savedPath).existsSync()) {
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: savedPath,
  //         newDurationMs: endMs - startMs,
  //       );
  //       _showToast('Trimmed clip in-place (Undo available)');
  //     } else {
  //       _showToast('Failed to trim video clip');
  //     }
  //   });
  // }
  //
  // Future<void> _handleCutVideo(int cutStartMs, int cutEndMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (cutEndMs <= cutStartMs + 200) {
  //     _showToast('Cut selection must be at least 0.2 seconds');
  //     return;
  //   }
  //   if (capture.durationMs - (cutEndMs - cutStartMs) < 200) {
  //     _showToast('Remaining video must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Cutting selection\u2026', () async {
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_cut',
  //       extension: 'mp4',
  //     );
  //     final res = await _captureService.cutVideo(
  //       videoPath: capture.filePath,
  //       cutStartMs: cutStartMs,
  //       cutEndMs: cutEndMs,
  //       targetPath: targetPath,
  //     );
  //     if (res != null && File(res.filePath).existsSync()) {
  //       final nextDur = res.durationMs > 0
  //           ? res.durationMs
  //           : (capture.durationMs - (cutEndMs - cutStartMs)).clamp(
  //               200,
  //               36000000,
  //             );
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: res.filePath,
  //         newDurationMs: nextDur,
  //       );
  //       _showToast('Removed selected segment (Undo available)');
  //     } else {
  //       _showToast('Could not cut selected segment');
  //     }
  //   });
  // }
  // Gene - Dec, 26, 2026: trim/cut companion webcam track in sync after backup and player release
  // Future<void> _handleTrimVideo(int startMs, int endMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (endMs <= startMs + 200) {
  //     _showToast('Trimmed range must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Trimming video\u2026', () async {
  //     await _flushPendingVideoStudioSave();
  //     await VideoStudioStorage.backupForUndo(capture.filePath);
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_trim',
  //       extension: 'mp4',
  //     );
  //     final savedPath = await _captureService.trimVideo(
  //       videoPath: capture.filePath,
  //       targetPath: targetPath,
  //       startMs: startMs,
  //       endMs: endMs,
  //     );
  //     if (savedPath != null && File(savedPath).existsSync()) {
  //       final remapped = VideoStudioStorage.remapAfterTrim(
  //         _activeVideoStudioConfig,
  //         startMs: startMs,
  //         endMs: endMs,
  //       );
  //       await VideoStudioStorage.save(savedPath, remapped);
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: savedPath,
  //         newDurationMs: endMs - startMs,
  //       );
  //       if (!mounted) return;
  //       if (_activeCapture?.id == capture.id) {
  //         setState(() {
  //           _activeVideoStudioConfig = remapped;
  //           _selectedZoomSegmentId = null;
  //           _activeVideoPositionMs = 0;
  //         });
  //       }
  //       _showToast('Trimmed clip in-place (Undo available)');
  //     } else {
  //       _showToast('Failed to trim video clip');
  //     }
  //   });
  // }
  //
  // Future<void> _handleCutVideo(int cutStartMs, int cutEndMs) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   if (cutEndMs <= cutStartMs + 200) {
  //     _showToast('Cut selection must be at least 0.2 seconds');
  //     return;
  //   }
  //   if (capture.durationMs - (cutEndMs - cutStartMs) < 200) {
  //     _showToast('Remaining video must be at least 0.2 seconds');
  //     return;
  //   }
  //   await _runBusy('Cutting selection\u2026', () async {
  //     await _flushPendingVideoStudioSave();
  //     await VideoStudioStorage.backupForUndo(capture.filePath);
  //     final targetPath = await _captureService.generateNewMediaPath(
  //       prefix: 'rec_cut',
  //       extension: 'mp4',
  //     );
  //     final res = await _captureService.cutVideo(
  //       videoPath: capture.filePath,
  //       cutStartMs: cutStartMs,
  //       cutEndMs: cutEndMs,
  //       targetPath: targetPath,
  //     );
  //     if (res != null && File(res.filePath).existsSync()) {
  //       final nextDur = res.durationMs > 0
  //           ? res.durationMs
  //           : (capture.durationMs - (cutEndMs - cutStartMs)).clamp(
  //               200,
  //               36000000,
  //             );
  //       final remapped = VideoStudioStorage.remapAfterCut(
  //         _activeVideoStudioConfig,
  //         cutStartMs: cutStartMs,
  //         cutEndMs: cutEndMs,
  //       );
  //       await VideoStudioStorage.save(res.filePath, remapped);
  //       await _applyInPlaceVideoEdit(
  //         capture: capture,
  //         newFilePath: res.filePath,
  //         newDurationMs: nextDur,
  //       );
  //       if (!mounted) return;
  //       if (_activeCapture?.id == capture.id) {
  //         setState(() {
  //           _activeVideoStudioConfig = remapped;
  //           _selectedZoomSegmentId = null;
  //           _activeVideoPositionMs = 0;
  //         });
  //       }
  //       _showToast('Removed selected segment (Undo available)');
  //     } else {
  //       _showToast('Could not cut selected segment');
  //     }
  //   });
  // }
  Future<void> _handleTrimVideo(int startMs, int endMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Trimmed range must be at least 0.2 seconds');
      return;
    }
    await _runBusy('Trimming video\u2026', () async {
      await _flushPendingVideoStudioSave();
      final camPath =
          _activeVideoWebcamPath ??
          await VideoStudioStorage.existingWebcamPath(capture.filePath);
      await VideoStudioStorage.backupForUndo(capture.filePath);
      await _captureService.releaseVideoPlayersForPath(capture.filePath);
      if (camPath != null) {
        await _captureService.releaseVideoPlayersForPath(camPath);
      }
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'rec_trim',
        extension: 'mp4',
      );
      final savedPath = await _captureService.trimVideo(
        videoPath: capture.filePath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
      );
      if (savedPath != null && File(savedPath).existsSync()) {
        String? nextWebcamPath = camPath;
        if (camPath != null && File(camPath).existsSync()) {
          final tempCamPath = '$camPath.tmp.mp4';
          try {
            final trimmedCam = await _captureService.trimVideo(
              videoPath: camPath,
              targetPath: tempCamPath,
              startMs: startMs,
              endMs: endMs,
            );
            if (trimmedCam != null && File(trimmedCam).existsSync()) {
              await _replaceFileSafely(File(trimmedCam), camPath);
              if (savedPath != capture.filePath) {
                final companionForSaved = VideoStudioStorage.webcamPathForVideo(
                  savedPath,
                );
                await File(camPath).copy(companionForSaved);
                nextWebcamPath = companionForSaved;
              }
            }
          } finally {
            try {
              final leftover = File(tempCamPath);
              if (await leftover.exists()) {
                await leftover.delete();
              }
            } catch (_) {}
          }
        }
        final remapped = VideoStudioStorage.remapAfterTrim(
          _activeVideoStudioConfig,
          startMs: startMs,
          endMs: endMs,
        );
        await VideoStudioStorage.save(savedPath, remapped);
        await _applyInPlaceVideoEdit(
          capture: capture,
          newFilePath: savedPath,
          newDurationMs: endMs - startMs,
        );
        if (!mounted) return;
        if (_activeCapture?.id == capture.id) {
          _mutate(() {
            _activeVideoStudioConfig = remapped;
            _activeVideoWebcamPath = nextWebcamPath;
            _selectedZoomSegmentId = null;
            _activeVideoPositionMs = 0;
          });
        }
        _showToast('Trimmed clip in-place (Undo available)');
      } else {
        _showToast('Failed to trim video clip');
      }
    });
  }

  Future<void> _handleCutVideo(int cutStartMs, int cutEndMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (cutEndMs <= cutStartMs + 200) {
      _showToast('Cut selection must be at least 0.2 seconds');
      return;
    }
    if (capture.durationMs - (cutEndMs - cutStartMs) < 200) {
      _showToast('Remaining video must be at least 0.2 seconds');
      return;
    }
    await _runBusy('Cutting selection\u2026', () async {
      await _flushPendingVideoStudioSave();
      final camPath =
          _activeVideoWebcamPath ??
          await VideoStudioStorage.existingWebcamPath(capture.filePath);
      await VideoStudioStorage.backupForUndo(capture.filePath);
      await _captureService.releaseVideoPlayersForPath(capture.filePath);
      if (camPath != null) {
        await _captureService.releaseVideoPlayersForPath(camPath);
      }
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'rec_cut',
        extension: 'mp4',
      );
      final res = await _captureService.cutVideo(
        videoPath: capture.filePath,
        cutStartMs: cutStartMs,
        cutEndMs: cutEndMs,
        targetPath: targetPath,
      );
      if (res != null && File(res.filePath).existsSync()) {
        String? nextWebcamPath = camPath;
        if (camPath != null && File(camPath).existsSync()) {
          final tempCamPath = '$camPath.tmp.mp4';
          try {
            final cutCam = await _captureService.cutVideo(
              videoPath: camPath,
              cutStartMs: cutStartMs,
              cutEndMs: cutEndMs,
              targetPath: tempCamPath,
            );
            if (cutCam != null && File(cutCam.filePath).existsSync()) {
              await _replaceFileSafely(File(cutCam.filePath), camPath);
              if (res.filePath != capture.filePath) {
                final companionForSaved = VideoStudioStorage.webcamPathForVideo(
                  res.filePath,
                );
                await File(camPath).copy(companionForSaved);
                nextWebcamPath = companionForSaved;
              }
            }
          } finally {
            try {
              final leftover = File(tempCamPath);
              if (await leftover.exists()) {
                await leftover.delete();
              }
            } catch (_) {}
          }
        }
        final nextDur = res.durationMs > 0
            ? res.durationMs
            : (capture.durationMs - (cutEndMs - cutStartMs)).clamp(
                200,
                36000000,
              );
        final remapped = VideoStudioStorage.remapAfterCut(
          _activeVideoStudioConfig,
          cutStartMs: cutStartMs,
          cutEndMs: cutEndMs,
        );
        await VideoStudioStorage.save(res.filePath, remapped);
        await _applyInPlaceVideoEdit(
          capture: capture,
          newFilePath: res.filePath,
          newDurationMs: nextDur,
        );
        if (!mounted) return;
        if (_activeCapture?.id == capture.id) {
          _mutate(() {
            _activeVideoStudioConfig = remapped;
            _activeVideoWebcamPath = nextWebcamPath;
            _selectedZoomSegmentId = null;
            _activeVideoPositionMs = 0;
          });
        }
        _showToast('Removed selected segment (Undo available)');
      } else {
        _showToast('Could not cut selected segment');
      }
    });
  }

  Future<void> _handleSaveTrimmedCopy(int startMs, int endMs) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    if (endMs <= startMs + 200) {
      _showToast('Selected range must be at least 0.2 seconds');
      return;
    }
    await _runBusy('Saving clip copy\u2026', () async {
      final targetPath = await _captureService.generateNewMediaPath(
        prefix: 'rec_copy',
        extension: 'mp4',
      );
      final thumbPath = await _captureService.generateNewThumbnailPath(
        prefix: 'rec_thumb',
      );
      final savedPath = await _captureService.trimVideo(
        videoPath: capture.filePath,
        targetPath: targetPath,
        startMs: startMs,
        endMs: endMs,
      );
      if (savedPath != null && File(savedPath).existsSync()) {
        await _captureService.extractVideoFrame(
          videoPath: savedPath,
          targetPath: thumbPath,
          timestampMs: 0,
        );
        final result = ScreenRecordingResult(
          filePath: savedPath,
          thumbnailPath: File(thumbPath).existsSync()
              ? thumbPath
              : capture.thumbnailPath,
          durationMs: endMs - startMs,
          width: capture.width,
          height: capture.height,
          hasAudio: capture.hasAudio,
        );
        await _handleRecordingCompleted(result);
      } else {
        _showToast('Failed to save clip copy');
      }
    });
  }

  // Gene - Dec, 26, 2026: restore sidecar config from undo backup alongside video file
  // Old implementation:
  // Future<void> _handleUndoOrRestoreVideo() async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   final stack = _videoEditUndoStacks[capture.id];
  //   String? restorePath;
  //   int restoreDuration = capture.durationMs;
  //   if (stack != null && stack.isNotEmpty) {
  //     final prev = stack.removeLast();
  //     if (File(prev.filePath).existsSync()) {
  //       restorePath = prev.filePath;
  //       restoreDuration = prev.durationMs;
  //     }
  //   }
  //   if (restorePath == null) {
  //     final backup = await _captureService.getOriginalBackupPath(capture.id);
  //     if (File(backup).existsSync()) {
  //       final target = await _captureService.generateNewMediaPath(
  //         prefix: 'rec_restored',
  //         extension: 'mp4',
  //       );
  //       await File(backup).copy(target);
  //       restorePath = target;
  //     }
  //   }
  //   if (restorePath == null) {
  //     _showToast('No previous version available to restore');
  //     return;
  //   }
  //   final thumbPath = await _captureService.generateNewThumbnailPath(
  //     prefix: 'rec_thumb',
  //   );
  //   await _captureService.extractVideoFrame(
  //     videoPath: restorePath,
  //     targetPath: thumbPath,
  //     timestampMs: 0,
  //   );
  //   final updated = capture.copyWith(
  //     filePath: restorePath,
  //     durationMs: restoreDuration,
  //     thumbnailPath: File(thumbPath).existsSync()
  //         ? thumbPath
  //         : capture.thumbnailPath,
  //   );
  //   if (!mounted) return;
  //   setState(() {
  //     final idx = _captures.indexWhere((c) => c.id == capture.id);
  //     if (idx != -1) _captures[idx] = updated;
  //     if (_activeCapture?.id == capture.id) _activeCapture = updated;
  //   });
  //   unawaited(StorageService.saveCaptureItem(updated));
  //   _showToast('Restored previous video version');
  // }
  // Gene - Dec, 26, 2026: release webcam players and restore companion webcam path on video undo
  // Future<void> _handleUndoOrRestoreVideo() async {
  //   final capture = _activeCapture;
  //   if (capture == null || !capture.isVideo) return;
  //   _videoStudioSaveDebounce?.cancel();
  //   final stack = _videoEditUndoStacks[capture.id];
  //   String? restorePath;
  //   int restoreDuration = capture.durationMs;
  //   if (stack != null && stack.isNotEmpty) {
  //     final prev = stack.removeLast();
  //     if (File(prev.filePath).existsSync()) {
  //       restorePath = prev.filePath;
  //       restoreDuration = prev.durationMs;
  //     }
  //   }
  //   if (restorePath == null) {
  //     final backup = await _captureService.getOriginalBackupPath(capture.id);
  //     if (File(backup).existsSync()) {
  //       final target = await _captureService.generateNewMediaPath(
  //         prefix: 'rec_restored',
  //         extension: 'mp4',
  //       );
  //       await File(backup).copy(target);
  //       restorePath = target;
  //     }
  //   }
  //   if (restorePath == null) {
  //     _showToast('No previous version available to restore');
  //     return;
  //   }
  //   final restoredStudio = await VideoStudioStorage.restoreFromUndo(
  //     restorePath,
  //   );
  //   if (!mounted) return;
  //   final thumbPath = await _captureService.generateNewThumbnailPath(
  //     prefix: 'rec_thumb',
  //   );
  //   await _captureService.extractVideoFrame(
  //     videoPath: restorePath,
  //     targetPath: thumbPath,
  //     timestampMs: 0,
  //   );
  //   final updated = capture.copyWith(
  //     filePath: restorePath,
  //     durationMs: restoreDuration,
  //     thumbnailPath: File(thumbPath).existsSync()
  //         ? thumbPath
  //         : capture.thumbnailPath,
  //   );
  //   if (!mounted) return;
  //   setState(() {
  //     final idx = _captures.indexWhere((c) => c.id == capture.id);
  //     if (idx != -1) _captures[idx] = updated;
  //     if (_activeCapture?.id == capture.id) {
  //       _activeCapture = updated;
  //       _activeVideoStudioConfig = restoredStudio;
  //       _selectedZoomSegmentId = null;
  //       _activeVideoPositionMs = 0;
  //     }
  //   });
  //   unawaited(StorageService.saveCaptureItem(updated));
  //   _showToast('Restored previous video version');
  // }
  Future<void> _handleUndoOrRestoreVideo() async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    _videoStudioSaveDebounce?.cancel();
    final stack = _videoEditUndoStacks[capture.id];
    String? restorePath;
    int restoreDuration = capture.durationMs;
    if (stack != null && stack.isNotEmpty) {
      final prev = stack.removeLast();
      if (File(prev.filePath).existsSync()) {
        restorePath = prev.filePath;
        restoreDuration = prev.durationMs;
      }
    }
    if (restorePath == null) {
      final backup = await _captureService.getOriginalBackupPath(capture.id);
      if (File(backup).existsSync()) {
        final target = await _captureService.generateNewMediaPath(
          prefix: 'rec_restored',
          extension: 'mp4',
        );
        await File(backup).copy(target);
        restorePath = target;
      }
    }
    if (restorePath == null) {
      _showToast('No previous version available to restore');
      return;
    }
    await _captureService.releaseVideoPlayersForPath(capture.filePath);
    if (_activeVideoWebcamPath != null) {
      await _captureService.releaseVideoPlayersForPath(_activeVideoWebcamPath!);
    }
    await _captureService.releaseVideoPlayersForPath(restorePath);
    await _captureService.releaseVideoPlayersForPath(
      VideoStudioStorage.webcamPathForVideo(restorePath),
    );
    final restoredStudio = await VideoStudioStorage.restoreFromUndo(
      restorePath,
    );
    if (capture.filePath != restorePath) {
      await VideoStudioStorage.delete(capture.filePath);
    }
    final restoredCamPath = await VideoStudioStorage.existingWebcamPath(
      restorePath,
    );
    if (!mounted) return;
    final thumbPath = await _captureService.generateNewThumbnailPath(
      prefix: 'rec_thumb',
    );
    await _captureService.extractVideoFrame(
      videoPath: restorePath,
      targetPath: thumbPath,
      timestampMs: 0,
    );
    final updated = capture.copyWith(
      filePath: restorePath,
      durationMs: restoreDuration,
      thumbnailPath: File(thumbPath).existsSync()
          ? thumbPath
          : capture.thumbnailPath,
    );
    if (!mounted) return;
    _mutate(() {
      final idx = _captures.indexWhere((c) => c.id == capture.id);
      if (idx != -1) _captures[idx] = updated;
      if (_activeCapture?.id == capture.id) {
        _activeCapture = updated;
        _activeVideoStudioConfig = restoredStudio;
        _activeVideoWebcamPath = restoredCamPath;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
      }
    });
    unawaited(StorageService.saveCaptureItem(updated));
    _showToast('Restored previous video version');
  }

  Future<void> _handleExportVideoGif({
    required int startMs,
    required int endMs,
    required int fps,
    required int maxWidth,
    required bool copyToClipboard,
  }) async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    await _runBusy('Exporting animated GIF\u2026', () async {
      final tempGifPath = await _captureService.generateNewMediaPath(
        prefix: 'export_gif',
        extension: 'gif',
      );
      final gifPath = await _captureService.exportVideoAsGif(
        videoPath: capture.filePath,
        targetPath: tempGifPath,
        startMs: startMs,
        endMs: endMs,
        fps: fps,
        maxWidth: maxWidth,
      );
      if (gifPath == null || !File(gifPath).existsSync()) {
        _showToast('Failed to export animated GIF');
        return;
      }
      if (copyToClipboard) {
        final ok = await ClipboardService.copyFileToClipboard(gifPath);
        _showToast(
          ok ? 'Copied animated GIF to clipboard!' : 'GIF copy failed',
        );
        return;
      }
      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final bytes = await File(gifPath).readAsBytes();
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before saving GIF
      // Old implementation:
      // final savedUri = await FilePicker.saveFile(
      //   dialogTitle: 'Export Animated GIF',
      //   fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.gif',
      //   bytes: bytes,
      // );
      await StorageService.ensureFilePickerReady();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Export Animated GIF',
        fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.gif',
        bytes: bytes,
      );
      try {
        await File(gifPath).delete();
      } catch (_) {}
      if (savedUri != null) {
        _showToast('Exported GIF: ${p.basename(savedUri.toFilePath())}');
      }
    });
  }

  Future<void> _handleSaveVideoAs() async {
    final capture = _activeCapture;
    if (capture == null || !capture.isVideo) return;
    try {
      final sanitized = capture.title
          .replaceAll(RegExp(r'[^\w\s\-]'), '_')
          .trim();
      final videoBytes = await File(capture.filePath).readAsBytes();
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before saving video
      // Old implementation:
      // final savedUri = await FilePicker.saveFile(
      //   dialogTitle: 'Save Video Recording As',
      //   fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.mp4',
      //   bytes: videoBytes,
      // );
      await StorageService.ensureFilePickerReady();
      final savedUri = await FilePicker.saveFile(
        dialogTitle: 'Save Video Recording As',
        fileName: '${sanitized.isEmpty ? 'recording' : sanitized}.mp4',
        bytes: videoBytes,
      );
      if (savedUri != null) {
        final finalPath = savedUri.toFilePath();
        _showToast('Saved video to: ${p.basename(finalPath)}');
      }
    } catch (e) {
      debugPrint('SnipSnap save video error: $e');
      _showToast('Failed to save video file');
    }
  }
}
