part of '../main_screen.dart';

// Gene - Dec, 26, 2026: capture, quick-access, and recording flows extracted from main_screen.dart
extension _MainScreenCapture on _MainScreenState {
  /// Gate every capture trigger on the OS grant.
  ///
  /// Returns false and explains when the grant is missing. macOS only applies
  /// a newly granted Screen Recording permission after a relaunch, so the
  /// message says that rather than inviting the user to retry immediately.
  ///
  // Gene - Oct, 06, 2026: Updated Screen Recording prompt instructions. On macOS Sonoma/Sequoia,
  // toggling an ad-hoc signed app off and on does not re-read or update a stale cdhash/csreq in TCC.db;
  // users must remove the stale entry via the [-] button or tccutil, then grant and relaunch.
  // Old implementation:
  // /// The "already on? turn it off and on" wording is deliberate: TCC binds the
  // /// grant to the binary's code signature, so after a rebuild or update of an
  // /// ad-hoc signed build the toggle in System Settings still shows on for the
  // /// old binary while this one is refused. Re-toggling rebinds it.
  // Future<bool> _ensureCapturePermission() async {
  //   if (await _captureService.hasScreenCapturePermission()) return true;
  //   if (!mounted) return false;
  //   _showToast(
  //     'SnipSnap needs Screen Recording access. In System Settings > Privacy & '
  //     'Security > Screen Recording, turn SnipSnap on (if it already shows on, '
  //     'turn it off and on again), then relaunch SnipSnap.',
  //     duration: const Duration(seconds: 8),
  //     action: SnackBarAction(
  //       label: 'Open Settings',
  //       textColor: _theme.emphasis,
  //       onPressed: () =>
  //           unawaited(_captureService.openScreenRecordingSettings()),
  //     ),
  //   );
  //   return false;
  // }
  // Gene - Nov, 25, 2026: Replaced snackbar with an actionable recovery dialog offering one-click Reset & Reopen for stale TCC entries (common once when upgrading from an ad-hoc build to a Developer ID signed release).
  // Old implementation:
  // Future<bool> _ensureCapturePermission() async {
  //   if (await _captureService.hasScreenCapturePermission()) return true;
  //   if (!mounted) return false;
  //   _showToast(
  //     'SnipSnap needs Screen Recording access. In System Settings > Privacy & '
  //     'Security > Screen Recording, turn SnipSnap on. If already on, remove SnipSnap '
  //     'using the [-] button first, then quit & reopen SnipSnap.',
  //     duration: const Duration(seconds: 10),
  //     action: SnackBarAction(
  //       label: 'Open Settings',
  //       textColor: _theme.emphasis,
  //       onPressed: () =>
  //           unawaited(_captureService.openScreenRecordingSettings()),
  //     ),
  //   );
  //   return false;
  // }
  // Gene - Dec, 01, 2026: Show the blocking Screen Recording modal at most once per launch, offer non-destructive Relaunch when already toggled ON, and avoid re-popping when Settings was just opened.
  // Old implementation:
  // Future<bool> _ensureCapturePermission() async {
  //   if (await _captureService.hasScreenCapturePermission()) return true;
  //   if (!mounted) return false;
  //   final dialogCtx = _dialogContext;
  //   if (dialogCtx == null || !dialogCtx.mounted) {
  //     _showToast(
  //       'SnipSnap needs Screen Recording access. In System Settings > Privacy & '
  //       'Security > Screen Recording, turn SnipSnap on. If already on, remove SnipSnap '
  //       'using the [-] button first, then quit & reopen SnipSnap.',
  //       duration: const Duration(seconds: 10),
  //       action: SnackBarAction(
  //         label: 'Open Settings',
  //         textColor: _theme.emphasis,
  //         onPressed: () =>
  //             unawaited(_captureService.openScreenRecordingSettings()),
  //       ),
  //     );
  //     return false;
  //   }
  //   final t = _theme;
  //   await showDialog<void>(
  //     context: dialogCtx,
  //     builder: (ctx) => AlertDialog(
  //       backgroundColor: t.surfaceRaised,
  //       shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  //       title: Text(
  //         'Screen Recording Permission Needed',
  //         style: TextStyle(
  //           color: t.ink,
  //           fontSize: 16,
  //           fontWeight: FontWeight.w600,
  //         ),
  //       ),
  //       content: SizedBox(
  //         width: 440,
  //         child: Text(
  //           'SnipSnap needs macOS Screen Recording access to capture your screen.\n\n'
  //           'If SnipSnap is already toggled ON in System Settings (which happens once '
  //           'after upgrading from an older unsigned build), click Reset & Reopen to '
  //           'clear the stale macOS entry automatically, then allow permission once — '
  //           'future signed updates will keep it automatically.',
  //           style: TextStyle(color: t.inkMuted, fontSize: 13, height: 1.45),
  //         ),
  //       ),
  //       actions: [
  //         TextButton(
  //           onPressed: () => Navigator.of(ctx).pop(),
  //           child: Text('Later', style: TextStyle(color: t.inkMuted)),
  //         ),
  //         OutlinedButton(
  //           onPressed: () {
  //             Navigator.of(ctx).pop();
  //             unawaited(
  //               _captureService.resetScreenCapturePermissionAndRelaunch(),
  //             );
  //           },
  //           child: Text('Reset & Reopen', style: TextStyle(color: t.ink)),
  //         ),
  //         FilledButton(
  //           style: FilledButton.styleFrom(backgroundColor: t.emphasis),
  //           onPressed: () {
  //             Navigator.of(ctx).pop();
  //             unawaited(_captureService.openScreenRecordingSettings());
  //           },
  //           child: const Text('Open Settings'),
  //         ),
  //       ],
  //     ),
  //   );
  //   return false;
  // }
  Future<bool> _ensureCapturePermission() async {
    if (await _captureService.hasScreenCapturePermission()) return true;
    if (!mounted) return false;
    final dialogCtx = _dialogContext;
    if (_permissionDialogShownThisLaunch ||
        dialogCtx == null ||
        !dialogCtx.mounted) {
      final openedSettings =
          _captureService.hasOpenedScreenRecordingSettingsThisLaunch;
      _showToast(
        openedSettings
            ? 'If SnipSnap is toggled ON in Screen Recording, click Relaunch so macOS applies it.'
            : 'SnipSnap needs Screen Recording access. Turn SnipSnap ON in Settings, or Relaunch if already enabled.',
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: openedSettings ? 'Relaunch' : 'Open Settings',
          textColor: _theme.emphasis,
          onPressed: () => unawaited(
            openedSettings
                ? _captureService.relaunchApp()
                : _captureService.openScreenRecordingSettings(),
          ),
        ),
      );
      return false;
    }
    _permissionDialogShownThisLaunch = true;
    final t = _theme;
    await showDialog<void>(
      context: dialogCtx,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surfaceRaised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          'Screen Recording Permission Needed',
          style: TextStyle(
            color: t.ink,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: SizedBox(
          width: 460,
          child: Text(
            'SnipSnap needs macOS Screen Recording access to capture your screen.\n\n'
            '• Not enabled yet: click Open Settings and toggle SnipSnap ON.\n'
            '• Already toggled ON: click Relaunch — macOS requires restarting a running app to apply the toggle.\n'
            '• Upgraded from an older unsigned build and still blocked after relaunch: use Reset & Reopen once.',
            style: TextStyle(color: t.inkMuted, fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Later', style: TextStyle(color: t.inkMuted)),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(
                _captureService.resetScreenCapturePermissionAndRelaunch(),
              );
            },
            child: Text('Reset & Reopen', style: TextStyle(color: t.inkMuted)),
          ),
          OutlinedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(_captureService.relaunchApp());
            },
            child: Text('Relaunch', style: TextStyle(color: t.ink)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: t.emphasis),
            onPressed: () {
              Navigator.of(ctx).pop();
              unawaited(_captureService.openScreenRecordingSettings());
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
    return false;
  }

  // Capture Triggers
  // Gene - Oct, 27, 2026: Handled "scrolling:x:y:w:h" result from interactive capture overlay to launch panoramic capture.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off panoramic scrolling capture route from interactive capture for beta testing.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       final parts = path.substring('scrolling:'.length).split(':');
  //       if (parts.length == 4) {
  //         final x = double.tryParse(parts[0]) ?? 0.0;
  //         final y = double.tryParse(parts[1]) ?? 0.0;
  //         final w = double.tryParse(parts[2]) ?? 800.0;
  //         final h = double.tryParse(parts[3]) ?? 600.0;
  //         final rect = Rect.fromLTWH(x, y, w, h);
  //         await _handleScrollingCapture(rect);
  //       }
  //       return;
  //     }
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Nov, 08, 2026: Support interactive overlay returning "record:x:y:w:h" when Record button is clicked.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       // Panoramic capture switched off for beta testing.
  //       return;
  //     }
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Nov, 13, 2026: Pass current recording options into interactive capture so switching to Video preserves settings, and auto-hide main window before starting recording countdown.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       // Panoramic capture switched off for beta testing.
  //       return;
  //     }
  //     if (path.startsWith('record:')) {
  //       await _startRecordingFromOverlayString(path);
  //       return;
  //     }
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Nov, 24, 2026: Add _isCapturing re-entrancy guard, skip unnecessary audio device enumeration before still captures, and bring main window to foreground on Windows after capture completes.
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   unawaited(_recordingController.refreshAudioDevices());
  //   ...
  //   await _addCaptureFromPath(path);
  // }
  // Gene - Dec, 26, 2026: route background still captures to quick-access overlay and keep frontmost captures in editor
  // Old implementation:
  // Future<void> _handleInteractiveCapture() async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   // Gene - Dec, 01, 2026: Record capture flow breadcrumbs in memory / native ring buffer for post-capture crash diagnosis.
  //   CrashLogService.recordBreadcrumb('interactiveCapture:start');
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive(
  //     initialFps: _recordingController.fps,
  //     initialRecordMic: _recordingController.recordMicrophone,
  //     initialMicDeviceId: _recordingController.selectedMicrophoneId,
  //     initialRecordSystemAudio: _recordingController.recordSystemAudio,
  //     initialRecordCursor: _recordingController.recordCursor,
  //     initialHighlightClicks: _recordingController.highlightClicks,
  //   );
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('scrolling:')) {
  //       CrashLogService.recordBreadcrumb('interactiveCapture:scrolling');
  //       final parts = path.substring('scrolling:'.length).split(':');
  //       if (parts.length == 4) {
  //         final x = double.tryParse(parts[0]) ?? 0.0;
  //         final y = double.tryParse(parts[1]) ?? 0.0;
  //         final w = double.tryParse(parts[2]) ?? 800.0;
  //         final h = double.tryParse(parts[3]) ?? 600.0;
  //         await _captureService.setMainWindowVisible(false);
  //         await Future<void>.delayed(
  //           Duration(milliseconds: Platform.isWindows ? 30 : 80),
  //         );
  //         await _handleScrollingCapture(Rect.fromLTWH(x, y, w, h));
  //       }
  //       return;
  //     }
  //     if (path.startsWith('record:')) {
  //       CrashLogService.recordBreadcrumb('interactiveCapture:record');
  //       await _captureService.setMainWindowVisible(false);
  //       await Future<void>.delayed(
  //         Duration(milliseconds: Platform.isWindows ? 30 : 120),
  //       );
  //       await _startRecordingFromOverlayString(path);
  //       return;
  //     }
  //     CrashLogService.recordBreadcrumb('interactiveCapture:addCapture');
  //     await _addCaptureFromPath(path);
  //     CrashLogService.recordBreadcrumb('interactiveCapture:addCapture_done');
  //     if (Platform.isWindows) {
  //       CrashLogService.recordBreadcrumb('interactiveCapture:showWindow');
  //       unawaited(_captureService.setMainWindowVisible(true));
  //     }
  //   } else {
  //     CrashLogService.recordBreadcrumb('interactiveCapture:cancelled');
  //   }
  // }
  // Gene - Dec, 26, 2026: accept wasFrontmostOverride so off-screen repeat fallback preserves frontmost state
  // Future<void> _handleInteractiveCapture() async {
  Future<void> _handleInteractiveCapture({bool? wasFrontmostOverride}) async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    // final wasFrontmost = await _captureService.isMainWindowFrontmost();
    final wasFrontmost =
        wasFrontmostOverride ?? await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    CrashLogService.recordBreadcrumb('interactiveCapture:start');
    _mutate(() => _isCapturing = true);
    final path = await _captureService.captureInteractive(
      initialFps: _recordingController.fps,
      initialRecordMic: _recordingController.recordMicrophone,
      initialMicDeviceId: _recordingController.selectedMicrophoneId,
      initialRecordSystemAudio: _recordingController.recordSystemAudio,
      initialRecordCursor: _recordingController.recordCursor,
      initialHighlightClicks: _recordingController.highlightClicks,
      keepMainWindowHidden: !wasFrontmost && _quickAccessOverlayService.enabled,
    );
    if (mounted) _mutate(() => _isCapturing = false);
    if (!mounted) return;
    if (path != null) {
      if (path.startsWith('scrolling:')) {
        CrashLogService.recordBreadcrumb('interactiveCapture:scrolling');
        final parts = path.substring('scrolling:'.length).split(':');
        if (parts.length == 4) {
          final x = double.tryParse(parts[0]) ?? 0.0;
          final y = double.tryParse(parts[1]) ?? 0.0;
          final w = double.tryParse(parts[2]) ?? 800.0;
          final h = double.tryParse(parts[3]) ?? 600.0;
          await _captureService.setMainWindowVisible(false);
          await Future<void>.delayed(
            Duration(milliseconds: Platform.isWindows ? 30 : 80),
          );
          await _handleScrollingCapture(
            Rect.fromLTWH(x, y, w, h),
            null,
            wasFrontmost,
          );
        }
        return;
      }
      if (path.startsWith('record:')) {
        CrashLogService.recordBreadcrumb('interactiveCapture:record');
        await _captureService.setMainWindowVisible(false);
        await Future<void>.delayed(
          Duration(milliseconds: Platform.isWindows ? 30 : 120),
        );
        await _startRecordingFromOverlayString(path);
        return;
      }
      CrashLogService.recordBreadcrumb('interactiveCapture:addCapture');
      final created = await _addCaptureFromPath(
        path,
        selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
      );
      CrashLogService.recordBreadcrumb('interactiveCapture:addCapture_done');
      await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
    } else {
      CrashLogService.recordBreadcrumb('interactiveCapture:cancelled');
    }
  }

  void _handleLastCaptureRegionRecorded(LastCaptureRegion region) {
    unawaited(_lastRegionService.record(region));
    if (mounted) {
      _mutate(() {});
    }
  }

  Future<void> _handleRepeatLastRegion() async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    final region =
        _lastRegionService.current ?? await _lastRegionService.load();
    if (!mounted) return;
    if (region == null || !region.isValid) {
      _showToast('No previous region saved. Drag to select an area.');
      await _handleInteractiveCapture();
      return;
    }

    final wasFrontmost = await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    _mutate(() => _isCapturing = true);
    if (wasFrontmost) {
      await _captureService.setMainWindowVisible(false);
      await Future<void>.delayed(
        Duration(milliseconds: Platform.isWindows ? 40 : 120),
      );
    }
    final path = await _captureService.captureRegionToFile(region);
    if (mounted) _mutate(() => _isCapturing = false);
    if (!mounted) return;
    if (path == null) {
      // Gene - Dec, 26, 2026: wait for window restore and keep frontmost state on fallback snip
      // if (wasFrontmost) {
      //   unawaited(_captureService.setMainWindowVisible(true));
      // }
      // _showToast('Previous region is off-screen. Drag to select a new area.');
      // await _handleInteractiveCapture();
      if (wasFrontmost) {
        await _captureService.setMainWindowVisible(true);
        if (!mounted) return;
      }
      _showToast('Previous region is off-screen. Drag to select a new area.');
      await _handleInteractiveCapture(wasFrontmostOverride: wasFrontmost);
      return;
    }

    final created = await _addCaptureFromPath(
      path,
      selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
    );
    await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
  }

  Future<void> _routeStillCapturePresentation(
    CaptureItem? item, {
    required bool wasFrontmost,
  }) async {
    if (!mounted) return;
    if (item != null && !wasFrontmost && _quickAccessOverlayService.enabled) {
      final darkTheme = _theme.isDark;
      final shown = await _quickAccessOverlayService.showCard(
        id: item.id,
        imagePath: item.filePath,
        title: item.title,
        isDark: darkTheme,
        initialBadge: _autoCopyAfterCapture ? 'Copied' : null,
      );
      if (shown) {
        return;
      }
    }
    if (!mounted) return;
    if (item != null && _activeCapture?.id != item.id) {
      _selectCaptureItem(item);
    }
    unawaited(_captureService.setMainWindowVisible(true));
  }

  Future<CaptureItem?> _resolveCaptureById(String id) async {
    // Gene - Dec, 26, 2026: prefer _activeCapture first so live framing and metadata are kept
    if (_activeCapture?.id == id) return _activeCapture;
    for (final c in _captures) {
      if (c.id == id) return c;
    }
    // if (_activeCapture?.id == id) return _activeCapture;
    if (_lastPersist != null) {
      await _lastPersist;
    }
    return DatabaseService.loadCaptureByIdFromDb(id);
  }

  Future<Uint8List?> _renderBytesForQuickAccess(CaptureItem item) async {
    if (item.isVideo) return null;
    final hasLiveFraming = item.framing?.enabled == true;
    final anns = item.id == _activeCapture?.id
        ? _annotations
        : item.annotations;
    if (!hasLiveFraming && anns.isEmpty) {
      if (File(item.filePath).existsSync()) {
        return File(item.filePath).readAsBytes();
      }
      return null;
    }
    if (hasLiveFraming ||
        (anns.isNotEmpty && !item.annotationsNeedConversion)) {
      try {
        Color? edgeColor = item.id == _activeCapture?.id
            ? _activeSampledEdgeColor
            : null;
        if (edgeColor == null && hasLiveFraming && item.framing!.inset > 0) {
          final decoded = await RenderService.decodeImageFile(item.filePath);
          if (decoded != null) {
            try {
              edgeColor = await FramingEdgeSampler.sampleFromUiImage(decoded);
            } finally {
              decoded.dispose();
            }
          }
        }
        final rendered = await RenderService.renderFlattenedPng(
          imagePath: item.filePath,
          annotations: item.annotationsNeedConversion ? const [] : anns,
          canvasSize: _canvasSize,
          framing: hasLiveFraming ? item.framing : null,
          autoEdgeColor: edgeColor,
        );
        if (rendered != null) return rendered;
      } catch (e) {
        debugPrint('SnipSnap quick-access render fallback: $e');
      }
    }
    if (File(item.filePath).existsSync()) {
      return File(item.filePath).readAsBytes();
    }
    return null;
  }

  Future<void> _handleQuickAccessAction(
    String id,
    QuickAccessAction action,
  ) async {
    switch (action) {
      case QuickAccessAction.copy:
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null) return;
        if (item.isVideo) {
          final ok = await ClipboardService.copyFileToClipboard(item.filePath);
          if (ok) {
            unawaited(_quickAccessOverlayService.showFeedback(id, 'Copied'));
          }
          return;
        }
        final bytes = await _renderBytesForQuickAccess(item);
        if (!mounted || bytes == null || bytes.isEmpty) return;
        final ok = await ClipboardService.copyImageBytesToClipboard(bytes);
        if (ok) {
          unawaited(_quickAccessOverlayService.showFeedback(id, 'Copied'));
        }
      case QuickAccessAction.edit:
        unawaited(_quickAccessOverlayService.dismissCard(id));
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null) return;
        _selectCaptureItem(item);
        await _captureService.setMainWindowVisible(true);
      case QuickAccessAction.pin:
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null || item.isVideo) return;
        final bytes = await _renderBytesForQuickAccess(item);
        if (!mounted || bytes == null || bytes.isEmpty) return;
        await _captureService.pinImageToScreen(
          pngBytes: bytes,
          title: item.title,
        );
        if (!mounted) return;
        unawaited(_quickAccessOverlayService.dismissCard(id));
      case QuickAccessAction.ocr:
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null || item.isVideo) return;
        final result = await _ocrService.extractText(item.filePath);
        if (!mounted) return;
        if (!result.hasError) {
          final text = result.plainText.trim();
          if (_lastPersist != null) {
            await _lastPersist;
          }
          await DatabaseService.updateCaptureOcrText(item.id, text);
          _handleCaptureOcrIndexed(item.id, text);
          if (text.isNotEmpty) {
            await Clipboard.setData(ClipboardData(text: text));
            unawaited(
              _quickAccessOverlayService.showFeedback(id, 'Text copied'),
            );
          } else {
            unawaited(
              _quickAccessOverlayService.showFeedback(id, 'No text found'),
            );
          }
        } else {
          unawaited(
            _quickAccessOverlayService.showFeedback(id, 'OCR unavailable'),
          );
        }
      case QuickAccessAction.save:
        unawaited(_quickAccessOverlayService.dismissCard(id));
        final item = await _resolveCaptureById(id);
        if (!mounted || item == null) return;
        _selectCaptureItem(item);
        await _captureService.setMainWindowVisible(true);
        if (!mounted) return;
        await _handleSaveAs();
      case QuickAccessAction.dismissed:
        break;
    }
  }

  Future<void> _handleToggleQuickAccessOverlay(bool next) async {
    await _quickAccessOverlayService.setEnabled(next);
    if (!mounted) return;
    _mutate(() {});
    _showToast(
      next ? 'Quick-Access Overlay enabled' : 'Quick-Access Overlay disabled',
    );
  }

  Future<void> _handleCycleQuickAccessAutoDismiss() async {
    final nextSeconds = _quickAccessOverlayService.nextAutoDismissSeconds();
    await _quickAccessOverlayService.setAutoDismissSeconds(nextSeconds);
    if (!mounted) return;
    _mutate(() {});
    _showToast(
      'Overlay auto-dismiss: ${_quickAccessOverlayService.autoDismissLabel}',
    );
  }

  // Gene - Nov, 13, 2026: Parse extended Snagit pre-recording overlay config, auto-hide/restore SnipSnap window, run 3-2-1 countdown, and support in-place Cut/Trim + Undo/Save Copy + Animated GIF export.
  // Old implementation:
  // Future<void> _startRecordingFromOverlayString(String recordSpec) async {
  //   final parts = recordSpec.substring('record:'.length).split(':');
  //   if (parts.length == 4) {
  //     final x = double.tryParse(parts[0]) ?? 0.0;
  //     final y = double.tryParse(parts[1]) ?? 0.0;
  //     final w = double.tryParse(parts[2]) ?? 0.0;
  //     final h = double.tryParse(parts[3]) ?? 0.0;
  //     if (w <= 4 || h <= 4) {
  //       final started = await _recordingController.startFullScreenRecording();
  //       if (!started && mounted) {
  //         _showToast('Could not start full screen recording');
  //       }
  //     } else {
  //       final started = await _recordingController.startAreaRecording(
  //         Rect.fromLTWH(x, y, w, h),
  //       );
  //       if (!started && mounted) {
  //         _showToast('Could not start area screen recording');
  //       }
  //     }
  //   }
  // }
  //
  // Future<void> _handleRecordArea() async {
  //   if (_recordingController.isRecording) {
  //     await _recordingController.stopRecording();
  //     return;
  //   }
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureInteractive(
  //     initialMode: 'record',
  //   );
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     if (path.startsWith('record:')) {
  //       await _startRecordingFromOverlayString(path);
  //     } else if (!path.startsWith('scrolling:')) {
  //       await _addCaptureFromPath(path);
  //     }
  //   }
  // }
  //
  // Future<void> _handleRecordFullScreen() async {
  //   if (_recordingController.isRecording) {
  //     await _recordingController.stopRecording();
  //     return;
  //   }
  //   if (!await _ensureCapturePermission()) return;
  //   final started = await _recordingController.startFullScreenRecording();
  //   if (!started && mounted) {
  //     _showToast('Could not start full screen recording');
  //   }
  // }
  Future<void> _startRecordingFromOverlayString(String recordSpec) async {
    final req = OverlayRecordRequest.tryParse(recordSpec);
    if (req == null) {
      await _captureService.setMainWindowVisible(true);
      return;
    }
    if (req.fps != null) _recordingController.setFps(req.fps!);
    if (req.recordMicrophone != null) {
      _recordingController.setRecordMicrophone(req.recordMicrophone!);
    }
    if (req.microphoneDeviceId != null) {
      _recordingController.setSelectedMicrophoneId(req.microphoneDeviceId);
    }
    if (req.recordSystemAudio != null) {
      _recordingController.setRecordSystemAudio(req.recordSystemAudio!);
    }
    if (req.recordCursor != null) {
      _recordingController.setRecordCursor(req.recordCursor!);
    }
    if (req.highlightClicks != null) {
      _recordingController.setHighlightClicks(req.highlightClicks!);
    }
    if (_recordingController.recordMicrophone) {
      final hasMic = await _captureService.hasMicrophonePermission();
      if (!hasMic) {
        final granted = await _captureService.requestMicrophonePermission();
        if (!granted && mounted) {
          _showToast(
            'Microphone access denied — continuing with system audio/mute',
          );
          _recordingController.setRecordMicrophone(false);
        }
      }
    }

    // Gene - Nov, 13, 2026: Pass the selected display's Quartz region to startFullScreenRecording so secondary-monitor full-screen recordings stay on the chosen display.
    // Old implementation:
    // final bool started;
    // if (req.fullScreen) {
    //   started = await _recordingController.startFullScreenRecording(
    //     countdownSeconds: 3,
    //   );
    // } else {
    //   started = await _recordingController.startAreaRecording(
    //     Rect.fromLTWH(req.x, req.y, req.width, req.height),
    //     countdownSeconds: 3,
    //   );
    // }
    final bool started;
    if (req.fullScreen) {
      final displayRegion = (req.width >= 10 && req.height >= 10)
          ? Rect.fromLTWH(req.x, req.y, req.width, req.height)
          : null;
      started = await _recordingController.startFullScreenRecording(
        countdownSeconds: 3,
        displayRegion: displayRegion,
      );
    } else {
      started = await _recordingController.startAreaRecording(
        Rect.fromLTWH(req.x, req.y, req.width, req.height),
        countdownSeconds: 3,
      );
    }
    if (!started) {
      await _captureService.setMainWindowVisible(true);
      if (mounted) {
        _showToast(
          req.fullScreen
              ? 'Could not start full screen recording'
              : 'Could not start area screen recording',
        );
      }
    }
  }

  // Gene - Nov, 24, 2026: Guard against overlapping captures and avoid blocking recording overlay launch on audio device enumeration.
  Future<void> _handleRecordArea() async {
    if (_recordingController.isRecording) {
      await _recordingController.stopRecording();
      return;
    }
    // Gene - Dec, 02, 2026: Inform Linux users cleanly instead of falling through to a still screenshot, and handle Record->Snip->Scroll transitions without stranding the hidden main window.
    // Gene - Dec, 29, 2026: check CaptureService.isLinuxPlatform so OS test overrides work on Linux runners
    // if (Platform.isLinux) {
    if (CaptureService.isLinuxPlatform) {
      if (mounted) {
        _showToast(
          'Screen recording is currently available on macOS and Windows.',
        );
      }
      return;
    }
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    // unawaited(_recordingController.refreshAudioDevices()); replaces blocking await _recordingController.refreshAudioDevices();
    unawaited(_recordingController.refreshAudioDevices());
    await _captureService.setMainWindowVisible(false);
    // Gene - Nov, 13, 2026: Use minimal 30ms DWM settle on Windows where ShowWindow(SW_HIDE) is synchronous, keeping 120ms on macOS for WindowServer hide animation.
    // await Future<void>.delayed(const Duration(milliseconds: 120));
    await Future<void>.delayed(
      Duration(milliseconds: Platform.isWindows ? 30 : 120),
    );
    if (mounted) _mutate(() => _isCapturing = true);
    final path = await _captureService.captureInteractive(
      initialMode: 'record',
      initialFps: _recordingController.fps,
      initialRecordMic: _recordingController.recordMicrophone,
      initialMicDeviceId: _recordingController.selectedMicrophoneId,
      initialRecordSystemAudio: _recordingController.recordSystemAudio,
      initialRecordCursor: _recordingController.recordCursor,
      initialHighlightClicks: _recordingController.highlightClicks,
    );
    if (mounted) _mutate(() => _isCapturing = false);
    if (path == null) {
      await _captureService.setMainWindowVisible(true);
      return;
    }
    // Old implementation:
    // if (path.startsWith('record:')) {
    //   await _startRecordingFromOverlayString(path);
    // } else if (!path.startsWith('scrolling:')) {
    //   await _captureService.setMainWindowVisible(true);
    //   await _addCaptureFromPath(path);
    // }
    if (path.startsWith('record:')) {
      await _startRecordingFromOverlayString(path);
    } else if (path.startsWith('scrolling:')) {
      final parts = path.substring('scrolling:'.length).split(':');
      if (parts.length == 4) {
        final x = double.tryParse(parts[0]) ?? 0.0;
        final y = double.tryParse(parts[1]) ?? 0.0;
        final w = double.tryParse(parts[2]) ?? 800.0;
        final h = double.tryParse(parts[3]) ?? 600.0;
        await _handleScrollingCapture(Rect.fromLTWH(x, y, w, h));
      } else {
        await _captureService.setMainWindowVisible(true);
      }
    } else {
      await _captureService.setMainWindowVisible(true);
      await _addCaptureFromPath(path);
    }
  }

  // Gene - Nov, 24, 2026: Guard against overlapping captures in _handleRecordFullScreen.
  // Gene - Dec, 02, 2026: Show clear platform availability message on Linux.
  Future<void> _handleRecordFullScreen() async {
    // Gene - Dec, 29, 2026: allow full-screen recording on Linux via LinuxMediaService and respect test OS overrides
    // if (Platform.isLinux) {
    //   if (mounted) {
    //     _showToast(
    //       'Screen recording is currently available on macOS and Windows.',
    //     );
    //   }
    //   return;
    // }
    if (_recordingController.isRecording) {
      await _recordingController.stopRecording();
      return;
    }
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (_recordingController.recordMicrophone) {
      final hasMic = await _captureService.hasMicrophonePermission();
      if (!hasMic) {
        final granted = await _captureService.requestMicrophonePermission();
        if (!granted && mounted) {
          _recordingController.setRecordMicrophone(false);
        }
      }
    }
    await _captureService.setMainWindowVisible(false);
    // Gene - Nov, 13, 2026: Use minimal 30ms DWM settle on Windows where ShowWindow(SW_HIDE) is synchronous, keeping 120ms on macOS for WindowServer hide animation.
    // await Future<void>.delayed(const Duration(milliseconds: 120));
    await Future<void>.delayed(
      Duration(milliseconds: Platform.isWindows ? 30 : 120),
    );
    final started = await _recordingController.startFullScreenRecording(
      countdownSeconds: 3,
    );
    if (!started) {
      await _captureService.setMainWindowVisible(true);
      if (mounted) {
        _showToast('Could not start full screen recording');
      }
    }
  }

  // Gene - Nov, 13, 2026: Verify recorded MP4 exists and is non-empty before inserting into library history.
  // Old implementation:
  // void _handleRecordingCompleted(ScreenRecordingResult result) {
  //   unawaited(_captureService.setMainWindowVisible(true));
  //   if (!mounted) return;
  //   _syncCurrentCaptureAnnotations();
  // Gene - Nov, 13, 2026: Verify recorded MP4 exists and is non-empty before inserting into library history.
  // Gene - Dec, 26, 2026: generate auto-zoom segments and save Video Studio sidecar before selecting recorded video
  // Old implementation:
  // void _handleRecordingCompleted(ScreenRecordingResult result) {
  //   unawaited(_captureService.setMainWindowVisible(true));
  //   if (!mounted) return;
  //   final videoFile = File(result.filePath);
  //   if (!videoFile.existsSync() || videoFile.lengthSync() == 0) {
  //     _showToast('Could not save screen recording');
  //     return;
  //   }
  //   _syncCurrentCaptureAnnotations();
  //   final now = DateTime.now();
  //   final newItem = result.toCaptureItem(
  //     customTitle:
  //         'Rec ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
  //   );
  //   setState(() {
  //     _resetOcr();
  //     _captures.insert(0, newItem);
  //     // Gene - Nov, 20, 2026: Advance pagination DB offset when inserting a new recording at the top.
  //     _historyDbOffset++;
  //     _activeCapture = newItem;
  //     _annotations = [];
  //     _undoStack.clear();
  //     _redoStack.clear();
  //     _stepCounter = 1;
  //     // Gene - Nov, 20, 2026: Reset zoom bounds when switching to a newly added capture.
  //     _zoomScale = 1.0;
  //     _maxZoomScale = 4.0;
  //   });
  //   // Gene - Nov, 13, 2026: Persist only the newly recorded capture item instead of rewriting the entire _captures library (which caused O(N) SQLite churn and concurrent iteration races).
  //   // unawaited(StorageService.saveHistory(_captures));
  //   _lastPersist = StorageService.saveCaptureItem(newItem);
  //   unawaited(_lastPersist);
  //   unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
  //   final secs = (result.durationMs / 1000).toStringAsFixed(1);
  //   _showToast('Saved screen recording (${secs}s)');
  //   if (_autoCopyAfterCapture) {
  //     unawaited(ClipboardService.copyFileToClipboard(newItem.filePath));
  //   }
  // }
  Future<void> _handleRecordingCompleted(ScreenRecordingResult result) async {
    unawaited(_captureService.setMainWindowVisible(true));
    if (!mounted) return;
    final videoFile = File(result.filePath);
    if (!videoFile.existsSync() || videoFile.lengthSync() == 0) {
      _showToast('Could not save screen recording');
      return;
    }
    _syncCurrentCaptureAnnotations();
    _flushPendingFramingBeforeSwitch();
    await _flushPendingVideoStudioSave();
    if (!mounted) return;

    // Gene - Dec, 26, 2026: preserve webcam PiP defaults on recording stop when a companion cam file is present
    // var initialConfig = VideoStudioConfig.empty;
    // if (result.clickEvents.isNotEmpty || result.keystrokeEvents.isNotEmpty) {
    //   final segments = VideoZoomEngine.generateAutoZoomSegments(
    //     result.clickEvents,
    //     durationMs: result.durationMs,
    //   );
    //   initialConfig = VideoStudioConfig(
    //     autoZoomEnabled: segments.isNotEmpty,
    //     keystrokeHudEnabled: result.keystrokeEvents.isNotEmpty,
    //     clickEvents: result.clickEvents,
    //     keystrokeEvents: result.keystrokeEvents,
    //     zoomSegments: segments,
    //   );
    //   await VideoStudioStorage.save(result.filePath, initialConfig);
    //   if (!mounted) return;
    // }
    final camPath = (result.webcamPath != null && result.webcamPath!.isNotEmpty)
        ? result.webcamPath
        : await VideoStudioStorage.existingWebcamPath(result.filePath);
    if (!mounted) return;

    var initialConfig = VideoStudioConfig.empty;
    if (result.clickEvents.isNotEmpty ||
        result.keystrokeEvents.isNotEmpty ||
        camPath != null) {
      final segments = VideoZoomEngine.generateAutoZoomSegments(
        result.clickEvents,
        durationMs: result.durationMs,
      );
      initialConfig = VideoStudioConfig(
        autoZoomEnabled: segments.isNotEmpty,
        keystrokeHudEnabled: result.keystrokeEvents.isNotEmpty,
        clickEvents: result.clickEvents,
        keystrokeEvents: result.keystrokeEvents,
        zoomSegments: segments,
        webcam: camPath != null
            ? WebcamPipConfig.defaults.copyWith(enabled: true)
            : WebcamPipConfig.defaults,
      );
      await VideoStudioStorage.save(result.filePath, initialConfig);
      if (!mounted) return;
    }

    _cancelActiveVideoExportOnSwitch();
    final now = DateTime.now();
    final newItem = result.toCaptureItem(
      customTitle:
          'Rec ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
    );
    _mutate(() {
      _resetOcr();
      _activeSampledEdgeColor = null;
      _backdropImageMissing = false;
      _selectedAnnotationId = null;
      _selectedAnnotationIds = <String>{};
      _activeVideoStudioConfig = initialConfig;
      _activeVideoWebcamPath = camPath;
      _selectedZoomSegmentId = null;
      _activeVideoPositionMs = 0;
      _captures.insert(0, newItem);
      // Gene - Nov, 20, 2026: Advance pagination DB offset when inserting a new recording at the top.
      _historyDbOffset++;
      _activeCapture = newItem;
      _annotations = [];
      _undoStack.clear();
      _redoStack.clear();
      _stepCounter = 1;
      // Gene - Nov, 20, 2026: Reset zoom bounds when switching to a newly added capture.
      _zoomScale = 1.0;
      _maxZoomScale = 4.0;
    });
    unawaited(_syncVideoBackdropImage(newItem));
    // Gene - Nov, 13, 2026: Persist only the newly recorded capture item instead of rewriting the entire _captures library (which caused O(N) SQLite churn and concurrent iteration races).
    // unawaited(StorageService.saveHistory(_captures));
    _lastPersist = StorageService.saveCaptureItem(newItem);
    unawaited(_lastPersist);
    unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
    final secs = (result.durationMs / 1000).toStringAsFixed(1);
    _showToast('Saved screen recording (${secs}s)');
    if (_autoCopyAfterCapture) {
      unawaited(ClipboardService.copyFileToClipboard(newItem.filePath));
    }
  }

  // Gene - Dec, 26, 2026: load recording prefs and refresh camera devices when webcam PiP is enabled
  Future<void> _initRecordingPreferences() async {
    await _recordingController.loadPreferences();
    if (!mounted) return;
    if (_recordingController.recordWebcam) {
      unawaited(_recordingController.refreshVideoDevices());
    }
  }

  // Gene - Nov, 24, 2026: Guard against overlapping captures and surface main window on Windows after full-screen capture completes.
  // Old implementation:
  // Future<void> _handleFullScreenCapture() async {
  //   if (!await _ensureCapturePermission()) return;
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureFullScreen();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     await _addCaptureFromPath(path);
  //   }
  // }
  // Gene - Dec, 26, 2026: route full-screen and timer captures through still presentation helper
  // Old implementation:
  // Future<void> _handleFullScreenCapture() async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   // Gene - Dec, 01, 2026: Record capture flow breadcrumbs in memory / native ring buffer.
  //   CrashLogService.recordBreadcrumb('fullScreenCapture:start');
  //   setState(() => _isCapturing = true);
  //   final path = await _captureService.captureFullScreen();
  //   setState(() => _isCapturing = false);
  //   if (path != null) {
  //     CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture');
  //     await _addCaptureFromPath(path);
  //     CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture_done');
  //     if (Platform.isWindows) {
  //       CrashLogService.recordBreadcrumb('fullScreenCapture:showWindow');
  //       unawaited(_captureService.setMainWindowVisible(true));
  //     }
  //   } else {
  //     CrashLogService.recordBreadcrumb('fullScreenCapture:failed');
  //   }
  // }
  //
  // Future<void> _handleTimerCapture() async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //   setState(() => _isCapturing = true);
  //   final t = _theme;
  //   _scaffoldMessengerKey.currentState?.showSnackBar(
  //     SnackBar(
  //       content: Text(
  //         'Capturing in 3 seconds... Prepare your screen!',
  //         style: TextStyle(color: t.onActive, fontWeight: FontWeight.bold),
  //       ),
  //       duration: const Duration(seconds: 3),
  //       backgroundColor: t.activeFill,
  //     ),
  //   );
  //   final path = await _captureService.captureTimer(3);
  //   if (mounted) setState(() => _isCapturing = false);
  //   if (path != null) {
  //     await _addCaptureFromPath(path);
  //     if (Platform.isWindows) {
  //       unawaited(_captureService.setMainWindowVisible(true));
  //     }
  //   }
  // }
  Future<void> _handleFullScreenCapture() async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    final wasFrontmost = await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    CrashLogService.recordBreadcrumb('fullScreenCapture:start');
    _mutate(() => _isCapturing = true);
    final path = await _captureService.captureFullScreen();
    if (mounted) _mutate(() => _isCapturing = false);
    if (!mounted) return;
    if (path != null) {
      CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture');
      final created = await _addCaptureFromPath(
        path,
        selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
      );
      CrashLogService.recordBreadcrumb('fullScreenCapture:addCapture_done');
      await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
    } else {
      CrashLogService.recordBreadcrumb('fullScreenCapture:failed');
    }
  }

  Future<void> _handleTimerCapture() async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;
    final wasFrontmost = await _captureService.isMainWindowFrontmost();
    if (!mounted) return;
    _mutate(() => _isCapturing = true);
    final t = _theme;
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          'Capturing in 3 seconds... Prepare your screen!',
          style: TextStyle(color: t.onActive, fontWeight: FontWeight.bold),
        ),
        duration: const Duration(seconds: 3),
        backgroundColor: t.activeFill,
      ),
    );
    final path = await _captureService.captureTimer(3);
    if (mounted) _mutate(() => _isCapturing = false);
    if (!mounted) return;
    if (path != null) {
      final created = await _addCaptureFromPath(
        path,
        selectInEditor: wasFrontmost || !_quickAccessOverlayService.enabled,
      );
      await _routeStillCapturePresentation(created, wasFrontmost: wasFrontmost);
    }
  }

  // Gene - Oct, 27, 2026: Added panoramic scrolling capture handler with native HUD integration.
  // Old implementation:
  // Future<void> _handleScrollingCapture([
  //   Rect? initialRect,
  //   ScrollingCaptureController? customController,
  // ]) async {
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //   setState(() => _isCapturing = true);
  //
  //   final rect =
  //       initialRect ??
  //       (_canvasSize.isEmpty
  //           ? const Rect.fromLTWH(0, 0, 800, 600)
  //           : Offset.zero & _canvasSize);
  //
  //   final controller =
  //       customController ??
  //       ScrollingCaptureController(captureService: _captureService);
  //   _scrollingController = controller;
  //
  //   try {
  //     final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  //     await controller.startCapture(viewportRect: rect, devicePixelRatio: dpr);
  //
  //     if (controller.status == ScrollingCaptureStatus.cancelled) {
  //       return;
  //     }
  //
  //     final completer = Completer<String?>();
  //     _scrollingCompleter = completer;
  //
  //     final path = await completer.future;
  //     if (path != null) {
  //       await _addCaptureFromPath(path);
  //     }
  //   } catch (e) {
  //     debugPrint('SnipSnap scrolling capture error: $e');
  //   } finally {
  //     controller.dispose();
  //     if (mounted) {
  //       setState(() {
  //         _scrollingController = null;
  //         _scrollingCompleter = null;
  //         _isCapturing = false;
  //       });
  //     }
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off panoramic scrolling capture methods for beta testing.
  // Old implementation:
  // Future<void> _handleScrollingCapture([
  //   Rect? initialRect,
  //   ScrollingCaptureController? customController,
  // ]) async {
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //   setState(() => _isCapturing = true);
  //
  //   final rect =
  //       initialRect ??
  //       (_canvasSize.isEmpty
  //           ? const Rect.fromLTWH(0, 0, 800, 600)
  //           : Offset.zero & _canvasSize);
  //
  //   final controller =
  //       customController ??
  //       ScrollingCaptureController(captureService: _captureService);
  //   _scrollingController = controller;
  //
  //   final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  //
  //   await _captureService.showScrollingHud(rect);
  //
  //   void onControllerUpdate() {
  //     _captureService.updateScrollingHud(
  //       controller.cumulativeHeight,
  //       controller.frameCount,
  //     );
  //   }
  //   controller.addListener(onControllerUpdate);
  //
  //   try {
  //     await controller.startCapture(viewportRect: rect, devicePixelRatio: dpr);
  //
  //     if (controller.status == ScrollingCaptureStatus.cancelled) {
  //       return;
  //     }
  //
  //     final completer = Completer<String?>();
  //     _scrollingCompleter = completer;
  //
  //     final path = await completer.future;
  //     if (path != null) {
  //       await _addCaptureFromPath(path);
  //     }
  //   } catch (e) {
  //     debugPrint('SnipSnap scrolling capture error: $e');
  //   } finally {
  //     controller.removeListener(onControllerUpdate);
  //     controller.dispose();
  //     await _captureService.closeScrollingHud();
  //     if (mounted) {
  //       setState(() {
  //         _scrollingController = null;
  //         _scrollingCompleter = null;
  //         _isCapturing = false;
  //       });
  //     }
  //   }
  // }
  //
  // Future<void> _finishScrollingCapture() async {
  //   final controller = _scrollingController;
  //   if (controller != null) {
  //     final path = await controller.finishCapture();
  //     if (!(_scrollingCompleter?.isCompleted ?? true)) {
  //       _scrollingCompleter?.complete(path);
  //     }
  //   }
  // }
  //
  // void _cancelScrollingCapture() {
  //   _scrollingController?.cancelCapture();
  //   if (!(_scrollingCompleter?.isCompleted ?? true)) {
  //     _scrollingCompleter?.complete(null);
  //   }
  // }

  // Gene - Nov, 20, 2026: Production scrolling capture orchestration (native Rust engine on macOS/Windows, O(N) strip session on Linux/fallback).
  // Gene - Dec, 26, 2026: accept and route wasFrontmost into still capture presentation on scrolling completion
  // Old implementation:
  // Future<void> _handleScrollingCapture([
  //   Rect? initialRect,
  //   ScrollingCaptureController? customController,
  // ]) async {
  //   if (_isCapturing) return;
  //   if (!await _ensureCapturePermission()) return;
  //   if (!mounted) return;
  //
  //   Rect? region = initialRect;
  //   if (region == null) {
  //     setState(() => _isCapturing = true);
  //     final overlayResult = await _captureService.captureInteractive(
  //       initialMode: 'scrolling',
  //       initialFps: _recordingController.fps,
  //       initialRecordMic: _recordingController.recordMicrophone,
  //       initialMicDeviceId: _recordingController.selectedMicrophoneId,
  //       initialRecordSystemAudio: _recordingController.recordSystemAudio,
  //       initialRecordCursor: _recordingController.recordCursor,
  //       initialHighlightClicks: _recordingController.highlightClicks,
  //     );
  //     if (mounted) setState(() => _isCapturing = false);
  //     if (overlayResult == null) return;
  //
  //     if (overlayResult.startsWith('scrolling:')) {
  //       final parts = overlayResult.substring('scrolling:'.length).split(':');
  //       if (parts.length == 4) {
  //         final x = double.tryParse(parts[0]) ?? 0.0;
  //         final y = double.tryParse(parts[1]) ?? 0.0;
  //         final w = double.tryParse(parts[2]) ?? 800.0;
  //         final h = double.tryParse(parts[3]) ?? 600.0;
  //         region = Rect.fromLTWH(x, y, w, h);
  //         await _captureService.setMainWindowVisible(false);
  //         await Future<void>.delayed(
  //           Duration(milliseconds: Platform.isWindows ? 30 : 80),
  //         );
  //       }
  //     } else if (overlayResult.startsWith('record:')) {
  //       await _captureService.setMainWindowVisible(false);
  //       await Future<void>.delayed(
  //         Duration(milliseconds: Platform.isWindows ? 30 : 120),
  //       );
  //       await _startRecordingFromOverlayString(overlayResult);
  //       return;
  //     } else {
  //       await _addCaptureFromPath(overlayResult);
  //       if (Platform.isWindows) {
  //         unawaited(_captureService.setMainWindowVisible(true));
  //       }
  //       return;
  //     }
  //   }
  //
  //   if (region == null || !mounted) return;
  //
  //   final useNative =
  //       customController == null &&
  //       ScrollingCaptureController.supportsNativeRustEngine;
  //   final controller =
  //       customController ??
  //       ScrollingCaptureController(
  //         captureService: _captureService,
  //         useNativeEngine: useNative,
  //       );
  //   setState(() {
  //     _scrollingController = controller;
  //     _isCapturing = true;
  //   });
  //
  //   try {
  //     final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
  //     await controller.startCapture(
  //       viewportRect: region,
  //       devicePixelRatio: dpr,
  //       maxDimension: 16000,
  //       axisMode: 0,
  //     );
  //
  //     if (controller.status == ScrollingCaptureStatus.cancelled) {
  //       if (useNative) {
  //         await _captureService.setMainWindowVisible(true);
  //       }
  //       if (mounted && controller.warningMessage != null) {
  //         _showToast(controller.warningMessage!);
  //       }
  //       return;
  //     }
  //
  //     String? resultPath;
  //     if (useNative) {
  //       resultPath = await controller.waitForNativeCompletion();
  //       await _captureService.setMainWindowVisible(true);
  //     } else {
  //       final completer = Completer<String?>();
  //       _scrollingCompleter = completer;
  //       resultPath = await completer.future;
  //     }
  //
  //     if (resultPath != null && mounted) {
  //       if (controller.warningMessage != null) {
  //         _showToast(controller.warningMessage!);
  //       }
  //       await _addCaptureFromPath(resultPath);
  //     } else if (mounted && controller.warningMessage != null) {
  //       _showToast(controller.warningMessage!);
  //     }
  //   } catch (e) {
  //     debugPrint('SnipSnap scrolling capture error: $e');
  //     if (useNative) {
  //       await _captureService.setMainWindowVisible(true);
  //     }
  //   } finally {
  //     controller.dispose();
  //     if (mounted) {
  //       setState(() {
  //         if (identical(_scrollingController, controller)) {
  //           _scrollingController = null;
  //         }
  //         _scrollingCompleter = null;
  //         _isCapturing = false;
  //       });
  //     }
  //   }
  // }
  Future<void> _handleScrollingCapture([
    Rect? initialRect,
    ScrollingCaptureController? customController,
    bool? wasFrontmost,
  ]) async {
    if (_isCapturing) return;
    if (!await _ensureCapturePermission()) return;
    if (!mounted) return;

    final effectiveWasFrontmost =
        wasFrontmost ?? await _captureService.isMainWindowFrontmost();
    if (!mounted) return;

    Rect? region = initialRect;
    if (region == null) {
      _mutate(() => _isCapturing = true);
      final overlayResult = await _captureService.captureInteractive(
        initialMode: 'scrolling',
        initialFps: _recordingController.fps,
        initialRecordMic: _recordingController.recordMicrophone,
        initialMicDeviceId: _recordingController.selectedMicrophoneId,
        initialRecordSystemAudio: _recordingController.recordSystemAudio,
        initialRecordCursor: _recordingController.recordCursor,
        initialHighlightClicks: _recordingController.highlightClicks,
        keepMainWindowHidden:
            !effectiveWasFrontmost && _quickAccessOverlayService.enabled,
      );
      if (mounted) _mutate(() => _isCapturing = false);
      if (!mounted || overlayResult == null) return;

      if (overlayResult.startsWith('scrolling:')) {
        final parts = overlayResult.substring('scrolling:'.length).split(':');
        if (parts.length == 4) {
          final x = double.tryParse(parts[0]) ?? 0.0;
          final y = double.tryParse(parts[1]) ?? 0.0;
          final w = double.tryParse(parts[2]) ?? 800.0;
          final h = double.tryParse(parts[3]) ?? 600.0;
          region = Rect.fromLTWH(x, y, w, h);
          await _captureService.setMainWindowVisible(false);
          await Future<void>.delayed(
            Duration(milliseconds: Platform.isWindows ? 30 : 80),
          );
        }
      } else if (overlayResult.startsWith('record:')) {
        await _captureService.setMainWindowVisible(false);
        await Future<void>.delayed(
          Duration(milliseconds: Platform.isWindows ? 30 : 120),
        );
        await _startRecordingFromOverlayString(overlayResult);
        return;
      } else {
        final created = await _addCaptureFromPath(
          overlayResult,
          selectInEditor:
              effectiveWasFrontmost || !_quickAccessOverlayService.enabled,
        );
        await _routeStillCapturePresentation(
          created,
          wasFrontmost: effectiveWasFrontmost,
        );
        return;
      }
    }

    if (region == null || !mounted) return;

    final useNative =
        customController == null &&
        ScrollingCaptureController.supportsNativeRustEngine;
    final controller =
        customController ??
        ScrollingCaptureController(
          captureService: _captureService,
          useNativeEngine: useNative,
        );
    _mutate(() {
      _scrollingController = controller;
      _isCapturing = true;
    });

    try {
      final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
      await controller.startCapture(
        viewportRect: region,
        devicePixelRatio: dpr,
        maxDimension: 16000,
        axisMode: 0,
      );

      if (controller.status == ScrollingCaptureStatus.cancelled) {
        if (useNative && effectiveWasFrontmost) {
          await _captureService.setMainWindowVisible(true);
        }
        if (mounted && controller.warningMessage != null) {
          _showToast(controller.warningMessage!);
        }
        return;
      }

      String? resultPath;
      if (useNative) {
        resultPath = await controller.waitForNativeCompletion();
      } else {
        final completer = Completer<String?>();
        _scrollingCompleter = completer;
        resultPath = await completer.future;
      }

      if (resultPath != null && mounted) {
        if (controller.warningMessage != null) {
          _showToast(controller.warningMessage!);
        }
        final created = await _addCaptureFromPath(
          resultPath,
          selectInEditor:
              effectiveWasFrontmost || !_quickAccessOverlayService.enabled,
        );
        await _routeStillCapturePresentation(
          created,
          wasFrontmost: effectiveWasFrontmost,
        );
      } else {
        if (useNative && effectiveWasFrontmost) {
          await _captureService.setMainWindowVisible(true);
        }
        if (mounted && controller.warningMessage != null) {
          _showToast(controller.warningMessage!);
        }
      }
    } catch (e) {
      debugPrint('SnipSnap scrolling capture error: $e');
      if (useNative && effectiveWasFrontmost) {
        await _captureService.setMainWindowVisible(true);
      }
    } finally {
      controller.dispose();
      if (mounted) {
        _mutate(() {
          if (identical(_scrollingController, controller)) {
            _scrollingController = null;
          }
          _scrollingCompleter = null;
          _isCapturing = false;
        });
      }
    }
  }

  Future<void> _finishScrollingCapture() async {
    final controller = _scrollingController;
    if (controller != null) {
      final path = await controller.finishCapture();
      if (!(_scrollingCompleter?.isCompleted ?? true)) {
        _scrollingCompleter?.complete(path);
      }
    }
  }

  void _cancelScrollingCapture() {
    _scrollingController?.cancelCapture();
    if (!(_scrollingCompleter?.isCompleted ?? true)) {
      _scrollingCompleter?.complete(null);
    }
  }

  // Gene - Dec, 26, 2026: return created CaptureItem and allow adding background captures without replacing active editor state
  // Old implementation:
  // Future<void> _addCaptureFromPath(String path) async {
  //   CrashLogService.recordBreadcrumb('addCapture:enter');
  //   _syncCurrentCaptureAnnotations();
  //   _flushPendingFramingBeforeSwitch();
  //   int width = 0;
  //   int height = 0;
  //   try {
  //     final dims = await ImageHeaderParser.readDimensions(path);
  //     if (dims != null) {
  //       width = dims.width;
  //       height = dims.height;
  //     }
  //     CrashLogService.recordBreadcrumb('addCapture:dims_${width}x$height');
  //   } catch (e) {
  //     debugPrint('SnipSnap dimension read error: $e');
  //   }
  //   final now = DateTime.now();
  //   final newItem = CaptureItem(
  //     id: '${now.millisecondsSinceEpoch}_${_captures.length}',
  //     filePath: path,
  //     title:
  //         'Snap ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
  //     createdAt: now,
  //     width: width,
  //     height: height,
  //     framing: _applyDefaultFramingToNewCaptures
  //         ? _defaultCaptureFraming
  //         : null,
  //   );
  //   CrashLogService.recordBreadcrumb('addCapture:setState');
  //   setState(() {
  //     _resetOcr();
  //     _activeSampledEdgeColor = null;
  //     _backdropImageMissing = false;
  //     _captures.insert(0, newItem);
  //     _historyDbOffset++;
  //     _activeCapture = newItem;
  //     _annotations = [];
  //     _undoStack.clear();
  //     _redoStack.clear();
  //     _stepCounter = 1;
  //     _zoomScale = 1.0;
  //     _maxZoomScale = 4.0;
  //   });
  //   CrashLogService.recordBreadcrumb('addCapture:saveDb');
  //   _lastPersist = StorageService.saveCaptureItem(newItem);
  //   unawaited(_lastPersist);
  //   unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
  //   _ocrIndexer.enqueueCapture(newItem, onIndexed: _handleCaptureOcrIndexed);
  Future<CaptureItem?> _addCaptureFromPath(
    String path, {
    bool selectInEditor = true,
  }) async {
    // Gene - Dec, 01, 2026: Record lightweight post-capture milestones for crash diagnostics.
    CrashLogService.recordBreadcrumb('addCapture:enter');
    // Gene - Dec, 26, 2026: flush pending framing/annotation saves, attach default framing, and reset backdrop transient state
    // Old implementation:
    // _syncCurrentCaptureAnnotations();
    _syncCurrentCaptureAnnotations();
    _flushPendingFramingBeforeSwitch();

    int width = 0;
    int height = 0;
    try {
      final dims = await ImageHeaderParser.readDimensions(path);
      if (dims != null) {
        width = dims.width;
        height = dims.height;
      }
      CrashLogService.recordBreadcrumb('addCapture:dims_${width}x$height');
    } catch (e) {
      debugPrint('SnipSnap dimension read error: $e');
    }

    if (!mounted) return null;
    final now = DateTime.now();
    final newItem = CaptureItem(
      id: '${now.millisecondsSinceEpoch}_${_captures.length}',
      filePath: path,
      title:
          'Snap ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}',
      createdAt: now,
      width: width,
      height: height,
      framing: _applyDefaultFramingToNewCaptures
          ? _defaultCaptureFraming
          : null,
    );

    CrashLogService.recordBreadcrumb('addCapture:setState');
    // Gene - Dec, 26, 2026: clear video studio state when switching editor to a newly captured image
    if (selectInEditor) {
      unawaited(_flushPendingVideoStudioSave());
      _cancelActiveVideoExportOnSwitch();
    }
    _mutate(() {
      _captures.insert(0, newItem);
      // Gene - Nov, 20, 2026: Advance pagination DB offset when inserting a new capture at the top.
      _historyDbOffset++;
      if (selectInEditor) {
        _resetOcr();
        _activeSampledEdgeColor = null;
        _backdropImageMissing = false;
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeVideoStudioConfig = VideoStudioConfig.empty;
        // Gene - Dec, 26, 2026: clear companion webcam path when opening a new image capture
        _activeVideoWebcamPath = null;
        _selectedZoomSegmentId = null;
        _activeVideoPositionMs = 0;
        _activeCapture = newItem;
        _annotations = [];
        _undoStack.clear();
        _redoStack.clear();
        _stepCounter = 1;
        // Gene - Nov, 20, 2026: Reset zoom bounds when switching to a newly added capture.
        _zoomScale = 1.0;
        _maxZoomScale = 4.0;
      }
    });
    if (selectInEditor) {
      unawaited(_syncVideoBackdropImage(null));
    }
    // Persisted in the background: the capture is already on screen and usable,
    // and blocking on SQLite here would stall the frame that shows it.
    CrashLogService.recordBreadcrumb('addCapture:saveDb');
    _lastPersist = StorageService.saveCaptureItem(newItem);
    unawaited(_lastPersist);
    if (selectInEditor) {
      unawaited(DatabaseService.setSetting('active_capture_id', newItem.id));
    }
    // Gene - Dec, 26, 2026: queue newly added image captures for background OCR indexing
    _ocrIndexer.enqueueCapture(newItem, onIndexed: _handleCaptureOcrIndexed);
    // if (_autoCopyAfterCapture) {
    //   CrashLogService.recordBreadcrumb('addCapture:autoCopy');
    //   unawaited(ClipboardService.copyImageToClipboard(path));
    // }
    if (_autoCopyAfterCapture) {
      CrashLogService.recordBreadcrumb('addCapture:autoCopy');
      if (newItem.framing?.enabled == true) {
        unawaited(() async {
          Uint8List? framedBytes;
          // Gene - Dec, 26, 2026: sample edge color before framed auto-copy when inset > 0
          // try {
          //   framedBytes = await RenderService.renderFlattenedPng(
          //     imagePath: path,
          //     annotations: const [],
          //     canvasSize: _canvasSize,
          //     framing: newItem.framing,
          //   );
          // } catch (e) {
          try {
            Color? edgeColor;
            if (newItem.framing!.inset > 0) {
              final decoded = await RenderService.decodeImageFile(path);
              if (decoded != null) {
                try {
                  edgeColor = await FramingEdgeSampler.sampleFromUiImage(
                    decoded,
                  );
                } finally {
                  decoded.dispose();
                }
              }
            }
            framedBytes = await RenderService.renderFlattenedPng(
              imagePath: path,
              annotations: const [],
              canvasSize: _canvasSize,
              framing: newItem.framing,
              autoEdgeColor: edgeColor,
            );
          } catch (e) {
            debugPrint('SnipSnap framed auto-copy error: $e');
          }
          if (framedBytes != null) {
            await ClipboardService.copyImageBytesToClipboard(framedBytes);
          } else {
            await ClipboardService.copyImageToClipboard(path);
          }
        }());
      } else {
        unawaited(ClipboardService.copyImageToClipboard(path));
      }
    }
    return newItem;
  }
}
