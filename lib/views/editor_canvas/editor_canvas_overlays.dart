part of '../editor_canvas.dart';

// Gene - Dec, 26, 2026: extracted viewport overlay builders and floating action bars from editor_canvas.dart

extension _EditorCanvasOverlays on EditorCanvasState {
  // Gene - Nov, 23, 2026: Eliminate double projection in viewport overlays, derive live canvasSize from viewport constraints, and render contextual action pill instead of lone delete chip.
  Widget _buildViewportToolOverlays(SnipTheme t) {
    final hasAnyOverlay =
        _activeCropRect != null ||
        _selectedAnnotationId != null ||
        // Gene - Dec, 8, 2026: show viewport overlay for marquee region action bar
        _floatingSelectionRect != null ||
        _inlineTextPos != null ||
        (widget.activeTool == CanvasTool.ocr && _ocrRegion != null) ||
        (widget.activeTool == CanvasTool.colorPicker &&
            _hoverPos != null &&
            _hoverColor != null);
    if (!hasAnyOverlay) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = constraints.biggest;
        if (viewportSize.isEmpty) return const SizedBox.shrink();
        return ValueListenableBuilder<Matrix4>(
          valueListenable: _transformationController,
          builder: (context, matrix, _) {
            final rawScale = matrix.getMaxScaleOnAxis();
            final s = rawScale > 1e-4 ? rawScale : 1.0;

            // Old:
            // final selected = _selectedAnnotation;
            // Annotation? selectedCanvasAnn;
            // double? inlineFontSize;
            // if (_inlineTextPos != null && _editingAnnotationId != null) {
            //   for (final ann in _canvasAnnotations) {
            //     if (ann.id == _editingAnnotationId) {
            //       inlineFontSize = (ann.fontSize * s).clamp(8.0, 160.0);
            //       break;
            //     }
            //   }
            // }
            // if (selected != null && selected.id != _editingAnnotationId) {
            //   final projection = _projectionFor(_canvasSize);
            //   selectedCanvasAnn = selected.mappedToCanvasSpace(projection);
            // }
            final liveCanvasSize = Size(
              viewportSize.width,
              math.max(1.0, viewportSize.height - 40.0),
            );
            final projection = _projectionFor(liveCanvasSize);
            final canvasAnnotations = _canvasAnnotationsFor(projection);
            // Gene - Dec, 26, 2026: hide single-item action bar during magnifierTarget drag or multi-select
            // Old:
            // final isTransforming =
            //     _isDraggingAnnotation ||
            //     _isResizingAnnotation ||
            //     _isRotatingAnnotation ||
            //     _currentAnnHandle == _AnnHandle.curve;
            final isTransforming =
                _isDraggingAnnotation ||
                _isResizingAnnotation ||
                _isRotatingAnnotation ||
                _currentAnnHandle == AnnHandle.curve ||
                _currentAnnHandle == AnnHandle.magnifierTarget;

            Annotation? editingCanvasAnn;
            if (_inlineTextPos != null && _editingAnnotationId != null) {
              for (final ann in canvasAnnotations) {
                if (ann.id == _editingAnnotationId) {
                  editingCanvasAnn = ann;
                  break;
                }
              }
            }
            final inlineFontSize = editingCanvasAnn != null
                ? (editingCanvasAnn.fontSize * s).clamp(8.0, 160.0)
                : null;

            Annotation? selectedCanvasAnn;
            if (!isTransforming &&
                _selectedAnnotationIds.length <= 1 &&
                _selectedAnnotationId != null &&
                _selectedAnnotationId != _editingAnnotationId &&
                projection.isValid) {
              for (final ann in canvasAnnotations) {
                if (ann.id == _selectedAnnotationId &&
                    !ann.isHidden &&
                    !ann.isLocked) {
                  selectedCanvasAnn = ann;
                  break;
                }
              }
            }

            Rect? vpCropRect;
            if (_activeCropRect != null &&
                _activeCropRect!.width > 10.0 / s &&
                _activeCropRect!.height > 10.0 / s) {
              vpCropRect = _canvasRectToViewport(_activeCropRect!, matrix);
            }

            Rect? vpSelectedBounds;
            if (selectedCanvasAnn != null) {
              // Old:
              // final rawBounds = AnnotationRenderer.selectionRect(
              //   selectedCanvasAnn,
              //   viewScale: s,
              // );
              final rawBounds = AnnotationRenderer.rotatedSelectionBounds(
                selectedCanvasAnn,
                viewScale: s,
              );
              if (rawBounds != Rect.zero) {
                final projected = _canvasRectToViewport(rawBounds, matrix);
                if (projected.overlaps(Offset.zero & viewportSize)) {
                  vpSelectedBounds = projected;
                }
              }
            }

            // Gene - Dec, 8, 2026: project marquee selection bounds for the Copy/Cut/Delete pill
            Rect? vpFloatingSelectionBounds;
            if (widget.activeTool == CanvasTool.select &&
                _floatingSelectionRect != null &&
                !_isDraggingSelection &&
                _selectionMarquee == null) {
              final projected = _canvasRectToViewport(
                _floatingSelectionRect!,
                matrix,
              );
              if (projected.overlaps(Offset.zero & viewportSize)) {
                vpFloatingSelectionBounds = projected;
              }
            }

            return Stack(
              children: [
                if (widget.activeTool == CanvasTool.ocr &&
                    _ocrRegion != null) ...[
                  () {
                    final vpOcr = _canvasRectToViewport(_ocrRegion!, matrix);
                    return Positioned.fromRect(
                      rect: vpOcr.inflate(1.0),
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: t.onActive, width: 2.2),
                          ),
                        ),
                      ),
                    );
                  }(),
                  () {
                    final vpOcr = _canvasRectToViewport(_ocrRegion!, matrix);
                    return Positioned.fromRect(
                      rect: vpOcr,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: t.ink.withValues(alpha: 0.1),
                            border: Border.all(color: t.ink, width: 1.4),
                          ),
                        ),
                      ),
                    );
                  }(),
                ],
                if (vpCropRect != null)
                  _buildCropActionBar(vpCropRect, viewportSize),
                // Old:
                // if (vpSelectedBounds != null)
                //   _buildDeleteChip(vpSelectedBounds, viewportSize),
                if (vpSelectedBounds != null && selectedCanvasAnn != null)
                  _buildSelectionActionBar(
                    t,
                    selectedCanvasAnn,
                    vpSelectedBounds,
                    viewportSize,
                  ),
                // Gene - Dec, 8, 2026: render Copy/Cut/Delete pill below active marquee selection
                if (vpFloatingSelectionBounds != null)
                  _buildFloatingSelectionActionBar(
                    t,
                    vpFloatingSelectionBounds,
                    viewportSize,
                  ),
                if (_inlineTextPos != null)
                  _buildInlineTextEditor(
                    _canvasToViewport(_inlineTextPos!, matrix),
                    viewportSize,
                    inlineFontSize ?? widget.fontSize,
                    editingAnn: editingCanvasAnn,
                    viewScale: s,
                  ),
                if (widget.activeTool == CanvasTool.colorPicker &&
                    _hoverPos != null &&
                    _hoverColor != null)
                  _buildMagnifierLoupe(
                    _canvasToViewport(_hoverPos!, matrix),
                    viewportSize,
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPanoramicNavigationHud(SnipTheme t) {
    return ValueListenableBuilder<Matrix4>(
      valueListenable: _transformationController,
      builder: (context, matrix, _) {
        final viewport = _viewportSize;
        final imgSize = _imageSize;
        if (viewport.isEmpty || imgSize.isEmpty) {
          return const SizedBox.shrink();
        }
        final scale = matrix.getMaxScaleOnAxis();
        // Gene - Dec, 26, 2026: use framed bounds and framed fitScale in panoramic HUD readout
        // Old implementation:
        // final b = computePanoramicBounds(
        //   viewportSize: viewport,
        //   imageSize: imgSize,
        //   scale: scale,
        // );
        // final storage = matrix.storage;
        // final tx = storage[12];
        // final ty = storage[13];
        //
        // final canvasSize = Size(
        //   viewport.width,
        //   math.max(1.0, viewport.height - 40.0),
        // );
        // final fitScale = math.min(
        //   canvasSize.width / imgSize.width,
        //   canvasSize.height / imgSize.height,
        // );
        final b = computePanoramicBounds(
          viewportSize: viewport,
          imageSize: imgSize,
          scale: scale,
          imgRectOverride: _framedPanBounds(viewport),
        );
        final storage = matrix.storage;
        final tx = storage[12];
        final ty = storage[13];

        final canvasSize = Size(
          viewport.width,
          math.max(1.0, viewport.height - 40.0),
        );
        final fit = _framingFitFor(canvasSize);
        final fitScale = fit != null
            ? (fit.imageRect.width / imgSize.width)
            : math.min(
                canvasSize.width / imgSize.width,
                canvasSize.height / imgSize.height,
              );
        final nativePct = fitScale > 0
            ? (scale * fitScale * 100.0).round()
            : 100;
        final isPano = _isPanoramicAspect(imgSize);
        final isZoomed = (scale - 1.0).abs() > 0.02;

        final scaledW = b.imgRect.width * scale;
        final scaledH = b.imgRect.height * scale;
        final showV = b.canPanY && scaledH > viewport.height + 2.0;
        final showH = b.canPanX && scaledW > viewport.width + 2.0;

        const barThickness = 8.0;
        const hitThickness = 14.0;
        final vTrackH = math.max(48.0, viewport.height - (showH ? 28.0 : 16.0));
        final hTrackW = math.max(48.0, viewport.width - (showV ? 28.0 : 16.0));
        final scrollRangeY = math.max(1.0, b.maxTy - b.minTy);
        final scrollRangeX = math.max(1.0, b.maxTx - b.minTx);

        final vThumbH = (vTrackH * (viewport.height / scaledH)).clamp(
          36.0,
          vTrackH,
        );
        final vTravel = math.max(1.0, vTrackH - vThumbH);
        final vProgress = ((b.maxTy - ty) / scrollRangeY).clamp(0.0, 1.0);
        final vThumbTop = vProgress * vTravel;

        final hThumbW = (hTrackW * (viewport.width / scaledW)).clamp(
          36.0,
          hTrackW,
        );
        final hTravel = math.max(1.0, hTrackW - hThumbW);
        final hProgress = ((b.maxTx - tx) / scrollRangeX).clamp(0.0, 1.0);
        final hThumbLeft = hProgress * hTravel;

        return Stack(
          children: [
            if (showV)
              Positioned(
                right: 3,
                top: 8,
                width: hitThickness,
                height: vTrackH,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    final targetProg =
                        ((d.localPosition.dy - vThumbH / 2.0) / vTravel).clamp(
                          0.0,
                          1.0,
                        );
                    final targetTy = b.maxTy - targetProg * scrollRangeY;
                    _panBy(Offset(0, targetTy - ty));
                  },
                  onVerticalDragUpdate: (d) {
                    final deltaTy = -(d.delta.dy / vTravel) * scrollRangeY;
                    _panBy(Offset(0, deltaTy));
                  },
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      width: barThickness,
                      height: vTrackH,
                      decoration: BoxDecoration(
                        color: t.surface.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Stack(
                        children: [
                          Positioned(
                            top: vThumbTop,
                            left: 0,
                            right: 0,
                            height: vThumbH,
                            child: Container(
                              decoration: BoxDecoration(
                                color: t.inkMuted.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: t.border.withValues(alpha: 0.6),
                                  width: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (showH)
              Positioned(
                left: 8,
                bottom: 3,
                width: hTrackW,
                height: hitThickness,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) {
                    final targetProg =
                        ((d.localPosition.dx - hThumbW / 2.0) / hTravel).clamp(
                          0.0,
                          1.0,
                        );
                    final targetTx = b.maxTx - targetProg * scrollRangeX;
                    _panBy(Offset(targetTx - tx, 0));
                  },
                  onHorizontalDragUpdate: (d) {
                    final deltaTx = -(d.delta.dx / hTravel) * scrollRangeX;
                    _panBy(Offset(deltaTx, 0));
                  },
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      width: hTrackW,
                      height: barThickness,
                      decoration: BoxDecoration(
                        color: t.surface.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Stack(
                        children: [
                          Positioned(
                            left: hThumbLeft,
                            top: 0,
                            bottom: 0,
                            width: hThumbW,
                            child: Container(
                              decoration: BoxDecoration(
                                color: t.inkMuted.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: t.border.withValues(alpha: 0.6),
                                  width: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (isPano || isZoomed)
              Positioned(
                left: 12,
                bottom: showH ? 20 : 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: t.surface.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: t.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CanvasQuickChip(
                        label: 'Fit',
                        active: !isZoomed,
                        theme: t,
                        onTap: _fitToScreen,
                      ),
                      const SizedBox(width: 4),
                      CanvasQuickChip(
                        label: '1:1',
                        active: (nativePct - 100).abs() <= 3 && isZoomed,
                        theme: t,
                        onTap: _zoomToActualNativeSize,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${nativePct.clamp(1, 3200)}% native',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState() {
    final t = SnipTheme.of(context);

    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 36),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: t.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: t.isDark ? 0.35 : 0.06),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 14,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Image.asset(
                  'assets/images/app_logo.png',
                  fit: BoxFit.cover,
                  errorBuilder: (ctx, err, stack) => ColoredBox(
                    color: t.surfaceRaised,
                    child: Icon(
                      Icons.crop_free_rounded,
                      size: 40,
                      color: t.emphasis,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Welcome to SnipSnap',
              style: TextStyle(
                color: t.ink,
                fontSize: 22,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Capture any screen area or open an existing image to start annotating, framing, and extracting text.',
              textAlign: TextAlign.center,
              style: TextStyle(color: t.inkMuted, fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 20),
            // Gene - Nov, 08, 2026: Upgraded empty state into a Quick Launchpad with clickable action pills for Snip Area, Full Screen, Record Area, Record Screen, Open Image, and Paste Clipboard.
            // Old implementation:
            // Row(
            //   mainAxisAlignment: MainAxisAlignment.center,
            //   children: [
            //     _emptyStatePill(
            //       t,
            //       Icons.crop_free_rounded,
            //       'Snip Area',
            //       'Ctrl+Shift+X',
            //     ),
            //     const SizedBox(width: 8),
            //     _emptyStatePill(
            //       t,
            //       Icons.file_open_rounded,
            //       'Open Image',
            //       Platform.isMacOS ? 'Cmd+O' : 'Ctrl+O',
            //     ),
            //   ],
            // ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _emptyStatePill(
                  t,
                  Icons.crop_free_rounded,
                  'Snip Area',
                  'Ctrl+Shift+X',
                  onTap: widget.onQuickSnipArea,
                ),
                _emptyStatePill(
                  t,
                  Icons.fullscreen_rounded,
                  'Full Screen',
                  Platform.isMacOS ? 'Cmd+Shift+2' : 'Ctrl+Shift+2',
                  onTap: widget.onQuickSnipFull,
                ),
                _emptyStatePill(
                  t,
                  Icons.videocam_rounded,
                  'Record Area',
                  Platform.isMacOS ? 'Cmd+Shift+R' : 'Ctrl+Shift+R',
                  onTap: widget.onQuickRecordArea,
                ),
                _emptyStatePill(
                  t,
                  Icons.fiber_manual_record_rounded,
                  'Record Screen',
                  Platform.isMacOS ? 'Cmd+Shift+7' : 'Ctrl+Shift+7',
                  onTap: widget.onQuickRecordFull,
                ),
                _emptyStatePill(
                  t,
                  Icons.file_open_rounded,
                  'Open Image',
                  Platform.isMacOS ? 'Cmd+O' : 'Ctrl+O',
                  onTap: widget.onQuickOpenFile,
                ),
                _emptyStatePill(
                  t,
                  Icons.content_paste_rounded,
                  'Paste Image',
                  Platform.isMacOS ? 'Cmd+V' : 'Ctrl+V',
                  onTap: widget.onQuickPasteClipboard,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyStatePill(
    SnipTheme t,
    IconData icon,
    String label,
    String shortcut, {
    VoidCallback? onTap,
  }) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: t.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: t.border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: t.emphasis),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: t.ink,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            shortcut,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: t.inkFaint,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        hoverColor: t.hoverFill,
        onTap: onTap,
        child: content,
      ),
    );
  }

  // Gene - Nov, 20, 2026: Position crop action bar cleanly in viewport coordinates so it never scales or clips off-screen when zoomed.
  // Old: Widget _buildCropActionBar() {
  Widget _buildCropActionBar(Rect cropRect, Size size) {
    final t = SnipTheme.of(context);
    final rawCropRect = _activeCropRect;
    if (rawCropRect == null) return const SizedBox.shrink();

    double barTop = cropRect.bottom + 14;
    if (barTop > size.height - 92) {
      barTop = math.max(12, cropRect.top - 86);
      if (barTop < 12) barTop = math.max(12, cropRect.bottom - 86);
    }
    barTop = barTop.clamp(12.0, math.max(12.0, size.height - 92)).toDouble();
    final barLeft = (cropRect.center.dx - 125)
        .clamp(12.0, math.max(12.0, size.width - 272))
        .toDouble();

    final imageRect = _imageRect;
    final isExpanded =
        rawCropRect.left < imageRect.left - 1 ||
        rawCropRect.top < imageRect.top - 1 ||
        rawCropRect.right > imageRect.right + 1 ||
        rawCropRect.bottom > imageRect.bottom + 1;

    return Positioned(
      left: barLeft,
      top: barTop,
      child: Material(
        color: t.surface,
        elevation: 8,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: t.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: t.surfaceRaised,
                      foregroundColor: t.emphasis,
                      side: BorderSide(color: t.emphasis, width: 1.2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: Text(
                      isExpanded ? 'Apply Expansion' : 'Apply Crop',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    onPressed: _applyCrop,
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.ink,
                      side: BorderSide(color: t.border),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.close_rounded, size: 16),
                    label: const Text('Cancel', style: TextStyle(fontSize: 12)),
                    onPressed: () {
                      _mutate(() {
                        _activeCropRect = null;
                        _cropRectIsPristine = false;
                      });
                      widget.onToolSelected?.call(CanvasTool.select);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 5),
              // Gene - Nov, 08, 2026: Added aspect ratio presets (Free, 16:9, 4:3, 1:1) and Reset below main Crop actions so the bar remains narrow.
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final preset in const <(String, double?)>[
                    ('Free', null),
                    ('16:9', 16 / 9),
                    ('4:3', 4 / 3),
                    ('1:1', 1.0),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: InkWell(
                        key: ValueKey('crop-ratio-${preset.$1}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _applyCropAspectRatio(preset.$2),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: t.surfaceRaised,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: t.border,
                              width: t.hairline,
                            ),
                          ),
                          child: Text(
                            preset.$1,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: t.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  InkWell(
                    key: const ValueKey('crop-reset-btn'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      _mutate(() {
                        _activeCropRect = imageRect;
                        _cropRectIsPristine = true;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: t.surfaceRaised,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: t.border, width: t.hairline),
                      ),
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: t.inkMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Gene - Nov, 23, 2026: Replaced lone top-right delete chip (which collided with corner handle) with a Skeleton-themed contextual action pill anchored cleanly below/above the selected item.
  // Old:
  // Widget _buildDeleteChip(Rect selectedBounds, Size viewportSize) {
  //   final t = SnipTheme.of(context);
  //   final left = (selectedBounds.topRight.dx - 10)
  //       .clamp(4.0, math.max(4.0, viewportSize.width - 28.0))
  //       .toDouble();
  //   final top = (selectedBounds.topRight.dy - 14)
  //       .clamp(4.0, math.max(4.0, viewportSize.height - 28.0))
  //       .toDouble();
  //   return Positioned(
  //     left: left,
  //     top: top,
  //     child: Tooltip(
  //       message: 'Delete selected annotation (Delete / Backspace)',
  //       child: Material(
  //         color: t.danger,
  //         elevation: 4,
  //         shape: const CircleBorder(),
  //         child: InkWell(
  //           customBorder: const CircleBorder(),
  //           onTap: _deleteSelectedAnnotation,
  //           child: Padding(
  //             padding: const EdgeInsets.all(5),
  //             child: Icon(Icons.close_rounded, size: 14, color: t.onDanger),
  //           ),
  //         ),
  //       ),
  //     ),
  //   );
  // }
  // Gene - Dec, 8, 2026: Copy/Cut/Delete floating action bar for active marquee regions
  Widget _buildFloatingSelectionActionBar(
    SnipTheme t,
    Rect vpBounds,
    Size viewportSize,
  ) {
    Widget actionButton({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 450),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(6),
            hoverColor: t.hoverFill,
            onTap: onTap,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Icon(icon, size: 15, color: color ?? t.ink),
            ),
          ),
        ),
      );
    }

    const barHeight = 36.0;
    const estimatedWidth = 3 * 30.0 + 22.0;

    double top = vpBounds.bottom + 12.0;
    if (top + barHeight > viewportSize.height - 10.0) {
      top = vpBounds.top - barHeight - 12.0;
    }
    top = top
        .clamp(8.0, math.max(8.0, viewportSize.height - barHeight - 8.0))
        .toDouble();
    final left = (vpBounds.center.dx - estimatedWidth / 2)
        .clamp(8.0, math.max(8.0, viewportSize.width - estimatedWidth - 8.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        key: const ValueKey('floating-selection-action-bar'),
        color: t.surfaceRaised,
        elevation: 6,
        shadowColor: Colors.black38,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: t.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              actionButton(
                key: const ValueKey('floating-selection-action-copy'),
                icon: Icons.copy_rounded,
                tooltip: 'Copy selected region (Cmd/Ctrl+C)',
                onTap: () => _copyFloatingSelectionToClipboard(cut: false),
              ),
              const SizedBox(width: 2),
              actionButton(
                key: const ValueKey('floating-selection-action-cut'),
                icon: Icons.content_cut_rounded,
                tooltip: 'Cut selected region (Cmd/Ctrl+X)',
                onTap: () => _copyFloatingSelectionToClipboard(cut: true),
              ),
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: t.border,
              ),
              actionButton(
                key: const ValueKey('floating-selection-action-delete'),
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete selected region (Delete / Backspace)',
                color: t.danger,
                onTap: _deleteFloatingSelection,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionActionBar(
    SnipTheme t,
    Annotation selectedAnn,
    Rect vpBounds,
    Size viewportSize,
  ) {
    final canStraighten =
        selectedAnn.tool == CanvasTool.arrow &&
        selectedAnn.controlPoint != null;
    final canResetRotation = selectedAnn.rotation.abs() > 0.005;
    final canEditText = selectedAnn.tool == CanvasTool.text;

    Widget actionButton({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 450),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(6),
            hoverColor: t.hoverFill,
            onTap: onTap,
            child: SizedBox(
              width: 28,
              height: 28,
              child: Icon(icon, size: 15, color: color ?? t.ink),
            ),
          ),
        ),
      );
    }

    final buttons = <Widget>[
      actionButton(
        key: const ValueKey('selection-action-duplicate'),
        icon: Icons.copy_rounded,
        tooltip: 'Duplicate (Cmd/Ctrl+D)',
        onTap: _duplicateSelectedAnnotation,
      ),
      actionButton(
        key: const ValueKey('selection-action-front'),
        icon: Icons.flip_to_front_rounded,
        tooltip: 'Bring to Front',
        onTap: _bringSelectedToFront,
      ),
      actionButton(
        key: const ValueKey('selection-action-back'),
        icon: Icons.flip_to_back_rounded,
        tooltip: 'Send to Back',
        onTap: _sendSelectedToBack,
      ),
      if (canStraighten)
        actionButton(
          key: const ValueKey('selection-action-straighten'),
          icon: Icons.linear_scale_rounded,
          tooltip: 'Straighten Arrow',
          onTap: _straightenSelectedArrow,
        ),
      if (canResetRotation)
        actionButton(
          key: const ValueKey('selection-action-reset-rotation'),
          icon: Icons.rotate_left_rounded,
          tooltip: 'Reset Rotation (0°)',
          onTap: _resetSelectedRotation,
        ),
      if (canEditText)
        actionButton(
          key: const ValueKey('selection-action-edit-text'),
          icon: Icons.edit_rounded,
          tooltip: 'Edit Text (Double-click)',
          onTap: () => _startInlineTextEdit(
            selectedAnn.startPoint ?? Offset.zero,
            existing: selectedAnn,
          ),
        ),
    ];

    const barHeight = 36.0;
    final totalButtonCount = buttons.length + 1;
    final estimatedWidth = totalButtonCount * 30.0 + 22.0;

    double top = vpBounds.bottom + 12.0;
    if (top + barHeight > viewportSize.height - 10.0) {
      final extraTop = AnnotationRenderer.supportsRotation(selectedAnn.tool)
          ? AnnotationRenderer.rotationHandleGap + 14.0
          : 12.0;
      top = vpBounds.top - barHeight - extraTop;
    }
    top = top
        .clamp(8.0, math.max(8.0, viewportSize.height - barHeight - 8.0))
        .toDouble();
    final left = (vpBounds.center.dx - estimatedWidth / 2)
        .clamp(8.0, math.max(8.0, viewportSize.width - estimatedWidth - 8.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        key: const ValueKey('selection-action-bar'),
        color: t.surfaceRaised,
        elevation: 6,
        shadowColor: Colors.black38,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: t.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int i = 0; i < buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: 2),
                buttons[i],
              ],
              Container(
                width: 1,
                height: 16,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                color: t.border,
              ),
              actionButton(
                key: const ValueKey('selection-action-delete'),
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete selected annotation (Delete / Backspace)',
                color: t.danger,
                onTap: _deleteSelectedAnnotation,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Gene - Nov, 23, 2026: Adopt existing text annotation styling immediately in the inline editor so double-click edits match the canvas without a 1-frame flash.
  // Old: Widget _buildInlineTextEditor() {
  Widget _buildInlineTextEditor(
    Offset vpPos,
    Size viewportSize,
    double editorFontSize, {
    Annotation? editingAnn,
    double viewScale = 1.0,
  }) {
    if (_inlineTextPos == null) return const SizedBox.shrink();

    final t = SnipTheme.of(context);
    final effectiveColor = editingAnn?.color ?? widget.activeColor;
    final effectiveFilled = editingAnn?.fill ?? widget.isFilled;
    final effectiveBg = editingAnn != null
        ? editingAnn.backgroundColor
        : widget.textBackgroundColor;
    final effectiveRadius = editingAnn != null
        ? editingAnn.borderRadius * viewScale
        : widget.borderRadius;
    final showBg = effectiveFilled && effectiveBg != null && effectiveBg.a > 0;
    final frameBg = showBg ? effectiveBg : t.surface;

    final left = (vpPos.dx - 8)
        .clamp(10.0, math.max(10.0, viewportSize.width - 160.0))
        .toDouble();
    final top = (vpPos.dy - 6)
        .clamp(10.0, math.max(10.0, viewportSize.height - 60.0))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(minWidth: 120, maxWidth: 450),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: frameBg,
            borderRadius: BorderRadius.circular(
              effectiveRadius.clamp(4.0, 16.0),
            ),
            border: Border.all(
              color: t.ringOn(frameBg, backdrop: t.surface),
              width: 2.0,
            ),
            boxShadow: const [
              BoxShadow(
                color: Colors.black38,
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: IntrinsicWidth(
            child: TextField(
              focusNode: _inlineTextFocusNode,
              controller: _inlineTextController,
              autofocus: true,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              style: TextStyle(
                color: effectiveColor,
                fontSize: editorFontSize,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
              decoration: InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                hintText: 'Type text here...',
                hintStyle: TextStyle(color: t.inkMuted, fontSize: 13),
              ),
              onSubmitted: (_) => _commitInlineText(),
              onTapOutside: (_) => _commitInlineText(),
            ),
          ),
        ),
      ),
    );
  }

  // Old: Widget _buildMagnifierLoupe() {
  Widget _buildMagnifierLoupe(Offset vpPos, Size size) {
    final t = SnipTheme.of(context);
    final color = _hoverColor;
    final pixelPos = _hoverPixelPos;
    final cached = _cachedSourceImage;
    if (_hoverPos == null ||
        color == null ||
        pixelPos == null ||
        cached == null) {
      return const SizedBox.shrink();
    }

    final hex =
        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
    final rgb =
        'RGB(${(color.r * 255).round()}, ${(color.g * 255).round()}, ${(color.b * 255).round()})';

    double left = vpPos.dx + 20;
    double top = vpPos.dy - 120;
    if (left + 120 > size.width) left = vpPos.dx - 120;
    if (top < 10) top = vpPos.dy + 25;

    return Positioned(
      left: left.clamp(10.0, math.max(10.0, size.width - 130)),
      top: top.clamp(10.0, math.max(10.0, size.height - 150)),
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Circular 9x9 Zoom Grid Loupe. The brief names "the loupe
            // frame" itself as an example of chrome that sits on unknown
            // image pixels near the cursor, so — like the crop and
            // floating-selection boundaries, and the OCR marquee — the
            // outer ring is a paired onActive/ink halo rather than a single
            // `ink` ring that could blend into a similarly-toned screenshot
            // region right where the user is about to sample a colour.
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: t.onActive, width: 2.2),
              ),
              child: Center(
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: t.ink, width: 1.6),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black45,
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child: CustomPaint(
                      size: const Size(80, 80),
                      painter: LoupeGridPainter(
                        theme: t,
                        sourceImage: cached,
                        centerPixel: pixelPos,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            // Color readout badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: t.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: t.border),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          // A sampled pixel from a screenshot with an alpha
                          // channel (e.g. a cropped/erased region) can be
                          // translucent — this badge paints it on
                          // t.surfaceRaised, so that's the real backdrop.
                          border: Border.all(
                            color: t.ringOn(color, backdrop: t.surfaceRaised),
                            width: 0.8,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        hex,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'monospace',
                          color: t.ink,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  Text(rgb, style: TextStyle(fontSize: 9, color: t.inkMuted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
