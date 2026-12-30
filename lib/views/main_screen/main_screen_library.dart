part of '../main_screen.dart';

// Gene - Dec, 26, 2026: capture library, history, tags, and batch handlers extracted from main_screen.dart
extension _MainScreenLibrary on _MainScreenState {
  // Gene - Nov, 20, 2026: Two-phase startup history load: page 1 + saved active item render immediately; orphan directory scan defers until after the first frame.
  // Gene - Nov, 25, 2026: Scoped bottom tray history loading to the last 7 calendar days while tracking older capture count for the end-of-list archive browser.
  // Old implementation:
  // Future<void> _loadHistory() async {
  //   final results = await Future.wait<Object?>([
  //     StorageService.loadHistoryPage(limit: _historyPageSize, offset: 0),
  //     DatabaseService.getSetting('active_capture_id'),
  //   ]);
  //   final page =
  //       results[0] as ({List<CaptureItem> items, int dbCount, bool hasMore});
  //   final savedSelectedId = results[1] as String?;
  //
  //   final items = List<CaptureItem>.of(page.items);
  //   if (savedSelectedId != null && !items.any((c) => c.id == savedSelectedId)) {
  //     final savedItem = await DatabaseService.loadCaptureByIdFromDb(
  //       savedSelectedId,
  //     );
  //     if (savedItem != null && await File(savedItem.filePath).exists()) {
  //       items.add(savedItem);
  //       items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  //     }
  //   }
  //
  //   var adoptedCount = 0;
  //   final shouldAdoptInBackground = items.isNotEmpty;
  //   if (items.isEmpty) {
  //     final adopted = await StorageService.adoptOrphanedFilesInDirectory(
  //       knownPaths: <String>{},
  //       knownThumbnails: <String>{},
  //     );
  //     if (adopted.isNotEmpty) {
  //       items.addAll(adopted);
  //       items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  //       adoptedCount = adopted.length;
  //     }
  //   }
  //
  //   if (mounted) {
  //     setState(() {
  //       _historyDbOffset = page.dbCount + adoptedCount;
  //       _hasMoreHistory = page.hasMore;
  //       _captures.clear();
  //       _captures.addAll(items);
  //       if (_captures.isNotEmpty) {
  //         CaptureItem targetItem = _captures.first;
  //         if (savedSelectedId != null) {
  //           final found = _captures.where((c) => c.id == savedSelectedId);
  //           if (found.isNotEmpty) {
  //             targetItem = found.first;
  //           }
  //         }
  //         _activeCapture = targetItem;
  //         _annotations = List.from(_activeCapture!.annotations);
  //         _stepCounter = _findMaxStepNumber(_annotations) + 1;
  //       }
  //     });
  //
  //     if (_activeCapture != null && _activeCapture!.annotationsNeedConversion) {
  //       WidgetsBinding.instance.addPostFrameCallback((_) {
  //         if (!mounted) return;
  //         _convertActiveCaptureAnnotations();
  //       });
  //     }
  //
  //     if (shouldAdoptInBackground) {
  //       unawaited(_adoptOrphanedFilesInBackground());
  //     }
  //   }
  // }
  Future<void> _loadHistory() async {
    final cutoff = recentHistoryCutoff();
    _recentHistoryCutoff = cutoff;

    final results = await Future.wait<Object?>([
      StorageService.loadRecentHistoryPage(
        since: cutoff,
        limit: _MainScreenState._historyPageSize,
        offset: 0,
        includeOlderCount: true,
      ),
      DatabaseService.getSetting('active_capture_id'),
    ]);
    final page =
        results[0]
            as ({
              List<CaptureItem> items,
              int dbCount,
              bool hasMore,
              int olderCount,
            });
    final savedSelectedId = results[1] as String?;

    final items = List<CaptureItem>.of(page.items);
    CaptureItem? restoredOlderActiveItem;
    if (savedSelectedId != null && !items.any((c) => c.id == savedSelectedId)) {
      final savedItem = await DatabaseService.loadCaptureByIdFromDb(
        savedSelectedId,
      );
      if (savedItem != null && await File(savedItem.filePath).exists()) {
        if (!savedItem.createdAt.isBefore(cutoff)) {
          items.add(savedItem);
          items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        } else {
          restoredOlderActiveItem = savedItem;
        }
      }
    }

    var recentAdoptedCount = 0;
    var olderAdoptedCount = 0;
    final shouldAdoptInBackground = items.isNotEmpty || page.olderCount > 0;
    if (items.isEmpty && page.olderCount == 0) {
      final adopted = await StorageService.adoptOrphanedFilesInDirectory(
        knownPaths: <String>{},
        knownThumbnails: <String>{},
      );
      if (adopted.isNotEmpty) {
        final recentAdopted = adopted
            .where((c) => !c.createdAt.isBefore(cutoff))
            .toList();
        recentAdoptedCount = recentAdopted.length;
        olderAdoptedCount = adopted.length - recentAdoptedCount;
        if (recentAdopted.isNotEmpty) {
          items.addAll(recentAdopted);
          items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        }
      }
    }

    if (mounted) {
      _mutate(() {
        _historyDbOffset = page.dbCount + recentAdoptedCount;
        _hasMoreHistory = page.hasMore;
        _olderCapturesCount = page.olderCount + olderAdoptedCount;
        _captures.clear();
        _captures.addAll(items);
        if (restoredOlderActiveItem != null) {
          _activeCapture = restoredOlderActiveItem;
          _annotations = List.from(restoredOlderActiveItem.annotations);
          _stepCounter = _findMaxStepNumber(_annotations) + 1;
        } else if (_captures.isNotEmpty) {
          CaptureItem targetItem = _captures.first;
          if (savedSelectedId != null) {
            final found = _captures.where((c) => c.id == savedSelectedId);
            if (found.isNotEmpty) {
              targetItem = found.first;
            }
          }
          _activeCapture = targetItem;
          _annotations = List.from(_activeCapture!.annotations);
          _stepCounter = _findMaxStepNumber(_annotations) + 1;
        }
      });

      if (_activeCapture != null && _activeCapture!.annotationsNeedConversion) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _convertActiveCaptureAnnotations();
        });
      }

      // Gene - Dec, 26, 2026: load Video Studio sidecar and backdrop when initial capture is a video
      if (_activeCapture != null && _activeCapture!.isVideo) {
        unawaited(_loadVideoStudioForCapture(_activeCapture!));
        unawaited(_syncVideoBackdropImage(_activeCapture));
      }

      if (shouldAdoptInBackground) {
        unawaited(_adoptOrphanedFilesInBackground());
      }
    }
  }

  // Gene - Nov, 20, 2026: Load next page of capture history lazily when GallerySidebar scrolls near the end.
  // Gene - Nov, 25, 2026: Page within the 7-day recent window for GallerySidebar.
  // Old implementation:
  // Future<void> _loadMoreHistory() async {
  //   if (_isLoadingMoreHistory || !_hasMoreHistory) return;
  //   _isLoadingMoreHistory = true;
  //   try {
  //     final page = await StorageService.loadHistoryPage(
  //       limit: _historyPageSize,
  //       offset: _historyDbOffset,
  //     );
  //     if (!mounted) return;
  //     _historyDbOffset += page.dbCount;
  //     _hasMoreHistory = page.hasMore;
  //     if (page.items.isNotEmpty) {
  //       final existingIds = _captures.map((c) => c.id).toSet();
  //       final fresh = page.items
  //           .where((c) => !existingIds.contains(c.id))
  //           .toList();
  //       if (fresh.isNotEmpty) {
  //         setState(() {
  //           _captures.addAll(fresh);
  //         });
  //       }
  //     }
  //   } finally {
  //     _isLoadingMoreHistory = false;
  //   }
  // }
  Future<void> _loadMoreHistory() async {
    if (_isLoadingMoreHistory || !_hasMoreHistory) return;
    _isLoadingMoreHistory = true;
    try {
      final page = await StorageService.loadRecentHistoryPage(
        since: _recentHistoryCutoff,
        limit: _MainScreenState._historyPageSize,
        offset: _historyDbOffset,
        includeOlderCount: false,
      );
      if (!mounted) return;
      _historyDbOffset += page.dbCount;
      _hasMoreHistory = page.hasMore;
      if (page.items.isNotEmpty) {
        final existingIds = _captures.map((c) => c.id).toSet();
        final fresh = page.items
            .where((c) => !existingIds.contains(c.id))
            .toList();
        if (fresh.isNotEmpty) {
          _mutate(() {
            _captures.addAll(fresh);
          });
        }
      }
    } finally {
      _isLoadingMoreHistory = false;
    }
  }

  // Gene - Nov, 20, 2026: Deferred background directory scan after first frame so orphan image/video files are adopted without blocking startup; queries only paths/thumbnails with zero annotation BLOB reads.
  // Gene - Nov, 25, 2026: Partition background-adopted orphan files between recent 7-day tray items and older capture count.
  // Old implementation:
  // Future<void> _adoptOrphanedFilesInBackground() async {
  //   final dbKnown = await DatabaseService.loadKnownCapturePaths();
  //   final knownPaths = <String>{
  //     ..._captures.map((c) => c.filePath),
  //     ...dbKnown.filePaths,
  //   };
  //   final knownThumbnails = <String>{
  //     ..._captures.map((c) => c.thumbnailPath).whereType<String>(),
  //     ...dbKnown.thumbnailPaths,
  //   };
  //   final adopted = await StorageService.adoptOrphanedFilesInDirectory(
  //     knownPaths: knownPaths,
  //     knownThumbnails: knownThumbnails,
  //   );
  //   if (!mounted || adopted.isEmpty) return;
  //
  //   final existingIds = _captures.map((c) => c.id).toSet();
  //   final fresh = adopted.where((c) => !existingIds.contains(c.id)).toList();
  //   if (fresh.isEmpty) return;
  //   setState(() {
  //     _captures.addAll(fresh);
  //     _captures.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  //     _historyDbOffset += fresh.length;
  //     if (_activeCapture == null && _captures.isNotEmpty) {
  //       _activeCapture = _captures.first;
  //       _annotations = List.from(_activeCapture!.annotations);
  //       _stepCounter = _findMaxStepNumber(_annotations) + 1;
  //     }
  //   });
  // }
  Future<void> _adoptOrphanedFilesInBackground() async {
    final dbKnown = await DatabaseService.loadKnownCapturePaths();
    final knownPaths = <String>{
      ..._captures.map((c) => c.filePath),
      ...dbKnown.filePaths,
    };
    final knownThumbnails = <String>{
      ..._captures.map((c) => c.thumbnailPath).whereType<String>(),
      ...dbKnown.thumbnailPaths,
    };
    final adopted = await StorageService.adoptOrphanedFilesInDirectory(
      knownPaths: knownPaths,
      knownThumbnails: knownThumbnails,
    );
    if (!mounted || adopted.isEmpty) return;

    final existingIds = _captures.map((c) => c.id).toSet();
    final fresh = adopted.where((c) => !existingIds.contains(c.id)).toList();
    if (fresh.isEmpty) return;

    final recentFresh = fresh
        .where((c) => !c.createdAt.isBefore(_recentHistoryCutoff))
        .toList();
    final olderFreshCount = fresh.length - recentFresh.length;

    _mutate(() {
      if (olderFreshCount > 0) {
        _olderCapturesCount += olderFreshCount;
      }
      if (recentFresh.isNotEmpty) {
        _captures.addAll(recentFresh);
        _captures.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _historyDbOffset += recentFresh.length;
        if (_activeCapture == null && _captures.isNotEmpty) {
          _activeCapture = _captures.first;
          _annotations = List.from(_activeCapture!.annotations);
          _stepCounter = _findMaxStepNumber(_annotations) + 1;
        }
      }
    });
    // Gene - Dec, 26, 2026: load Video Studio sidecar if adopted first capture is a video
    if (_activeCapture != null && _activeCapture!.isVideo) {
      unawaited(_loadVideoStudioForCapture(_activeCapture!));
      unawaited(_syncVideoBackdropImage(_activeCapture));
    }
  }

  void _handleRenameCaptureItem(CaptureItem item, String newTitle) {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty || trimmed == item.title) return;
    final updated = item.copyWith(title: trimmed);
    _mutate(() {
      final idx = _captures.indexWhere((c) => c.id == item.id);
      if (idx != -1) {
        _captures[idx] = updated;
      }
      if (_activeCapture?.id == item.id) {
        _activeCapture = updated;
      }
    });
    unawaited(StorageService.saveCaptureItem(updated));
    _showToast('Renamed to "$trimmed"');
  }

  Future<void> _handleImportImage() async {
    try {
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before opening image picker
      // Old implementation:
      // final result = await FilePicker.pickFile(
      //   type: FileType.image,
      //   dialogTitle: 'Select Image File',
      // );
      await StorageService.ensureFilePickerReady();
      final result = await FilePicker.pickFile(
        type: FileType.image,
        dialogTitle: 'Select Image File',
      );
      if (result != null && result.path != null) {
        final path = await _captureService.importImage(result.path!);
        if (path != null) {
          await _addCaptureFromPath(path);
        }
      }
    } catch (e) {
      debugPrint('SnipSnap import image error: $e');
      _showToast('Failed to pick image file: ${e.toString()}');
    }
  }

  // Gene - Nov, 25, 2026: Extracted capture selection, deletion, folder open/reveal, and date-grouped archive dialog helpers for both GallerySidebar and CaptureHistoryDialog.
  // Gene - Dec, 26, 2026: sync Video Studio sidecar, cancel in-flight studio export, and manage video backdrop image on capture switch and deletion
  void _selectCaptureItem(CaptureItem item) {
    // Gene - Dec, 26, 2026: flush pending framing/annotation writes and reset transient backdrop state on capture switch
    _syncCurrentCaptureAnnotations();
    _flushPendingFramingBeforeSwitch();
    final switched = _activeCapture?.id != item.id;
    if (switched) {
      unawaited(_flushPendingVideoStudioSave());
      _cancelActiveVideoExportOnSwitch();
    }
    _mutate(() {
      // A different bitmap: nothing cached for the old one can
      // describe it, and the open panel is about the old one.
      _resetOcr();
      if (switched) {
        _activeSampledEdgeColor = null;
        _backdropImageMissing = false;
        // Gene - Dec, 26, 2026: clear selection IDs when switching captures
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeVideoStudioConfig = VideoStudioConfig.empty;
        // Gene - Dec, 26, 2026: clear companion webcam path synchronously on capture switch
        _activeVideoWebcamPath = null;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
      }
      _activeCapture = item;
      _annotations = List.from(item.annotations);
      _undoStack.clear();
      _redoStack.clear();
      _stepCounter = _findMaxStepNumber(item.annotations) + 1;
      // Gene - Nov, 20, 2026: Reset zoom state when selecting a different capture.
      if (switched) {
        _zoomScale = 1.0;
        _maxZoomScale = 4.0;
      }
    });
    if (switched) {
      if (item.isVideo) {
        unawaited(_loadVideoStudioForCapture(item));
        unawaited(_syncVideoBackdropImage(item));
      } else {
        unawaited(_syncVideoBackdropImage(null));
      }
    }
    DatabaseService.setSetting('active_capture_id', item.id);
    if (item.annotationsNeedConversion) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _convertActiveCaptureAnnotations();
      });
    }
  }

  // Gene - Dec, 30, 2026: retry file deletion briefly on Windows and clear live image cache if a handle is still held
  // Future<void> _deleteFileWithRetry(File file) async {
  //   for (var attempt = 0; attempt < 8; attempt++) {
  //     if (!file.existsSync()) return;
  //     try {
  //       await file.delete();
  //       return;
  //     } on FileSystemException {
  //       if (attempt == 7) rethrow;
  //       await Future<void>.delayed(Duration(milliseconds: 25 * (attempt + 1)));
  //     }
  //   }
  // }
  Future<void> _deleteFileWithRetry(File file) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      if (!file.existsSync()) return;
      try {
        await file.delete();
        return;
      } on FileSystemException {
        if (attempt == 7) rethrow;
        imageCache.clearLiveImages();
        await Future<void>.delayed(Duration(milliseconds: 25 * (attempt + 1)));
      }
    }
  }

  Future<void> _removeCaptureFromStateAndDisk(CaptureItem item) async {
    // Gene - Dec, 26, 2026: dismiss any active quick-access card when removing a capture
    unawaited(_quickAccessOverlayService.dismissCard(item.id));
    // Read before the setState below reassigns _activeCapture.
    final wasActive = _activeCapture?.id == item.id;
    if (wasActive) {
      _syncCurrentCaptureAnnotations();
      _videoStudioSaveDebounce?.cancel();
      _cancelActiveVideoExportOnSwitch();
    }
    final wasInRecent = _captures.any((c) => c.id == item.id);
    _mutate(() {
      if (wasInRecent) {
        _captures.removeWhere((c) => c.id == item.id);
        // Gene - Nov, 20, 2026: Keep DB pagination offset aligned after item deletion.
        if (_historyDbOffset > 0) _historyDbOffset--;
      } else if (item.createdAt.isBefore(_recentHistoryCutoff) &&
          _olderCapturesCount > 0) {
        _olderCapturesCount--;
      }
      if (_activeCapture?.id == item.id) {
        _resetOcr();
        // Gene - Dec, 26, 2026: reset transient backdrop state and selection when active capture is deleted
        _activeSampledEdgeColor = null;
        _backdropImageMissing = false;
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeVideoStudioConfig = VideoStudioConfig.empty;
        // Gene - Dec, 26, 2026: clear companion webcam path when active capture is removed
        _activeVideoWebcamPath = null;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
        _activeCapture = _captures.isNotEmpty ? _captures.first : null;
        _annotations = _activeCapture != null
            ? List.from(_activeCapture!.annotations)
            : [];
        _undoStack.clear();
        _redoStack.clear();
        _stepCounter = _activeCapture != null
            ? _findMaxStepNumber(_annotations) + 1
            : 1;
        // Gene - Nov, 20, 2026: Reset zoom state when active capture is deleted.
        _zoomScale = 1.0;
        _maxZoomScale = 4.0;
      }
    });
    if (wasActive) {
      if (_activeCapture != null && _activeCapture!.isVideo) {
        unawaited(_loadVideoStudioForCapture(_activeCapture!));
        unawaited(_syncVideoBackdropImage(_activeCapture));
      } else {
        unawaited(_syncVideoBackdropImage(null));
      }
    }
    if (_activeCapture != null) {
      unawaited(
        DatabaseService.setSetting('active_capture_id', _activeCapture!.id),
      );
    }
    if (wasActive && (_activeCapture?.annotationsNeedConversion ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _convertActiveCaptureAnnotations();
      });
    }
    try {
      // Gene - Nov, 24, 2026: Release open Windows Media Foundation player file handles before deleting MP4 captures.
      // Gene - Dec, 26, 2026: also release companion webcam video players before deleting
      // if (Platform.isWindows && item.isVideo) {
      //   await _captureService.releaseVideoPlayersForPath(item.filePath);
      // }
      if (item.isVideo) {
        await _captureService.releaseVideoPlayersForPath(item.filePath);
        await _captureService.releaseVideoPlayersForPath(
          VideoStudioStorage.webcamPathForVideo(item.filePath),
        );
      } else {
        // Gene - Dec, 30, 2026: evict cached image and thumbnail entries before deleting on Windows
        await evictImageFileFromCaches(item.filePath);
        if (item.thumbnailPath != null) {
          await evictImageFileFromCaches(item.thumbnailPath!);
        }
      }
      // Gene - Dec, 30, 2026: retry file deletion briefly on Windows when image handles are closing
      // final file = File(item.filePath);
      // if (file.existsSync()) {
      //   await file.delete();
      // }
      // if (item.thumbnailPath != null) {
      //   final thumb = File(item.thumbnailPath!);
      //   if (thumb.existsSync()) {
      //     await thumb.delete();
      //   }
      // }
      await _deleteFileWithRetry(File(item.filePath));
      if (item.thumbnailPath != null) {
        await _deleteFileWithRetry(File(item.thumbnailPath!));
      }
      if (item.isVideo) {
        // Gene - Dec, 26, 2026: delete studio sidecar files alongside deleted video capture
        await VideoStudioStorage.delete(item.filePath);
        final backupPath = await _captureService.getOriginalBackupPath(item.id);
        final backupFile = File(backupPath);
        if (backupFile.existsSync()) {
          await backupFile.delete();
        }
        final undoEntries = _videoEditUndoStacks.remove(item.id) ?? const [];
        for (final entry in undoEntries) {
          await _captureService.releaseVideoPlayersForPath(entry.filePath);
          await _captureService.releaseVideoPlayersForPath(
            VideoStudioStorage.webcamPathForVideo(entry.filePath),
          );
          await VideoStudioStorage.delete(entry.filePath);
          final f = File(entry.filePath);
          if (f.existsSync()) {
            await f.delete();
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _deleteCaptureItem(CaptureItem item) async {
    // Gene - Dec, 26, 2026: dismiss any active quick-access card when a capture is deleted
    unawaited(_quickAccessOverlayService.dismissCard(item.id));
    await _removeCaptureFromStateAndDisk(item);
    await _flushPersist();
    await StorageService.deleteCaptureItem(item.id);
  }

  // Gene - Dec, 26, 2026: OCR index updates, favorites, tags, and batch operations for Phase 2A
  void _handleCaptureOcrIndexed(String captureId, String ocrText) {
    if (!mounted) return;
    _mutate(() {
      final idx = _captures.indexWhere((c) => c.id == captureId);
      if (idx != -1) {
        _captures[idx] = _captures[idx].copyWith(ocrText: ocrText);
      }
      if (_activeCapture?.id == captureId) {
        _activeCapture = _activeCapture!.copyWith(ocrText: ocrText);
      }
    });
  }

  void _persistOcrIndexResult(String captureId, String text) {
    unawaited(DatabaseService.updateCaptureOcrText(captureId, text));
    _handleCaptureOcrIndexed(captureId, text);
  }

  void _clearInMemoryOcrText(String captureId) {
    final idx = _captures.indexWhere((c) => c.id == captureId);
    if (idx != -1 && _captures[idx].ocrText != null) {
      _captures[idx] = _captures[idx].copyWith(ocrText: null);
    }
    if (_activeCapture?.id == captureId && _activeCapture!.ocrText != null) {
      _activeCapture = _activeCapture!.copyWith(ocrText: null);
    }
  }

  void _invalidateCaptureOcr(String captureId, {CaptureItem? refreshedItem}) {
    final target =
        refreshedItem ??
        (_activeCapture?.id == captureId ? _activeCapture : null);
    unawaited(
      _ocrIndexer.invalidateCapture(
        captureId,
        refreshedItem: target,
        reEnqueue: _autoIndexNewCaptures,
        onIndexed: _handleCaptureOcrIndexed,
      ),
    );
  }

  void _handleToggleFavorite(CaptureItem item) {
    final idx = _captures.indexWhere((c) => c.id == item.id);
    final current = idx != -1
        ? _captures[idx]
        : (_activeCapture?.id == item.id ? _activeCapture! : item);
    final next = !current.isFavorite;
    _mutate(() {
      if (idx != -1) {
        _captures[idx] = _captures[idx].copyWith(isFavorite: next);
      }
      if (_activeCapture?.id == item.id) {
        _activeCapture = _activeCapture!.copyWith(isFavorite: next);
      }
    });
    unawaited(
      DatabaseService.updateCaptureMetadata(id: item.id, isFavorite: next),
    );
  }

  Future<void> _handleEditTags(CaptureItem item) async {
    if (_isEditingTags) return;
    _isEditingTags = true;
    try {
      final tagCounts = await DatabaseService.listDistinctTagsWithCounts();
      if (!mounted) return;
      final dialogCtx = _dialogContext;
      if (dialogCtx == null || !dialogCtx.mounted) return;

      final idx = _captures.indexWhere((c) => c.id == item.id);
      // Gene - Dec, 26, 2026: reload older captures from DB and wait for the metadata write before returning
      // Old implementation:
      // final current = idx != -1
      //     ? _captures[idx]
      //     : (_activeCapture?.id == item.id ? _activeCapture! : item);
      // final suggestions = [for (final entry in tagCounts) entry.tag];
      //
      // await showDialog<void>(
      //   context: dialogCtx,
      //   builder: (_) => TagEditorDialog.single(
      //     title: current.title,
      //     initialTags: current.tags,
      //     suggestions: suggestions,
      //     onSave: (updatedTags) {
      //       if (!mounted) return;
      //       setState(() {
      //         final liveIdx = _captures.indexWhere((c) => c.id == item.id);
      //         if (liveIdx != -1) {
      //           _captures[liveIdx] = _captures[liveIdx].copyWith(
      //             tags: updatedTags,
      //           );
      //         }
      //         if (_activeCapture?.id == item.id) {
      //           _activeCapture = _activeCapture!.copyWith(tags: updatedTags);
      //         }
      //       });
      //       unawaited(
      //         DatabaseService.updateCaptureMetadata(
      //           id: item.id,
      //           tags: updatedTags,
      //         ),
      //       );
      //     },
      //   ),
      // );
      final CaptureItem current;
      if (idx != -1) {
        current = _captures[idx];
      } else if (_activeCapture?.id == item.id) {
        current = _activeCapture!;
      } else {
        current = await DatabaseService.loadCaptureByIdFromDb(item.id) ?? item;
        if (!mounted || !dialogCtx.mounted) return;
      }
      final suggestions = [for (final entry in tagCounts) entry.tag];

      Future<void>? pendingSave;
      await showDialog<void>(
        context: dialogCtx,
        builder: (_) => TagEditorDialog.single(
          title: current.title,
          initialTags: current.tags,
          suggestions: suggestions,
          onSave: (updatedTags) {
            if (!mounted) return;
            _mutate(() {
              final liveIdx = _captures.indexWhere((c) => c.id == item.id);
              if (liveIdx != -1) {
                _captures[liveIdx] = _captures[liveIdx].copyWith(
                  tags: updatedTags,
                );
              }
              if (_activeCapture?.id == item.id) {
                _activeCapture = _activeCapture!.copyWith(tags: updatedTags);
              }
            });
            pendingSave = DatabaseService.updateCaptureMetadata(
              id: item.id,
              tags: updatedTags,
            );
          },
        ),
      );
      if (pendingSave != null) {
        await pendingSave;
      }
    } finally {
      _isEditingTags = false;
    }
  }

  Future<void> _handleBatchUpdateMetadata(
    List<String> ids, {
    bool? isFavorite,
    List<String> addTags = const [],
    List<String> removeTags = const [],
  }) async {
    if (ids.isEmpty) return;
    await DatabaseService.batchUpdateCaptureMetadata(
      ids: ids,
      isFavorite: isFavorite,
      addTags: addTags,
      removeTags: removeTags,
    );
    if (!mounted) return;

    final idSet = ids.toSet();
    final normalizedAdd = CaptureTags.normalizeAll(addTags);
    final normalizedRemove = CaptureTags.normalizeAll(removeTags).toSet();
    final hasTagChanges =
        normalizedAdd.isNotEmpty || normalizedRemove.isNotEmpty;

    CaptureItem applyMetadata(CaptureItem item) {
      var nextTags = item.tags;
      if (hasTagChanges) {
        nextTags = [
          for (final tag in item.tags)
            if (!normalizedRemove.contains(tag)) tag,
        ];
        for (final tagToAdd in normalizedAdd) {
          if (!nextTags.contains(tagToAdd)) {
            nextTags.add(tagToAdd);
          }
        }
      }
      return item.copyWith(
        isFavorite: isFavorite ?? item.isFavorite,
        tags: nextTags,
      );
    }

    _mutate(() {
      for (var i = 0; i < _captures.length; i++) {
        if (idSet.contains(_captures[i].id)) {
          _captures[i] = applyMetadata(_captures[i]);
        }
      }
      if (_activeCapture != null && idSet.contains(_activeCapture!.id)) {
        _activeCapture = applyMetadata(_activeCapture!);
      }
    });
  }

  Future<void> _handleBatchDeleteCaptures(List<CaptureItem> items) async {
    if (_isBatchDeleting || items.isEmpty) return;
    _isBatchDeleting = true;
    try {
      var deletedCount = 0;
      for (final item in items) {
        if (!mounted) return;
        // Gene - Dec, 26, 2026: dismiss quick-access overlay card for each batch-deleted item
        unawaited(_quickAccessOverlayService.dismissCard(item.id));
        await _deleteCaptureItem(item);
        deletedCount++;
      }
      if (!mounted) return;
      if (deletedCount > 0) {
        _showToast('Deleted $deletedCount capture(s).');
      }
    } finally {
      _isBatchDeleting = false;
    }
  }

  Future<void> _handleBatchExport(
    List<CaptureItem> items,
    BatchExportMode mode,
  ) async {
    final dialogCtx = _dialogContext;
    if (dialogCtx == null || !dialogCtx.mounted || items.isEmpty) return;
    _syncCurrentCaptureAnnotations();
    final active = _activeCapture;
    final resolvedItems = active == null
        ? items
        : [for (final item in items) item.id == active.id ? active : item];

    await showDialog<void>(
      context: dialogCtx,
      builder: (_) => BatchExportDialog(
        items: resolvedItems,
        editorCanvasSize: _canvasSize,
        initialMode: mode,
        onRevealPath: (path) => StorageService.revealFileInFolder(path),
      ),
    );
  }

  void _handleToggleAutoIndexNewCaptures(bool enabled) {
    _mutate(() {
      _autoIndexNewCaptures = enabled;
    });
    _ocrIndexer.autoIndexEnabled = enabled;
    unawaited(OcrIndexerService.saveAutoIndexEnabled(enabled));
  }

  Future<void> _openLibraryLocation() async {
    final opened = await StorageService.openLibraryFolder();
    if (!opened) {
      _showToast('Could not open screenshots folder');
    }
  }

  Future<void> _revealCaptureInFolder(CaptureItem item) async {
    final revealed = await StorageService.revealFileInFolder(item.filePath);
    if (!revealed) {
      _showToast('Could not reveal file in folder');
    }
  }

  // Gene - Dec, 26, 2026: pass smart library query, metadata, batch export, and OCR indexing callbacks into CaptureHistoryDialog
  // Old implementation:
  // Future<void> _openHistoryArchiveDialog() async {
  //   // Gene - Nov, 27, 2026: Route archive dialog through _dialogContext inside MainScreen's MaterialApp and SnipThemeScope.
  //   if (_dialogContext == null) return;
  //   await showDialog<void>(
  //     // context: context,
  //     context: _dialogContext!,
  //     builder: (_) => CaptureHistoryDialog(
  //       recentCutoff: _recentHistoryCutoff,
  //       olderCount: _olderCapturesCount,
  //       activeItem: _activeCapture,
  //       imageRevision: _imageRevision,
  //       onSelectItem: _selectCaptureItem,
  //       onDeleteItem: _deleteCaptureItem,
  //       // Gene - Nov, 27, 2026: Allow inserting archived screenshots onto the active image canvas.
  //       onInsertItemOnCanvas: _canInsertImageOnActiveCanvas
  //           ? _handleInsertCaptureItemOnCanvas
  //           : null,
  //       onOpenLibraryLocation: _openLibraryLocation,
  //       onRevealItemInFolder: _revealCaptureInFolder,
  //     ),
  //   );
  // }
  Future<void> _openCaptureHistoryDialog({String initialQuery = ''}) async {
    if (_isOpeningHistoryDialog) return;
    _isOpeningHistoryDialog = true;
    try {
      final unindexed = await DatabaseService.countUnindexedImageCaptures();
      if (!mounted) return;
      if (_dialogContext == null || !_dialogContext!.mounted) return;

      await showDialog<void>(
        context: _dialogContext!,
        builder: (_) => CaptureHistoryDialog(
          recentCutoff: _recentHistoryCutoff,
          olderCount: _olderCapturesCount,
          activeItem: _activeCapture,
          imageRevision: _imageRevision,
          onSelectItem: _selectCaptureItem,
          onDeleteItem: _deleteCaptureItem,
          onInsertItemOnCanvas: _canInsertImageOnActiveCanvas
              ? _handleInsertCaptureItemOnCanvas
              : null,
          onOpenLibraryLocation: _openLibraryLocation,
          onRevealItemInFolder: _revealCaptureInFolder,
          initialQuery: initialQuery,
          onToggleFavorite: _handleToggleFavorite,
          onEditTags: _handleEditTags,
          onBatchUpdateMetadata: _handleBatchUpdateMetadata,
          onBatchDelete: _handleBatchDeleteCaptures,
          onBatchExport: _handleBatchExport,
          unindexedImageCount: unindexed,
          autoIndexNewCaptures: _autoIndexNewCaptures,
          onToggleAutoIndexNewCaptures: _handleToggleAutoIndexNewCaptures,
          onIndexOlderCaptures: (onProgress, isCancelled) async {
            if (isCancelled()) return;
            Timer? cancelPoll;
            cancelPoll = Timer.periodic(const Duration(milliseconds: 50), (_) {
              if (isCancelled()) {
                _ocrIndexer.cancelBatch();
                cancelPoll?.cancel();
              }
            });
            try {
              await _ocrIndexer.indexUnindexedCaptures(
                onProgress: (progress) {
                  if (isCancelled()) {
                    _ocrIndexer.cancelBatch();
                  }
                  onProgress(progress);
                },
                onIndexed: _handleCaptureOcrIndexed,
              );
            } finally {
              cancelPoll.cancel();
            }
          },
        ),
      );
    } finally {
      _isOpeningHistoryDialog = false;
    }
  }
}
