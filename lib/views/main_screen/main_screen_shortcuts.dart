part of '../main_screen.dart';

// Gene - Dec, 26, 2026: shortcuts and app dialogs extracted from main_screen.dart
extension _MainScreenShortcuts on _MainScreenState {
  void _toggleAutoCopyAfterCapture() {
    _mutate(() {
      _autoCopyAfterCapture = !_autoCopyAfterCapture;
    });
    DatabaseService.setSetting(
      'auto_copy_after_capture',
      _autoCopyAfterCapture ? 'true' : 'false',
    );
    _showToast(
      _autoCopyAfterCapture
          ? 'Auto-copy after capture enabled'
          : 'Auto-copy after capture disabled',
    );
  }

  void _toggleThemeMode() {
    _mutate(() {
      _darkMode = !_darkMode;
    });
    DatabaseService.setSetting('theme_mode', _darkMode ? 'dark' : 'light');
    // Gene - Nov, 24, 2026: Sync Windows DWM titlebar when in-app dark/light theme toggles.
    unawaited(_captureService.setWindowTheme(darkMode: _darkMode));
  }

  void _openAboutDialog() {
    showDialog<void>(
      context: _dialogContext!,
      builder: (ctx) => const AboutSnipSnapDialog(),
    );
  }

  void _openUserManualDialog([String? initialTopic]) {
    final topic =
        initialTopic ??
        switch (_activeTool) {
          CanvasTool.ocr => 'ocr_text',
          CanvasTool.arrow ||
          CanvasTool.shape ||
          CanvasTool.line ||
          CanvasTool.pen ||
          CanvasTool.highlight ||
          CanvasTool.text ||
          CanvasTool.stepMarker ||
          CanvasTool.blur ||
          CanvasTool.spotlight ||
          CanvasTool.magnifier ||
          CanvasTool.ruler ||
          CanvasTool.fill ||
          CanvasTool.colorPicker => 'annotation_tools',
          _ => 'getting_started',
        };

    UserManualDialog.show(
      _dialogContext!,
      initialTopicId: topic,
      onOpenShortcuts: _openShortcutSettingsDialog,
    );
  }

  // Gene - Nov, 03, 2026: Preflight macOS Accessibility permissions when registering global hotkeys so users are alerted if macOS revoked permissions on update.
  // Old implementation:
  // Future<void> _registerGlobalHotKeys() async {
  //   final failed = await ShortcutService.registerGlobalHotKeys(
  //     shortcuts: _shortcuts,
  //     onHotKeyTriggered: (action) {
  //       final handler = _getHandlerForAction(action);
  //       if (handler != null) {
  //         handler();
  //       }
  //     },
  //   );
  //   // A hotkey the OS refuses is indistinguishable from a broken app: the user
  //   // presses it and nothing happens, forever. Say so once, when it is set.
  //   if (!mounted || failed.isEmpty) return;
  //   final names = failed.map((a) => a.displayName).join(', ');
  //   _showToast(
  //     'The system already owns the shortcut for $names. '
  //     'Pick another in Keyboard Shortcuts.',
  //   );
  // }
  Future<void> _registerGlobalHotKeys() async {
    // Gene - Nov, 13, 2026: Removed false-positive startup Accessibility check and "Open Settings" toast. Carbon RegisterEventHotKey (hotkey_manager_macos) works without macOS Accessibility permission, and ad-hoc build cdhash changes caused AXIsProcessTrusted() to return false on launch even when Accessibility was toggled on in System Settings.
    // if (Platform.isMacOS) {
    //   final isTrusted = await _captureService.hasAccessibilityPermission();
    //   if (!isTrusted && mounted) {
    //     _showToast(
    //       'SnipSnap needs Accessibility access for global capture shortcuts. '
    //       'If you just updated, remove SnipSnap with [-] in System Settings > Accessibility and re-add it.',
    //       duration: const Duration(seconds: 10),
    //       action: SnackBarAction(
    //         label: 'Open Settings',
    //         textColor: _theme.emphasis,
    //         onPressed: () =>
    //             unawaited(_captureService.openAccessibilitySettings()),
    //       ),
    //     );
    //   }
    // }

    final failed = await ShortcutService.registerGlobalHotKeys(
      shortcuts: _shortcuts,
      onHotKeyTriggered: (action) {
        final handler = _getHandlerForAction(action);
        if (handler != null) {
          handler();
        }
      },
    );
    // A hotkey the OS refuses is indistinguishable from a broken app: the user
    // presses it and nothing happens, forever. Say so once, when it is set.
    if (!mounted || failed.isEmpty) return;
    final names = failed.map((a) => a.displayName).join(', ');
    _showToast(
      'The system already owns the shortcut for $names. '
      'Pick another in Keyboard Shortcuts.',
    );
  }

  Future<void> _openShortcutSettingsDialog() async {
    // The OS-wide hotkeys come down for as long as this dialog is open.
    //
    // They are registered at system level, so they fire *before* Flutter sees
    // the key: recording a chord that matched a live capture shortcut took a
    // screenshot instead of being written into the field, and there was no way
    // to type over an existing binding. Held down for the whole dialog rather
    // than just while a row is being recorded, so the chord cannot fire on the
    // way in or out of edit mode either.
    await ShortcutService.unregisterGlobalHotKeys();
    var saved = false;
    try {
      await showDialog<void>(
        context: _dialogContext!,
        builder: (ctx) => ShortcutSettingsDialog(
          initialShortcuts: _shortcuts,
          onShortcutsSaved: (updatedShortcuts) {
            saved = true;
            _mutate(() {
              _shortcuts = updatedShortcuts;
            });
          },
        ),
      );
    } finally {
      // Whatever happened — saved, cancelled, or an error on the way — the
      // hotkeys have to come back, or capture stays dead until a restart.
      if (mounted) {
        await _registerGlobalHotKeys();
        if (saved) _showToast('Keyboard shortcuts updated');
      }
    }
  }

  // Gene - Oct, 27, 2026: Added handling for AppShortcutAction.scrollingSnip.
  // Old implementation:
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off AppShortcutAction.scrollingSnip handler for beta testing.
  // Old implementation:
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.scrollingSnip:
  //       return _handleScrollingCapture;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //   }
  // }
  // Gene - Nov, 08, 2026: Added handlers for recordArea, recordFullScreen, and pasteImage shortcuts.
  // Old implementation:
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.scrollingSnip:
  //       // Panoramic capture switched off for beta testing.
  //       return null;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //   }
  // }
  // Gene - Dec, 26, 2026: add repeatLastRegion placeholder until Task 6 wires the handler
  // VoidCallback? _getHandlerForAction(AppShortcutAction action) {
  //   switch (action) {
  //     case AppShortcutAction.interactiveSnip:
  //       return _handleInteractiveCapture;
  //     case AppShortcutAction.scrollingSnip:
  //       return _handleScrollingCapture;
  //     case AppShortcutAction.fullScreenSnip:
  //       return _handleFullScreenCapture;
  //     case AppShortcutAction.timerSnip:
  //       return _handleTimerCapture;
  //     case AppShortcutAction.recordArea:
  //       return _handleRecordArea;
  //     case AppShortcutAction.recordFullScreen:
  //       return _handleRecordFullScreen;
  //     case AppShortcutAction.openImage:
  //       return _handleImportImage;
  //     case AppShortcutAction.pasteImage:
  //       return _handlePasteFromClipboard;
  //     case AppShortcutAction.copyToClipboard:
  //       return _handleCopyToClipboard;
  //     case AppShortcutAction.saveAs:
  //       return _handleSaveAs;
  //     case AppShortcutAction.undo:
  //       return _undoStack.isNotEmpty ? _undo : null;
  //     case AppShortcutAction.redo:
  //       return _redoStack.isNotEmpty ? _redo : null;
  //     case AppShortcutAction.clearAnnotations:
  //       return _annotations.isNotEmpty ? _clearAnnotations : null;
  //     case AppShortcutAction.toggleHistory:
  //       return () => setState(() => _isSidebarOpen = !_isSidebarOpen);
  //     case AppShortcutAction.flattenCanvas:
  //       return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
  //     case AppShortcutAction.pinToScreen:
  //       return _handlePinToScreen;
  //   }
  // }
  VoidCallback? _getHandlerForAction(AppShortcutAction action) {
    switch (action) {
      case AppShortcutAction.interactiveSnip:
        return _handleInteractiveCapture;
      // Gene - Dec, 26, 2026: wire repeatLastRegion shortcut action
      // case AppShortcutAction.repeatLastRegion:
      //   return null;
      case AppShortcutAction.repeatLastRegion:
        return _handleRepeatLastRegion;
      // Gene - Nov, 20, 2026: Re-enabled AppShortcutAction.scrollingSnip global hotkey dispatch.
      // Old implementation:
      // case AppShortcutAction.scrollingSnip:
      //   // Panoramic capture switched off for beta testing.
      //   return null;
      case AppShortcutAction.scrollingSnip:
        return _handleScrollingCapture;
      case AppShortcutAction.fullScreenSnip:
        return _handleFullScreenCapture;
      case AppShortcutAction.timerSnip:
        return _handleTimerCapture;
      case AppShortcutAction.recordArea:
        return _handleRecordArea;
      case AppShortcutAction.recordFullScreen:
        return _handleRecordFullScreen;
      case AppShortcutAction.openImage:
        return _handleImportImage;
      case AppShortcutAction.pasteImage:
        return _handlePasteFromClipboard;
      case AppShortcutAction.copyToClipboard:
        return _handleCopyToClipboard;
      case AppShortcutAction.saveAs:
        return _handleSaveAs;
      case AppShortcutAction.undo:
        return _undoStack.isNotEmpty ? _undo : null;
      case AppShortcutAction.redo:
        return _redoStack.isNotEmpty ? _redo : null;
      case AppShortcutAction.clearAnnotations:
        return _annotations.isNotEmpty ? _clearAnnotations : null;
      case AppShortcutAction.toggleHistory:
        return () => _mutate(() => _isSidebarOpen = !_isSidebarOpen);
      case AppShortcutAction.flattenCanvas:
        return _annotations.isNotEmpty ? _handleFlattenCanvas : null;
      // Gene - Dec, 20, 2026: wire Pin to Screen shortcut to floating pin window handler
      case AppShortcutAction.pinToScreen:
        return _handlePinToScreen;
    }
  }

  /// True when a text field currently owns the keyboard.
  ///
  /// App-level chords are registered on a [CallbackShortcuts] *inside* the
  /// MaterialApp, which puts them below `DefaultTextEditingShortcuts` in the
  /// tree — and a key event travels up from the focused node, so an unguarded
  /// binding wins before the focused field can act on it. Cmd+C while typing
  /// an on-canvas text annotation copied the whole screenshot instead of the
  /// selected characters; Cmd+Z undid the last annotation instead of the last
  /// keystroke. Editing intent beats app intent whenever a field is focused.
  ///
  /// Dialog fields (Save As, the colour picker's hex input, shortcut settings)
  /// were never affected — they live on a separate route, outside this
  /// subtree — but this covers them harmlessly too.
  bool get _isTextFieldFocused {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  Map<ShortcutActivator, VoidCallback> _buildShortcutBindings() {
    // Which actions resolve to a handler depends on these four, and nothing
    // else — see `_getHandlerForAction`.
    final key = Object.hash(
      _shortcuts,
      _undoStack.isEmpty,
      _redoStack.isEmpty,
      _annotations.isEmpty,
    );
    final cached = _shortcutBindingsCache;
    if (cached != null && _shortcutBindingsKey == key) return cached;

    final bindings = <ShortcutActivator, VoidCallback>{};
    for (final entry in _shortcuts.entries) {
      final handler = _getHandlerForAction(entry.key);
      if (handler != null) {
        bindings[entry.value.toSingleActivator()] = () {
          // Checked at invoke time rather than at registration: focus moves
          // without rebuilding this map.
          if (_isTextFieldFocused) return;
          handler();
        };
      }
    }

    // Help & Manual shortcuts (F1, Cmd+?, Ctrl+?)
    bindings[const SingleActivator(LogicalKeyboardKey.f1)] = () {
      if (_isTextFieldFocused) return;
      _openUserManualDialog();
    };
    bindings[const SingleActivator(
      LogicalKeyboardKey.slash,
      meta: true,
      shift: true,
    )] = () {
      if (_isTextFieldFocused) return;
      _openUserManualDialog();
    };
    bindings[const SingleActivator(
      LogicalKeyboardKey.slash,
      control: true,
      shift: true,
    )] = () {
      if (_isTextFieldFocused) return;
      _openUserManualDialog();
    };

    _shortcutBindingsCache = bindings;
    _shortcutBindingsKey = key;
    return bindings;
  }
}
