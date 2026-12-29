part of '../main_screen.dart';

// Gene - Dec, 26, 2026: preferences, backdrop framing, clipboard, and export handlers extracted from main_screen.dart
extension _MainScreenExport on _MainScreenState {
  // Gene - Nov, 20, 2026: Coalesce startup preference reads (shortcuts, theme, auto-copy, saved colors) into a single parallel Future.wait + single setState.
  // Gene - Dec, 26, 2026: also load custom framing presets and default capture framing at startup
  // Old implementation:
  // Future<void> _loadInitialPreferences() async {
  //   final results = await Future.wait<Object?>([
  //     ShortcutService.loadShortcuts(),
  //     DatabaseService.getSetting('theme_mode'),
  //     DatabaseService.getSetting('auto_copy_after_capture'),
  //     DatabaseService.getSetting('saved_colors'),
  //   ]);
  //   if (!mounted) return;
  //   final loadedShortcuts =
  //       results[0] as Map<AppShortcutAction, CustomShortcut>;
  //   final themePref = results[1] as String?;
  //   final autoCopyPref = results[2] as String?;
  //   final colorsRaw = results[3] as String?;
  //   final parsedColors = (colorsRaw != null && colorsRaw.isNotEmpty)
  //       ? <Color>[
  //           for (final part in colorsRaw.split(','))
  //             if (int.tryParse(part) case final v?) Color(v),
  //         ]
  //       : null;
  //   setState(() {
  //     _shortcuts = loadedShortcuts;
  //     if (themePref != null) {
  //       _darkMode = themePref == 'dark';
  //     }
  //     if (autoCopyPref != null) {
  //       _autoCopyAfterCapture = autoCopyPref == 'true';
  //     }
  //     if (parsedColors != null) {
  //       _savedColors = parsedColors;
  //     }
  //   });
  //   unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
  //   unawaited(_registerGlobalHotKeys());
  // }
  // Gene - Dec, 26, 2026: load auto-index OCR preference alongside startup settings
  // Future<void> _loadInitialPreferences() async {
  //   final results = await Future.wait<Object?>([
  //     ShortcutService.loadShortcuts(),
  //     DatabaseService.getSetting('theme_mode'),
  //     DatabaseService.getSetting('auto_copy_after_capture'),
  //     DatabaseService.getSetting('saved_colors'),
  //     FramingPresetService.loadCustomPresets(),
  //     FramingPresetService.loadDefaultCaptureFraming(),
  //   ]);
  //   if (!mounted) return;
  //
  //   final loadedShortcuts =
  //       results[0] as Map<AppShortcutAction, CustomShortcut>;
  //   final themePref = results[1] as String?;
  //   final autoCopyPref = results[2] as String?;
  //   final colorsRaw = results[3] as String?;
  //   final loadedFramingPresets = results[4] as List<FramingPreset>;
  //   final loadedDefaultFraming = results[5] as CanvasFraming?;
  //
  //   final parsedColors = (colorsRaw != null && colorsRaw.isNotEmpty)
  //       ? <Color>[
  //           for (final part in colorsRaw.split(','))
  //             if (int.tryParse(part) case final v?) Color(v),
  //         ]
  //       : null;
  //
  //   setState(() {
  //     _shortcuts = loadedShortcuts;
  //     if (themePref != null) {
  //       _darkMode = themePref == 'dark';
  //     }
  //     if (autoCopyPref != null) {
  //       _autoCopyAfterCapture = autoCopyPref == 'true';
  //     }
  //     if (parsedColors != null) {
  //       _savedColors = parsedColors;
  //     }
  //     _customFramingPresets = loadedFramingPresets;
  //     _defaultCaptureFraming = loadedDefaultFraming;
  //   });
  //   // Gene - Nov, 24, 2026: Sync Windows DWM titlebar dark/light theme on startup.
  //   unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
  //   unawaited(_registerGlobalHotKeys());
  // }
  Future<void> _loadInitialPreferences() async {
    // Gene - Dec, 26, 2026: load last region and quick-access overlay preferences at startup
    // Old implementation:
    // final results = await Future.wait<Object?>([
    //   ShortcutService.loadShortcuts(),
    //   DatabaseService.getSetting('theme_mode'),
    //   DatabaseService.getSetting('auto_copy_after_capture'),
    //   DatabaseService.getSetting('saved_colors'),
    //   FramingPresetService.loadCustomPresets(),
    //   FramingPresetService.loadDefaultCaptureFraming(),
    //   OcrIndexerService.loadAutoIndexEnabled(),
    // ]);
    final results = await Future.wait<Object?>([
      ShortcutService.loadShortcuts(),
      DatabaseService.getSetting('theme_mode'),
      DatabaseService.getSetting('auto_copy_after_capture'),
      DatabaseService.getSetting('saved_colors'),
      FramingPresetService.loadCustomPresets(),
      FramingPresetService.loadDefaultCaptureFraming(),
      OcrIndexerService.loadAutoIndexEnabled(),
      _lastRegionService.load(),
      _quickAccessOverlayService.loadPreferences(),
    ]);
    if (!mounted) return;

    final loadedShortcuts =
        results[0] as Map<AppShortcutAction, CustomShortcut>;
    final themePref = results[1] as String?;
    final autoCopyPref = results[2] as String?;
    final colorsRaw = results[3] as String?;
    final loadedFramingPresets = results[4] as List<FramingPreset>;
    final loadedDefaultFraming = results[5] as CanvasFraming?;
    final loadedAutoIndex = results[6] as bool;

    final parsedColors = (colorsRaw != null && colorsRaw.isNotEmpty)
        ? <Color>[
            for (final part in colorsRaw.split(','))
              if (int.tryParse(part) case final v?) Color(v),
          ]
        : null;

    _ocrIndexer.autoIndexEnabled = loadedAutoIndex;
    _mutate(() {
      _shortcuts = loadedShortcuts;
      if (themePref != null) {
        _darkMode = themePref == 'dark';
      }
      if (autoCopyPref != null) {
        _autoCopyAfterCapture = autoCopyPref == 'true';
      }
      if (parsedColors != null) {
        _savedColors = parsedColors;
      }
      _customFramingPresets = loadedFramingPresets;
      _defaultCaptureFraming = loadedDefaultFraming;
      _autoIndexNewCaptures = loadedAutoIndex;
    });
    // Gene - Nov, 24, 2026: Sync Windows DWM titlebar dark/light theme on startup.
    unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
    unawaited(_registerGlobalHotKeys());
  }

  // Gene - Nov, 20, 2026: Replaced individual _loadSavedColors call with coalesced _loadInitialPreferences().
  // Future<void> _loadSavedColors() async {
  //   final raw = await DatabaseService.getSetting('saved_colors');
  //   if (raw == null || raw.isEmpty || !mounted) return;
  //   final colors = <Color>[
  //     for (final part in raw.split(','))
  //       if (int.tryParse(part) case final v?) Color(v),
  //   ];
  //   setState(() => _savedColors = colors);
  // }

  void _persistSavedColors() {
    DatabaseService.setSetting(
      'saved_colors',
      _savedColors.map((c) => c.toARGB32().toString()).join(','),
    );
  }

  void _handleSaveColor(Color color) {
    if (_savedColors.any((c) => c.toARGB32() == color.toARGB32())) {
      _showToast('Colour is already in your saved swatches');
      return;
    }
    _mutate(() {
      _savedColors = [..._savedColors, color];
      // Oldest out first once the strip is full — a bounded strip stays
      // scannable, and the newest save is always present.
      if (_savedColors.length > _MainScreenState._maxSavedColors) {
        _savedColors = _savedColors.sublist(
          _savedColors.length - _MainScreenState._maxSavedColors,
        );
      }
    });
    _persistSavedColors();
    _showToast('Colour saved to your swatches');
  }

  void _handleRemoveSavedColor(Color color) {
    _mutate(() {
      _savedColors = _savedColors
          .where((c) => c.toARGB32() != color.toARGB32())
          .toList();
    });
    _persistSavedColors();
  }

  // Gene - Dec, 26, 2026: update active capture framing, toggle backdrop from header, and manage presets
  void _flushPendingFramingBeforeSwitch() {
    if (_persistDebounce?.isActive ?? false) {
      _persistDebounce!.cancel();
      _persistActiveCaptureNow();
    } else if (_pendingLegacyFramingSave && _activeCapture != null) {
      _pendingLegacyFramingSave = false;
      _lastPersist = DatabaseService.saveCaptureToDb(_activeCapture!);
    }
  }

  // Gene - Dec, 26, 2026: allow framing updates on video captures as well and sync decoded video backdrop
  void _updateActiveFraming(CanvasFraming next, {bool debounce = true}) {
    final capture = _activeCapture;
    // if (capture == null || capture.isVideo) return;
    if (capture == null) return;

    final updated = capture.copyWith(framing: next);
    final resetMissing =
        next.backdropKind != FramingBackdropKind.image ||
        next.backgroundImagePath != capture.framing?.backgroundImagePath;

    _mutate(() {
      _activeCapture = updated;
      final idx = _captures.indexWhere((c) => c.id == updated.id);
      if (idx != -1) {
        _captures[idx] = updated;
      }
      if (resetMissing) {
        _backdropImageMissing = false;
      }
    });

    if (updated.isVideo) {
      unawaited(_syncVideoBackdropImage(updated));
    }

    _persistDebounce?.cancel();
    if (!updated.annotationsNeedConversion) {
      _pendingLegacyFramingSave = false;
      if (!debounce) {
        _lastPersist = StorageService.saveCaptureItem(updated);
      } else {
        _persistDebounce = Timer(
          const Duration(milliseconds: 400),
          _persistActiveCaptureNow,
        );
      }
    } else {
      if (!debounce) {
        _pendingLegacyFramingSave = false;
        _lastPersist = DatabaseService.saveCaptureToDb(updated);
      } else {
        _pendingLegacyFramingSave = true;
        _persistDebounce = Timer(
          const Duration(milliseconds: 400),
          _persistActiveCaptureNow,
        );
      }
    }
  }

  void _toggleBackdropFromHeader() {
    final capture = _activeCapture;
    if (capture == null || capture.isVideo) return;

    if (!_isPropertiesOpen || _inspectorTab != InspectorTab.backdrop) {
      _mutate(() {
        _isPropertiesOpen = true;
        _inspectorTab = InspectorTab.backdrop;
      });
      if (!_hasActiveFraming) {
        _updateActiveFraming(
          _activeFraming.copyWith(enabled: true),
          debounce: false,
        );
      }
      return;
    }

    _updateActiveFraming(
      _activeFraming.copyWith(enabled: !_hasActiveFraming),
      debounce: false,
    );
  }

  Future<void> _handleSaveCustomFramingPreset(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final updated = await FramingPresetService.addCustomPreset(
      name: trimmed,
      framing: _activeFraming,
    );
    if (!mounted) return;
    _mutate(() => _customFramingPresets = updated);
    _showToast('Saved backdrop preset "$trimmed"');
  }

  Future<void> _handleDeleteCustomFramingPreset(String id) async {
    final updated = await FramingPresetService.deleteCustomPreset(id);
    if (!mounted) return;
    _mutate(() => _customFramingPresets = updated);
  }

  Future<void> _handleToggleDefaultFramingForNewCaptures(bool enable) async {
    final nextDefault = enable ? _activeFraming.copyWith(enabled: true) : null;
    _mutate(() => _defaultCaptureFraming = nextDefault);
    await FramingPresetService.saveDefaultCaptureFraming(nextDefault);
    if (!mounted) return;
    _showToast(
      enable
          ? 'Applied current backdrop as default for new captures'
          : 'Cleared default backdrop for new captures',
    );
  }

  /// Renders the active capture with its annotations burned in, at the source
  /// image's native resolution and with no editor chrome.
  // Gene - Dec, 26, 2026: support optional live framing when rendering export/clipboard bytes
  // Old implementation:
  // Future<Uint8List?> _renderAnnotatedBytes() async {
  //   if (_pendingCanvasExpansion != null) {
  //     await _pendingCanvasExpansion;
  //   }
  //   final capture = _activeCapture;
  //   if (capture == null) return null;
  //   if (_blockedByPendingConversion('export')) return null;
  //   try {
  //     final bytes = await RenderService.renderFlattenedPng(
  //       imagePath: capture.filePath,
  //       annotations: _annotations,
  //       canvasSize: _canvasSize,
  //     );
  //     if (bytes != null) return bytes;
  //   } on StateError catch (e) {
  //     debugPrint('SnipSnap export error: $e');
  //     _showToast('Could not export: the editor is not ready. Try again.');
  //     return null;
  //   }
  //   if (File(capture.filePath).existsSync()) {
  //     return await File(capture.filePath).readAsBytes();
  //   }
  //   return null;
  // }
  Future<Uint8List?> _renderAnnotatedBytes({
    bool includeFraming = false,
  }) async {
    // Gene - Dec, 8, 2026: finish any pending patch expansion before exporting or copying
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }
    final capture = _activeCapture;
    if (capture == null) return null;
    // Covers copy-to-clipboard and Save As, and is the second line of defence
    // for flatten and crop, which check before touching the undo stack.
    if (_blockedByPendingConversion('export')) return null;

    final applyFraming = includeFraming && capture.framing?.enabled == true;

    try {
      final bytes = await RenderService.renderFlattenedPng(
        imagePath: capture.filePath,
        annotations: _annotations,
        canvasSize: _canvasSize,
        framing: applyFraming ? capture.framing : null,
        autoEdgeColor: applyFraming ? _activeSampledEdgeColor : null,
      );
      if (bytes != null) return bytes;
    } on StateError catch (e) {
      // The canvas has no size, so the annotations cannot be placed. Say so
      // instead of handing back a file that quietly lost its markup.
      debugPrint('SnipSnap export error: $e');
      _showToast('Could not export: the editor is not ready. Try again.');
      return null;
    }

    // Fall back to the untouched source file rather than failing the export.
    if (File(capture.filePath).existsSync()) {
      return await File(capture.filePath).readAsBytes();
    }
    return null;
  }

  // Gene - Nov, 08, 2026: Fast clipboard copy supporting video files, un-annotated image fast path, and direct byte copy.
  // Old implementation:
  // Future<void> _handleCopyToClipboard() async {
  //   if (_activeCapture == null) {
  //     _showToast('No screenshot to copy!');
  //     return;
  //   }
  //
  //   await _runBusy('Copying\u2026', () async {
  //     final bytes = await _renderAnnotatedBytes();
  //     if (bytes != null) {
  //       final tempPath = await StorageService.saveTempImage(bytes);
  //       final success = await ClipboardService.copyImageToClipboard(tempPath);
  //       if (success) {
  //         _showToast('Copied screenshot to clipboard!');
  //       } else {
  //         _showToast('Failed to copy image');
  //       }
  //     }
  //   });
  // }
  Future<void> _handleCopyToClipboard() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No capture to copy!');
      return;
    }

    if (capture.isVideo) {
      final success = await ClipboardService.copyFileToClipboard(
        capture.filePath,
      );
      _showToast(
        success
            ? 'Copied MP4 video file to clipboard!'
            : 'Failed to copy video file',
      );
      return;
    }

    // Gene - Dec, 8, 2026: copy active marquee region before falling back to full canvas copy
    if (await (_editorCanvasKey.currentState
            ?.copyActiveSelectionToClipboard() ??
        Future<bool>.value(false))) {
      return;
    }
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }

    // Gene - Dec, 26, 2026: bypass raw-file fast path when live framing is active and include framing in copy render
    // Old implementation:
    // if (_annotations.isEmpty && File(capture.filePath).existsSync()) {
    //   final success = await ClipboardService.copyImageToClipboard(
    //     capture.filePath,
    //   );
    //   _showToast(
    //     success ? 'Copied screenshot to clipboard!' : 'Failed to copy image',
    //   );
    //   return;
    // }
    // await _runBusy('Copying\u2026', () async {
    //   final bytes = await _renderAnnotatedBytes();
    //   if (bytes != null) {
    //     final success = await ClipboardService.copyImageBytesToClipboard(bytes);
    //     if (success) {
    //       _showToast('Copied screenshot to clipboard!');
    //     } else {
    //       _showToast('Failed to copy image');
    //     }
    //   }
    // });
    // Fast path: when there are no annotations and no active framing, copy directly from the existing PNG file without re-rendering or temp file I/O.
    if (!_hasActiveFraming &&
        _annotations.isEmpty &&
        File(capture.filePath).existsSync()) {
      final success = await ClipboardService.copyImageToClipboard(
        capture.filePath,
      );
      _showToast(
        success ? 'Copied screenshot to clipboard!' : 'Failed to copy image',
      );
      return;
    }

    await _runBusy('Copying\u2026', () async {
      final bytes = await _renderAnnotatedBytes(includeFraming: true);
      if (bytes != null) {
        final success = await ClipboardService.copyImageBytesToClipboard(bytes);
        if (success) {
          _showToast(
            _hasActiveFraming
                ? 'Copied framed screenshot to clipboard!'
                : 'Copied screenshot to clipboard!',
          );
        } else {
          _showToast('Failed to copy image');
        }
      }
    });
  }

  // Gene - Dec, 26, 2026: copy unframed screenshot to clipboard while keeping live backdrop active
  Future<void> _handleCopyRawToClipboard() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No capture to copy!');
      return;
    }
    if (capture.isVideo) {
      await _handleCopyToClipboard();
      return;
    }
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }
    if (_annotations.isEmpty && File(capture.filePath).existsSync()) {
      final success = await ClipboardService.copyImageToClipboard(
        capture.filePath,
      );
      _showToast(
        success
            ? 'Copied raw screenshot to clipboard!'
            : 'Failed to copy image',
      );
      return;
    }
    await _runBusy('Copying\u2026', () async {
      final bytes = await _renderAnnotatedBytes(includeFraming: false);
      if (bytes != null) {
        final success = await ClipboardService.copyImageBytesToClipboard(bytes);
        if (success) {
          _showToast('Copied raw screenshot to clipboard!');
        } else {
          _showToast('Failed to copy image');
        }
      }
    });
  }

  // Gene - Dec, 20, 2026: open the current capture in a native always-on-top pin window
  Future<void> _handlePinToScreen() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No capture to pin!');
      return;
    }
    if (capture.isVideo) {
      _showToast('Video recordings cannot be pinned.');
      return;
    }
    // Gene - Dec, 29, 2026: include Linux pin support and respect test OS overrides
    // if (!(Platform.isMacOS || Platform.isWindows)) {
    //   _showToast('Pin to Screen is available on macOS and Windows.');
    //   return;
    // }
    if (!(CaptureService.isMacOSPlatform ||
        CaptureService.isWindowsPlatform ||
        CaptureService.isLinuxPlatform)) {
      _showToast('Pin to Screen is available on macOS, Windows, and Linux.');
      return;
    }

    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }

    // Gene - Dec, 26, 2026: bypass raw-file fast path when live framing is enabled
    // Old implementation:
    // if (_annotations.isEmpty && File(capture.filePath).existsSync()) {
    //   try {
    //     final rawBytes = await File(capture.filePath).readAsBytes();
    //     final pinId = await _captureService.pinImageToScreen(
    //       pngBytes: rawBytes,
    //       title: capture.title,
    //     );
    //     _showToast(
    //       pinId != null ? 'Pinned capture to screen!' : 'Failed to pin capture',
    //     );
    //   } catch (e) {
    //     debugPrint('SnipSnap pin error: $e');
    //     _showToast('Failed to pin capture');
    //   }
    //   return;
    // }
    // await _runBusy('Pinning\u2026', () async {
    //   final bytes = await _renderAnnotatedBytes();
    if (!_hasActiveFraming &&
        _annotations.isEmpty &&
        File(capture.filePath).existsSync()) {
      try {
        final rawBytes = await File(capture.filePath).readAsBytes();
        final pinId = await _captureService.pinImageToScreen(
          pngBytes: rawBytes,
          title: capture.title,
        );
        _showToast(
          pinId != null ? 'Pinned capture to screen!' : 'Failed to pin capture',
        );
      } catch (e) {
        debugPrint('SnipSnap pin error: $e');
        _showToast('Failed to pin capture');
      }
      return;
    }

    await _runBusy('Pinning\u2026', () async {
      final bytes = await _renderAnnotatedBytes(includeFraming: true);
      if (bytes == null) {
        _showToast('Failed to render screenshot bytes');
        return;
      }
      final pinId = await _captureService.pinImageToScreen(
        pngBytes: bytes,
        title: capture.title,
      );
      _showToast(
        pinId != null ? 'Pinned capture to screen!' : 'Failed to pin capture',
      );
    });
  }

  Future<void> _handleSaveAs() async {
    // Bound once, up front. The dialog opened below can outlive the selection
    // by minutes: deleting the last capture while it sits open used to make
    // every `_activeCapture!` inside the confirm callback throw a null-check
    // error from an async callback, which is an unhandled crash rather than a
    // caught failure.
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No screenshot to save!');
      return;
    }
    // Gene - Nov, 08, 2026: Delegate video recordings to _handleSaveVideoAs().
    if (capture.isVideo) {
      await _handleSaveVideoAs();
      return;
    }

    Uint8List? bytes;
    await _runBusy('Preparing export\u2026', () async {
      bytes = await _renderAnnotatedBytes();
    });
    if (bytes == null) {
      _showToast('Failed to render screenshot bytes');
      return;
    }

    if (!mounted) return;

    // Not awaited: the confirm callback owns everything that happens next.
    // Gene - Dec, 26, 2026: pass activeFraming to SaveAsDialog and export with live framing when requested
    // Old implementation:
    // unawaited(
    //   showDialog<void>(
    //     context: _dialogContext!,
    //     builder: (ctx) => SaveAsDialog(
    //       initialName: capture.title,
    //       onConfirm: (options) async {
    //         await Future<void>.delayed(const Duration(milliseconds: 150));
    //         await _runBusy('Saving\u2026', () async {
    //           final gradient =
    //               (options.gradientIndex != null &&
    //                   options.gradientIndex! >= 0 &&
    //                   options.gradientIndex! <
    //                       AppColors.framingGradients.length)
    //               ? AppColors.framingGradients[options.gradientIndex!]
    //               : null;
    //           final wantsFraming =
    //               options.framingPadding > 0 ||
    //               options.cornerRadius > 0 ||
    //               options.shadowBlur > 0 ||
    //               gradient != null;
    //           Uint8List exportBytes = bytes!;
    //           if (wantsFraming) {
    //             try {
    //               exportBytes =
    //                   await RenderService.renderFlattenedPng(
    //                     imagePath: capture.filePath,
    //                     annotations: _annotations,
    //                     canvasSize: _canvasSize,
    //                     framingPadding: options.framingPadding,
    //                     cornerRadius: options.cornerRadius,
    //                     shadowBlur: options.shadowBlur,
    //                     framingGradient: gradient,
    //                   ) ??
    //                   bytes!;
    //             } on StateError catch (e) {
    //               debugPrint('SnipSnap export error: $e');
    //               _showToast(
    //                 'Could not export: the editor is not ready. Try again.',
    //               );
    //               return;
    //             }
    //           }
    unawaited(
      showDialog<void>(
        context: _dialogContext!,
        builder: (ctx) => SaveAsDialog(
          initialName: capture.title,
          activeFraming: capture.framing,
          onConfirm: (options) async {
            await Future<void>.delayed(const Duration(milliseconds: 150));
            await _runBusy('Saving\u2026', () async {
              Uint8List exportBytes = bytes!;
              if (options.useLiveFraming && capture.framing?.enabled == true) {
                try {
                  exportBytes =
                      await RenderService.renderFlattenedPng(
                        imagePath: capture.filePath,
                        annotations: _annotations,
                        canvasSize: _canvasSize,
                        framing: capture.framing,
                        autoEdgeColor: _activeSampledEdgeColor,
                      ) ??
                      bytes!;
                } on StateError catch (e) {
                  debugPrint('SnipSnap export error: $e');
                  _showToast(
                    'Could not export: the editor is not ready. Try again.',
                  );
                  return;
                }
              } else {
                final gradient =
                    (options.gradientIndex != null &&
                        options.gradientIndex! >= 0 &&
                        options.gradientIndex! <
                            AppColors.framingGradients.length)
                    ? AppColors.framingGradients[options.gradientIndex!]
                    : null;

                final wantsFraming =
                    options.framingPadding > 0 ||
                    options.cornerRadius > 0 ||
                    options.shadowBlur > 0 ||
                    gradient != null;

                if (wantsFraming) {
                  // Re-renders from scratch because framing changes the output
                  // dimensions. The canvas can have gone away since the dialog
                  // opened, so this call carries the same loud-failure contract as
                  // the one in _renderAnnotatedBytes.
                  try {
                    exportBytes =
                        await RenderService.renderFlattenedPng(
                          imagePath: capture.filePath,
                          annotations: _annotations,
                          canvasSize: _canvasSize,
                          framingPadding: options.framingPadding,
                          cornerRadius: options.cornerRadius,
                          shadowBlur: options.shadowBlur,
                          framingGradient: gradient,
                        ) ??
                        bytes!;
                  } on StateError catch (e) {
                    debugPrint('SnipSnap export error: $e');
                    _showToast(
                      'Could not export: the editor is not ready. Try again.',
                    );
                    return;
                  }
                }
              }

              // Gene - Oct, 22, 2026: If PDF format is requested, convert export bytes into a PDF document and pass isPdf flag.
              /*
              final savedPath =
                  await StorageService.exportImageDialogWithFormat(
                    bytes: exportBytes,
                    fileName: options.fileName,
                    isJpg: options.format == SaveFormat.jpg,
                    jpgQuality: options.quality,
                    customFolderPath: options.customFolderPath,
                  );
              */
              if (options.format == SaveFormat.pdf) {
                exportBytes = await PdfExportService.generatePdf(
                  imageBytes: exportBytes,
                  pageSize: options.pdfPageSize,
                  margin: options.pdfMargin,
                );
              }

              final savedPath =
                  await StorageService.exportImageDialogWithFormat(
                    bytes: exportBytes,
                    fileName: options.fileName,
                    isJpg: options.format == SaveFormat.jpg,
                    isPdf: options.format == SaveFormat.pdf,
                    jpgQuality: options.quality,
                    customFolderPath: options.customFolderPath,
                  );
              if (savedPath != null) {
                _showToast('Saved screenshot to: ${p.basename(savedPath)}');
              } else {
                _showToast('Save cancelled');
              }
            });
          },
        ),
      ),
    );
  }
}
