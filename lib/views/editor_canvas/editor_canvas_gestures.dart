part of '../editor_canvas.dart';

// Gene - Dec, 26, 2026: extracted selection, gesture, inline text, keyboard, and cursor methods from editor_canvas.dart

extension _EditorCanvasGestures on EditorCanvasState {
  void _ensureCropRectInitialized() {
    if (widget.activeTool != CanvasTool.crop || _activeCropRect != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _activeCropRect != null) return;
      // Default the crop box to the image itself rather than the whole
      // viewport, so the first drag never includes empty letterbox area.
      //
      // `_imageRect` falls back to the whole canvas while the bitmap is still
      // decoding, which is exactly the letterbox-inclusive box this is meant
      // to avoid — pick the crop tool quickly enough and applying it padded
      // the capture with transparent bars instead of cropping it. Wait for the
      // decode instead; `_loadBaseImage`'s setState reruns this through build.
      if (_baseImage == null) return;
      final rect = _imageRect;
      if (rect.width > 0 && rect.height > 0) {
        _mutate(() {
          _activeCropRect = rect;
          _cropRectIsPristine = true;
        });
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Modifier keys
  // ---------------------------------------------------------------------------

  bool get _isShiftDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.shiftLeft) ||
        keys.contains(LogicalKeyboardKey.shiftRight);
  }

  bool get _isAltDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.altLeft) ||
        keys.contains(LogicalKeyboardKey.altRight);
  }

  bool get _isCommandDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.metaLeft) ||
        keys.contains(LogicalKeyboardKey.metaRight) ||
        keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight);
  }

  /// Shift-constrains the crop drag to a square. Every other tool's shift
  /// behaviour now lives in its `ToolHandler`; crop is the one drag the canvas
  /// still owns outright, because the same rect is also manipulated by the
  /// crop handles.
  // Gene - Dec, 26, 2026: delegate crop endpoint constraint to canvas_geometry_ops.dart
  // Offset _constrainCropEndPoint(Offset start, Offset end) {
  //   if (!_isShiftDown) return end;
  //   final dx = end.dx - start.dx;
  //   final dy = end.dy - start.dy;
  //   final size = math.max(dx.abs(), dy.abs());
  //   return Offset(
  //     start.dx + (dx.isNegative ? -size : size),
  //     start.dy + (dy.isNegative ? -size : size),
  //   );
  // }
  Offset _constrainCropEndPoint(Offset start, Offset end) =>
      constrainCropEndPoint(start, end, shiftDown: _isShiftDown);

  // ---------------------------------------------------------------------------
  // Selection helpers
  // ---------------------------------------------------------------------------

  // Gene - Dec, 26, 2026: filter selectable IDs, sync multi-select state, and ignore hidden/locked items
  bool _isIdSelectable(String id, {List<Annotation> extraAllowed = const []}) {
    for (final a in _sourceAnnotations) {
      if (a.id == id) return !a.isHidden && !a.isLocked;
    }
    for (final a in extraAllowed) {
      if (a.id == id) return !a.isHidden && !a.isLocked;
    }
    return false;
  }

  Set<String> _filterSelectableIds(
    Iterable<String> ids, {
    List<Annotation> extraAllowed = const [],
  }) {
    final out = <String>{};
    for (final id in ids) {
      if (_isIdSelectable(id, extraAllowed: extraAllowed)) {
        out.add(id);
      }
    }
    return out;
  }

  List<Annotation> get _selectedCanvasAnnotations {
    if (_selectedAnnotationIds.isEmpty) return const [];
    return _canvasAnnotations
        .where(
          (a) =>
              !a.isHidden &&
              !a.isLocked &&
              _selectedAnnotationIds.contains(a.id),
        )
        .toList();
  }

  void _setSelection(
    Set<String> ids, {
    String? primary,
    List<Annotation> extraAllowed = const [],
    bool notifySingle = true,
  }) {
    final filtered = _filterSelectableIds(ids, extraAllowed: extraAllowed);
    final nextPrimary = (primary != null && filtered.contains(primary))
        ? primary
        : (filtered.isNotEmpty ? filtered.last : null);
    _mutate(() {
      _selectedAnnotationIds = filtered;
      _selectedAnnotationId = nextPrimary;
    });
    widget.onSelectedAnnotationIdsChanged?.call(
      Set<String>.unmodifiable(_selectedAnnotationIds),
    );
    if (!notifySingle) return;
    Annotation? primaryAnn;
    if (nextPrimary != null) {
      for (final a in _canvasAnnotations) {
        if (a.id == nextPrimary) {
          primaryAnn = a;
          break;
        }
      }
      if (primaryAnn == null) {
        for (final a in extraAllowed) {
          if (a.id == nextPrimary) {
            primaryAnn = a;
            break;
          }
        }
      }
    }
    _notifySelectAnnotation(primaryAnn);
  }

  /// The selected annotation **in canvas space** — every caller (handle
  /// hit-testing, nudging, rotation, the selection chrome) works in canvas
  /// coordinates, and `_replaceAnnotation` converts back on the way out.
  // Old:
  // Annotation? get _selectedAnnotation {
  //   if (_selectedAnnotationId == null) return null;
  //   for (final a in _canvasAnnotations) {
  //     if (a.id == _selectedAnnotationId) return a;
  //   }
  //   return null;
  // }
  Annotation? get _selectedAnnotation {
    if (_selectedAnnotationId == null) return null;
    for (final a in _canvasAnnotations) {
      if (a.id == _selectedAnnotationId && !a.isHidden && !a.isLocked) {
        return a;
      }
    }
    return null;
  }

  // Gene - Dec, 26, 2026: delegate annotation handle hit-testing to canvas_geometry_ops.dart
  AnnHandle _hitTestAnnotationHandles(Offset pos, Annotation ann) =>
      hitTestAnnotationHandles(pos, ann, viewScale: _viewScale);

  /// Gate for every write that crosses canvas space into the parent's
  /// image-pixel storage.
  ///
  /// An invalid projection cannot map anything. Passing the annotation through
  /// unmapped would hand the parent raw canvas coordinates, which are then
  /// persisted and stamped `coordSpace: imagePixels` — wrong numbers, wrong
  /// scalars, no error, and no discriminator left to recover them. Refusing is
  /// the same choice every other boundary on this path already makes
  /// (`Annotation.withCanvasSpaceScalars`, `onExtractText`,
  /// `_insertExtractedText`).
  ///
  /// `_projection` is invalid whenever `_baseImage` is null, and `build()`
  /// puts the live gesture detector on screen as soon as the file exists. In
  /// the normal case that window is the handful of frames before the decode
  /// lands, and a stroke started that early simply does not stick. The state
  /// that actually matters is a decode that never succeeds (corrupt or
  /// unsupported file), where the canvas stays interactive forever — which is
  /// exactly why the refusal has to be audible rather than silent.
  bool _canPlaceWrite(CanvasProjection p) {
    if (p.isValid) return true;
    _reportUnplaceableEdit();
    return false;
  }

  /// Tells the parent a write was dropped, at most once every few seconds.
  /// A drag fires `_replaceAnnotation(live: true)` on every pointer move, so
  /// an unthrottled report would replace the toast hundreds of times a second.
  void _reportUnplaceableEdit() {
    final now = DateTime.now();
    final last = _lastUnplaceableReport;
    if (last != null && now.difference(last) < const Duration(seconds: 3)) {
      return;
    }
    _lastUnplaceableReport = now;
    widget.onEditUnplaceable?.call();
  }

  /// Writes [updated] — a **canvas-space** annotation — back to the parent,
  /// which stores image pixels.
  void _replaceAnnotation(Annotation updated, {required bool live}) {
    if (widget.onAnnotationsLiveUpdated == null &&
        widget.onAnnotationsUpdated == null) {
      return;
    }
    final source = _sourceAnnotations;
    final index = source.indexWhere((a) => a.id == updated.id);
    if (index == -1) return;
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    final list = List<Annotation>.from(source);
    list[index] = updated.mappedToImageSpace(p);

    if (live) {
      // Held here and painted from `_sourceAnnotations`; the parent is told at
      // gesture end by `_flushLiveAnnotations`.
      _mutate(() => _liveAnnotations = list);
      return;
    }
    _liveAnnotations = null;
    widget.onAnnotationsUpdated?.call(list);
  }

  /// Hands a newly drawn **canvas-space** annotation to the parent in image
  /// pixels.
  void _emitAnnotation(Annotation canvasSpaceAnnotation) {
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    widget.onAnnotationAdded(canvasSpaceAnnotation.mappedToImageSpace(p));
  }

  /// Records the pre-gesture state so the whole gesture collapses into a single
  /// undo step.
  void _pushHistoryCheckpoint() {
    widget.onAnnotationsUpdated?.call(
      List<Annotation>.from(widget.annotations),
    );
  }

  // Gene - Dec, 26, 2026: batch-update multiple canvas-space annotations in one list pass
  void _replaceAnnotationsGroup(
    Map<String, Annotation> updatedById, {
    required bool live,
    List<SnapGuideLine>? snapGuides,
  }) {
    if (updatedById.isEmpty) return;
    if (widget.onAnnotationsLiveUpdated == null &&
        widget.onAnnotationsUpdated == null) {
      return;
    }
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    final source = _sourceAnnotations;
    final list = List<Annotation>.from(source);
    var changed = false;
    for (int i = 0; i < list.length; i++) {
      final existing = list[i];
      if (existing.isHidden || existing.isLocked) continue;
      final updated = updatedById[existing.id];
      if (updated != null) {
        list[i] = updated.mappedToImageSpace(p);
        changed = true;
      }
    }
    if (!changed) return;
    if (live) {
      _mutate(() {
        _liveAnnotations = list;
        if (snapGuides != null) {
          _activeSnapGuides = snapGuides;
        }
      });
      return;
    }
    _liveAnnotations = null;
    if (snapGuides != null) {
      _activeSnapGuides = snapGuides;
    }
    widget.onAnnotationsUpdated?.call(list);
  }

  // Gene - Nov, 23, 2026: Delegate canvas delete & z-order to parent when wired (ensuring step-marker resequencing & undo) and fix keyboard nudge persistence.
  // Gene - Dec, 26, 2026: support group delete, duplicate, and nudge while skipping hidden and locked items
  // Old:
  // void _deleteSelectedAnnotation() {
  //   if (_selectedAnnotationId == null) return;
  //   if (widget.onDeleteSelected != null) {
  //     setState(() => _selectedAnnotationId = null);
  //     widget.onDeleteSelected!();
  //     return;
  //   }
  //   if (widget.onAnnotationsUpdated == null) return;
  //   final updated = widget.annotations
  //       .where((a) => a.id != _selectedAnnotationId)
  //       .toList();
  //   setState(() => _selectedAnnotationId = null);
  //   widget.onSelectAnnotation?.call(null);
  //   widget.onAnnotationsUpdated!(updated);
  // }
  void _deleteSelectedAnnotation() {
    final idsToDelete = _selectedAnnotationIds
        .where((id) => _isIdSelectable(id))
        .toSet();
    if (idsToDelete.isEmpty &&
        _selectedAnnotationId != null &&
        _isIdSelectable(_selectedAnnotationId!)) {
      idsToDelete.add(_selectedAnnotationId!);
    }
    if (idsToDelete.isEmpty) return;

    // Gene - Dec, 26, 2026: route multi-delete through onDeleteSelected so MainScreen resequences step markers
    // Old:
    // if (idsToDelete.length == 1 && widget.onDeleteSelected != null) {
    //   _setSelection(const <String>{}, notifySingle: false);
    //   widget.onDeleteSelected!();
    //   return;
    // }
    // if (widget.onAnnotationsUpdated == null) {
    //   if (widget.onDeleteSelected != null) {
    //     _setSelection(const <String>{}, notifySingle: false);
    //     widget.onDeleteSelected!();
    //   }
    //   return;
    // }
    if (widget.onDeleteSelected != null) {
      widget.onDeleteSelected!();
      if (mounted) {
        _setSelection(const <String>{}, notifySingle: false);
      }
      return;
    }
    if (widget.onAnnotationsUpdated == null) {
      return;
    }
    final updated = widget.annotations
        .where((a) => a.isHidden || a.isLocked || !idsToDelete.contains(a.id))
        .toList();
    _setSelection(const <String>{});
    widget.onAnnotationsUpdated!(updated);
  }

  void _bringSelectedToFront() {
    if (_selectedAnnotationId == null) return;
    if (widget.onBringToFront != null) {
      widget.onBringToFront!();
      return;
    }
    if (widget.onAnnotationsUpdated == null) return;
    final idx = widget.annotations.indexWhere(
      (a) => a.id == _selectedAnnotationId,
    );
    if (idx == -1 || idx == widget.annotations.length - 1) return;
    final reordered = List<Annotation>.of(widget.annotations);
    final item = reordered.removeAt(idx);
    reordered.add(item);
    widget.onAnnotationsUpdated!(reordered);
  }

  void _sendSelectedToBack() {
    if (_selectedAnnotationId == null) return;
    if (widget.onSendToBack != null) {
      widget.onSendToBack!();
      return;
    }
    if (widget.onAnnotationsUpdated == null) return;
    final idx = widget.annotations.indexWhere(
      (a) => a.id == _selectedAnnotationId,
    );
    if (idx <= 0) return;
    final reordered = List<Annotation>.of(widget.annotations);
    final item = reordered.removeAt(idx);
    reordered.insert(0, item);
    widget.onAnnotationsUpdated!(reordered);
  }

  void _straightenSelectedArrow() {
    final ann = _selectedAnnotation;
    if (ann == null ||
        ann.tool != CanvasTool.arrow ||
        ann.controlPoint == null) {
      return;
    }
    _replaceAnnotation(ann.copyWith(controlPoint: null), live: false);
  }

  void _resetSelectedRotation() {
    final ann = _selectedAnnotation;
    if (ann == null || ann.rotation == 0.0) return;
    _replaceAnnotation(ann.copyWith(rotation: 0.0), live: false);
  }

  // Old:
  // void _duplicateSelectedAnnotation() {
  //   final ann = _selectedAnnotation;
  //   if (ann == null) return;
  //   // Gene - Nov, 20, 2026: Scale duplicate offset and selection scalar reporting by 1 / _viewScale.
  //   // Old: const offset = Offset(16, 16);
  //   final step = 20.0 / _viewScale;
  //   final offset = Offset(step, step);
  //   final clone = ann.translated(offset).copyWith(id: _uuid.v4());
  //   _emitAnnotation(clone);
  //   setState(() => _selectedAnnotationId = clone.id);
  //   // Old: widget.onSelectAnnotation?.call(clone);
  //   _notifySelectAnnotation(clone);
  // }
  //
  // void _nudgeSelectedAnnotation(Offset delta) {
  //   final ann = _selectedAnnotation;
  //   if (ann == null) return;
  //   // Old:
  //   // _pushHistoryCheckpoint();
  //   // _replaceAnnotation(ann.translated(delta), live: true);
  //   _replaceAnnotation(ann.translated(delta), live: false);
  // }
  void _duplicateSelectedAnnotation() {
    final targets = _selectedCanvasAnnotations;
    if (targets.isEmpty) {
      final ann = _selectedAnnotation;
      if (ann == null) return;
      final step = 20.0 / _viewScale;
      final clone = ann.translated(Offset(step, step)).copyWith(id: _uuid.v4());
      _emitAnnotation(clone);
      _setSelection({clone.id}, primary: clone.id, extraAllowed: [clone]);
      return;
    }
    if (targets.length == 1) {
      final ann = targets.first;
      final step = 20.0 / _viewScale;
      final clone = ann.translated(Offset(step, step)).copyWith(id: _uuid.v4());
      _emitAnnotation(clone);
      _setSelection({clone.id}, primary: clone.id, extraAllowed: [clone]);
      return;
    }
    if (widget.onAnnotationsUpdated == null) return;
    final p = _projection;
    if (!_canPlaceWrite(p)) return;
    final step = 16.0 / _viewScale;
    final offset = Offset(step, step);
    final clonesCanvas = targets
        .map((a) => a.translated(offset).copyWith(id: _uuid.v4()))
        .toList();
    final clonesImage = clonesCanvas
        .map((a) => a.mappedToImageSpace(p))
        .toList();
    widget.onAnnotationsUpdated!([...widget.annotations, ...clonesImage]);
    final cloneIds = clonesCanvas.map((a) => a.id).toSet();
    _setSelection(
      cloneIds,
      primary: clonesCanvas.last.id,
      extraAllowed: clonesCanvas,
    );
  }

  void _nudgeSelectedAnnotation(Offset delta) {
    final targets = _selectedCanvasAnnotations;
    if (targets.isEmpty) {
      final ann = _selectedAnnotation;
      if (ann == null) return;
      _replaceAnnotation(ann.translated(delta), live: false);
      return;
    }
    if (targets.length == 1) {
      _replaceAnnotation(targets.first.translated(delta), live: false);
      return;
    }
    final updatedById = <String, Annotation>{
      for (final a in targets) a.id: a.translated(delta),
    };
    _replaceAnnotationsGroup(updatedById, live: false);
  }

  // ---------------------------------------------------------------------------
  // Crop geometry
  // ---------------------------------------------------------------------------

  /// Which part of [cropRect] sits under [pos] — a corner, an edge, its body,
  /// or nothing.
  ///
  /// The grab bands shrink with the rect instead of staying a flat 18px. At
  /// that fixed size anything under about 72px square was *entirely* edge:
  /// marquee a short word to cut it and there was no interior left to grab, so
  /// the one thing you could not do with the selection was move it. Each band
  /// is capped at a quarter of the side it runs along, which leaves at least
  /// half the rect draggable at every size, and the cap only binds on small
  /// rects — a comfortable selection keeps the full 18px.
  // Gene - Dec, 26, 2026: moved geometry and resize math to editor_canvas/canvas_geometry_ops.dart
  CropHandle _hitTestCropRect(Offset pos, Rect cropRect) =>
      hitTestCropRect(pos, cropRect, viewScale: _viewScale);

  void _updateCropRect(Offset totalDelta) {
    final origin = _cropOrigin;
    if (origin == null) return;
    _cropRectIsPristine = false;
    if (_currentCropHandle == CropHandle.none) return;
    final next = computeUpdatedCropRect(
      startRect: origin,
      handle: _currentCropHandle,
      totalDelta: totalDelta,
      viewScale: _viewScale,
    );
    _mutate(() => _activeCropRect = next);
  }

  Annotation _resizeAnnotation(
    Annotation origin,
    AnnHandle handle,
    Offset totalDelta,
  ) => resizeAnnotation(
    origin,
    handle,
    totalDelta,
    viewScale: _viewScale,
    shiftDown: _isShiftDown,
  );

  // ---------------------------------------------------------------------------
  // Gestures
  // ---------------------------------------------------------------------------

  /// Builds the annotation for the inline text editor.
  ///
  /// Still here after the handlers took over drawing because `TextToolHandler`
  /// only raises the prompt — the annotation cannot exist until the user has
  /// typed something, which happens in `_commitInlineText`, long after the
  /// gesture ended.
  Annotation _buildAnnotationForTool(CanvasTool tool, Offset pos) {
    // Gene - Nov, 20, 2026: Scale inline-text scalar properties by 1 / _viewScale so newly typed text matches screen size when zoomed.
    final s = _viewScale;
    return Annotation(
      id: _uuid.v4(),
      tool: tool,
      color: widget.activeColor,
      backgroundColor: widget.textBackgroundColor,
      fillColor: widget.fillColor,
      // Old:
      // strokeWidth: widget.strokeWidth,
      // opacity: widget.opacity,
      // fontSize: widget.fontSize,
      // fill: widget.isFilled,
      // borderRadius: widget.borderRadius,
      // shapeKind: widget.shapeKind,
      // lineStyle: widget.lineStyle,
      // blurType: widget.blurType,
      // blurStrength: widget.blurStrength,
      strokeWidth: widget.strokeWidth / s,
      opacity: widget.opacity,
      fontSize: widget.fontSize / s,
      fill: widget.isFilled,
      borderRadius: widget.borderRadius / s,
      shapeKind: widget.shapeKind,
      lineStyle: widget.lineStyle,
      blurType: widget.blurType,
      blurStrength: widget.blurStrength / s,
      hasShadow: widget.hasShadow,
      isDoubleArrow: widget.isDoubleArrow,
      startPoint: pos,
      // Gene - Dec, 26, 2026: use freehandCanvasTools from canvas_geometry_ops.dart
      // endPoint: _freehandTools.contains(tool) ? null : pos,
      // points: _freehandTools.contains(tool) ? [pos] : const [],
      endPoint: freehandCanvasTools.contains(tool) ? null : pos,
      points: freehandCanvasTools.contains(tool) ? [pos] : const [],
    );
  }

  // Gene - Dec, 26, 2026: snapshot selected unlocked annotations and union bounds before dragging
  void _beginAnnotationDrag(Annotation primaryHit) {
    _pushHistoryCheckpoint();
    final selectable = _canvasAnnotations
        .where(
          (a) =>
              !a.isHidden &&
              !a.isLocked &&
              _selectedAnnotationIds.contains(a.id),
        )
        .toList();
    final origins = <String, Annotation>{for (final a in selectable) a.id: a};
    if (origins.isEmpty && !primaryHit.isHidden && !primaryHit.isLocked) {
      origins[primaryHit.id] = primaryHit;
    }
    Rect? unionBounds;
    for (final a in origins.values) {
      final b = AnnotationRenderer.boundingRect(a);
      if (b == Rect.zero || b.isEmpty) continue;
      unionBounds = unionBounds == null ? b : unionBounds.expandToInclude(b);
    }
    _mutate(() {
      _gestureOrigin = primaryHit;
      _groupDragOrigins = origins;
      _groupDragOriginUnionBounds = unionBounds;
      _activeSnapGuides = const [];
      _isDraggingAnnotation = true;
      _currentAnnHandle = AnnHandle.body;
    });
  }

  void _onPanStart(DragStartDetails details) {
    if (widget.imagePath == null) return;
    _focusNode.requestFocus();
    final pos = details.localPosition;
    _gestureStartPos = pos;

    // Space held: drag moves the viewport rather than drawing on it. Checked
    // before every tool branch so it works from whichever tool is selected,
    // and it is the only way to reach an off-centre area with a mouse that has
    // no scroll wheel.
    if (_isPanModifierDown || _isMiddleMousePanning) {
      _isPanningView = true;
      return;
    }

    // The OCR tool only ever reads. Letting it fall through to the shared
    // fallbacks below would let a drag grab the annotation sitting on top of
    // the very text the user is trying to extract, and move it instead.
    if (widget.activeTool == CanvasTool.ocr) {
      _mutate(() {
        _selectedAnnotationId = null;
        _drawStart = pos;
        _ocrRegion = Rect.fromPoints(pos, pos);
      });
      _toolHandler.onPanStart(details, pos);
      return;
    }

    if (widget.activeTool == CanvasTool.crop) {
      if (_activeCropRect != null) {
        final handle = _hitTestCropRect(pos, _activeCropRect!);
        // An interior press on the untouched default box draws a new region
        // rather than dragging the default around — see `_cropRectIsPristine`.
        // Handles are unaffected, so expanding outward from the default still
        // works on the first gesture.
        final isPristineBodyDrag =
            handle == CropHandle.move && _cropRectIsPristine;
        if (handle != CropHandle.none && !isPristineBodyDrag) {
          _mutate(() {
            _isDraggingCrop = true;
            _currentCropHandle = handle;
            _cropOrigin = _activeCropRect;
            _cropRectIsPristine = false;
          });
          return;
        }
      }
      _mutate(() {
        _selectedAnnotationId = null;
        _drawStart = pos;
        _activeCropRect = Rect.fromPoints(pos, pos);
        _cropRectIsPristine = false;
      });
      return;
    }

    if (_activeCropRect != null) {
      final handle = _hitTestCropRect(pos, _activeCropRect!);
      if (handle != CropHandle.none) {
        _mutate(() {
          _isDraggingCrop = true;
          _currentCropHandle = handle;
          _cropOrigin = _activeCropRect;
        });
        return;
      }
    }

    // Transform the current selection when one of its handles is grabbed.
    //
    // Ahead of every per-tool branch, because the Select tool's own workflow
    // below returns unconditionally: with Select active — the tool anyone would
    // reach for to resize something — the handles were unreachable, and
    // grabbing a corner fell through to `hitTestAnnotation`'s bounding-box
    // fallback and *moved* the annotation instead of resizing it.
    //
    // A live floating selection outranks it: those two selections are mutually
    // exclusive in practice, and the marquee's own handles share this space.
    // Gene - Dec, 26, 2026: skip single-annotation handles while multiple items are selected and support magnifierTarget
    // Old:
    // final selected = _floatingSelectionRect == null
    //     ? _selectedAnnotation
    //     : null;
    final selected =
        (_floatingSelectionRect == null && _selectedAnnotationIds.length <= 1)
        ? _selectedAnnotation
        : null;
    if (selected != null) {
      final handle = _hitTestAnnotationHandles(pos, selected);
      if (handle != AnnHandle.none && handle != AnnHandle.body) {
        _pushHistoryCheckpoint();
        // Gene - Nov, 23, 2026: Bake any legacy rotation into endpoints when grabbing linear endpoint/curve handles.
        var origin = selected;
        if ((handle == AnnHandle.startPoint ||
                handle == AnnHandle.endPoint ||
                handle == AnnHandle.curve) &&
            origin.rotation != 0.0 &&
            origin.startPoint != null &&
            origin.endPoint != null) {
          origin = origin.copyWith(
            startPoint: AnnotationRenderer.toCanvasSpace(
              origin,
              origin.startPoint!,
            ),
            endPoint: AnnotationRenderer.toCanvasSpace(
              origin,
              origin.endPoint!,
            ),
            controlPoint: origin.controlPoint == null
                ? null
                : AnnotationRenderer.toCanvasSpace(
                    origin,
                    origin.controlPoint!,
                  ),
            rotation: 0.0,
          );
        }
        _mutate(() {
          // Old: _gestureOrigin = selected;
          _gestureOrigin = origin;
          _isDraggingAnnotation = false;
          _isRotatingAnnotation = handle == AnnHandle.rotate;
          _isResizingAnnotation =
              !_isRotatingAnnotation &&
              handle != AnnHandle.curve &&
              handle != AnnHandle.magnifierTarget;
          _currentAnnHandle = handle;
        });
        return;
      }
    }

    // Selection tool workflow
    if (widget.activeTool == CanvasTool.select) {
      // 1. If clicking active floating selection handle or body
      if (_floatingSelectionRect != null) {
        final handle = _hitTestCropRect(pos, _floatingSelectionRect!);
        if (handle != CropHandle.none) {
          if (!_hasExtractedSelection) {
            _extractFloatingSelection();
          }
          _mutate(() {
            _isDraggingSelection = true;
            _currentSelectionHandle = handle;
            _selectionGestureOriginRect = _floatingSelectionRect;
          });
          return;
        } else {
          // Clicked outside floating selection -> commit it!
          _commitFloatingSelection();
        }
      }

      // 2. Check if an existing annotation was grabbed
      // Gene - Dec, 26, 2026: preserve group selection when dragging a selected member and route Shift+Drag on empty space to multi-select marquee
      // Old:
      // final hit = hitTestAnnotation(pos);
      // if (hit != null) {
      //   _pushHistoryCheckpoint();
      //   setState(() {
      //     _selectedAnnotationId = hit.id;
      //     _gestureOrigin = hit;
      //     _isDraggingAnnotation = true;
      //     _currentAnnHandle = _AnnHandle.body;
      //   });
      //   // Gene - Nov, 20, 2026: Report screen-space scalars via _notifySelectAnnotation so sliders match screen size.
      //   // Old: widget.onSelectAnnotation?.call(hit);
      //   _notifySelectAnnotation(hit);
      //   return;
      // }
      //
      // // 3. Start drag marquee box on image
      // setState(() {
      //   _selectedAnnotationId = null;
      //   _drawStart = pos;
      //   _selectionMarquee = Rect.fromPoints(pos, pos);
      // });
      // widget.onSelectAnnotation?.call(null);
      // return;
      final hit = hitTestAnnotation(pos);
      if (hit != null) {
        if (_isShiftDown) {
          if (!_selectedAnnotationIds.contains(hit.id)) {
            _setSelection({..._selectedAnnotationIds, hit.id}, primary: hit.id);
          }
          _beginAnnotationDrag(hit);
        } else if (_selectedAnnotationIds.contains(hit.id) &&
            _selectedAnnotationIds.length >= 2) {
          _beginAnnotationDrag(hit);
        } else {
          _setSelection({hit.id}, primary: hit.id);
          _beginAnnotationDrag(hit);
        }
        return;
      }

      // 3. Shift+Drag on empty canvas starts multi-select marquee; unshifted starts Cut-and-Move.
      if (_isShiftDown) {
        _mutate(() {
          _drawStart = pos;
          _multiSelectMarquee = Rect.fromPoints(pos, pos);
        });
        return;
      }

      _mutate(() {
        _drawStart = pos;
        _selectionMarquee = Rect.fromPoints(pos, pos);
      });
      _setSelection(const <String>{});
      return;
    }

    // Existing items can be grabbed directly with any tool active
    // Old:
    // final hit = hitTestAnnotation(pos);
    // if (hit != null) {
    //   _pushHistoryCheckpoint();
    //   setState(() {
    //     _selectedAnnotationId = hit.id;
    //     _gestureOrigin = hit;
    //     _isDraggingAnnotation = true;
    //     _currentAnnHandle = _AnnHandle.body;
    //   });
    //   // Old: widget.onSelectAnnotation?.call(hit);
    //   _notifySelectAnnotation(hit);
    //   return;
    // }
    //
    // setState(() {
    //   _selectedAnnotationId = null;
    //   _isDraggingAnnotation = false;
    //   _isResizingAnnotation = false;
    //   _isRotatingAnnotation = false;
    //   _currentAnnHandle = _AnnHandle.none;
    //   _gestureOrigin = null;
    // });
    final hit = hitTestAnnotation(pos);
    if (hit != null) {
      if (_selectedAnnotationIds.contains(hit.id) &&
          _selectedAnnotationIds.length >= 2) {
        _beginAnnotationDrag(hit);
      } else {
        _setSelection({hit.id}, primary: hit.id);
        _beginAnnotationDrag(hit);
      }
      return;
    }

    _mutate(() {
      _selectedAnnotationId = null;
      _selectedAnnotationIds = <String>{};
      _isDraggingAnnotation = false;
      _isResizingAnnotation = false;
      _isRotatingAnnotation = false;
      _currentAnnHandle = AnnHandle.none;
      _gestureOrigin = null;
      _groupDragOrigins = const {};
      _groupDragOriginUnionBounds = null;
      _activeSnapGuides = const [];
    });
    widget.onSelectedAnnotationIdsChanged?.call(const <String>{});

    // Click-to-place tools are created on tap-up so a stray drag cannot spawn
    // duplicates. Their handlers do implement `onPanStart`, so the guard has to
    // stay here rather than in the handler.
    if (_tapToPlaceTools.contains(widget.activeTool)) return;

    _drawStart = pos;
    _toolHandler.onPanStart(details, pos);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final pos = details.localPosition;
    final totalDelta = pos - _gestureStartPos;

    if (_isPanningView) {
      // `details.delta` is in the child's coordinate space, which is already
      // divided by the zoom; the viewport translation wants viewport pixels.
      _panBy(
        details.delta * _transformationController.value.getMaxScaleOnAxis(),
      );
      return;
    }

    // OCR produces no annotation, so it would never survive the
    // `_currentAnnotation == null` guard this method ends with.
    if (widget.activeTool == CanvasTool.ocr) {
      if (_drawStart == null) return;
      _mutate(() => _ocrRegion = Rect.fromPoints(_drawStart!, pos));
      _toolHandler.onPanUpdate(details, pos);
      return;
    }

    if (_isDraggingCrop) {
      _updateCropRect(totalDelta);
      return;
    }

    if (_isDraggingSelection && _selectionGestureOriginRect != null) {
      final origin = _selectionGestureOriginRect!;
      if (_currentSelectionHandle == CropHandle.move) {
        _mutate(() {
          _floatingSelectionRect = origin.shift(totalDelta);
        });
      } else {
        double left = origin.left;
        double top = origin.top;
        double right = origin.right;
        double bottom = origin.bottom;
        switch (_currentSelectionHandle) {
          case CropHandle.topLeft:
            left += totalDelta.dx;
            top += totalDelta.dy;
          case CropHandle.topRight:
            right += totalDelta.dx;
            top += totalDelta.dy;
          case CropHandle.bottomLeft:
            left += totalDelta.dx;
            bottom += totalDelta.dy;
          case CropHandle.bottomRight:
            right += totalDelta.dx;
            bottom += totalDelta.dy;
          case CropHandle.top:
            top += totalDelta.dy;
          case CropHandle.bottom:
            bottom += totalDelta.dy;
          case CropHandle.left:
            left += totalDelta.dx;
          case CropHandle.right:
            right += totalDelta.dx;
          default:
        }
        // Gene - Nov, 20, 2026: Scale minimum floating selection extent by 1 / _viewScale.
        // Old: const minSize = 10.0;
        final minSize = 10.0 / _viewScale;
        if (right - left < minSize) {
          if (_currentSelectionHandle == CropHandle.left ||
              _currentSelectionHandle == CropHandle.topLeft ||
              _currentSelectionHandle == CropHandle.bottomLeft) {
            left = right - minSize;
          } else {
            right = left + minSize;
          }
        }
        if (bottom - top < minSize) {
          if (_currentSelectionHandle == CropHandle.top ||
              _currentSelectionHandle == CropHandle.topLeft ||
              _currentSelectionHandle == CropHandle.topRight) {
            top = bottom - minSize;
          } else {
            bottom = top + minSize;
          }
        }
        _mutate(() {
          _floatingSelectionRect = Rect.fromLTRB(left, top, right, bottom);
        });
      }
      return;
    }

    // Gene - Dec, 26, 2026: expand Shift+Drag multi-select marquee separately from Cut-and-Move
    if (widget.activeTool == CanvasTool.select &&
        _multiSelectMarquee != null &&
        _drawStart != null) {
      _mutate(() {
        _multiSelectMarquee = Rect.fromPoints(_drawStart!, pos);
      });
      return;
    }

    if (widget.activeTool == CanvasTool.select && _drawStart != null) {
      _mutate(() {
        _selectionMarquee = Rect.fromPoints(_drawStart!, pos);
      });
      return;
    }

    final origin = _gestureOrigin;

    // Gene - Nov, 23, 2026: Support on-curve apex dragging (with midpoint snap-to-straight), direct linear endpoint dragging (Shift angle snap), and step-badge single-handle scaling.
    // Old:
    // if (_currentAnnHandle == _AnnHandle.curve && origin != null) {
    //   final local = AnnotationRenderer.toLocalSpace(origin, pos);
    //   _replaceAnnotation(origin.copyWith(controlPoint: local), live: true);
    //   return;
    // }
    if (_currentAnnHandle == AnnHandle.curve && origin != null) {
      final local = AnnotationRenderer.toLocalSpace(origin, pos);
      final start = origin.startPoint;
      final end = origin.endPoint;
      if (start != null && end != null) {
        final mid = (start + end) / 2;
        if ((local - mid).distance <= 6.0 / _viewScale) {
          _replaceAnnotation(origin.copyWith(controlPoint: null), live: true);
        } else {
          _replaceAnnotation(
            origin.copyWith(
              controlPoint: AnnotationRenderer.controlPointForApex(
                start,
                end,
                local,
              ),
            ),
            live: true,
          );
        }
      }
      return;
    }

    if ((_currentAnnHandle == AnnHandle.startPoint ||
            _currentAnnHandle == AnnHandle.endPoint) &&
        origin != null &&
        origin.startPoint != null &&
        origin.endPoint != null) {
      final isStart = _currentAnnHandle == AnnHandle.startPoint;
      final anchor = isStart ? origin.endPoint! : origin.startPoint!;
      final oldEnd = isStart ? origin.startPoint! : origin.endPoint!;
      var target = pos;
      if (_isShiftDown) {
        final delta = target - anchor;
        final dist = delta.distance;
        if (dist > 0) {
          final snapAngle = origin.tool == CanvasTool.ruler
              ? math.pi / 4
              : math.pi / 12;
          final snapped =
              (math.atan2(delta.dy, delta.dx) / snapAngle).round() * snapAngle;
          target = anchor + Offset(math.cos(snapped), math.sin(snapped)) * dist;
        }
      }
      final movedDelta = target - oldEnd;
      final nextCp =
          origin.tool == CanvasTool.arrow && origin.controlPoint != null
          ? origin.controlPoint! + movedDelta * 0.5
          : origin.controlPoint;
      _replaceAnnotation(
        origin.copyWith(
          startPoint: isStart ? target : origin.startPoint,
          endPoint: isStart ? origin.endPoint : target,
          controlPoint: nextCp,
          rotation: 0.0,
        ),
        live: true,
      );
      return;
    }

    // Gene - Dec, 26, 2026: drag magnifier target handle clamped within the image rect
    if (_currentAnnHandle == AnnHandle.magnifierTarget && origin != null) {
      final imgRect = _imageRect;
      final clamped = imgRect.isEmpty
          ? pos
          : Offset(
              pos.dx.clamp(imgRect.left, imgRect.right).toDouble(),
              pos.dy.clamp(imgRect.top, imgRect.bottom).toDouble(),
            );
      _replaceAnnotation(origin.copyWith(controlPoint: clamped), live: true);
      return;
    }

    if (_currentAnnHandle == AnnHandle.stepScale &&
        origin != null &&
        origin.startPoint != null) {
      final s = _viewScale;
      final nextRadius = ((pos - origin.startPoint!).distance - 5.0 / s).clamp(
        8.0 / s,
        120.0 / s,
      );
      _replaceAnnotation(origin.copyWith(fontSize: nextRadius), live: true);
      return;
    }

    if (_isRotatingAnnotation && origin != null) {
      final center = AnnotationRenderer.boundingRect(origin).center;
      var angle =
          math.atan2(pos.dy - center.dy, pos.dx - center.dx) + math.pi / 2;
      if (_isShiftDown) {
        const step = math.pi / 12; // snap to 15°
        angle = (angle / step).round() * step;
      }
      _replaceAnnotation(origin.copyWith(rotation: angle), live: true);
      return;
    }

    if (_isResizingAnnotation && origin != null) {
      _replaceAnnotation(
        _resizeAnnotation(origin, _currentAnnHandle, totalDelta),
        live: true,
      );
      return;
    }

    // Gene - Dec, 26, 2026: move single or multi-selected items with live smart snap guides
    // Old:
    // if (_isDraggingAnnotation && origin != null) {
    //   var delta = totalDelta;
    //   if (_isShiftDown) {
    //     // Lock movement to the dominant axis.
    //     delta = delta.dx.abs() > delta.dy.abs()
    //         ? Offset(delta.dx, 0)
    //         : Offset(0, delta.dy);
    //   }
    //   _replaceAnnotation(origin.translated(delta), live: true);
    //   return;
    // }
    if (_isDraggingAnnotation && origin != null) {
      var delta = totalDelta;
      if (_isShiftDown) {
        // Lock movement to the dominant axis.
        delta = delta.dx.abs() > delta.dy.abs()
            ? Offset(delta.dx, 0)
            : Offset(0, delta.dy);
      }
      if (_groupDragOrigins.isNotEmpty && _groupDragOriginUnionBounds != null) {
        final movingBounds = _groupDragOriginUnionBounds!.shift(delta);
        final siblingBounds = <Rect>[];
        for (final ann in _canvasAnnotations) {
          if (ann.isHidden ||
              ann.isLocked ||
              _groupDragOrigins.containsKey(ann.id)) {
            continue;
          }
          final b = AnnotationRenderer.boundingRect(ann);
          if (b != Rect.zero && !b.isEmpty) siblingBounds.add(b);
        }
        final snap = SnapGuideEngine.computeDragSnap(
          movingBounds: movingBounds,
          imageRect: _imageRect,
          siblingBounds: siblingBounds,
          viewScale: _viewScale,
          bypass: _isAltDown,
        );
        final snappedDelta = delta + snap.delta;
        final updatedById = <String, Annotation>{
          for (final entry in _groupDragOrigins.entries)
            entry.key: entry.value.translated(snappedDelta),
        };
        _replaceAnnotationsGroup(
          updatedById,
          live: true,
          snapGuides: snap.guides,
        );
        return;
      }
      _replaceAnnotation(origin.translated(delta), live: true);
      return;
    }

    if (widget.activeTool == CanvasTool.crop && _drawStart != null) {
      final end = _constrainCropEndPoint(_drawStart!, pos);
      _mutate(() {
        _activeCropRect = Rect.fromPoints(_drawStart!, end);
        _cropRectIsPristine = false;
      });
      return;
    }

    // Nothing canvas-owned claimed the gesture: it is a tool drawing.
    if (_currentAnnotation == null || _drawStart == null) return;
    _toolHandler.onPanUpdate(details, pos);
  }

  void _onPanEnd(DragEndDetails details) {
    if (_isPanningView) {
      _isPanningView = false;
      return;
    }
    if (widget.activeTool == CanvasTool.ocr) {
      _toolHandler.onPanEnd(details);
      // `_currentAnnotation` is cleared here for the same reason the tail of
      // this method clears it: switch to OCR *mid-drag* with a single-letter
      // shortcut and this branch is what answers mouse-up, leaving the
      // previous tool's half-drawn preview painting forever.
      _mutate(() {
        _ocrRegion = null;
        _currentAnnotation = null;
      });
      _drawStart = null;
      return;
    }

    if (_isDraggingCrop) {
      _mutate(() {
        _isDraggingCrop = false;
        _currentCropHandle = CropHandle.none;
        _cropOrigin = null;
      });
      return;
    }

    if (_isDraggingSelection) {
      _mutate(() {
        _isDraggingSelection = false;
        _currentSelectionHandle = CropHandle.none;
        _selectionGestureOriginRect = null;
      });
      return;
    }

    // Gene - Dec, 26, 2026: finish Shift+Drag multi-select marquee without triggering Cut-and-Move
    if (widget.activeTool == CanvasTool.select && _multiSelectMarquee != null) {
      final marquee = _multiSelectMarquee!;
      final selectedIds = <String>{};
      for (final ann in _canvasAnnotations) {
        if (ann.isHidden || ann.isLocked) continue;
        final b = AnnotationRenderer.boundingRect(ann);
        if (b != Rect.zero && !b.isEmpty && b.overlaps(marquee)) {
          selectedIds.add(ann.id);
        }
      }
      _mutate(() {
        _multiSelectMarquee = null;
        _drawStart = null;
      });
      _setSelection(selectedIds);
      return;
    }

    if (widget.activeTool == CanvasTool.select && _selectionMarquee != null) {
      final marquee = _selectionMarquee!;
      // Gene - Nov, 20, 2026: Scale marquee minimum threshold by 1 / _viewScale.
      // Old: if (marquee.width >= 5 && marquee.height >= 5) {
      final minMarquee = 5.0 / _viewScale;
      if (marquee.width >= minMarquee && marquee.height >= minMarquee) {
        _mutate(() {
          _floatingSelectionRect = marquee;
          _floatingSelectionOriginRect = marquee;
          _hasExtractedSelection = false;
          _selectionMarquee = null;
          _drawStart = null;
        });
      } else {
        _mutate(() {
          _selectionMarquee = null;
          _drawStart = null;
        });
      }
      return;
    }

    // Gene - Dec, 26, 2026: flush and clear magnifierTarget drag, group drag origins, and snap guides on release
    // Old:
    // if (_isRotatingAnnotation ||
    //     _isResizingAnnotation ||
    //     _isDraggingAnnotation ||
    //     _currentAnnHandle == _AnnHandle.curve) {
    //   final settled = _selectedAnnotation;
    //   _flushLiveAnnotations();
    //   setState(() {
    //     _isRotatingAnnotation = false;
    //     _isResizingAnnotation = false;
    //     _isDraggingAnnotation = false;
    //     _currentAnnHandle = _AnnHandle.none;
    //     _gestureOrigin = null;
    //   });
    //   // Old: if (settled != null) widget.onSelectAnnotation?.call(settled);
    //   if (settled != null) _notifySelectAnnotation(settled);
    //   return;
    // }
    if (_isRotatingAnnotation ||
        _isResizingAnnotation ||
        _isDraggingAnnotation ||
        _currentAnnHandle == AnnHandle.curve ||
        _currentAnnHandle == AnnHandle.magnifierTarget) {
      final settled = _selectedAnnotation;
      _flushLiveAnnotations();
      _mutate(() {
        _isRotatingAnnotation = false;
        _isResizingAnnotation = false;
        _isDraggingAnnotation = false;
        _currentAnnHandle = AnnHandle.none;
        _gestureOrigin = null;
        _groupDragOrigins = const {};
        _groupDragOriginUnionBounds = null;
        _activeSnapGuides = const [];
      });
      if (settled != null) _notifySelectAnnotation(settled);
      return;
    }

    if (widget.activeTool == CanvasTool.crop) {
      final rect = _activeCropRect;
      // Old: if (rect == null || rect.width < 15 || rect.height < 15) {
      final minCrop = 15.0 / _viewScale;
      if (rect == null || rect.width < minCrop || rect.height < minCrop) {
        // Back to the default box, so the next drag draws rather than moves.
        _mutate(() {
          _activeCropRect = _imageRect;
          _cropRectIsPristine = true;
        });
      }
      _drawStart = null;
      return;
    }

    // The handler decides whether the drag was big enough to keep and commits
    // it through `onAnnotationAdded`.
    _toolHandler.onPanEnd(details);

    // Then the canvas clears the in-flight preview itself, unconditionally.
    //
    // Handlers do null it on their way out, but only the handler for the tool
    // that is active *at mouse-up* runs — and the canvas owns single-letter
    // tool shortcuts on its own FocusNode (`_handleKeyEvent`), which fire
    // mid-drag. Change tool between pan start and pan end and `_toolHandler`
    // rebuilds for the new tool, whose `onPanEnd` is an empty body for text,
    // fill, colorPicker, stepMarker and select. The half-drawn shape would then
    // keep painting forever: not in the annotation list, so it cannot be
    // selected or deleted, and only the next drag replaces it.
    //
    // Clearing here rather than invalidating the cached handler on a tool
    // change is deliberate — it holds no matter which handler answers,
    // including future ones with an empty `onPanEnd`, instead of spreading the
    // invariant across `didUpdateWidget`. It is safe because every handler
    // reads `delegate.currentAnnotation` before returning, so the commit above
    // has already happened.
    _mutate(() => _currentAnnotation = null);
    _drawStart = null;
  }

  /// Double clicks are detected by hand
  bool _consumeDoubleTap(Offset pos) {
    final now = DateTime.now();
    // Gene - Nov, 20, 2026: Keep double-tap threshold constant in screen pixels and normalize selection scalar notifications.
    // Old: (pos - _lastTapPos).distance < 12;
    final isDouble =
        now.difference(_lastTapAt) < const Duration(milliseconds: 350) &&
        (pos - _lastTapPos).distance < 12.0 / _viewScale;
    _lastTapAt = isDouble ? DateTime.fromMillisecondsSinceEpoch(0) : now;
    _lastTapPos = pos;
    return isDouble;
  }

  void _onTapUp(TapUpDetails details) {
    if (widget.imagePath == null) return;
    _focusNode.requestFocus();
    if (widget.activeTool == CanvasTool.crop) return;

    final pos = details.localPosition;
    final hit = hitTestAnnotation(pos);

    // Gene - Nov, 23, 2026: Handle double-click before CanvasTool.select early-return so curved arrows straighten and text annotations open inline editing in any tool mode.
    // Gene - Dec, 26, 2026: support double-tap reset on magnifier target and Shift+Click multi-select toggle
    if (_consumeDoubleTap(pos)) {
      final selected = _selectedAnnotation;
      if (selected != null &&
          selected.tool == CanvasTool.arrow &&
          selected.controlPoint != null &&
          _hitTestAnnotationHandles(pos, selected) == AnnHandle.curve) {
        _replaceAnnotation(selected.copyWith(controlPoint: null), live: false);
        return;
      }
      if (selected != null &&
          selected.tool == CanvasTool.magnifier &&
          selected.controlPoint != null &&
          _hitTestAnnotationHandles(pos, selected) ==
              AnnHandle.magnifierTarget) {
        _replaceAnnotation(selected.copyWith(controlPoint: null), live: false);
        return;
      }
      if (hit != null && hit.tool == CanvasTool.text) {
        _setSelection({hit.id}, primary: hit.id);
        _startInlineTextEdit(hit.startPoint ?? pos, existing: hit);
        return;
      }
    }

    if (widget.activeTool == CanvasTool.select) {
      if (_floatingSelectionRect != null &&
          !_floatingSelectionRect!.contains(pos)) {
        // Drops the piece as a movable object, not as pasted pixels — see
        // `_commitFloatingSelection`.
        _commitFloatingSelection();
      }
      // Old:
      // if (hit != null) {
      //   setState(() => _selectedAnnotationId = hit.id);
      //   // Old: widget.onSelectAnnotation?.call(hit);
      //   _notifySelectAnnotation(hit);
      // } else {
      //   setState(() => _selectedAnnotationId = null);
      //   widget.onSelectAnnotation?.call(null);
      // }
      if (_isShiftDown) {
        if (hit != null) {
          final next = Set<String>.from(_selectedAnnotationIds);
          if (!next.remove(hit.id)) {
            next.add(hit.id);
            _setSelection(next, primary: hit.id);
          } else {
            _setSelection(next);
          }
        }
      } else if (hit != null) {
        _setSelection({hit.id}, primary: hit.id);
      } else {
        _setSelection(const <String>{});
      }
      return;
    }

    // Old:
    // if (_consumeDoubleTap(pos)) {
    //   // Double-click a text callout to edit it in place.
    //   if (hit != null && hit.tool == CanvasTool.text) {
    //     setState(() => _selectedAnnotationId = hit.id);
    //     // Old: widget.onSelectAnnotation?.call(hit);
    //     _notifySelectAnnotation(hit);
    //     _startInlineTextEdit(hit.startPoint ?? pos, existing: hit);
    //     return;
    //   }
    // }

    // Fill and the eyedropper act on what is under the cursor, so they run
    // before the fallback below — otherwise clicking a shape with the fill
    // bucket would merely select it.
    if (_tapActsUnderCursorTools.contains(widget.activeTool)) {
      _toolHandler.onTapUp(details, pos);
      return;
    }

    if (hit != null) {
      // Old:
      // setState(() => _selectedAnnotationId = hit.id);
      // // Old: widget.onSelectAnnotation?.call(hit);
      // _notifySelectAnnotation(hit);
      _setSelection({hit.id}, primary: hit.id);
      return;
    }

    _toolHandler.onTapUp(details, pos);
  }

  // ---------------------------------------------------------------------------
  // Inline On-Canvas Text Editing
  // ---------------------------------------------------------------------------

  void _startInlineTextEdit(Offset pos, {Annotation? existing}) {
    _mutate(() {
      _editingAnnotationId = existing?.id;
      _inlineTextPos = existing?.startPoint ?? pos;
      _inlineTextController.text = existing?.text ?? '';
      _inlineTextController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _inlineTextController.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inlineTextFocusNode.requestFocus();
    });
  }

  void _commitInlineText() {
    if (_inlineTextPos == null) return;
    final text = _inlineTextController.text.trim();
    final pos = _inlineTextPos!;
    final editingId = _editingAnnotationId;

    _mutate(() {
      _inlineTextPos = null;
      _editingAnnotationId = null;
    });

    if (text.isEmpty) {
      if (editingId != null) {
        widget.onAnnotationsUpdated?.call(
          widget.annotations.where((a) => a.id != editingId).toList(),
        );
        // Gene - Dec, 26, 2026: clear both single and multi selection when deleting empty text
        // Old:
        // setState(() => _selectedAnnotationId = null);
        // widget.onSelectAnnotation?.call(null);
        _setSelection(const <String>{});
      }
      _focusNode.requestFocus();
      return;
    }

    if (editingId != null) {
      // Canvas space: `_replaceAnnotation` maps back to image pixels on the way
      // out, so handing it an image-space annotation would scale it twice.
      final existing = _canvasAnnotations
          .where((a) => a.id == editingId)
          .firstOrNull;
      if (existing != null) {
        // Gene - Nov, 23, 2026: Commit edited inline text via live: false so parent checkpoint rebuilds don't wipe _liveAnnotations.
        // Old:
        // _pushHistoryCheckpoint();
        // _replaceAnnotation(existing.copyWith(text: text), live: true);
        _replaceAnnotation(existing.copyWith(text: text), live: false);
      }
    } else {
      final annotation = _buildAnnotationForTool(
        CanvasTool.text,
        pos,
      ).copyWith(text: text, endPoint: null);
      _emitAnnotation(annotation);
      // Gene - Dec, 26, 2026: keep _selectedAnnotationIds synced when adding inline text
      // Old:
      // setState(() => _selectedAnnotationId = annotation.id);
      // // Gene - Nov, 20, 2026: Report screen-space scalars via _notifySelectAnnotation.
      // // Old: widget.onSelectAnnotation?.call(annotation);
      // _notifySelectAnnotation(annotation);
      _setSelection(
        {annotation.id},
        primary: annotation.id,
        extraAllowed: [annotation],
      );
    }
    _focusNode.requestFocus();
  }

  // ---------------------------------------------------------------------------
  // Keyboard
  // ---------------------------------------------------------------------------

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    // When typing in the inline text editor, do NOT let character keys, navigation keys,
    // or tool shortcut chords bubble up and switch tools or mutate canvas objects.
    if (_inlineTextPos != null || _inlineTextFocusNode.hasFocus) {
      if (key == LogicalKeyboardKey.escape) {
        _commitInlineText();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (_floatingSelectionRect != null) {
        _deleteFloatingSelection();
        return KeyEventResult.handled;
      }
      // Gene - Dec, 26, 2026: handle Delete/Backspace for both single and multi selection
      // Old:
      // if (_selectedAnnotationId != null) {
      //   _deleteSelectedAnnotation();
      //   return KeyEventResult.handled;
      // }
      if (_selectedAnnotationIds.isNotEmpty || _selectedAnnotationId != null) {
        _deleteSelectedAnnotation();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.escape) {
      if (_floatingSelectionRect != null) {
        _commitFloatingSelection();
        return KeyEventResult.handled;
      }
      // Gene - Dec, 26, 2026: clear multi-select, marquee, and snap guides on Escape
      // Old:
      // setState(() {
      //   _selectedAnnotationId = null;
      //   _activeCropRect = null;
      //   _currentAnnotation = null;
      //   _drawStart = null;
      //   _selectionMarquee = null;
      // });
      // widget.onSelectAnnotation?.call(null);
      _mutate(() {
        _selectedAnnotationId = null;
        _selectedAnnotationIds = <String>{};
        _activeCropRect = null;
        _currentAnnotation = null;
        _drawStart = null;
        _selectionMarquee = null;
        _multiSelectMarquee = null;
        _activeSnapGuides = const [];
        _groupDragOrigins = const {};
        _groupDragOriginUnionBounds = null;
      });
      widget.onSelectAnnotation?.call(null);
      widget.onSelectedAnnotationIdsChanged?.call(const <String>{});
      widget.onToolSelected?.call(CanvasTool.select);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_floatingSelectionRect != null) {
        _commitFloatingSelection();
        return KeyEventResult.handled;
      }
      if (widget.activeTool == CanvasTool.crop && _activeCropRect != null) {
        _applyCrop();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Gene - Nov, 20, 2026: Support PageUp/PageDown/Home/End/Arrow panning & Cmd+0/1/+/- zoom navigation on long/panoramic captures.
    if (key == LogicalKeyboardKey.pageDown && _canPanView) {
      _panBy(Offset(0, -_viewportSize.height * 0.8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp && _canPanView) {
      _panBy(Offset(0, _viewportSize.height * 0.8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home && _canPanView) {
      _panBy(const Offset(0, 1e6));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end && _canPanView) {
      _panBy(const Offset(0, -1e6));
      return KeyEventResult.handled;
    }

    // Nudge the selection with the arrow keys (Shift jumps 10px); when nothing is selected and zoomed in, arrow keys scroll cleanly.
    final nudges = <LogicalKeyboardKey, Offset>{
      LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight: const Offset(1, 0),
      LogicalKeyboardKey.arrowUp: const Offset(0, -1),
      LogicalKeyboardKey.arrowDown: const Offset(0, 1),
    };
    final nudge = nudges[key];
    if (nudge != null) {
      // Gene - Nov, 20, 2026: Scale arrow-key nudges by 1 / _viewScale so selections nudge 1 screen pixel (10 with Shift).
      // Old: nudge * (_isShiftDown ? 10.0 : 1.0)
      final screenStep = (_isShiftDown ? 10.0 : 1.0) / _viewScale;
      if (_floatingSelectionRect != null) {
        if (!_hasExtractedSelection) {
          _extractFloatingSelection();
        }
        _mutate(() {
          _floatingSelectionRect = _floatingSelectionRect!.shift(
            nudge * screenStep,
          );
        });
        return KeyEventResult.handled;
      }
      // Gene - Dec, 26, 2026: nudge all selected unlocked annotations
      // Old:
      // if (_selectedAnnotationId != null) {
      //   _nudgeSelectedAnnotation(nudge * screenStep);
      //   return KeyEventResult.handled;
      // }
      if (_selectedCanvasAnnotations.isNotEmpty) {
        _nudgeSelectedAnnotation(nudge * screenStep);
        return KeyEventResult.handled;
      }
      if (_canPanView) {
        final step = _isShiftDown ? 240.0 : 80.0;
        _panBy(-nudge * step);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_isCommandDown) {
      if (key == LogicalKeyboardKey.digit0 ||
          key == LogicalKeyboardKey.numpad0) {
        _fitToScreen();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit1 ||
          key == LogicalKeyboardKey.numpad1) {
        _zoomToActualNativeSize();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.equal ||
          key == LogicalKeyboardKey.add ||
          key == LogicalKeyboardKey.numpadAdd) {
        _zoomToCentre(
          (_transformationController.value.getMaxScaleOnAxis() * 1.25).clamp(
            EditorCanvasState._minZoom,
            _effectiveMaxZoom,
          ),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.minus ||
          key == LogicalKeyboardKey.numpadSubtract) {
        _zoomToCentre(
          (_transformationController.value.getMaxScaleOnAxis() / 1.25).clamp(
            EditorCanvasState._minZoom,
            _effectiveMaxZoom,
          ),
        );
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC) {
        if (_floatingSelectionRect != null) {
          _copyFloatingSelectionToClipboard(cut: false);
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.keyX) {
        if (_floatingSelectionRect != null) {
          _copyFloatingSelectionToClipboard(cut: true);
          return KeyEventResult.handled;
        }
      }
      // Gene - Dec, 26, 2026: Cmd/Ctrl+A selects all visible unlocked annotations
      if (key == LogicalKeyboardKey.keyA) {
        // Old:
        // final allIds = _sourceAnnotations
        //     .where((a) => !a.isHidden && !a.isLocked)
        //     .map((a) => a.id)
        //     .toSet();
        // if (_floatingSelectionRect != null && !_hasExtractedSelection) {
        //   setState(() {
        //     _floatingSelectionRect = null;
        //     _floatingSelectionOriginRect = null;
        //     _selectionMarquee = null;
        //   });
        // }
        if (_hasExtractedSelection) {
          unawaited(_commitFloatingSelection());
        } else if (_floatingSelectionRect != null) {
          _mutate(() {
            _floatingSelectionRect = null;
            _floatingSelectionOriginRect = null;
            _selectionMarquee = null;
          });
        }
        final allIds = _sourceAnnotations
            .where((a) => !a.isHidden && !a.isLocked)
            .map((a) => a.id)
            .toSet();
        _setSelection(allIds);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD) {
        _duplicateSelectedAnnotation();
        return KeyEventResult.handled;
      }
      // Every other Cmd/Ctrl chord belongs to the app-level shortcut handler.
      return KeyEventResult.ignored;
    }

    if (event is KeyRepeatEvent) return KeyEventResult.ignored;

    final toolKeys = <LogicalKeyboardKey, CanvasTool>{
      LogicalKeyboardKey.keyV: CanvasTool.select,
      LogicalKeyboardKey.keyS: CanvasTool.select,
      LogicalKeyboardKey.keyP: CanvasTool.pen,
      LogicalKeyboardKey.keyL: CanvasTool.line,
      LogicalKeyboardKey.keyA: CanvasTool.arrow,
      LogicalKeyboardKey.keyR: CanvasTool.shape,
      LogicalKeyboardKey.keyU: CanvasTool.shape,
      LogicalKeyboardKey.keyH: CanvasTool.highlight,
      LogicalKeyboardKey.keyT: CanvasTool.text,
      LogicalKeyboardKey.keyN: CanvasTool.stepMarker,
      LogicalKeyboardKey.digit1: CanvasTool.stepMarker,
      LogicalKeyboardKey.keyB: CanvasTool.blur,
      LogicalKeyboardKey.keyM: CanvasTool.ruler,
      LogicalKeyboardKey.keyG: CanvasTool.fill,
      LogicalKeyboardKey.keyI: CanvasTool.colorPicker,
      LogicalKeyboardKey.keyC: CanvasTool.crop,
      LogicalKeyboardKey.keyE: CanvasTool.ocr,
      // Gene - Dec, 26, 2026: add O and Z shortcuts for spotlight and magnifier
      LogicalKeyboardKey.keyO: CanvasTool.spotlight,
      LogicalKeyboardKey.keyZ: CanvasTool.magnifier,
    };
    final tool = toolKeys[key];
    if (tool != null) {
      widget.onToolSelected?.call(tool);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  // ---------------------------------------------------------------------------
  // Cursor
  // ---------------------------------------------------------------------------

  // Gene - Nov, 23, 2026: Rotate resize cursors by annotation rotation and map endpoint/step handles cleanly.
  // Old:
  // MouseCursor _cursorForHandle(_AnnHandle handle) {
  //   switch (handle) {
  //     case _AnnHandle.topLeft:
  //     case _AnnHandle.bottomRight:
  //       return SystemMouseCursors.resizeUpLeftDownRight;
  //     case _AnnHandle.topRight:
  //     case _AnnHandle.bottomLeft:
  //       return SystemMouseCursors.resizeUpRightDownLeft;
  //     case _AnnHandle.rotate:
  //     case _AnnHandle.curve:
  //       return SystemMouseCursors.grab;
  //     case _AnnHandle.body:
  //       return SystemMouseCursors.move;
  //     case _AnnHandle.none:
  //       return SystemMouseCursors.basic;
  //   }
  // }
  MouseCursor _cursorForHandle(AnnHandle handle, {double rotation = 0.0}) {
    switch (handle) {
      case AnnHandle.topLeft:
      case AnnHandle.bottomRight:
      case AnnHandle.topRight:
      case AnnHandle.bottomLeft:
        final baseAngle =
            (handle == AnnHandle.topLeft || handle == AnnHandle.bottomRight)
            ? math.pi / 4
            : 3 * math.pi / 4;
        var a = (baseAngle + rotation) % math.pi;
        if (a < 0) a += math.pi;
        if (a < math.pi / 8 || a >= 7 * math.pi / 8) {
          return SystemMouseCursors.resizeLeftRight;
        }
        if (a < 3 * math.pi / 8) {
          return SystemMouseCursors.resizeUpLeftDownRight;
        }
        if (a < 5 * math.pi / 8) {
          return SystemMouseCursors.resizeUpDown;
        }
        return SystemMouseCursors.resizeUpRightDownLeft;
      case AnnHandle.stepScale:
        return SystemMouseCursors.resizeUpLeftDownRight;
      case AnnHandle.startPoint:
      case AnnHandle.endPoint:
      case AnnHandle.rotate:
      case AnnHandle.curve:
      // Gene - Dec, 26, 2026: grab cursor for magnifier target handle
      case AnnHandle.magnifierTarget:
        return SystemMouseCursors.grab;
      case AnnHandle.body:
        return SystemMouseCursors.move;
      case AnnHandle.none:
        return SystemMouseCursors.basic;
    }
  }

  void _updateCursor(Offset pos) {
    // Space held over a zoomed-in view (or middle mouse drag): this drag will pan.
    if ((_isPanModifierDown && _canPanView) || _isMiddleMousePanning) {
      final grab = (_isPanningView || _isMiddleMousePanning)
          ? SystemMouseCursors.grabbing
          : SystemMouseCursors.grab;
      if (_cursor != grab) _mutate(() => _cursor = grab);
      return;
    }

    if (widget.activeTool == CanvasTool.colorPicker) {
      final cached = _cachedSourceImage;
      // Gene - Nov, 20, 2026: Trigger lazy pixel decode on hover if colorPicker is active and buffer is not yet loaded.
      if (cached == null) {
        unawaited(_ensureSourceImageDecoded());
      } else {
        final pixelPos = _canvasPointToImagePixel(
          pos,
          cached.width,
          cached.height,
        );
        if (pixelPos != null) {
          final pixel = cached.getPixel(pixelPos.x, pixelPos.y);
          final color = Color.fromARGB(
            pixel.a.toInt(),
            pixel.r.toInt(),
            pixel.g.toInt(),
            pixel.b.toInt(),
          );
          _mutate(() {
            _hoverPos = pos;
            _hoverColor = color;
            _hoverPixelPos = pixelPos;
          });
        } else {
          if (_hoverPos != null) _mutate(() => _hoverPos = null);
        }
      }
    } else {
      if (_hoverPos != null) _mutate(() => _hoverPos = null);
    }

    MouseCursor next;

    // Gene - Dec, 26, 2026: only probe single-annotation handles when at most one item is selected
    // Old:
    // final selected = _selectedAnnotation;
    final selected = _selectedAnnotationIds.length <= 1
        ? _selectedAnnotation
        : null;
    final handle = selected != null
        ? _hitTestAnnotationHandles(pos, selected)
        : AnnHandle.none;

    if (handle != AnnHandle.none) {
      // Old: next = _cursorForHandle(handle);
      next = _cursorForHandle(handle, rotation: selected!.rotation);
    } else if (widget.activeTool == CanvasTool.crop) {
      final crop = _activeCropRect;
      final cropHandle = crop != null
          ? _hitTestCropRect(pos, crop)
          : CropHandle.none;
      next = switch (cropHandle) {
        CropHandle.move => SystemMouseCursors.move,
        CropHandle.topLeft ||
        CropHandle.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
        CropHandle.topRight ||
        CropHandle.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
        CropHandle.top || CropHandle.bottom => SystemMouseCursors.resizeUpDown,
        CropHandle.left ||
        CropHandle.right => SystemMouseCursors.resizeLeftRight,
        CropHandle.none => SystemMouseCursors.precise,
      };
    } else if (widget.activeTool == CanvasTool.select) {
      if (_floatingSelectionRect != null) {
        final handle = _hitTestCropRect(pos, _floatingSelectionRect!);
        next = switch (handle) {
          CropHandle.move => SystemMouseCursors.move,
          CropHandle.topLeft ||
          CropHandle.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
          CropHandle.topRight ||
          CropHandle.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
          CropHandle.top ||
          CropHandle.bottom => SystemMouseCursors.resizeUpDown,
          CropHandle.left ||
          CropHandle.right => SystemMouseCursors.resizeLeftRight,
          CropHandle.none =>
            hitTestAnnotation(pos) != null
                ? SystemMouseCursors.move
                : SystemMouseCursors.precise,
        };
      } else {
        next = hitTestAnnotation(pos) != null
            ? SystemMouseCursors.move
            : SystemMouseCursors.precise;
      }
    } else if (widget.activeTool == CanvasTool.colorPicker ||
        widget.activeTool == CanvasTool.fill) {
      next = SystemMouseCursors.precise;
    } else if (widget.activeTool == CanvasTool.text) {
      next = SystemMouseCursors.text;
    } else {
      next = SystemMouseCursors.precise;
    }

    if (next != _cursor) _mutate(() => _cursor = next);
  }
}
