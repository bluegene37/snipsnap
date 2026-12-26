part of '../main_screen.dart';

// Gene - Dec, 26, 2026: annotation, undo/redo, OCR, and bitmap edit handlers extracted from main_screen.dart
extension _MainScreenAnnotations on _MainScreenState {
  void _setActiveTool(CanvasTool tool) {
    if (tool == CanvasTool.colorPicker) {
      if (_activeTool != CanvasTool.colorPicker &&
          _activeTool != CanvasTool.select) {
        _previousToolBeforeEyedropper = _activeTool;
      }
    }
    // Gene - Dec, 26, 2026: use _mutate helper so it is referenced before part split
    // setState(() => _activeTool = tool);
    _mutate(() => _activeTool = tool);
  }

  // Gene - Dec, 26, 2026: extend _updateActiveToolProperty for spotlight/magnifier and multi-select batch edits
  void _updateActiveToolProperty({
    Color? activeColor,
    double? strokeWidth,
    double? opacity,
    double? fontSize,
    bool? isFilled,
    Object? textBackgroundColor = _unsetProperty,
    Object? fillColor = _unsetProperty,
    double? borderRadius,
    ShapeKind? shapeKind,
    LineStyle? lineStyle,
    BlurType? blurType,
    double? blurStrength,
    bool? hasShadow,
    bool? isDoubleArrow,
    double? fillTolerance,
    bool? isGlobalFill,
    double? magnification,
    double? dimOpacity,
    bool syncOnly = false,
  }) {
    final selectedAnn = _selectedAnnotation;
    final targetTool = selectedAnn?.tool ?? _activeTool;
    final effectiveIds = _effectiveSelectedIds;
    final isMultiSelect = effectiveIds.length >= 2;

    if (!syncOnly) {
      if (isMultiSelect) {
        final hasUnlocked = _annotations.any(
          (a) => effectiveIds.contains(a.id) && !a.isLocked,
        );
        // Gene - Dec, 26, 2026: skip undo snapshot on multi-select edits that don't change any annotation
        final editsMultiProp =
            activeColor != null ||
            opacity != null ||
            strokeWidth != null ||
            hasShadow != null;
        // Old: if (hasUnlocked) {
        if (editsMultiProp && hasUnlocked) {
          final sorted = effectiveIds.toList()..sort();
          _pushPropertyUndoState(sorted.join(','));
        }
      } else if (selectedAnn != null && !selectedAnn.isLocked) {
        _pushPropertyUndoState(selectedAnn.id);
      }
    }

    var changed = false;
    _mutate(() {
      final t = _theme;
      final currentProps =
          _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);

      _toolPropertiesMap[targetTool] = currentProps.copyWith(
        activeColor: activeColor,
        strokeWidth: strokeWidth,
        opacity: opacity,
        fontSize: fontSize,
        isFilled: isFilled,
        textBackgroundColor: textBackgroundColor,
        fillColor: fillColor,
        borderRadius: borderRadius,
        shapeKind: shapeKind,
        lineStyle: lineStyle,
        blurType: blurType,
        blurStrength: blurStrength,
        hasShadow: hasShadow,
        isDoubleArrow: isDoubleArrow,
        fillTolerance: fillTolerance,
        isGlobalFill: isGlobalFill,
        magnification: magnification,
        dimOpacity: dimOpacity,
      );

      if (syncOnly || effectiveIds.isEmpty) return;

      final indices = <int>[
        for (var i = 0; i < _annotations.length; i++)
          if (effectiveIds.contains(_annotations[i].id) &&
              !_annotations[i].isLocked)
            i,
      ];
      if (indices.isEmpty) return;

      _annotations = List<Annotation>.of(_annotations);
      for (final idx in indices) {
        changed = true;
        if (isMultiSelect) {
          _annotations[idx] = _annotations[idx]
              .copyWith(
                color: activeColor,
                opacity: opacity,
                hasShadow: hasShadow,
              )
              .withCanvasSpaceScalars(
                _activeProjection,
                strokeWidth: strokeWidth,
                viewScale: _zoomScale,
              );
        } else {
          _annotations[idx] = _annotations[idx]
              .copyWith(
                color: activeColor,
                opacity: opacity,
                fill: isFilled,
                backgroundColor: textBackgroundColor,
                fillColor: fillColor,
                shapeKind: shapeKind,
                lineStyle: lineStyle,
                blurType: blurType,
                hasShadow: hasShadow,
                isDoubleArrow: isDoubleArrow,
                magnification: magnification,
                dimOpacity: dimOpacity,
              )
              .withCanvasSpaceScalars(
                _activeProjection,
                strokeWidth: strokeWidth,
                fontSize: fontSize,
                borderRadius: borderRadius,
                blurStrength: blurStrength,
                viewScale: _zoomScale,
              );
        }
      }
    });

    if (changed) {
      _syncCurrentCaptureAnnotations();
    }
  }
  // Old _updateActiveToolProperty preserved below:
  // void _updateActiveToolProperty({
  //   Color? activeColor,
  //   double? strokeWidth,
  //   double? opacity,
  //   double? fontSize,
  //   bool? isFilled,
  //   Object? textBackgroundColor = _unsetProperty,
  //   Object? fillColor = _unsetProperty,
  //   double? borderRadius,
  //   ShapeKind? shapeKind,
  //   LineStyle? lineStyle,
  //   BlurType? blurType,
  //   double? blurStrength,
  //   bool? hasShadow,
  //   bool? isDoubleArrow,
  //   double? fillTolerance,
  //   bool? isGlobalFill,
  //   bool syncOnly = false,
  // }) {
  //   final selectedAnn = _selectedAnnotation;
  //   final targetTool = selectedAnn?.tool ?? _activeTool;
  //
  //   if (!syncOnly && selectedAnn != null) {
  //     _pushPropertyUndoState(selectedAnn.id);
  //   }
  //
  //   setState(() {
  //     final t = _theme;
  //     final currentProps =
  //         _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);
  //
  //     _toolPropertiesMap[targetTool] = currentProps.copyWith(
  //       activeColor: activeColor,
  //       strokeWidth: strokeWidth,
  //       opacity: opacity,
  //       fontSize: fontSize,
  //       isFilled: isFilled,
  //       textBackgroundColor: textBackgroundColor,
  //       fillColor: fillColor,
  //       borderRadius: borderRadius,
  //       shapeKind: shapeKind,
  //       lineStyle: lineStyle,
  //       blurType: blurType,
  //       blurStrength: blurStrength,
  //       hasShadow: hasShadow,
  //       isDoubleArrow: isDoubleArrow,
  //       fillTolerance: fillTolerance,
  //       isGlobalFill: isGlobalFill,
  //     );
  //
  //     if (syncOnly || _selectedAnnotationId == null) return;
  //
  //     final idx = _annotations.indexWhere((a) => a.id == _selectedAnnotationId);
  //     if (idx == -1) return;
  //     _annotations = List<Annotation>.of(_annotations);
  //     _annotations[idx] = _annotations[idx]
  //         .copyWith(
  //           color: activeColor,
  //           opacity: opacity,
  //           fill: isFilled,
  //           backgroundColor: textBackgroundColor,
  //           fillColor: fillColor,
  //           shapeKind: shapeKind,
  //           lineStyle: lineStyle,
  //           blurType: blurType,
  //           hasShadow: hasShadow,
  //           isDoubleArrow: isDoubleArrow,
  //         )
  //         .withCanvasSpaceScalars(
  //           _activeProjection,
  //           strokeWidth: strokeWidth,
  //           fontSize: fontSize,
  //           borderRadius: borderRadius,
  //           blurStrength: blurStrength,
  //           viewScale: _zoomScale,
  //         );
  //   });
  //
  //   if (!syncOnly && _selectedAnnotationId != null) {
  //     _syncCurrentCaptureAnnotations();
  //   }
  // }

  int _findMaxStepNumber(List<Annotation> anns) {
    int maxStep = 0;
    for (final a in anns) {
      if (a.tool == CanvasTool.stepMarker && a.stepNumber != null) {
        if (a.stepNumber! > maxStep) maxStep = a.stepNumber!;
      }
    }
    return maxStep;
  }

  /// Mirrors the working annotation list onto the active capture and persists
  /// it.
  ///
  /// [debounce] is used for the high-frequency updates emitted while dragging;
  /// without it every pointer move would run a SQLite transaction.
  void _syncCurrentCaptureAnnotations({bool debounce = false}) {
    if (_activeCapture == null) return;

    // A legacy capture's annotations are still in viewport coordinates until
    // _convertActiveCaptureAnnotations runs and clears this flag. Every save
    // unconditionally stamps coordSpace = imagePixels on every row (see
    // DatabaseService._convertAnnotationToCompanion), so persisting here
    // before that conversion has actually happened would permanently
    // mislabel still-viewport data as image pixels. Nothing has touched
    // these annotations yet in that state, so skipping the write loses
    // nothing — the pending conversion will persist them once it runs.
    if (_activeCapture!.annotationsNeedConversion) return;

    final updatedItem = _activeCapture!.copyWith(
      annotations: List.from(_annotations),
    );
    _activeCapture = updatedItem;

    final idx = _captures.indexWhere((c) => c.id == updatedItem.id);
    if (idx != -1) {
      _captures[idx] = updatedItem;
    }

    _persistDebounce?.cancel();
    if (!debounce) {
      _lastPersist = StorageService.saveCaptureItem(updatedItem);
      return;
    }
    _persistDebounce = Timer(
      const Duration(milliseconds: 400),
      _persistActiveCaptureNow,
    );
  }

  /// The debounced write, split out so [_flushPersist] can fire it early.
  // Gene - Dec, 26, 2026: handle framing persistence on unconverted legacy captures as well
  // Old implementation:
  // void _persistActiveCaptureNow() {
  //   final pending = _activeCapture;
  //   if (pending != null && !pending.annotationsNeedConversion) {
  //     _lastPersist = StorageService.saveCaptureItem(pending);
  //   }
  // }
  void _persistActiveCaptureNow() {
    final pending = _activeCapture;
    if (pending == null) return;
    // Must re-check the flag here, at fire time, not rely on the guard in
    // `_syncCurrentCaptureAnnotations` at schedule time: the active capture
    // can change during the 400ms window (e.g. the user switches to a legacy
    // capture that still needs conversion), and this always persists whatever
    // _activeCapture is when it actually fires.
    if (!pending.annotationsNeedConversion) {
      _pendingLegacyFramingSave = false;
      _lastPersist = StorageService.saveCaptureItem(pending);
    } else if (_pendingLegacyFramingSave) {
      _pendingLegacyFramingSave = false;
      _lastPersist = DatabaseService.saveCaptureToDb(pending);
    }
  }

  /// One-time migration of a pre-v4 capture's annotations into image pixels.
  Future<void> _convertActiveCaptureAnnotations() async {
    final original = _activeCapture;
    if (original == null || !original.annotationsNeedConversion) return;

    var capture = original;

    // Captures written before Task 1 have no recorded dimensions, which is the
    // common case for existing installs. Decode once to recover them.
    if (!capture.hasDimensions) {
      try {
        // Gene - Nov, 08, 2026: Use fast header parser instead of full image decode.
        // Old implementation:
        // final decoded = await compute(
        //   img.decodeImage,
        //   await File(capture.filePath).readAsBytes(),
        // );
        // if (decoded == null) return;
        // capture = capture.copyWith(
        //   width: decoded.width,
        //   height: decoded.height,
        // );
        final dims = await ImageHeaderParser.readDimensions(capture.filePath);
        if (dims == null) return;
        capture = capture.copyWith(width: dims.width, height: dims.height);
      } catch (e) {
        debugPrint('SnipSnap legacy dimension read error: $e');
        return;
      }
      // The decode above is the only await in this method. If the user
      // switched to a different capture while it was in flight, _activeCapture
      // now points elsewhere: abort without writing anything, so we neither
      // map the newly-selected capture's annotations against this capture's
      // dimensions nor clobber the user's new selection by overwriting
      // _activeCapture with this stale one. The newly active capture (if it
      // also needs conversion) schedules its own run.
      if (!mounted || _activeCapture?.id != original.id) return;
    }

    final imageSize = Size(capture.width.toDouble(), capture.height.toDouble());
    final result = convertLegacyAnnotationsChecked(
      annotations: _annotations,
      imageSize: imageSize,
      canvasSize: _canvasSize,
    );

    // A degenerate canvas means the projection was invalid and nothing was
    // actually converted (convertLegacyAnnotationsChecked returned the input
    // untouched). Leave annotationsNeedConversion set so a later load, once
    // the canvas has a real size, retries instead of permanently mislabeling
    // still-viewport data as image pixels.
    if (!result.converted) return;

    final resolved = capture;
    _mutate(() {
      _annotations = result.annotations;
      _activeCapture = resolved.copyWith(
        annotationsNeedConversion: false,
        annotations: result.annotations,
      );
    });
    // Rewrites the rows with coordSpace = imagePixels so this never runs again.
    _syncCurrentCaptureAnnotations();
  }

  /// Records an undo checkpoint.
  ///
  /// Bitmap pixels are only snapshotted for operations that actually rewrite
  /// the image file (crop, flatten, flood fill). Vector-only edits store just
  /// the annotation list, which keeps the history cheap — a full-resolution
  /// screenshot copy per annotation would exhaust memory in a long session.
  Future<void> _pushUndoState({
    Uint8List? imageBytes,
    bool captureImage = false,
  }) async {
    _propertyUndoAnnotationId = null;

    Uint8List? bytes = imageBytes;
    if (bytes == null &&
        captureImage &&
        _activeCapture != null &&
        File(_activeCapture!.filePath).existsSync()) {
      bytes = await File(_activeCapture!.filePath).readAsBytes();
    }

    _undoStack.add(
      CanvasSnapshot(imageBytes: bytes, annotations: List.from(_annotations)),
    );
    _trimUndoStack();
    _redoStack.clear();
  }

  void _trimUndoStack() {
    _MainScreenState._trimStack(_undoStack);
    // The redo stack grows through the same push in `_applyHistorySnapshot`
    // and needs the same ceiling, or an undo/redo ping-pong defeats the budget.
    _MainScreenState._trimStack(_redoStack);
  }

  /// Coalesces the stream of checkpoints produced while a property slider is
  /// being dragged into a single undo step per item per pause.
  void _pushPropertyUndoState(String annotationId) {
    final now = DateTime.now();
    if (_propertyUndoAnnotationId == annotationId &&
        now.difference(_propertyUndoAt) < const Duration(milliseconds: 900)) {
      _propertyUndoAt = now;
      return;
    }
    _propertyUndoAnnotationId = annotationId;
    _propertyUndoAt = now;

    _undoStack.add(CanvasSnapshot(annotations: List.from(_annotations)));
    _trimUndoStack();
    _redoStack.clear();
  }

  /// The key `OcrService` caches full-image results under.
  ///
  /// The service cannot see the bitmap change underneath it, so invalidation is
  /// entirely the caller's job. Three components, each covering a different way
  /// the bytes at [CaptureItem.filePath] can stop matching a cached result:
  ///
  /// * the capture id — a different capture is a different image;
  /// * the file path — the same capture can be repointed at another file;
  /// * [_imageRevision] — bumped by crop, flatten, flood fill, undo/redo and
  ///   the canvas's own cut/move/delete of a floating selection, i.e. every
  ///   operation that rewrites the file in place while the id and the path
  ///   both stay the same. All of them go through [_bumpImageRevision]. It only ever increments and is never reset,
  ///   so a key can never be reused for different pixels — undo does not walk
  ///   it back onto the pre-edit key, it moves forward onto a fresh one and
  ///   simply re-runs.
  String _ocrCacheKeyFor(CaptureItem capture) =>
      '${capture.id}|${capture.filePath}|$_imageRevision';

  /// Runs OCR over the active capture, optionally limited to [imageRegionPx]
  /// (native image pixels — `EditorCanvas` has already projected it).
  // Gene - Dec, 26, 2026: support silent OCR scan for auto-redact while keeping the OCR tool path unchanged
  Future<void> _handleExtractText(
    Rect? imageRegionPx, [
    _OcrResultCb? cb,
  ]) async {
    final capture = _activeCapture;
    if (capture == null) return;

    final isSilent = cb != null;
    final token = isSilent ? _ocrRequestToken : ++_ocrRequestToken;

    // "Unavailable" and "found nothing" both come back from the service as an
    // empty result. Probing availability first is the only way to tell the
    // user which one happened.
    final availability = await _ocrService.availability();
    if (!mounted || (!isSilent && token != _ocrRequestToken)) return;
    if (!availability.available) {
      if (isSilent) return;
      _mutate(() {
        _isOcrRunning = false;
        _ocrUnavailableReason =
            availability.reason ??
            'Text extraction is not available on this system.';
        _ocrResult = OcrResult.empty;
      });
      return;
    }

    if (!isSilent) {
      _mutate(() {
        _isOcrRunning = true;
        _ocrUnavailableReason = null;
        _ocrResult = OcrResult.empty;
      });
    }

    final result = await _ocrService.recognizeCapture(
      imagePath: capture.filePath,
      cacheKey: _ocrCacheKeyFor(capture),
      regionPx: imageRegionPx,
    );

    if (!mounted) return;
    // Gene - Dec, 26, 2026: save full-image OCR text to SQLite FTS and update tray state
    // Old implementation:
    // if (isSilent) {
    //   cb(result);
    //   return;
    // }
    // if (token != _ocrRequestToken) return;
    if (isSilent) {
      if (imageRegionPx == null &&
          !result.hasError &&
          _activeCapture?.id == capture.id) {
        _persistOcrIndexResult(capture.id, result.plainText.trim());
      }
      cb(result);
      return;
    }
    if (token != _ocrRequestToken) return;
    if (imageRegionPx == null && !result.hasError) {
      _persistOcrIndexResult(capture.id, result.plainText.trim());
    }
    _mutate(() {
      _isOcrRunning = false;
      _ocrResult = result;
    });
    // Gene - Dec, 7, 2026: copy extracted text to clipboard right away to match the OCR tool instructions
    if (!result.isEmpty) {
      unawaited(ClipboardService.copyText(result.plainText));
      _showToast('Extracted text copied to clipboard');
    }
  }

  // Gene - Dec, 26, 2026: run OCR scan and open Smart Auto-Redact dialog
  Future<void> _handleAutoRedact() async {
    final capture = _activeCapture;
    if (capture == null || capture.isVideo) return;

    final avail = await _ocrService.availability();
    if (!mounted || _activeCapture?.id != capture.id) return;
    if (!avail.available) {
      _showToast(avail.reason ?? 'Auto-Redact requires macOS or Windows OCR.');
      return;
    }

    OcrResult? result;
    await _runBusy('Scanning for sensitive text\u2026', () async {
      await _handleExtractText(null, (res) => result = res);
    });
    if (!mounted || _activeCapture?.id != capture.id || result == null) {
      return;
    }
    final ocrResult = result!;
    if (ocrResult.hasError) {
      _showToast(
        ocrResult.errorMessage ?? 'Text extraction failed. Try again.',
      );
      return;
    }

    final dialogCtx = _dialogContext;
    if (dialogCtx == null || !dialogCtx.mounted) return;
    final initialBlurType =
        _toolPropertiesMap[CanvasTool.blur]?.blurType ?? BlurType.pixelate;
    await showDialog<void>(
      context: dialogCtx,
      builder: (_) => AutoRedactDialog(
        ocrResult: ocrResult,
        initialBlurType: initialBlurType,
        onApply: (selection) => _applyAutoRedactMatches(capture.id, selection),
      ),
    );
  }

  void _applyAutoRedactMatches(
    String captureId,
    AutoRedactSelection selection,
  ) {
    if (!mounted ||
        _activeCapture?.id != captureId ||
        selection.matches.isEmpty) {
      return;
    }

    _pushUndoState();
    final blurProps =
        _toolPropertiesMap[CanvasTool.blur] ??
        const ToolProperties(activeColor: Colors.grey);
    final projection = _activeProjection;
    final viewScale = _zoomScale > 1e-4 ? _zoomScale : 1.0;
    final rawStrength = (projection != null && projection.isValid)
        ? projection.toImageLength(blurProps.blurStrength / viewScale)
        : blurProps.blurStrength;
    final blurStrength = rawStrength.isFinite
        ? rawStrength.clamp(1.0, Annotation.maxBlurStrength)
        : 14.0;

    const uuid = Uuid();
    final added = <Annotation>[
      for (final match in selection.matches)
        Annotation(
          id: uuid.v4(),
          tool: CanvasTool.blur,
          color: Colors.grey,
          opacity: 1.0,
          blurType: selection.blurType,
          blurStrength: blurStrength,
          startPoint: match.boundsPx.topLeft,
          endPoint: match.boundsPx.bottomRight,
        ),
    ];

    _mutate(() {
      _annotations = [..._annotations, ...added];
      _selectedAnnotationIds = {for (final a in added) a.id};
      _selectedAnnotationId = added.last.id;
      _activeTool = CanvasTool.select;
    });
    _syncCurrentCaptureAnnotations();
    _showToast('Redacted ${selection.matches.length} sensitive item(s)!');
  }
  // Old _handleExtractText preserved below:
  // Future<void> _handleExtractText(Rect? imageRegionPx) async {
  //   final capture = _activeCapture;
  //   if (capture == null) return;
  //
  //   final token = ++_ocrRequestToken;
  //
  //   final availability = await _ocrService.availability();
  //   if (!mounted || token != _ocrRequestToken) return;
  //   if (!availability.available) {
  //     setState(() {
  //       _isOcrRunning = false;
  //       _ocrUnavailableReason =
  //           availability.reason ??
  //           'Text extraction is not available on this system.';
  //       _ocrResult = OcrResult.empty;
  //     });
  //     return;
  //   }
  //
  //   setState(() {
  //     _isOcrRunning = true;
  //     _ocrUnavailableReason = null;
  //     _ocrResult = OcrResult.empty;
  //   });
  //
  //   final result = await _ocrService.recognizeCapture(
  //     imagePath: capture.filePath,
  //     cacheKey: _ocrCacheKeyFor(capture),
  //     regionPx: imageRegionPx,
  //   );
  //
  //   if (!mounted || token != _ocrRequestToken) return;
  //   setState(() {
  //     _isOcrRunning = false;
  //     _ocrResult = result;
  //   });
  //   if (!result.isEmpty) {
  //     unawaited(ClipboardService.copyText(result.plainText));
  //     _showToast('Extracted text copied to clipboard');
  //   }
  // }

  /// The one way the bitmap generation advances.
  ///
  /// Every in-place rewrite of the capture file has to come through here, not
  /// through a bare increment of the counter: it is what makes the OCR cache
  /// key stop matching, and `_resetOcr` is what stops the open panel from going
  /// on displaying text read out of the previous bitmap. Splitting the two
  /// invites a call site that does one and forgets the other.
  ///
  /// Callers are already inside `setState`; this deliberately does not wrap
  /// itself in another one.
  void _bumpImageRevision() {
    _imageRevision++;
    _resetOcr();
  }

  /// Drops the extracted text onto the canvas as a text annotation.
  ///
  /// Two different coordinate obligations meet here and only one of them is
  /// the rect contract:
  ///
  /// * `startPoint` is already in **image pixels**, the space annotations are
  ///   stored in, because this goes through [_onAnnotationAdded] — the
  ///   storage-side path, which does not convert. Nothing to do.
  /// * the scale-dependent **scalars** are not. `ToolProperties.fontSize` and
  ///   friends are the numbers the toolbar sliders show, which are canvas
  ///   units by definition. Writing 18.0 straight into an image-space
  ///   annotation means `mappedToCanvasSpace` divides it by the projection
  ///   scale at paint time, so on a Retina capture the inserted text renders
  ///   at 5-9 canvas pixels and persists that way to disk. That is exactly
  ///   what `Annotation.withCanvasSpaceScalars` exists to prevent, and it is
  ///   the same helper the property sliders go through.
  ///
  /// A degenerate projection cannot convert anything, so the insert is refused
  /// outright rather than silently storing canvas numbers as image pixels —
  /// consistent with `withCanvasSpaceScalars`' own contract, which would
  /// otherwise leave the model defaults in place and look like it worked.
  void _insertExtractedText(String text) {
    final projection = _activeProjection;
    if (projection == null || !projection.isValid) {
      _showToast('Cannot insert text until the image has finished loading');
      return;
    }

    // The Text tool's own defaults, not `_currentToolProperties` — that would
    // read the OCR tool's placeholder style and drop an accent-coloured
    // caption at the wrong size.
    final style =
        _toolPropertiesMap[CanvasTool.text] ??
        const ToolProperties(activeColor: Colors.white);

    final annotation =
        Annotation(
          id: const Uuid().v4(),
          tool: CanvasTool.text,
          color: style.activeColor,
          backgroundColor: style.textBackgroundColor,
          fill: style.isFilled,
          opacity: style.opacity,
          text: text,
          startPoint: const Offset(40, 40),
        ).withCanvasSpaceScalars(
          projection,
          strokeWidth: style.strokeWidth,
          fontSize: style.fontSize,
          borderRadius: style.borderRadius,
          blurStrength: style.blurStrength,
          // Gene - Nov, 20, 2026: Compensate inserted OCR text by live _zoomScale when zoomed on long captures.
          viewScale: _zoomScale,
        );

    _onAnnotationAdded(annotation);
    _mutate(() {
      _ocrResult = null;
      _ocrUnavailableReason = null;
      // Switching to Select lets the user click the new label and drag it into
      // place. The canvas owns its own selection state with no inbound prop,
      // so this deliberately does *not* set `_selectedAnnotationId` — that
      // would point the sliders and Delete at an annotation the canvas draws
      // without handles.
      _activeTool = CanvasTool.select;
    });
  }

  /// Closes the panel and drops every cached page. Called whenever the editor
  /// switches to a different bitmap.
  void _resetOcr() {
    _ocrService.clearCache();
    _ocrRequestToken++;
    _ocrResult = null;
    _isOcrRunning = false;
    _ocrUnavailableReason = null;
  }

  void _onAnnotationAdded(Annotation annotation) {
    _pushUndoState();
    _mutate(() {
      _annotations = [..._annotations, annotation];
    });
    _syncCurrentCaptureAnnotations();
  }

  // Gene - Dec, 26, 2026: group delete, group duplicate, align, distribute, magnifier reset, and layer handlers
  void _deleteAnnotationsByIds(Set<String> targetIds) {
    if (targetIds.isEmpty) return;
    final deletable = _annotations
        .where((a) => targetIds.contains(a.id) && !a.isLocked)
        .toList();
    if (deletable.isEmpty) {
      final hasLockedTarget = _annotations.any(
        (a) => targetIds.contains(a.id) && a.isLocked,
      );
      if (hasLockedTarget) {
        _showToast('Unlock layer before deleting');
      }
      return;
    }

    _pushUndoState();
    final deletableIds = deletable.map((a) => a.id).toSet();
    final remaining = _annotations
        .where((a) => !deletableIds.contains(a.id))
        .toList();
    final deletedStepMarker = deletable.any(
      (a) => a.tool == CanvasTool.stepMarker,
    );

    if (deletedStepMarker) {
      var step = 1;
      final resequenced = remaining.map((ann) {
        if (ann.tool == CanvasTool.stepMarker) {
          final updated = ann.copyWith(stepNumber: step);
          step++;
          return updated;
        }
        return ann;
      }).toList();
      _mutate(() {
        _annotations = resequenced;
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..removeAll(deletableIds);
        if (_selectedAnnotationId != null &&
            deletableIds.contains(_selectedAnnotationId)) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
        _stepCounter = step;
      });
    } else {
      _mutate(() {
        _annotations = remaining;
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..removeAll(deletableIds);
        if (_selectedAnnotationId != null &&
            deletableIds.contains(_selectedAnnotationId)) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
      });
    }
    _syncCurrentCaptureAnnotations();
  }

  void _handleDeleteSelectedAnnotations() {
    _deleteAnnotationsByIds(_effectiveSelectedIds);
  }

  void _handleDuplicateSelectedAnnotations() {
    final ids = _effectiveSelectedIds;
    if (ids.isEmpty) return;
    final targets = _annotations
        .where((a) => ids.contains(a.id) && !a.isLocked)
        .toList();
    if (targets.isEmpty) {
      _showToast('Unlock layer before duplicating');
      return;
    }

    _pushUndoState();
    const uuid = Uuid();
    final clones = <Annotation>[
      for (final ann in targets)
        ann
            .translated(const Offset(16, 16))
            .copyWith(id: uuid.v4(), isLocked: false),
    ];
    _mutate(() {
      _annotations = [..._annotations, ...clones];
      _selectedAnnotationIds = {for (final c in clones) c.id};
      _selectedAnnotationId = clones.last.id;
    });
    _syncCurrentCaptureAnnotations();
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  void _handleAlignSelected(AlignmentAxis axis) {
    final aligned = AnnotationAlignment.align(
      _annotations,
      _effectiveSelectedIds,
      axis,
    );
    if (identical(aligned, _annotations) || listEquals(aligned, _annotations)) {
      return;
    }
    _pushUndoState();
    _mutate(() {
      _annotations = aligned;
    });
    _syncCurrentCaptureAnnotations();
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  void _handleDistributeSelected(DistributeAxis axis) {
    final distributed = AnnotationAlignment.distribute(
      _annotations,
      _effectiveSelectedIds,
      axis,
    );
    if (identical(distributed, _annotations) ||
        listEquals(distributed, _annotations)) {
      return;
    }
    _pushUndoState();
    _mutate(() {
      _annotations = distributed;
    });
    _syncCurrentCaptureAnnotations();
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  void _handleResetMagnifierTarget() {
    final ann = _selectedAnnotation;
    if (ann == null ||
        ann.tool != CanvasTool.magnifier ||
        ann.isLocked ||
        ann.controlPoint == null) {
      return;
    }
    final idx = _annotations.indexWhere((a) => a.id == ann.id);
    if (idx == -1) return;
    _pushUndoState();
    _mutate(() {
      _annotations = List<Annotation>.of(_annotations);
      _annotations[idx] = _annotations[idx].copyWith(controlPoint: null);
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleSelectLayer(String id, {bool additive = false}) {
    final ann = _annotations.where((a) => a.id == id).firstOrNull;
    if (ann == null) return;
    if (ann.isHidden) {
      _showToast('Layer is hidden. Show it to select on canvas.');
      return;
    }
    if (ann.isLocked) {
      _showToast('Layer is locked. Unlock it to select on canvas.');
      return;
    }

    late final Set<String> nextIds;
    late final String? nextPrimary;
    if (additive) {
      nextIds = Set<String>.from(_effectiveSelectedIds);
      if (nextIds.contains(id)) {
        nextIds.remove(id);
        nextPrimary = nextIds.isNotEmpty ? nextIds.last : null;
      } else {
        nextIds.add(id);
        nextPrimary = id;
      }
    } else {
      nextIds = <String>{id};
      nextPrimary = id;
    }

    _mutate(() {
      if (_activeTool != CanvasTool.select) {
        _activeTool = CanvasTool.select;
      }
      _selectedAnnotationIds = nextIds;
      _selectedAnnotationId = nextPrimary;
    });

    final primaryAnn = _selectedAnnotation;
    if (primaryAnn != null) {
      final p = _activeProjection;
      final viewScale = _zoomScale > 1e-4 ? _zoomScale : 1.0;
      var mapped = (p != null && p.isValid)
          ? primaryAnn.mappedToCanvasSpace(p)
          : primaryAnn;
      if (p != null && p.isValid && (viewScale - 1.0).abs() >= 1e-4) {
        mapped = mapped.copyWith(
          strokeWidth: mapped.strokeWidth * viewScale,
          fontSize: mapped.fontSize * viewScale,
          borderRadius: mapped.borderRadius * viewScale,
          blurStrength: mapped.blurStrength * viewScale,
        );
      }
      _updateActiveToolProperty(
        syncOnly: true,
        activeColor: mapped.color,
        textBackgroundColor: mapped.backgroundColor,
        fillColor: mapped.fillColor,
        strokeWidth: mapped.strokeWidth,
        fontSize: mapped.fontSize,
        opacity: mapped.opacity,
        isFilled: mapped.fill,
        borderRadius: mapped.borderRadius,
        shapeKind: mapped.shapeKind,
        lineStyle: mapped.lineStyle,
        blurType: mapped.blurType,
        blurStrength: mapped.blurStrength,
        hasShadow: mapped.hasShadow,
        isDoubleArrow: mapped.isDoubleArrow,
        magnification: mapped.magnification,
        dimOpacity: mapped.dimOpacity,
      );
    }
  }

  void _handleReorderLayers(int oldBackToFront, int newBackToFront) {
    if (oldBackToFront < 0 ||
        oldBackToFront >= _annotations.length ||
        newBackToFront < 0 ||
        newBackToFront >= _annotations.length ||
        oldBackToFront == newBackToFront) {
      return;
    }
    _pushUndoState();
    _mutate(() {
      final reordered = List<Annotation>.of(_annotations);
      final moved = reordered.removeAt(oldBackToFront);
      reordered.insert(newBackToFront, moved);
      _annotations = reordered;
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleToggleLayerVisibility(String id) {
    final idx = _annotations.indexWhere((a) => a.id == id);
    if (idx == -1) return;
    _pushUndoState();
    final nextHidden = !_annotations[idx].isHidden;
    _mutate(() {
      _annotations = List<Annotation>.of(_annotations);
      _annotations[idx] = _annotations[idx].copyWith(isHidden: nextHidden);
      if (nextHidden) {
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..remove(id);
        if (_selectedAnnotationId == id) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
      }
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleToggleLayerLock(String id) {
    final idx = _annotations.indexWhere((a) => a.id == id);
    if (idx == -1) return;
    _pushUndoState();
    final nextLocked = !_annotations[idx].isLocked;
    _mutate(() {
      _annotations = List<Annotation>.of(_annotations);
      _annotations[idx] = _annotations[idx].copyWith(isLocked: nextLocked);
      if (nextLocked) {
        _selectedAnnotationIds = Set<String>.from(_selectedAnnotationIds)
          ..remove(id);
        if (_selectedAnnotationId == id) {
          _selectedAnnotationId = _selectedAnnotationIds.isNotEmpty
              ? _selectedAnnotationIds.last
              : null;
        }
      }
    });
    _syncCurrentCaptureAnnotations();
  }

  void _handleDeleteLayer(String id) {
    final idx = _annotations.indexWhere((a) => a.id == id);
    if (idx == -1) return;
    if (_annotations[idx].isLocked) {
      _showToast('Unlock layer before deleting');
      return;
    }
    _deleteAnnotationsByIds(<String>{id});
  }

  // Old single-select delete/duplicate preserved below:
  // void _deleteSelectedAnnotation() {
  //   if (_selectedAnnotationId == null) return;
  //   _pushUndoState();
  //   final deletingAnn = _annotations
  //       .where((a) => a.id == _selectedAnnotationId)
  //       .firstOrNull;
  //   final remaining = _annotations
  //       .where((a) => a.id != _selectedAnnotationId)
  //       .toList();
  //
  //   // Auto re-sequence step markers if a step marker was deleted
  //   if (deletingAnn != null && deletingAnn.tool == CanvasTool.stepMarker) {
  //     int step = 1;
  //     final resequenced = remaining.map((ann) {
  //       if (ann.tool == CanvasTool.stepMarker) {
  //         final updated = ann.copyWith(stepNumber: step);
  //         step++;
  //         return updated;
  //       }
  //       return ann;
  //     }).toList();
  //     setState(() {
  //       _annotations = resequenced;
  //       _selectedAnnotationId = null;
  //       _stepCounter = step;
  //     });
  //   } else {
  //     setState(() {
  //       _annotations = remaining;
  //       _selectedAnnotationId = null;
  //     });
  //   }
  //   _syncCurrentCaptureAnnotations();
  // }

  void _renumberStepMarkers() {
    _pushUndoState();
    int currentStep = 1;
    final updated = _annotations.map((ann) {
      if (ann.tool == CanvasTool.stepMarker) {
        final renumbered = ann.copyWith(stepNumber: currentStep);
        currentStep++;
        return renumbered;
      }
      return ann;
    }).toList();

    _mutate(() {
      _annotations = updated;
      _stepCounter = currentStep;
    });
    _syncCurrentCaptureAnnotations();
    _showToast('Step numbers resequenced (1 to ${currentStep - 1})');
  }

  // Gene - Nov, 23, 2026: Added _duplicateSelectedAnnotation so StylePicker's Duplicate action stays in sync with MainScreen and EditorCanvas.
  // Old:
  // void _duplicateSelectedAnnotation() {
  //   final ann = _selectedAnnotation;
  //   if (ann == null) return;
  //   final p = _activeProjection;
  //   final step = (p != null && p.isValid)
  //       ? p.toImageLength(20.0 / (_zoomScale > 1e-4 ? _zoomScale : 1.0))
  //       : 20.0;
  //   final clone = ann
  //       .translated(Offset(step, step))
  //       .copyWith(id: const Uuid().v4());
  //   _onAnnotationAdded(clone);
  //   setState(() => _selectedAnnotationId = clone.id);
  //   unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  // }

  /// Moves the selected annotation to the top or the bottom of the paint order.
  void _reorderSelectedAnnotation({required bool toFront}) {
    if (_selectedAnnotationId == null) return;
    final idx = _annotations.indexWhere((a) => a.id == _selectedAnnotationId);
    if (idx == -1) return;
    if (toFront && idx == _annotations.length - 1) return;
    if (!toFront && idx == 0) return;

    _pushUndoState();
    _mutate(() {
      final reordered = List<Annotation>.of(_annotations);
      final item = reordered.removeAt(idx);
      if (toFront) {
        reordered.add(item);
      } else {
        reordered.insert(0, item);
      }
      _annotations = reordered;
    });
    _syncCurrentCaptureAnnotations();
  }

  void _onAnnotationsUpdated(List<Annotation> updatedList) {
    _pushUndoState();
    _mutate(() {
      _annotations = List.from(updatedList);
    });
    _syncCurrentCaptureAnnotations();
    // Gene - Dec, 8, 2026: expand canvas if a moved or nudged image patch crosses the canvas border
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  /// Live update during drag/resize/rotate – no undo push (undo is pushed once
  /// at gesture start) and the database write is debounced.
  void _onAnnotationsLiveUpdated(List<Annotation> updatedList) {
    _mutate(() {
      _annotations = List.from(updatedList);
    });
    _syncCurrentCaptureAnnotations(debounce: true);
    // Gene - Dec, 8, 2026: expand canvas if dragging, resizing, or dropping a patch crosses the canvas border
    unawaited(_scheduleCanvasExpansionForPatches(attachToLatestUndo: true));
  }

  Future<void> _applyHistorySnapshot(
    CanvasSnapshot snapshot,
    List<CanvasSnapshot> pushTo,
  ) async {
    final capture = _activeCapture;

    // Only carry bitmap pixels into the opposite stack when the step being
    // reversed actually changed them.
    Uint8List? currentBytes;
    if (snapshot.imageBytes != null &&
        capture != null &&
        File(capture.filePath).existsSync()) {
      currentBytes = await File(capture.filePath).readAsBytes();
    }
    pushTo.add(
      CanvasSnapshot(
        imageBytes: currentBytes,
        annotations: List.from(_annotations),
      ),
    );
    // This is the one push that does not go through `_pushUndoState`, so it is
    // also the one that could grow a stack past the budget unchecked.
    _trimUndoStack();

    if (snapshot.imageBytes != null && capture != null) {
      await _replaceActiveImageBytes(
        snapshot.imageBytes!,
        targetPath: capture.filePath,
      );
    }

    // The selection can move during the file read and write above; applying
    // this snapshot's annotations to a capture it did not come from would
    // silently transplant one capture's markup onto another.
    if (!mounted || _activeCapture?.id != capture?.id) return;

    _mutate(() {
      _bumpImageRevision();
      _historyRevision++;
      _annotations = List.from(snapshot.annotations);
      // Gene - Dec, 26, 2026: clear multi-select IDs alongside primary selection on undo/redo
      _selectedAnnotationId = null;
      _selectedAnnotationIds = <String>{};
      _stepCounter = _findMaxStepNumber(snapshot.annotations) + 1;
      // Gene - Dec, 26, 2026: drop cached OCR text when undo/redo restores a different bitmap
      if (snapshot.imageBytes != null && capture != null) {
        _clearInMemoryOcrText(capture.id);
      }
    });
    _syncCurrentCaptureAnnotations();
    if (snapshot.imageBytes != null && capture != null) {
      _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty) return;
    _propertyUndoAnnotationId = null;
    await _applyHistorySnapshot(_undoStack.removeLast(), _redoStack);
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty) return;
    _propertyUndoAnnotationId = null;
    await _applyHistorySnapshot(_redoStack.removeLast(), _undoStack);
  }

  void _clearAnnotations() {
    if (_annotations.isNotEmpty) {
      _pushUndoState();
      _mutate(() {
        _annotations = [];
        // Gene - Dec, 26, 2026: clear selection IDs on clear all
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
      });
      _syncCurrentCaptureAnnotations();
    }
  }

  // Gene - Nov, 27, 2026: Refactored _handlePasteFromClipboard to overlay onto the active image canvas (or create a new capture when empty) and added _handlePasteImageOntoCanvas, _handleInsertImageFromFile, and _handleInsertCaptureItemOnCanvas.
  // Old implementation:
  // Future<void> _handlePasteFromClipboard() async {
  //   final targetPath = await _captureService.generateNewMediaPath(
  //     prefix: 'paste',
  //     extension: 'png',
  //   );
  //   final savedPath = await ClipboardService.pasteImageFromClipboard(
  //     targetPath,
  //   );
  //   if (savedPath == null || !File(savedPath).existsSync()) {
  //     _showToast('No image found on clipboard');
  //     return;
  //   }
  //   await _addCaptureFromPath(savedPath);
  //   _showToast('Pasted image from clipboard');
  // }
  bool get _canInsertImageOnActiveCanvas {
    final capture = _activeCapture;
    return capture != null &&
        !capture.isVideo &&
        File(capture.filePath).existsSync();
  }

  Future<void> _handlePasteFromClipboard() async {
    if (_canInsertImageOnActiveCanvas) {
      await _handlePasteImageOntoCanvas();
      return;
    }
    await _handlePasteAsNewCapture();
  }

  Future<void> _handlePasteAsNewCapture() async {
    final targetPath = await _captureService.generateNewMediaPath(
      prefix: 'paste',
      extension: 'png',
    );
    final savedPath = await ClipboardService.pasteImageFromClipboard(
      targetPath,
    );
    if (savedPath == null || !File(savedPath).existsSync()) {
      _showToast('No image found on clipboard');
      return;
    }
    await _addCaptureFromPath(savedPath);
    _showToast('Pasted image from clipboard');
  }

  Future<void> _handlePasteImageOntoCanvas() async {
    if (!_canInsertImageOnActiveCanvas) {
      await _handlePasteAsNewCapture();
      return;
    }
    final targetCaptureId = _activeCapture!.id;
    final bytes = await ClipboardService.readClipboardImageBytes();
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      _showToast('No image found on clipboard');
      return;
    }
    await _insertImageBytesOnCanvas(
      bytes,
      expectedCaptureId: targetCaptureId,
      successMessage: 'Pasted image onto canvas',
    );
  }

  Future<void> _handleInsertImageFromFile() async {
    if (!_canInsertImageOnActiveCanvas) {
      await _handleImportImage();
      return;
    }
    final targetCaptureId = _activeCapture!.id;
    try {
      // Gene - Dec, 8, 2026: skip macOS sandbox entitlement check before picking an image to insert
      // Old implementation:
      // final result = await FilePicker.pickFile(
      //   type: FileType.image,
      //   dialogTitle: 'Insert Image onto Canvas',
      // );
      await StorageService.ensureFilePickerReady();
      final result = await FilePicker.pickFile(
        type: FileType.image,
        dialogTitle: 'Insert Image onto Canvas',
      );
      if (result == null || result.path == null) return;
      final file = File(result.path!);
      if (!await file.exists()) {
        if (mounted) _showToast('Selected image file was not found');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.isEmpty) {
        _showToast('Selected image file is empty');
        return;
      }
      await _insertImageBytesOnCanvas(
        bytes,
        expectedCaptureId: targetCaptureId,
        successMessage: 'Inserted image onto canvas',
      );
    } catch (e) {
      debugPrint('SnipSnap insert image onto canvas error: $e');
      if (mounted) {
        _showToast('Failed to insert image file: ${e.toString()}');
      }
    }
  }

  Future<void> _handleInsertCaptureItemOnCanvas(CaptureItem sourceItem) async {
    if (sourceItem.isVideo || !_canInsertImageOnActiveCanvas) return;
    if (!File(sourceItem.filePath).existsSync()) {
      _showToast('Source image file not found');
      return;
    }
    final targetCaptureId = _activeCapture!.id;
    Uint8List? bytes;
    if (sourceItem.annotations.isNotEmpty && !_canvasSize.isEmpty) {
      try {
        bytes = await RenderService.renderFlattenedPng(
          imagePath: sourceItem.filePath,
          annotations: sourceItem.annotations,
          canvasSize: _canvasSize,
        );
      } catch (e) {
        debugPrint('SnipSnap source flatten fallback error: $e');
      }
    }
    bytes ??= await File(sourceItem.filePath).readAsBytes();
    if (!mounted) return;
    if (bytes.isEmpty) {
      _showToast('Could not read source image');
      return;
    }
    await _insertImageBytesOnCanvas(
      bytes,
      expectedCaptureId: targetCaptureId,
      successMessage: 'Inserted "${sourceItem.title}" onto canvas',
    );
  }

  Future<void> _insertImageBytesOnCanvas(
    Uint8List rawBytes, {
    String? expectedCaptureId,
    required String successMessage,
  }) async {
    if (!_canInsertImageOnActiveCanvas) return;
    if (_blockedByPendingConversion('insert image')) return;
    // Gene - Dec, 8, 2026: wait for any in-flight canvas expansion before reading base dimensions
    if (_pendingCanvasExpansion != null) {
      await _pendingCanvasExpansion;
    }
    if (!mounted || !_canInsertImageOnActiveCanvas) return;

    final capture = _activeCapture!;
    final targetId = expectedCaptureId ?? capture.id;

    Size? baseSize;
    final decoded = _decodedImage;
    if (decoded != null &&
        decoded.path == capture.filePath &&
        !decoded.size.isEmpty) {
      baseSize = decoded.size;
    } else if (capture.width > 0 && capture.height > 0) {
      baseSize = Size(capture.width.toDouble(), capture.height.toDouble());
    } else {
      final dims = await ImageHeaderParser.readDimensions(capture.filePath);
      if (dims != null && dims.width > 0 && dims.height > 0) {
        baseSize = Size(dims.width.toDouble(), dims.height.toDouble());
      }
    }

    if (!mounted || _activeCapture?.id != targetId) return;
    if (baseSize == null || baseSize.isEmpty) {
      _showToast('Cannot insert image until the canvas finishes loading');
      return;
    }

    final prepared = await CanvasImageInsert.prepareImageBytes(rawBytes);
    if (!mounted || _activeCapture?.id != targetId) return;
    if (prepared == null) {
      _showToast('Could not read image');
      return;
    }

    // Gene - Dec, 8, 2026: paste at native size and auto-expand the base canvas if the new image overflows
    // Old implementation:
    // final patch = CanvasImageInsert.buildPatchAnnotation(
    //   id: const Uuid().v4(),
    //   imageBytes: prepared.bytes,
    //   baseSize: baseSize,
    //   overlaySize: prepared.size,
    //   existingAnnotations: _annotations,
    // );
    //
    // _onAnnotationAdded(patch);
    // setState(() {
    //   _activeTool = CanvasTool.select;
    //   _selectedAnnotationId = patch.id;
    // });
    // _showToast(successMessage);
    final patch = CanvasImageInsert.buildPatchAnnotation(
      id: const Uuid().v4(),
      imageBytes: prepared.bytes,
      baseSize: baseSize,
      overlaySize: prepared.size,
      existingAnnotations: _annotations,
      preserveNativeSize: true,
    );

    final expansion = CanvasImageInsert.computeRequiredExpansion(
      baseSize: baseSize,
      annotations: [..._annotations, patch],
    );

    if (expansion == null) {
      _onAnnotationAdded(patch);
      _mutate(() {
        _activeTool = CanvasTool.select;
        // Gene - Dec, 26, 2026: sync multi-select IDs when inserting a patch
        _selectedAnnotationId = patch.id;
        _selectedAnnotationIds = <String>{patch.id};
      });
      _showToast(successMessage);
      return;
    }

    final originalBytes = await File(capture.filePath).readAsBytes();
    final expandedBytes = await RenderService.expandBaseImagePng(
      imageBytes: originalBytes,
      targetLeft: expansion.targetLeft,
      targetTop: expansion.targetTop,
      width: expansion.width,
      height: expansion.height,
    );
    if (!mounted || _activeCapture?.id != targetId) return;

    if (expandedBytes == null) {
      _onAnnotationAdded(patch);
      _mutate(() {
        _activeTool = CanvasTool.select;
        // Gene - Dec, 26, 2026: sync multi-select IDs when inserting a patch
        _selectedAnnotationId = patch.id;
        _selectedAnnotationIds = <String>{patch.id};
      });
      _showToast(successMessage);
      return;
    }

    await _pushUndoState(imageBytes: originalBytes);
    await _replaceActiveImageBytes(expandedBytes, targetPath: capture.filePath);
    if (!mounted || _activeCapture?.id != targetId) return;

    final shift = expansion.shift;
    final shiftedPatch = shift == Offset.zero ? patch : patch.translated(shift);
    final nextAnnotations = <Annotation>[
      for (final a in _annotations)
        shift == Offset.zero ? a : a.translated(shift),
      shiftedPatch,
    ];

    _mutate(() {
      _bumpImageRevision();
      _decodedImage = (
        path: capture.filePath,
        size: Size(expansion.width.toDouble(), expansion.height.toDouble()),
      );
      _annotations = nextAnnotations;
      _activeCapture = capture.copyWith(
        width: expansion.width,
        height: expansion.height,
      );
      _activeTool = CanvasTool.select;
      // Gene - Dec, 26, 2026: sync multi-select IDs when inserting a shifted patch
      _selectedAnnotationId = shiftedPatch.id;
      _selectedAnnotationIds = <String>{shiftedPatch.id};
    });
    _syncCurrentCaptureAnnotations();
    _showToast(successMessage);
  }

  // Gene - Dec, 8, 2026: serialize and apply base-canvas expansion when an image patch is moved/resized past bounds
  Future<void> _scheduleCanvasExpansionForPatches({
    required bool attachToLatestUndo,
  }) {
    final prev = _pendingCanvasExpansion;
    late final Future<void> run;
    run = (() async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      await _expandCanvasIfNeededForPatches(
        attachToLatestUndo: attachToLatestUndo,
      );
    })();
    _pendingCanvasExpansion = run.whenComplete(() {
      if (identical(_pendingCanvasExpansion, run)) {
        _pendingCanvasExpansion = null;
      }
    });
    return _pendingCanvasExpansion!;
  }

  Future<void> _expandCanvasIfNeededForPatches({
    required bool attachToLatestUndo,
  }) async {
    final capture = _activeCapture;
    if (capture == null ||
        capture.isVideo ||
        capture.annotationsNeedConversion ||
        !File(capture.filePath).existsSync()) {
      return;
    }

    Size? baseSize;
    final decoded = _decodedImage;
    if (decoded != null &&
        decoded.path == capture.filePath &&
        !decoded.size.isEmpty) {
      baseSize = decoded.size;
    } else if (capture.width > 0 && capture.height > 0) {
      baseSize = Size(capture.width.toDouble(), capture.height.toDouble());
    } else {
      final dims = await ImageHeaderParser.readDimensions(capture.filePath);
      if (dims != null && dims.width > 0 && dims.height > 0) {
        baseSize = Size(dims.width.toDouble(), dims.height.toDouble());
      }
    }

    if (!mounted || _activeCapture?.id != capture.id) return;
    if (baseSize == null || baseSize.isEmpty) return;

    var expansion = CanvasImageInsert.computeRequiredExpansion(
      baseSize: baseSize,
      annotations: _annotations,
    );
    if (expansion == null) return;

    final originalBytes = await File(capture.filePath).readAsBytes();
    var expandedBytes = await RenderService.expandBaseImagePng(
      imageBytes: originalBytes,
      targetLeft: expansion.targetLeft,
      targetTop: expansion.targetTop,
      width: expansion.width,
      height: expansion.height,
    );
    if (!mounted || _activeCapture?.id != capture.id) return;

    final latestExpansion = CanvasImageInsert.computeRequiredExpansion(
      baseSize: baseSize,
      annotations: _annotations,
    );
    if (latestExpansion == null) return;
    if (latestExpansion != expansion) {
      expansion = latestExpansion;
      expandedBytes = await RenderService.expandBaseImagePng(
        imageBytes: originalBytes,
        targetLeft: expansion.targetLeft,
        targetTop: expansion.targetTop,
        width: expansion.width,
        height: expansion.height,
      );
      if (!mounted || _activeCapture?.id != capture.id) return;
    }
    if (expandedBytes == null) return;

    if (attachToLatestUndo &&
        _undoStack.isNotEmpty &&
        _undoStack.last.imageBytes == null) {
      _undoStack[_undoStack.length - 1] = CanvasSnapshot(
        imageBytes: originalBytes,
        annotations: _undoStack.last.annotations,
      );
      _trimUndoStack();
    } else {
      await _pushUndoState(imageBytes: originalBytes);
    }

    await _replaceActiveImageBytes(expandedBytes, targetPath: capture.filePath);
    if (!mounted || _activeCapture?.id != capture.id) return;

    final shift = expansion.shift;
    final shiftedAnnotations = shift == Offset.zero
        ? List<Annotation>.of(_annotations)
        : _annotations.map((a) => a.translated(shift)).toList();
    final currentCapture = _activeCapture!;
    _mutate(() {
      _bumpImageRevision();
      _decodedImage = (
        path: capture.filePath,
        size: Size(expansion!.width.toDouble(), expansion.height.toDouble()),
      );
      _annotations = shiftedAnnotations;
      _activeCapture = currentCapture.copyWith(
        width: expansion.width,
        height: expansion.height,
      );
    });
    _syncCurrentCaptureAnnotations();
  }

  /// Size of the editor canvas the annotations were laid out against, or
  /// [Size.zero] before it has been laid out. Mirrors `EditorCanvas._canvasSize`
  /// — both read the same render box through the same key, and both report the
  /// degenerate case rather than substituting a made-up default.
  Size get _canvasSize {
    final renderObj = _repaintKey.currentContext?.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) return renderObj.size;
    return Size.zero;
  }

  /// The image <-> canvas mapping for the active capture as it is laid out
  /// right now, or null when nothing can be mapped (nothing decoded yet, the
  /// decode belongs to a different file, or a canvas that has not been laid
  /// out yet).
  ///
  /// The image size comes from the decoded bitmap the editor is actually
  /// showing, never from [CaptureItem.width]/[CaptureItem.height]. The
  /// recorded dimensions are a persisted copy that any operation rewriting the
  /// file can leave behind — undo after a crop restores the pre-crop bitmap
  /// without restoring the row — and a projection built from a stale size
  /// silently rescales every later edit. Reading the decode makes staleness
  /// impossible instead of merely unlikely, and keeps this in exact agreement
  /// with `EditorCanvas`, which projects through the same bitmap.
  CanvasProjection? get _activeProjection {
    final capture = _activeCapture;
    final decoded = _decodedImage;
    // The path check rejects a decode left over from a capture the user has
    // since switched away from.
    if (capture == null ||
        decoded == null ||
        decoded.path != capture.filePath) {
      return null;
    }
    final projection = CanvasProjection(
      imageSize: decoded.size,
      canvasSize: _canvasSize,
    );
    return projection.isValid ? projection : null;
  }

  /// Native pixel size of the bitmap the editor canvas currently has decoded,
  /// tagged with the file it came from. Reported by [EditorCanvas] every time
  /// it (re)loads, which covers capture switches and every `_imageRevision`
  /// bump — crop, flatten, undo, redo and flood fill alike.
  void _handleImageSizeResolved(String imagePath, Size imageSize) {
    if (imageSize.isEmpty) return;
    if (_decodedImage?.path == imagePath && _decodedImage?.size == imageSize) {
      return;
    }

    final capture = _activeCapture;
    // The file on disk is the authority, so a recorded size that disagrees
    // with it is repaired here rather than left to rot. This is what makes an
    // undo that restores a pre-crop bitmap also restore the recorded row.
    final isActive = capture != null && capture.filePath == imagePath;
    final needsRepair =
        isActive &&
        (capture.width != imageSize.width.round() ||
            capture.height != imageSize.height.round());

    _mutate(() {
      _decodedImage = (path: imagePath, size: imageSize);
      if (needsRepair) {
        _activeCapture = capture.copyWith(
          width: imageSize.width.round(),
          height: imageSize.height.round(),
        );
      }
    });

    if (needsRepair) _syncCurrentCaptureAnnotations();
  }

  /// True when the active capture's annotations are still pre-v4 viewport
  /// numbers, i.e. its post-frame conversion has not run (or could not run,
  /// because the canvas was not laid out yet).
  ///
  /// Everything that burns markup into the bitmap — export, flatten, crop —
  /// treats `_annotations` as image pixels and would place every mark at the
  /// wrong coordinates and weight. Flatten and crop rewrite the capture file,
  /// so that mistake is not recoverable. Refuse loudly, matching the
  /// "the editor is not ready" contract the export and crop paths already use
  /// for a degenerate canvas.
  bool _blockedByPendingConversion(String action) {
    if (!(_activeCapture?.annotationsNeedConversion ?? false)) return false;
    _showToast(
      'Cannot $action yet: this capture is still being upgraded. '
      'Try again in a moment.',
    );
    return true;
  }

  /// Writes [bytes] over the active capture's file and evicts that file's
  /// cached bitmap so the gallery thumbnail re-reads it.
  ///
  /// Deliberately *not* a global `imageCache.clear()`: that forced every
  /// thumbnail in the gallery to re-decode at full resolution on every crop,
  /// flatten, fill and undo — the app-wide flicker. The editor canvas itself
  /// no longer reads through the image cache at all (it decodes and swaps its
  /// own `ui.Image`), so the targeted evict is all that is needed.
  /// [targetPath] is passed in rather than read from `_activeCapture` because
  /// every caller reaches this after several awaits, by which point the
  /// selection may have moved on — writing into whatever is selected *now*
  /// would rewrite the wrong capture's file.
  Future<void> _replaceActiveImageBytes(
    Uint8List bytes, {
    required String targetPath,
  }) async {
    await File(targetPath).writeAsBytes(bytes);
    await evictImageFileFromCaches(targetPath);
  }

  Future<void> _handleFlattenCanvas() async {
    final capture = _activeCapture;
    if (capture == null) {
      _showToast('No screenshot to flatten!');
      return;
    }
    if (_annotations.isEmpty) {
      _showToast('No annotations to flatten!');
      return;
    }
    // Before the undo push, not after: flatten rewrites the capture file, and
    // an aborted flatten should leave no orphan undo entry behind.
    if (_blockedByPendingConversion('flatten')) return;

    await _runBusy('Flattening\u2026', () async {
      // Render before the undo push, not after: rendering does not touch the
      // file, and pushing first left an orphan checkpoint behind whenever the
      // render came back null — an undo step that restores exactly what is
      // already on screen.
      final bytes = await _renderAnnotatedBytes();
      if (bytes == null) {
        _showToast('Failed to flatten canvas');
        return;
      }

      // The render above can take seconds on a large capture. Anything that
      // changed the selection in the meantime makes this flatten meaningless.
      if (!mounted || _activeCapture?.id != capture.id) return;

      await _pushUndoState(captureImage: true);
      await _replaceActiveImageBytes(bytes, targetPath: capture.filePath);

      // Gene - Dec, 8, 2026: keep stored capture dimensions aligned after flatten in case overhanging patches grew the output
      final dims = await ImageHeaderParser.readDimensions(capture.filePath);
      if (!mounted || _activeCapture?.id != capture.id) return;
      _mutate(() {
        _bumpImageRevision();
        _annotations = [];
        // Gene - Dec, 26, 2026: clear selection IDs on flatten
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _stepCounter = 1;
        // Gene - Dec, 26, 2026: clear stale OCR text after flattening annotations into bitmap
        // Old implementation:
        // if (dims != null && dims.width > 0 && dims.height > 0) {
        //   _decodedImage = (
        //     path: capture.filePath,
        //     size: Size(dims.width.toDouble(), dims.height.toDouble()),
        //   );
        //   _activeCapture = capture.copyWith(
        //     width: dims.width,
        //     height: dims.height,
        //   );
        // }
        if (dims != null && dims.width > 0 && dims.height > 0) {
          _decodedImage = (
            path: capture.filePath,
            size: Size(dims.width.toDouble(), dims.height.toDouble()),
          );
          _activeCapture = capture.copyWith(
            width: dims.width,
            height: dims.height,
            ocrText: null,
          );
        } else {
          _activeCapture = capture.copyWith(ocrText: null);
        }
        _clearInMemoryOcrText(capture.id);
      });
      _syncCurrentCaptureAnnotations();
      _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);

      _showToast('Canvas flattened! Annotations baked into image.');
    });
  }

  void _handleSampleColor(Color color) {
    final targetTool =
        _selectedAnnotation?.tool ??
        (_previousToolBeforeEyedropper != CanvasTool.colorPicker &&
                _previousToolBeforeEyedropper != CanvasTool.select
            ? _previousToolBeforeEyedropper
            : CanvasTool.pen);

    _mutate(() {
      final t = _theme;
      final currentProps =
          _toolPropertiesMap[targetTool] ?? ToolProperties(activeColor: t.ink);

      _toolPropertiesMap[targetTool] = currentProps.copyWith(
        activeColor: color,
      );
      _toolPropertiesMap[CanvasTool.colorPicker] =
          (_toolPropertiesMap[CanvasTool.colorPicker] ??
                  ToolProperties(activeColor: t.ink))
              .copyWith(activeColor: color);

      _activeTool = targetTool;

      if (_selectedAnnotationId != null) {
        final idx = _annotations.indexWhere(
          (a) => a.id == _selectedAnnotationId,
        );
        if (idx != -1 && !_annotations[idx].isLocked) {
          _annotations = List<Annotation>.of(_annotations);
          _annotations[idx] = _annotations[idx].copyWith(color: color);
        }
      }
    });

    if (_selectedAnnotationId != null) {
      _syncCurrentCaptureAnnotations();
    }

    _showToast(
      'Sampled colour #${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
    );
  }

  // Gene - Nov, 08, 2026: Accelerated _handleApplyCrop using single-pass GPU RenderService.renderCroppedOrExpandedPng with fallback.
  // Old implementation:
  // Future<void> _handleApplyCrop(Rect cropRect) async {
  //   final capture = _activeCapture;
  //   if (capture == null || !File(capture.filePath).existsSync()) return;
  //   if (_blockedByPendingConversion('crop')) return;
  //
  //   await _runBusy('Cropping\u2026', () async {
  //     try {
  //       final canvasSize = _canvasSize;
  //       final originalBytes = await File(capture.filePath).readAsBytes();
  //       await _pushUndoState(imageBytes: originalBytes);
  //       final sourceBytes = _annotations.isEmpty
  //           ? originalBytes
  //           : (await _renderAnnotatedBytes() ?? originalBytes);
  //       final decoded = await compute(img.decodeImage, sourceBytes);
  //       if (decoded == null) return;
  //       final imageRect = RenderService.imageRectInCanvas(
  //         imageSize: Size(decoded.width.toDouble(), decoded.height.toDouble()),
  //         canvasSize: canvasSize,
  //       );
  //       if (imageRect.isEmpty) {
  //         _showToast('Could not crop: the editor is not ready. Try again.');
  //         return;
  //       }
  //       final scaleX = decoded.width / imageRect.width;
  //       final scaleY = decoded.height / imageRect.height;
  //       final relLeft = cropRect.left - imageRect.left;
  //       final relTop = cropRect.top - imageRect.top;
  //       final relRight = cropRect.right - imageRect.left;
  //       final relBottom = cropRect.bottom - imageRect.top;
  //       if (relRight - relLeft <= 5 || relBottom - relTop <= 5) return;
  //       final targetLeft = (relLeft * scaleX).round();
  //       final targetTop = (relTop * scaleY).round();
  //       final targetWidth = ((relRight - relLeft) * scaleX).round();
  //       final targetHeight = ((relBottom - relTop) * scaleY).round();
  //       final result = ImageOperations.expandOrCropCanvas(
  //         sourceImage: decoded,
  //         targetLeft: targetLeft,
  //         targetTop: targetTop,
  //         targetWidth: targetWidth,
  //         targetHeight: targetHeight,
  //       );
  //       final encoded = await compute(img.encodePng, result);
  //       if (!mounted || _activeCapture?.id != capture.id) return;
  //       await _replaceActiveImageBytes(encoded, targetPath: capture.filePath);
  //       if (!mounted || _activeCapture?.id != capture.id) return;
  //       setState(() {
  //         _bumpImageRevision();
  //         _annotations = [];
  //         _selectedAnnotationId = null;
  //         _activeTool = CanvasTool.select;
  //         _activeCapture = capture.copyWith(
  //           width: result.width,
  //           height: result.height,
  //         );
  //       });
  //       _syncCurrentCaptureAnnotations();
  //       final isExpanded =
  //           targetLeft < 0 ||
  //           targetTop < 0 ||
  //           targetLeft + targetWidth > decoded.width ||
  //           targetTop + targetHeight > decoded.height;
  //       _showToast(
  //         isExpanded
  //             ? 'Canvas expanded to ${result.width} × ${result.height} px (Cmd+Z to undo)'
  //             : 'Cropped to ${result.width} × ${result.height} px (Cmd+Z to undo)',
  //       );
  //     } catch (e) {
  //       debugPrint('SnipSnap crop error: $e');
  //       _showToast('Failed to crop image');
  //     }
  //   });
  // }
  Future<void> _handleApplyCrop(Rect cropRect) async {
    final capture = _activeCapture;
    if (capture == null || !File(capture.filePath).existsSync()) return;
    if (_blockedByPendingConversion('crop')) return;

    await _runBusy('Cropping\u2026', () async {
      try {
        final canvasSize = _canvasSize;
        final originalBytes = await File(capture.filePath).readAsBytes();

        // Push the pre-crop image *and* annotations so a single undo restores both.
        await _pushUndoState(imageBytes: originalBytes);

        // Read dimensions rapidly from header or active decoded size.
        final dims = _decodedImage?.path == capture.filePath
            ? (
                width: _decodedImage!.size.width.round(),
                height: _decodedImage!.size.height.round(),
              )
            : await ImageHeaderParser.readDimensions(capture.filePath);
        if (dims == null || dims.width <= 0 || dims.height <= 0) return;

        final imageRect = RenderService.imageRectInCanvas(
          imageSize: Size(dims.width.toDouble(), dims.height.toDouble()),
          canvasSize: canvasSize,
        );
        if (imageRect.isEmpty) {
          _showToast('Could not crop: the editor is not ready. Try again.');
          return;
        }

        final scaleX = dims.width / imageRect.width;
        final scaleY = dims.height / imageRect.height;

        final relLeft = cropRect.left - imageRect.left;
        final relTop = cropRect.top - imageRect.top;
        final relRight = cropRect.right - imageRect.left;
        final relBottom = cropRect.bottom - imageRect.top;
        if (relRight - relLeft <= 5 || relBottom - relTop <= 5) return;

        final targetLeft = (relLeft * scaleX).round();
        final targetTop = (relTop * scaleY).round();
        final targetWidth = ((relRight - relLeft) * scaleX).round();
        final targetHeight = ((relBottom - relTop) * scaleY).round();

        // Single-pass GPU crop/expand + annotation bake via RenderService:
        final gpuCropped = await RenderService.renderCroppedOrExpandedPng(
          imagePath: capture.filePath,
          annotations: _annotations,
          canvasSize: canvasSize,
          cropRectInCanvas: cropRect,
        );

        Uint8List encoded;
        int finalWidth = targetWidth;
        int finalHeight = targetHeight;

        if (gpuCropped != null) {
          encoded = gpuCropped.bytes;
          finalWidth = gpuCropped.width;
          finalHeight = gpuCropped.height;
        } else {
          // Fallback to CPU path if GPU pass returned null:
          final sourceBytes = _annotations.isEmpty
              ? originalBytes
              : (await _renderAnnotatedBytes() ?? originalBytes);
          final decoded = await compute(img.decodeImage, sourceBytes);
          if (decoded == null) return;
          final result = ImageOperations.expandOrCropCanvas(
            sourceImage: decoded,
            targetLeft: targetLeft,
            targetTop: targetTop,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
          );
          finalWidth = result.width;
          finalHeight = result.height;
          encoded = await compute(
            (img.Image im) => Uint8List.fromList(img.encodePng(im, level: 1)),
            result,
          );
        }

        if (!mounted || _activeCapture?.id != capture.id) return;
        await _replaceActiveImageBytes(encoded, targetPath: capture.filePath);
        if (!mounted || _activeCapture?.id != capture.id) return;

        _mutate(() {
          _bumpImageRevision();
          _annotations = [];
          // Gene - Dec, 26, 2026: clear multi-select IDs alongside primary selection on crop
          _selectedAnnotationId = null;
          _selectedAnnotationIds = <String>{};
          _activeTool = CanvasTool.select;
          // Gene - Dec, 26, 2026: clear stale OCR text after cropping/expanding bitmap
          // Old implementation:
          // _activeCapture = capture.copyWith(
          //   width: finalWidth,
          //   height: finalHeight,
          // );
          _activeCapture = capture.copyWith(
            width: finalWidth,
            height: finalHeight,
            ocrText: null,
          );
          _clearInMemoryOcrText(capture.id);
        });
        _syncCurrentCaptureAnnotations();
        _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);

        final isExpanded =
            targetLeft < 0 ||
            targetTop < 0 ||
            targetLeft + targetWidth > dims.width ||
            targetTop + targetHeight > dims.height;
        // Gene - Dec, 20, 2026: show the active undo shortcut or Ctrl+Z off macOS
        // _showToast(
        //   isExpanded
        //       ? 'Canvas expanded to $finalWidth × $finalHeight px (Cmd+Z to undo)'
        //       : 'Cropped to $finalWidth × $finalHeight px (Cmd+Z to undo)',
        // );
        final undoLabel =
            _shortcuts[AppShortcutAction.undo]?.toDisplayString() ??
            (Platform.isMacOS ? 'Cmd+Z' : 'Ctrl+Z');
        _showToast(
          isExpanded
              ? 'Canvas expanded to $finalWidth × $finalHeight px ($undoLabel to undo)'
              : 'Cropped to $finalWidth × $finalHeight px ($undoLabel to undo)',
        );
      } catch (e) {
        debugPrint('SnipSnap crop error: $e');
        _showToast('Failed to crop image');
      }
    });
  }

  void _handlePerformCanvasFill(Offset pos) {
    _handleActiveBitmapMutated();
  }

  void _handleActiveBitmapMutated() {
    final capture = _activeCapture;
    _mutate(() {
      _bumpImageRevision();
      if (capture != null) {
        _clearInMemoryOcrText(capture.id);
      }
    });
    if (capture != null) {
      _invalidateCaptureOcr(capture.id, refreshedItem: _activeCapture);
    }
  }
}
