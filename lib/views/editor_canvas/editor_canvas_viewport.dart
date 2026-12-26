part of '../editor_canvas.dart';

// Gene - Dec, 26, 2026: extracted viewport, image loading, zoom/pan, and projection helpers from editor_canvas.dart

extension _EditorCanvasViewport on EditorCanvasState {
  /// Drops every piece of canvas state that describes the capture the editor
  /// has just switched away from.
  ///
  /// All of it is keyed to one bitmap, and none of it used to be cleared: only
  /// a *tool* change reset any of it, so switching captures with the same tool
  /// still selected carried the previous capture's state onto the new one.
  /// Three of those leaks were destructive rather than cosmetic:
  ///
  /// * A floating cut is already erased from the previous capture's file and
  ///   lives only in `_cutSelectionImage`. Left in place, the next tool change
  ///   pasted those pixels into the **newly selected** capture's file and the
  ///   original capture kept the hole. Committed here against
  ///   [previousPath] instead, which is what switching away should mean.
  /// * An open inline text editor committed its text onto the new capture's
  ///   annotation list — the parent had already swapped it.
  /// * The crop box stayed at the old image's rectangle, so applying it cropped
  ///   the new capture through the previous one's geometry (and, at a different
  ///   aspect ratio, through its letterbox).
  void _discardStateForPreviousCapture(String? previousPath) {
    _autoZoomAppliedForPath = null;
    // Gene - Nov, 20, 2026: Reset viewport transform and reported maxZoom cleanly when switching captures so stale zoom/pan never carries over.
    _transformationController.value = Matrix4.identity();
    _reportedMaxZoom = EditorCanvasState._maxZoom;
    _isMiddleMousePanning = false;
    _liveAnnotations = null;
    if (_hasExtractedSelection) {
      // Fire-and-forget, like the tool-change path: the paste is a file write
      // and this runs inside `didUpdateWidget`. `_imageRect` is still the old
      // capture's here, because the reload that replaces `_baseImage` has not
      // run yet — capture it now rather than letting the async body read a
      // rect that by then describes the new bitmap.
      _commitFloatingSelection(
        toPath: previousPath,
        throughImageRect: _imageRect,
      );
    } else {
      _floatingSelectionUiImage?.dispose();
      _floatingSelectionUiImage = null;
      _cutSelectionImage = null;
      _floatingSelectionRect = null;
      _floatingSelectionOriginRect = null;
      _hasExtractedSelection = false;
    }
    _selectionMarquee = null;
    _ocrRegion = null;

    // The typed text belongs to a capture that is no longer on screen and
    // cannot be committed to it any more, so it is dropped rather than landing
    // on the wrong one.
    _inlineTextPos = null;
    _editingAnnotationId = null;
    _inlineTextController.clear();

    _activeCropRect = null;
    _cropRectIsPristine = false;
    _isDraggingCrop = false;
    _currentCropHandle = CropHandle.none;
    _cropOrigin = null;

    _isDraggingSelection = false;
    _currentSelectionHandle = CropHandle.none;
    _selectionGestureOriginRect = null;

    _isDraggingAnnotation = false;
    _isResizingAnnotation = false;
    _isRotatingAnnotation = false;
    _currentAnnHandle = AnnHandle.none;
    _gestureOrigin = null;
    _currentAnnotation = null;
    _drawStart = null;

    // The loupe is showing a pixel colour read out of the old bitmap.
    _hoverPos = null;
    _hoverColor = null;
    _hoverPixelPos = null;

    // Gene - Dec, 26, 2026: clear multi-select, marquee, and snap guides on capture switch
    _multiSelectMarquee = null;
    _activeSnapGuides = const [];
    _groupDragOrigins = const {};
    _groupDragOriginUnionBounds = null;
    final hadSelection =
        _selectedAnnotationId != null || _selectedAnnotationIds.isNotEmpty;
    _selectedAnnotationId = null;
    _selectedAnnotationIds = <String>{};
    if (hadSelection &&
        (widget.onSelectAnnotation != null ||
            widget.onSelectedAnnotationIdsChanged != null)) {
      // The parent's `_selectedAnnotationId` still points at an annotation
      // belonging to the previous capture; post-frame because this runs during
      // the parent's own build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onSelectAnnotation?.call(null);
        widget.onSelectedAnnotationIdsChanged?.call(const <String>{});
      });
    }

    // Deliberately no `_ensureCropRectInitialized()` here: `_baseImage` still
    // holds the *previous* capture's bitmap at this point (the reload below is
    // async), so seeding a default now would hand the new capture the old
    // image's rectangle — the very carry-over this method exists to stop.
    // `_loadBaseImage` seeds it once the new decode lands.
  }

  /// Drops everything this canvas draws that is not in the annotation list.
  ///
  /// Used after an undo or redo: the restored list is authoritative, and any
  /// selection, marquee or in-flight cut describes the state that was just
  /// thrown away. A floating cut is *discarded* rather than committed — undo
  /// has already put those pixels back into the bitmap, so pasting the copy
  /// held in memory would stamp them in a second time.
  void _clearTransientMarks() {
    _liveAnnotations = null;
    _floatingSelectionUiImage?.dispose();
    _floatingSelectionUiImage = null;
    _cutSelectionImage = null;
    _floatingSelectionRect = null;
    _floatingSelectionOriginRect = null;
    _hasExtractedSelection = false;
    _selectionMarquee = null;
    _ocrRegion = null;

    _currentAnnotation = null;
    _drawStart = null;
    _gestureOrigin = null;
    _currentAnnHandle = AnnHandle.none;
    _isDraggingAnnotation = false;
    _isResizingAnnotation = false;
    _isRotatingAnnotation = false;
    _isDraggingSelection = false;
    _currentSelectionHandle = CropHandle.none;
    _selectionGestureOriginRect = null;
    _isPanningView = false;

    // Gene - Dec, 26, 2026: clear multi-select, marquee, and snap guides on undo/redo
    _multiSelectMarquee = null;
    _activeSnapGuides = const [];
    _groupDragOrigins = const {};
    _groupDragOriginUnionBounds = null;
    final hadSelection =
        _selectedAnnotationId != null || _selectedAnnotationIds.isNotEmpty;
    _selectedAnnotationId = null;
    _selectedAnnotationIds = <String>{};
    if (hadSelection &&
        (widget.onSelectAnnotation != null ||
            widget.onSelectedAnnotationIdsChanged != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onSelectAnnotation?.call(null);
        widget.onSelectedAnnotationIdsChanged?.call(const <String>{});
      });
    }
  }

  // Gene - Dec, 26, 2026: active framing helper, effective edge color, and backdrop ui.Image loader
  CanvasFraming? get _activeFraming =>
      (widget.framing != null && widget.framing!.enabled)
      ? widget.framing
      : null;

  Color? get _effectiveEdgeColor =>
      widget.sampledEdgeColor ?? _localSampledEdgeColor;

  void _notifyBackdropImageMissing(bool missing, {bool postFrame = false}) {
    if (_backdropImageMissing == missing) return;
    _backdropImageMissing = missing;
    final cb = widget.onBackdropImageMissingChanged;
    if (cb == null) return;
    if (postFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _backdropImageMissing == missing) {
          cb(missing);
        }
      });
    } else {
      cb(missing);
    }
  }

  Future<void> _syncBackdropImage() async {
    final framing = _activeFraming;
    final path = framing?.backgroundImagePath;
    if (framing == null ||
        framing.backdropKind != FramingBackdropKind.image ||
        path == null ||
        path.isEmpty) {
      _backdropLoadGeneration++;
      _backdropUiImage?.dispose();
      _backdropUiImage = null;
      _backdropUiImagePath = null;
      _notifyBackdropImageMissing(false, postFrame: true);
      return;
    }

    if (_backdropUiImagePath == path && _backdropUiImage != null) {
      _notifyBackdropImageMissing(false, postFrame: true);
      return;
    }

    final gen = ++_backdropLoadGeneration;
    _backdropUiImagePath = path;
    final image = await RenderService.decodeImageFile(path);
    if (!mounted || gen != _backdropLoadGeneration) {
      image?.dispose();
      return;
    }

    if (image == null) {
      final hadImage = _backdropUiImage != null;
      _backdropUiImage?.dispose();
      _backdropUiImage = null;
      if (hadImage && mounted) {
        _mutate(() {});
      }
      _notifyBackdropImageMissing(true);
      return;
    }

    _mutate(() {
      _backdropUiImage?.dispose();
      _backdropUiImage = image;
    });
    _notifyBackdropImageMissing(false);
  }

  // Gene - Oct, 04, 2026: Decoupled native ui.Image decode from pure-Dart img.decodeImage.
  // Decodes native ui.Image immediately via Flutter engine (~20-30ms) so the screenshot
  // renders on screen without delay. img.Image is pre-warmed asynchronously in the background
  // so color picker, flood fill, and cut tools remain instant without blocking visual render.
  Future<void> _loadBaseImage() async {
    final path = widget.imagePath;
    final token = ++_baseImageToken;

    if (path == null) {
      _baseImage?.dispose();
      if (mounted) {
        _mutate(() {
          _baseImage = null;
          _cachedSourceImage = null;
          // Gene - Dec, 26, 2026: clear sampled edge color when no capture is loaded
          _localSampledEdgeColor = null;
        });
      }
      return;
    }

    try {
      final bytes = await File(path).readAsBytes();
      final image = await RenderService.decodeImageBytes(bytes);
      // A newer load (or disposal) won the race — drop this frame's native memory.
      if (!mounted || token != _baseImageToken) {
        image?.dispose();
        return;
      }
      _mutate(() {
        _baseImage?.dispose();
        _baseImage = image;
        _cachedSourceImage = null;
        // Gene - Dec, 26, 2026: reset edge color until sampling completes for the new bitmap
        _localSampledEdgeColor = null;
      });
      // The crop tool's default box needs the decoded size; if the user picked
      // crop before this landed, `_ensureCropRectInitialized` bailed out and
      // this is the only other moment it can succeed.
      _ensureCropRectInitialized();
      if (image != null) {
        final resolvedSize = Size(
          image.width.toDouble(),
          image.height.toDouble(),
        );
        // After the setState, never during it: the listener drives the
        // parent's own setState.
        widget.onImageSizeResolved?.call(path, resolvedSize);

        // Gene - Dec, 26, 2026: sample border color asynchronously for inset framing fill
        unawaited(
          FramingEdgeSampler.sampleFromUiImage(image)
              .then((color) {
                if (!mounted ||
                    token != _baseImageToken ||
                    _baseImage != image ||
                    color == null) {
                  return;
                }
                _mutate(() {
                  _localSampledEdgeColor = color;
                });
                widget.onEdgeColorSampled?.call(color);
              })
              .catchError((Object _) {}),
        );

        // Gene - Nov, 20, 2026: Unlock dynamic maxZoom and auto fit-to-width top-aligned (or fit-to-height left-aligned) initial view for tall/wide captures.
        if (_autoZoomAppliedForPath != path) {
          _autoZoomAppliedForPath = path;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || widget.imagePath != path) return;
            _reportEffectiveMaxZoomIfChanged();
            final viewport = _viewportSize;
            if (viewport.isEmpty) return;
            if ((_transformationController.value.getMaxScaleOnAxis() - 1.0)
                    .abs() >
                0.01) {
              return;
            }
            final initialTransform = computeInitialPanoramicTransform(
              viewportSize: viewport,
              imageSize: resolvedSize,
              minZoom: EditorCanvasState._minZoom,
              maxZoom: _effectiveMaxZoom,
            );
            if (initialTransform != null) {
              _setTransform(initialTransform);
              _notifyZoom();
            }
          });
        } else {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _reportEffectiveMaxZoomIfChanged();
          });
        }
      }
      // Gene - Nov, 20, 2026: Replaced eager compute(img.decodeImage) on every capture switch with lazy on-demand _ensureSourceImageDecoded().
      // Old implementation:
      // unawaited(
      //   compute(img.decodeImage, bytes)
      //       .then((decodedImg) {
      //         if (mounted && token == _baseImageToken) {
      //           _cachedSourceImage = decodedImg;
      //         }
      //       })
      //       .catchError((Object e) {
      //         debugPrint('Background img.decodeImage note: $e');
      //       }),
      // );
      if (_toolNeedsPixelBuffer(widget.activeTool)) {
        unawaited(_ensureSourceImageDecoded(preloadedBytes: bytes));
      }
    } catch (e) {
      // A failed load keeps the previous bitmap on screen; without at least a
      // log line that failure is completely invisible.
      debugPrint('SnipSnap base image load failed for $path: $e');
    }
  }

  // Gene - Nov, 20, 2026: Lazy on-demand pixel-buffer decode helper; avoids ~60MB RAM & ~500ms CPU per capture load when only viewing/drawing vectors.
  bool _toolNeedsPixelBuffer(CanvasTool tool) =>
      tool == CanvasTool.colorPicker ||
      tool == CanvasTool.fill ||
      tool == CanvasTool.select;

  // Gene - Nov, 20, 2026: Token-guarded lazy on-demand pixel-buffer decode so switching captures never blocks on stale isolates.
  // Old implementation:
  // Future<void> _ensureSourceImageDecoded({Uint8List? preloadedBytes}) async {
  //   if (_cachedSourceImage != null || _isDecodingSourceImage) return;
  //   final path = widget.imagePath;
  //   if (path == null) return;
  //   final token = _baseImageToken;
  //   _isDecodingSourceImage = true;
  //   try {
  //     ...
  //   } finally {
  //     _isDecodingSourceImage = false;
  //   }
  // }
  Future<void> _ensureSourceImageDecoded({Uint8List? preloadedBytes}) async {
    final token = _baseImageToken;
    if (_cachedSourceImage != null || _decodingSourceToken == token) return;
    final path = widget.imagePath;
    if (path == null) return;
    _decodingSourceToken = token;
    try {
      final bytes = preloadedBytes ?? await File(path).readAsBytes();
      if (!mounted || token != _baseImageToken) return;
      final decodedImg = await compute(img.decodeImage, bytes);
      if (mounted && token == _baseImageToken && decodedImg != null) {
        _cachedSourceImage = decodedImg;
        if (widget.activeTool == CanvasTool.colorPicker) {
          _mutate(() {});
        }
      }
    } catch (e) {
      debugPrint('Lazy img.decodeImage note: $e');
    } finally {
      if (_decodingSourceToken == token) {
        _decodingSourceToken = null;
      }
    }
  }

  // Gene - Oct, 04, 2026: Preserved previous blocking implementation below for reference.
  // Future<void> _loadBaseImage() async {
  //   final path = widget.imagePath;
  //   final token = ++_baseImageToken;
  //
  //   if (path == null) {
  //     _baseImage?.dispose();
  //     if (mounted) {
  //       setState(() {
  //         _baseImage = null;
  //         _cachedSourceImage = null;
  //       });
  //     }
  //     return;
  //   }
  //
  //   try {
  //     final bytes = await File(path).readAsBytes();
  //     // Decoded off the UI isolate: a pure-Dart PNG decode of a Retina-sized
  //     // capture takes long enough to visibly freeze the interface, and this
  //     // runs on every capture switch and every bitmap rewrite.
  //     final decodedImg = await compute(img.decodeImage, bytes);
  //     final image = await RenderService.decodeImageFile(path);
  //     // A newer load (or disposal) won the race — drop this frame's native memory.
  //     if (!mounted || token != _baseImageToken) {
  //       image?.dispose();
  //       return;
  //     }
  //     setState(() {
  //       _baseImage?.dispose();
  //       _baseImage = image;
  //       _cachedSourceImage = decodedImg;
  //     });
  //     // The crop tool's default box needs the decoded size; if the user picked
  //     // crop before this landed, `_ensureCropRectInitialized` bailed out and
  //     // this is the only other moment it can succeed.
  //     _ensureCropRectInitialized();
  //     if (image != null) {
  //       // After the setState, never during it: the listener drives the
  //       // parent's own setState.
  //       widget.onImageSizeResolved?.call(
  //         path,
  //         Size(image.width.toDouble(), image.height.toDouble()),
  //       );
  //     }
  //   } catch (e) {
  //     // A failed load keeps the previous bitmap on screen; without at least a
  //     // log line that failure is completely invisible.
  //     debugPrint('SnipSnap base image load failed for $path: $e');
  //   }
  // }

  void _checkFileExists() {
    final exists =
        widget.imagePath != null && File(widget.imagePath!).existsSync();
    if (exists != _fileExists) {
      _mutate(() => _fileExists = exists);
    }
  }

  /// Size of the zoom viewport — the area the transform is applied *within*,
  /// which is what pointer positions from the surrounding [Listener] are
  /// relative to. Distinct from [_canvasSize], which is the untransformed child
  /// inside it.
  Size get _viewportSize {
    final box = _viewportKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) return box.size;
    return Size.zero;
  }

  /// Keeps the content from being panned out of sight.
  ///
  /// On an axis where the scaled content is smaller than the viewport there is
  /// nothing to pan, so it is pinned centred; on an axis where it is larger,
  /// translation is clamped to its own edges. Without this, `boundaryMargin:
  /// infinity` lets a flick throw the capture off screen with no way back.
  // Gene - Nov, 20, 2026: Image-bounds-aware viewport constraining and dynamic max zoom for crisp long-image navigation.
  // Old implementation:
  // Matrix4 _constrain(Matrix4 matrix) {
  //   final viewport = _viewportSize;
  //   if (viewport.isEmpty) return matrix;
  //   final scale = matrix.getMaxScaleOnAxis();
  //   final storage = matrix.storage;
  //   double axis(double translation, double viewportExtent) {
  //     final contentExtent = viewportExtent * scale;
  //     if (contentExtent <= viewportExtent) {
  //       return (viewportExtent - contentExtent) / 2;
  //     }
  //     return translation.clamp(viewportExtent - contentExtent, 0.0);
  //   }
  //   storage[12] = axis(storage[12], viewport.width);
  //   storage[13] = axis(storage[13], viewport.height);
  //   return matrix;
  // }
  // Gene - Dec, 26, 2026: unlock true 1:1 native zoom and pan bounds when framing shrinks the screenshot
  // Old implementation:
  // double get _effectiveMaxZoom => computeEffectiveMaxZoom(
  //   viewportSize: _viewportSize,
  //   imageSize: _imageSize,
  //   baseMaxZoom: _maxZoom,
  // );
  double get _effectiveMaxZoom {
    final viewport = _viewportSize;
    final canvasSize = viewport.isEmpty
        ? Size.zero
        : Size(viewport.width, math.max(1.0, viewport.height - 40.0));
    return computeEffectiveMaxZoom(
      viewportSize: viewport,
      imageSize: _imageSize,
      baseMaxZoom: EditorCanvasState._maxZoom,
      imageRectOverride: _framingFitFor(canvasSize)?.imageRect,
    );
  }

  // Gene - Nov, 20, 2026: Expose live zoom scale and canvas-to-viewport coordinate mapping helpers so tool sizes and chrome stay zoom-invariant.
  double get _viewScale {
    final s = _transformationController.value.getMaxScaleOnAxis();
    return s > 1e-4 ? s : 1.0;
  }

  Offset _canvasToViewport(Offset canvasPoint, Matrix4 matrix) =>
      MatrixUtils.transformPoint(
        matrix,
        Offset(canvasPoint.dx, canvasPoint.dy + 20.0),
      );

  Rect _canvasRectToViewport(Rect canvasRect, Matrix4 matrix) =>
      Rect.fromPoints(
        _canvasToViewport(canvasRect.topLeft, matrix),
        _canvasToViewport(canvasRect.bottomRight, matrix),
      );

  void _notifySelectAnnotation(Annotation? canvasAnnotation) {
    final cb = widget.onSelectAnnotation;
    if (cb == null) return;
    if (canvasAnnotation == null) {
      cb(null);
      return;
    }
    final s = _viewScale;
    if ((s - 1.0).abs() < 1e-4) {
      cb(canvasAnnotation);
      return;
    }
    cb(
      canvasAnnotation.copyWith(
        strokeWidth: canvasAnnotation.strokeWidth * s,
        fontSize: canvasAnnotation.fontSize * s,
        borderRadius: canvasAnnotation.borderRadius * s,
        blurStrength: canvasAnnotation.blurStrength * s,
      ),
    );
  }

  void _reportEffectiveMaxZoomIfChanged() {
    final next = _effectiveMaxZoom;
    if ((next - _reportedMaxZoom).abs() > 0.01) {
      _reportedMaxZoom = next;
      widget.onMaxZoomChanged?.call(next);
    }
  }

  // Gene - Dec, 26, 2026: constrain framed panning against outer card bounds and zoom 1:1 against framed imageRect
  // Old implementation:
  // Matrix4 _constrain(Matrix4 matrix) {
  //   final viewport = _viewportSize;
  //   if (viewport.isEmpty) return matrix;
  //   return constrainCanvasTransform(
  //     matrix: matrix,
  //     viewportSize: viewport,
  //     imageSize: _imageSize,
  //   );
  // }
  Rect? _framedPanBounds(Size viewport) {
    if (_activeFraming == null || viewport.isEmpty) return null;
    final canvasSize = Size(
      viewport.width,
      math.max(1.0, viewport.height - 40.0),
    );
    final fit = _framingFitFor(canvasSize);
    return fit?.outerRect.shift(const Offset(0, 20.0));
  }

  Matrix4 _constrain(Matrix4 matrix) {
    final viewport = _viewportSize;
    if (viewport.isEmpty) return matrix;
    return constrainCanvasTransform(
      matrix: matrix,
      viewportSize: viewport,
      imageSize: _imageSize,
      imgRectOverride: _framedPanBounds(viewport),
    );
  }

  void _fitToScreen() {
    _transformationController.value = Matrix4.identity();
    _notifyZoom();
  }

  // Old implementation:
  // void _zoomToActualNativeSize() {
  //   final viewport = _viewportSize;
  //   final imgSize = _imageSize;
  //   if (viewport.isEmpty || imgSize.isEmpty) return;
  //   final canvasSize = Size(
  //     viewport.width,
  //     math.max(1.0, viewport.height - 40.0),
  //   );
  //   final fitScale = math.min(
  //     canvasSize.width / imgSize.width,
  //     canvasSize.height / imgSize.height,
  //   );
  //   if (fitScale <= 0) return;
  //   final target = (1.0 / fitScale).clamp(_minZoom, _effectiveMaxZoom);
  //   final imgRect = RenderService.imageRectInCanvas(
  //     imageSize: imgSize,
  //     canvasSize: canvasSize,
  //   ).shift(const Offset(0, 20.0));
  //   final tx = (viewport.width - (imgRect.left + imgRect.right) * target) / 2.0;
  //   final ty = imgRect.height * target > viewport.height
  //       ? math.min(0.0, 20.0 - imgRect.top * target)
  //       : (viewport.height - (imgRect.top + imgRect.bottom) * target) / 2.0;
  //   final next = Matrix4.identity()
  //     ..translateByDouble(tx, ty, 0.0, 1.0)
  //     ..scaleByDouble(target, target, target, 1.0);
  //   _setTransform(next);
  //   _notifyZoom();
  // }
  void _zoomToActualNativeSize() {
    final viewport = _viewportSize;
    final imgSize = _imageSize;
    if (viewport.isEmpty || imgSize.isEmpty) return;
    final canvasSize = Size(
      viewport.width,
      math.max(1.0, viewport.height - 40.0),
    );
    final fit = _framingFitFor(canvasSize);
    final contentRect =
        fit?.imageRect ??
        RenderService.imageRectInCanvas(
          imageSize: imgSize,
          canvasSize: canvasSize,
        );
    if (contentRect.isEmpty) return;
    final fitScale = contentRect.width / imgSize.width;
    if (fitScale <= 0) return;
    final target = (1.0 / fitScale).clamp(
      EditorCanvasState._minZoom,
      _effectiveMaxZoom,
    );
    final imgRect = contentRect.shift(const Offset(0, 20.0));
    final tx = (viewport.width - (imgRect.left + imgRect.right) * target) / 2.0;
    final ty = imgRect.height * target > viewport.height
        ? math.min(0.0, 20.0 - imgRect.top * target)
        : (viewport.height - (imgRect.top + imgRect.bottom) * target) / 2.0;
    final next = Matrix4.identity()
      ..translateByDouble(tx, ty, 0.0, 1.0)
      ..scaleByDouble(target, target, target, 1.0);
    _setTransform(next);
    _notifyZoom();
  }

  void _setTransform(Matrix4 matrix) {
    _transformationController.value = _constrain(matrix);
  }

  /// Keeps [_patchImages] in step with the patch annotations on the canvas.
  ///
  /// Decoding is async and painting is not, so the bitmaps are decoded here
  /// and handed to the painter already usable; a patch with no entry yet is
  /// simply not drawn for a frame. Images for patches that have gone — deleted,
  /// undone, or belonging to a capture we switched away from — are disposed,
  /// because these are native handles and leaking them is exactly what
  /// AGENTS.md §2.1 is about.
  // Gene - Nov, 27, 2026: Guard _syncPatchImages with _patchSyncGeneration so superseded async decodes never dispose live _patchImages or overwrite newer maps.
  // Old implementation:
  // Future<void> _syncPatchImages() async {
  //   final wanted = <String, Uint8List>{};
  //   for (final ann in widget.annotations) {
  //     if (ann.tool != CanvasTool.imagePatch) continue;
  //     final bytes = ann.patchBytes;
  //     if (bytes != null) wanted[ann.id] = bytes;
  //   }
  //
  //   final haveIds = _patchImages.keys.toSet();
  //   if (haveIds.length == wanted.length && haveIds.every(wanted.containsKey)) {
  //     return;
  //   }
  //
  //   final next = <String, ui.Image>{};
  //   for (final entry in wanted.entries) {
  //     final existing = _patchImages[entry.key];
  //     if (existing != null) {
  //       next[entry.key] = existing;
  //       continue;
  //     }
  //     final decoded = await RenderService.decodeImageBytes(entry.value);
  //     if (decoded != null) next[entry.key] = decoded;
  //   }
  //
  //   // Anything the new map does not carry over is ours to release.
  //   for (final entry in _patchImages.entries) {
  //     if (!identical(next[entry.key], entry.value)) entry.value.dispose();
  //   }
  //
  //   if (!mounted) {
  //     for (final image in next.values) {
  //       image.dispose();
  //     }
  //     return;
  //   }
  //   setState(() => _patchImages = next);
  // }
  Future<void> _syncPatchImages() async {
    final generation = ++_patchSyncGeneration;
    final wanted = <String, Uint8List>{};
    for (final ann in widget.annotations) {
      if (ann.tool != CanvasTool.imagePatch) continue;
      final bytes = ann.patchBytes;
      if (bytes != null) wanted[ann.id] = bytes;
    }

    final haveIds = _patchImages.keys.toSet();
    if (haveIds.length == wanted.length && haveIds.every(wanted.containsKey)) {
      return;
    }

    final next = <String, ui.Image>{};
    final newlyDecoded = <ui.Image>[];
    for (final entry in wanted.entries) {
      final existing = _patchImages[entry.key];
      if (existing != null) {
        next[entry.key] = existing;
        continue;
      }
      final decoded = await RenderService.decodeImageBytes(entry.value);
      if (decoded != null) {
        next[entry.key] = decoded;
        newlyDecoded.add(decoded);
      }
    }

    if (!mounted || generation != _patchSyncGeneration) {
      for (final image in newlyDecoded) {
        image.dispose();
      }
      return;
    }

    // Anything the new map does not carry over is ours to release.
    for (final entry in _patchImages.entries) {
      if (!identical(next[entry.key], entry.value)) entry.value.dispose();
    }

    _mutate(() => _patchImages = next);
  }

  /// Scales to [targetScale] while holding [focalPoint] (viewport coordinates)
  /// still under the pointer.
  ///
  /// Composed onto the *current* matrix rather than rebuilt from identity. The
  /// previous implementation constructed a fresh centre-anchored matrix on
  /// every step, which threw away the translation — so any pan was undone by
  /// the next zoom, and zooming always dragged the view back to the middle of
  /// the image instead of magnifying what the cursor was over.
  void _zoomAt(double targetScale, Offset focalPoint) {
    final matrix = _transformationController.value;
    final current = matrix.getMaxScaleOnAxis();
    // Gene - Nov, 20, 2026: Use _effectiveMaxZoom so tall/wide scrolling captures zoom up to 1:1+ without ceiling lock.
    // Old: final clamped = targetScale.clamp(_minZoom, _maxZoom);
    final clamped = targetScale.clamp(
      EditorCanvasState._minZoom,
      _effectiveMaxZoom,
    );
    final factor = clamped / current;
    if ((factor - 1.0).abs() < 1e-6) return;

    final zoom = Matrix4.identity()
      ..translateByDouble(focalPoint.dx, focalPoint.dy, 0, 1)
      // Z scales with X and Y, which matters only because `getMaxScaleOnAxis`
      // reports the largest column norm of all three: leaving Z at 1 makes it
      // report 1.0 for every scale below 1.0, so zooming out read back as "no
      // change" and stuck at 100%. Z has no effect on a 2D transform otherwise.
      ..scaleByDouble(factor, factor, factor, 1)
      ..translateByDouble(-focalPoint.dx, -focalPoint.dy, 0, 1);
    _setTransform(zoom.multiplied(matrix));
    _notifyZoom();
  }

  /// Zooms about the middle of the viewport — for the header's stepper, which
  /// has no pointer to anchor to.
  void _zoomToCentre(double targetScale) {
    final viewport = _viewportSize;
    if (viewport.isEmpty) return;
    _zoomAt(targetScale, viewport.center(Offset.zero));
  }

  void _panBy(Offset delta) {
    final matrix = _transformationController.value;
    if (matrix.getMaxScaleOnAxis() <= 1.0 + 1e-6) return;
    final pan = Matrix4.identity()..translateByDouble(delta.dx, delta.dy, 0, 1);
    _setTransform(pan.multiplied(matrix));
  }

  void _notifyZoom() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    if ((scale - widget.zoomScale).abs() > 0.001) {
      widget.onZoomScaleChanged?.call(scale);
    }
  }

  /// Mouse wheel and trackpad two-finger scroll.
  ///
  /// Plain scroll pans and Cmd/Ctrl+scroll zooms, which is what every image
  /// editor this one is measured against does — including Snagit. Scroll used
  /// to zoom unconditionally, which left no way to pan at all.
  void _handlePointerSignal(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent) return;
    if (_isZoomModifierDown) {
      _zoomByFactor(
        _zoomFactorForDelta(signal.scrollDelta.dy),
        signal.localPosition,
      );
      return;
    }
    var delta = signal.scrollDelta;
    // A notched wheel only reports dy. Shift swaps it onto the other axis, the
    // long-standing convention for horizontal scrolling without a tilt wheel;
    // a trackpad already reports both and needs no help.
    if (delta.dx == 0 && _isShiftDown) delta = Offset(delta.dy, 0);
    _panBy(-delta);
  }

  /// True when the view is zoomed in far enough that there is somewhere to pan.
  bool get _canPanView =>
      _transformationController.value.getMaxScaleOnAxis() > 1.0 + 1e-6;

  bool get _isZoomModifierDown {
    final keys = HardwareKeyboard.instance.logicalKeysPressed;
    return keys.contains(LogicalKeyboardKey.metaLeft) ||
        keys.contains(LogicalKeyboardKey.metaRight) ||
        keys.contains(LogicalKeyboardKey.controlLeft) ||
        keys.contains(LogicalKeyboardKey.controlRight);
  }

  /// True while the view-pan modifier is held, so a drag moves the viewport
  /// instead of drawing. Space is the near-universal convention for this.
  bool get _isPanModifierDown => HardwareKeyboard.instance.logicalKeysPressed
      .contains(LogicalKeyboardKey.space);

  /// Exponential, and proportional to how far the wheel actually moved.
  ///
  /// The old step was a flat ±0.05 per event regardless of the gesture: a 25%
  /// jump at 0.2x and a 1.25% nudge at 4x, which is what made zooming feel
  /// coarse at the bottom and unresponsive at the top. Scaling multiplicatively
  /// makes every notch the same *perceived* step, and honouring the delta lets
  /// a trackpad resolve much finer than a notched wheel.
  double _zoomFactorForDelta(double delta) => math.exp(-delta * 0.0035);

  void _zoomByFactor(double factor, Offset focalPoint) {
    final current = _transformationController.value.getMaxScaleOnAxis();
    _zoomAt(current * factor, focalPoint);
  }

  /// Size of the editor canvas, or [Size.zero] before it has been laid out.
  ///
  /// Zero rather than a plausible-looking default on purpose: this feeds the
  /// projection, and inventing a size silently maps every annotation against a
  /// viewport that never existed. Callers detect the degenerate case through
  /// `CanvasProjection.isValid` and decline to convert.
  Size get _canvasSize {
    final renderObj = widget.repaintBoundaryKey.currentContext
        ?.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) return renderObj.size;
    return Size.zero;
  }

  // Gene - Dec, 26, 2026: compute framed layout fit inside viewport and route imageRect/projection through it
  ({FramingLayout layout, Rect outerRect, double displayScale, Rect imageRect})?
  _framingFitFor(Size canvasSize) {
    final framing = _activeFraming;
    if (framing == null || _baseImage == null || canvasSize.isEmpty) {
      return null;
    }
    final layout = FramingLayout.compute(
      imageSize: _imageSize,
      framing: framing,
    );
    final fit = layout.fitInViewport(canvasSize);
    if (fit.outerRect.isEmpty || fit.imageRect.isEmpty) return null;
    return (
      layout: layout,
      outerRect: fit.outerRect,
      displayScale: fit.displayScale,
      imageRect: fit.imageRect,
    );
  }

  RRect _scaledContentClipRRect(
    FramingLayout layout,
    CanvasFraming framing,
    Offset outerTopLeft,
    double displayScale,
  ) {
    final raw = FramingRenderer.contentClipRRect(layout, framing);
    return RRect.fromLTRBAndCorners(
      outerTopLeft.dx + raw.left * displayScale,
      outerTopLeft.dy + raw.top * displayScale,
      outerTopLeft.dx + raw.right * displayScale,
      outerTopLeft.dy + raw.bottom * displayScale,
      topLeft: Radius.circular(raw.tlRadiusX * displayScale),
      topRight: Radius.circular(raw.trRadiusX * displayScale),
      bottomLeft: Radius.circular(raw.blRadiusX * displayScale),
      bottomRight: Radius.circular(raw.brRadiusX * displayScale),
    );
  }

  /// Region the screenshot actually occupies inside the canvas viewport.
  // Old implementation:
  // Rect get _imageRect {
  //   final image = _baseImage;
  //   if (image == null) return Offset.zero & _canvasSize;
  //   return RenderService.imageRectInCanvas(
  //     imageSize: Size(image.width.toDouble(), image.height.toDouble()),
  //     canvasSize: _canvasSize,
  //   );
  // }
  Rect get _imageRect {
    final image = _baseImage;
    if (image == null) return Offset.zero & _canvasSize;
    final fit = _framingFitFor(_canvasSize);
    if (fit != null) return fit.imageRect;
    return RenderService.imageRectInCanvas(
      imageSize: Size(image.width.toDouble(), image.height.toDouble()),
      canvasSize: _canvasSize,
    );
  }

  /// Native pixel dimensions of the loaded screenshot, or [Size.zero] before it
  /// has decoded.
  Size get _imageSize {
    final image = _baseImage;
    if (image == null) return Size.zero;
    return Size(image.width.toDouble(), image.height.toDouble());
  }

  /// The image <-> canvas mapping for the canvas as it was laid out on the
  /// previous frame. Correct for gestures (which run after layout); the paint
  /// path uses [_projectionFor] with the live constraints instead, because the
  /// render box still reports the stale size while layout is in progress.
  CanvasProjection get _projection => _projectionFor(_canvasSize);

  // Old implementation:
  // CanvasProjection _projectionFor(Size canvasSize) =>
  //     CanvasProjection(imageSize: _imageSize, canvasSize: canvasSize);
  CanvasProjection _projectionFor(Size canvasSize) {
    final fit = _framingFitFor(canvasSize);
    if (fit != null) {
      return CanvasProjection.fromImageRect(
        imageSize: _imageSize,
        canvasSize: canvasSize,
        imageRect: fit.imageRect,
      );
    }
    return CanvasProjection(imageSize: _imageSize, canvasSize: canvasSize);
  }

  /// `widget.annotations` are stored in image pixels; painting and hit-testing
  /// work in canvas coordinates. Memoised because it runs every build.
  List<Annotation> get _canvasAnnotations => _canvasAnnotationsFor(_projection);

  List<Annotation> _canvasAnnotationsFor(CanvasProjection p) {
    if (_canvasAnnotationsCache != null &&
        _cachedProjection == p &&
        identical(_cachedSource, _sourceAnnotations)) {
      return _canvasAnnotationsCache!;
    }
    // An invalid projection (no image yet, or a zero-sized canvas) cannot place
    // anything, so the list passes through untouched rather than being mangled.
    final source = _sourceAnnotations;
    final mapped = p.isValid
        ? source.map((a) => a.mappedToCanvasSpace(p)).toList()
        : source;
    _canvasAnnotationsCache = mapped;
    _cachedProjection = p;
    _cachedSource = source;
    return mapped;
  }

  /// The list every read inside this canvas goes through: the in-flight
  /// version while a gesture is running, the parent's otherwise.
  List<Annotation> get _sourceAnnotations =>
      _liveAnnotations ?? widget.annotations;

  /// Hands the in-flight list to the parent and stops overriding.
  ///
  /// Goes out through the *live* callback so it lands without a second undo
  /// entry — the checkpoint for this gesture was already pushed at its start.
  void _flushLiveAnnotations() {
    final pending = _liveAnnotations;
    if (pending == null) return;
    _liveAnnotations = null;
    (widget.onAnnotationsLiveUpdated ?? widget.onAnnotationsUpdated)?.call(
      pending,
    );
  }
}
