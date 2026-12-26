part of '../editor_canvas.dart';

// Gene - Dec, 26, 2026: extracted pixel sampling, floating selection, flood fill, and crop actions from editor_canvas.dart

extension _EditorCanvasSelection on EditorCanvasState {
  // ---------------------------------------------------------------------------
  // Pixel sampling tools
  // ---------------------------------------------------------------------------

  /// Converts a canvas point into a pixel coordinate of the source image, or
  /// null when the point lies outside the image (in the letterbox area).
  ({int x, int y})? _canvasPointToImagePixel(
    Offset localPos,
    int imgWidth,
    int imgHeight,
  ) {
    // Gene - Dec, 26, 2026: map pixel sampling against framed imageRect when framing is active
    // Old implementation:
    // final rect = RenderService.imageRectInCanvas(
    //   imageSize: Size(imgWidth.toDouble(), imgHeight.toDouble()),
    //   canvasSize: _canvasSize,
    // );
    final fit = _framingFitFor(_canvasSize);
    final rect =
        (fit != null &&
            _baseImage != null &&
            imgWidth == _baseImage!.width &&
            imgHeight == _baseImage!.height)
        ? fit.imageRect
        : RenderService.imageRectInCanvas(
            imageSize: Size(imgWidth.toDouble(), imgHeight.toDouble()),
            canvasSize: _canvasSize,
          );
    if (rect.isEmpty || !rect.contains(localPos)) return null;

    final x = ((localPos.dx - rect.left) / rect.width * imgWidth).round().clamp(
      0,
      imgWidth - 1,
    );
    final y = ((localPos.dy - rect.top) / rect.height * imgHeight)
        .round()
        .clamp(0, imgHeight - 1);
    return (x: x, y: y);
  }

  Future<void> _sampleColorAt(Offset localPos) async {
    img.Image? decoded = _cachedSourceImage;
    if (decoded == null) {
      final path = widget.imagePath;
      if (path == null || !File(path).existsSync()) return;
      try {
        decoded = await compute(
          img.decodeImage,
          await File(path).readAsBytes(),
        );
        if (!mounted) return;
        _cachedSourceImage = decoded;
      } catch (e) {
        debugPrint('Error loading image for sample: $e');
        return;
      }
    }
    if (decoded == null) return;

    final pixelPos = _canvasPointToImagePixel(
      localPos,
      decoded.width,
      decoded.height,
    );
    if (pixelPos == null) return;

    final pixel = decoded.getPixel(pixelPos.x, pixelPos.y);
    final sampled = Color.fromARGB(
      pixel.a.toInt(),
      pixel.r.toInt(),
      pixel.g.toInt(),
      pixel.b.toInt(),
    );
    final hex =
        '#${sampled.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
    await ClipboardService.copyText(hex);
    widget.onSampleColor?.call(sampled);
  }

  Future<ui.Image?> _imageToUiImage(img.Image image) async {
    try {
      final pngBytes = await compute(img.encodePng, image);
      final codec = await ui.instantiateImageCodec(
        Uint8List.fromList(pngBytes),
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (e) {
      debugPrint('Error converting image to ui.Image: $e');
      return null;
    }
  }

  Future<void> _extractFloatingSelection() async {
    if (_hasExtractedSelection) return;
    final origin = _floatingSelectionOriginRect;
    final path = widget.imagePath;
    if (origin == null || path == null || !File(path).existsSync()) return;

    try {
      img.Image? decoded = _cachedSourceImage;
      if (decoded == null) {
        decoded = await compute(
          img.decodeImage,
          await File(path).readAsBytes(),
        );
        if (!mounted) return;
        _cachedSourceImage = decoded;
      }
      if (decoded == null) return;

      final imageRect = _imageRect;
      if (imageRect.isEmpty) return;

      final scaleX = decoded.width / imageRect.width;
      final scaleY = decoded.height / imageRect.height;

      final relLeft = origin.left - imageRect.left;
      final relTop = origin.top - imageRect.top;
      final relRight = origin.right - imageRect.left;
      final relBottom = origin.bottom - imageRect.top;

      final pxX = (relLeft * scaleX).round().clamp(0, decoded.width - 1);
      final pxY = (relTop * scaleY).round().clamp(0, decoded.height - 1);
      final pxW = ((relRight - relLeft) * scaleX).round().clamp(
        1,
        decoded.width - pxX,
      );
      final pxH = ((relBottom - relTop) * scaleY).round().clamp(
        1,
        decoded.height - pxY,
      );

      final beforeFill = widget.onBeforeCanvasFill;
      if (beforeFill != null) await beforeFill();

      final extracted = ImageOperations.cutRegion(
        image: decoded,
        x: pxX,
        y: pxY,
        width: pxW,
        height: pxH,
      );
      if (extracted == null) return;

      final uiImg = await _imageToUiImage(extracted);
      if (!mounted) {
        uiImg?.dispose();
        return;
      }

      // Gene - Nov, 08, 2026: Use _encodePngFast (level: 1) for 4x-6x faster floating selection extraction.
      // Old implementation:
      // final cutBytes = await compute(img.encodePng, decoded);
      final cutBytes = await compute(_encodePngFast, decoded);
      if (!mounted || widget.imagePath != path) return;
      await File(path).writeAsBytes(cutBytes);
      // Targeted eviction only: the gallery thumbnail for this path must
      // refresh, but a global imageCache.clear() would force every other
      // thumbnail to re-decode too — the visible "everything flashes" bug.
      await evictImageFileFromCaches(path);

      _mutate(() {
        _cutSelectionImage = extracted;
        _floatingSelectionUiImage?.dispose();
        _floatingSelectionUiImage = uiImg;
        _hasExtractedSelection = true;
      });

      await _loadBaseImage();
      // The file just changed underneath the parent, at the same path and the
      // same pixel size, so nothing else tells it. `_deleteFloatingSelection`
      // reaches the bitmap through this method, so it is covered here too.
      if (mounted && widget.onImageBytesChanged != null) {
        _suppressNextRevisionReload = true;
        widget.onImageBytesChanged!.call();
      }
    } catch (e) {
      debugPrint('Error extracting floating selection: $e');
    }
  }

  /// Pastes the floating cut back into the bitmap and clears the selection.
  ///
  /// [toPath] and [throughImageRect] exist for the capture-switch path, which
  /// has to write into the capture the region was cut *out* of — by then
  /// `widget.imagePath` and `_imageRect` already describe the newly selected
  /// capture, and using them would stamp one capture's pixels into another
  /// capture's file. Every other caller wants the live values and passes
  /// neither.
  /// Turns the floating cut into a [CanvasTool.imagePatch] annotation carrying
  /// its own pixels, at the rect it was dropped on.
  ///
  /// Reported through `onAnnotationsLiveUpdated`, which does *not* push an undo
  /// state: the cut already pushed one before it took the pixels out of the
  /// bitmap (see the `onBeforeCanvasFill` call in `_extractFloatingSelection`),
  /// and that snapshot covers the annotation list too. A second push here would
  /// give the user an undo step that removes the patch but leaves the hole.
  Future<void> _dropCutAsObject(Rect rect, img.Image cutImg) async {
    final projection = _projection;
    if (!_canPlaceWrite(projection)) return;

    // Gene - Nov, 08, 2026: Use _encodePngFast (level: 1) for fast imagePatch encoding.
    // Old implementation:
    // final png = await compute(img.encodePng, cutImg);
    final png = await compute(_encodePngFast, cutImg);
    if (!mounted) return;

    final patch = Annotation(
      id: const Uuid().v4(),
      tool: CanvasTool.imagePatch,
      // Unused by the patch painter, which draws pixels — but `color` is
      // required and a transparent one cannot be mistaken for a real choice.
      color: const Color(0x00000000),
      startPoint: rect.topLeft,
      endPoint: rect.bottomRight,
      patchBytes: png,
    ).mappedToImageSpace(projection);

    widget.onAnnotationsLiveUpdated?.call([...widget.annotations, patch]);
    // Selected on arrival, so the piece the user just dropped is the thing the
    // handles are on and one drag moves it again.
    // Gene - Dec, 26, 2026: sync _selectedAnnotationIds when dropping a cut patch
    // Old: if (mounted) setState(() => _selectedAnnotationId = patch.id);
    if (mounted) {
      _mutate(() {
        _selectedAnnotationId = patch.id;
        _selectedAnnotationIds = {patch.id};
      });
      widget.onSelectedAnnotationIdsChanged?.call({patch.id});
    }
  }

  /// Ends the floating cut.
  ///
  /// On the live capture the piece becomes a [CanvasTool.imagePatch]
  /// annotation carrying its own pixels, so it stays selectable, movable,
  /// resizable and deletable until Flatten bakes it in — Snagit's model.
  /// Dropping a cut used to paste it straight back into the bitmap, which
  /// meant a mis-placed move could only be undone, never nudged.
  ///
  /// [toPath] and [throughImageRect] are the capture-switch path, which has to
  /// write into the capture the region was cut *out* of. That one still pastes
  /// into the file: the annotation list on screen belongs to the capture we
  /// have just moved to, so an object there would attach the pixels to the
  /// wrong image.
  Future<void> _commitFloatingSelection({
    String? toPath,
    Rect? throughImageRect,
  }) async {
    if (!_hasExtractedSelection ||
        _cutSelectionImage == null ||
        _floatingSelectionRect == null) {
      _floatingSelectionUiImage?.dispose();
      if (mounted) {
        _mutate(() {
          _floatingSelectionUiImage = null;
          _cutSelectionImage = null;
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
          _hasExtractedSelection = false;
        });
      }
      return;
    }

    final isForeignTarget = toPath != null && toPath != widget.imagePath;
    final path = toPath ?? widget.imagePath;
    final currentRect = _floatingSelectionRect!;
    final cutImg = _cutSelectionImage!;
    var wroteBitmap = false;

    try {
      if (!isForeignTarget) {
        await _dropCutAsObject(currentRect, cutImg);
        return;
      }

      // `_cachedSourceImage` tracks whatever the canvas is showing now, which
      // is the wrong bitmap once the target is a capture we have switched
      // away from — decode that file fresh instead, and leave the cache alone.
      img.Image? decoded = isForeignTarget ? null : _cachedSourceImage;
      if (decoded == null && path != null && File(path).existsSync()) {
        decoded = await compute(
          img.decodeImage,
          await File(path).readAsBytes(),
        );
        if (!isForeignTarget) _cachedSourceImage = decoded;
      }
      if (decoded != null && path != null) {
        final imageRect = throughImageRect ?? _imageRect;
        final scaleX = decoded.width / imageRect.width;
        final scaleY = decoded.height / imageRect.height;

        final relLeft = currentRect.left - imageRect.left;
        final relTop = currentRect.top - imageRect.top;
        final relRight = currentRect.right - imageRect.left;
        final relBottom = currentRect.bottom - imageRect.top;

        final dstX = (relLeft * scaleX).round();
        final dstY = (relTop * scaleY).round();
        final dstW = ((relRight - relLeft) * scaleX).round();
        final dstH = ((relBottom - relTop) * scaleY).round();

        ImageOperations.pasteRegion(
          destinationImage: decoded,
          subImage: cutImg,
          dstX: dstX,
          dstY: dstY,
          dstWidth: dstW,
          dstHeight: dstH,
        );

        // Gene - Nov, 08, 2026: Use _encodePngFast (level: 1) for fast floating selection paste.
        // Old implementation:
        // final pasted = await compute(img.encodePng, decoded);
        // await File(path).writeAsBytes(Uint8List.fromList(pasted));
        final pasted = await compute(_encodePngFast, decoded);
        await File(path).writeAsBytes(pasted);
        await evictImageFileFromCaches(path);
        wroteBitmap = true;
      }
    } catch (e) {
      debugPrint('Error committing floating selection: $e');
    } finally {
      _floatingSelectionUiImage?.dispose();
      if (mounted) {
        _mutate(() {
          _floatingSelectionUiImage = null;
          _cutSelectionImage = null;
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
          _hasExtractedSelection = false;
        });
        await _loadBaseImage();
      }
      // Only when the paste actually reached the file — an early bail or a
      // decode failure leaves the bitmap exactly as the parent already knows
      // it, and a spurious bump would throw away a valid OCR cache.
      if (wroteBitmap && mounted && widget.onImageBytesChanged != null) {
        // The suppression only ever applies to a revision bump for the bitmap
        // on screen. Claiming it for a write into a capture we just left would
        // make the *next* legitimate reload of the current capture a no-op.
        _suppressNextRevisionReload = !isForeignTarget;
        widget.onImageBytesChanged!.call();
      }
    }
  }

  Future<void> _deleteFloatingSelection() async {
    if (_floatingSelectionRect == null) return;
    if (!_hasExtractedSelection) {
      await _extractFloatingSelection();
    }
    _floatingSelectionUiImage?.dispose();
    _mutate(() {
      _floatingSelectionUiImage = null;
      _cutSelectionImage = null;
      _floatingSelectionRect = null;
      _floatingSelectionOriginRect = null;
      _hasExtractedSelection = false;
    });
  }

  // Gene - Dec, 8, 2026: copy marquee region without cutting a hole in the source image unless cut == true
  // Old implementation:
  // Future<void> _copyFloatingSelectionToClipboard({bool cut = false}) async {
  //   if (_floatingSelectionRect == null) return;
  //   if (!_hasExtractedSelection) {
  //     await _extractFloatingSelection();
  //   }
  //   if (_cutSelectionImage == null) return;
  //
  //   try {
  //     // Gene - Nov, 08, 2026: Use _encodePngFast and copyImageBytesToClipboard directly.
  //     // Old implementation:
  //     // final pngBytes = Uint8List.fromList(
  //     //   await compute(img.encodePng, _cutSelectionImage!),
  //     // );
  //     final pngBytes = await compute(_encodePngFast, _cutSelectionImage!);
  //     final copiedDirect = await ClipboardService.copyImageBytesToClipboard(
  //       pngBytes,
  //     );
  //     if (!copiedDirect) {
  //       final tempDir = Directory.systemTemp;
  //       final tempFile = File(
  //         '${tempDir.path}/snipsnap_sel_${DateTime.now().millisecondsSinceEpoch}.png',
  //       );
  //       await tempFile.writeAsBytes(pngBytes);
  //       await ClipboardService.copyImageToClipboard(tempFile.path);
  //     }
  //
  //     if (cut) {
  //       await _deleteFloatingSelection();
  //     }
  //   } catch (e) {
  //     debugPrint('Error copying selection to clipboard: $e');
  //   }
  // }

  // Gene - Dec, 26, 2026: map framed canvas rects to unframed canvas rects for RenderService.renderCroppedOrExpandedPng and onApplyCrop
  Rect _toUnframedCanvasRect(Rect canvasRect) {
    if (_activeFraming == null) return canvasRect;
    final canvasSize = _canvasSize;
    final imgSize = _imageSize;
    final proj = _projectionFor(canvasSize);
    if (!proj.isValid || imgSize.isEmpty || canvasSize.isEmpty) {
      return canvasRect;
    }
    final unframedProj = CanvasProjection(
      imageSize: imgSize,
      canvasSize: canvasSize,
    );
    if (!unframedProj.isValid) return canvasRect;
    return unframedProj.toCanvasRect(proj.toImageRect(canvasRect));
  }

  Future<void> _copyPngBytesWithTempFallback(Uint8List pngBytes) async {
    final copiedDirect = await ClipboardService.copyImageBytesToClipboard(
      pngBytes,
    );
    if (!copiedDirect) {
      final tempDir = Directory.systemTemp;
      final tempFile = File(
        '${tempDir.path}/snipsnap_sel_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await tempFile.writeAsBytes(pngBytes);
      await ClipboardService.copyImageToClipboard(tempFile.path);
    }
  }

  Future<void> _copyFloatingSelectionToClipboard({bool cut = false}) async {
    final rect = _floatingSelectionRect;
    if (rect == null) return;

    if (!cut && !_hasExtractedSelection) {
      final path = widget.imagePath;
      if (path == null || !File(path).existsSync()) return;
      try {
        final imageRect = _imageRect;
        final copyRect = imageRect.isEmpty ? rect : rect.intersect(imageRect);
        if (copyRect.width <= 0 || copyRect.height <= 0) return;

        Uint8List? pngBytes;
        final canvasSize = _canvasSize;
        if (!canvasSize.isEmpty) {
          // Old implementation:
          // final gpuCropped = await RenderService.renderCroppedOrExpandedPng(
          //   imagePath: path,
          //   annotations: widget.annotations,
          //   canvasSize: canvasSize,
          //   cropRectInCanvas: copyRect,
          // );
          final gpuCropped = await RenderService.renderCroppedOrExpandedPng(
            imagePath: path,
            annotations: widget.annotations,
            canvasSize: canvasSize,
            cropRectInCanvas: _toUnframedCanvasRect(copyRect),
          );
          pngBytes = gpuCropped?.bytes;
        }

        if (pngBytes == null) {
          img.Image? decoded = _cachedSourceImage;
          if (decoded == null) {
            decoded = await compute(
              img.decodeImage,
              await File(path).readAsBytes(),
            );
            if (!mounted) return;
            _cachedSourceImage = decoded;
          }
          if (decoded == null || imageRect.isEmpty) return;

          final scaleX = decoded.width / imageRect.width;
          final scaleY = decoded.height / imageRect.height;
          final relLeft = (copyRect.left - imageRect.left).clamp(
            0.0,
            imageRect.width,
          );
          final relTop = (copyRect.top - imageRect.top).clamp(
            0.0,
            imageRect.height,
          );
          final relRight = (copyRect.right - imageRect.left).clamp(
            0.0,
            imageRect.width,
          );
          final relBottom = (copyRect.bottom - imageRect.top).clamp(
            0.0,
            imageRect.height,
          );

          final pxX = (relLeft * scaleX).round().clamp(0, decoded.width - 1);
          final pxY = (relTop * scaleY).round().clamp(0, decoded.height - 1);
          final pxW = ((relRight - relLeft) * scaleX).round().clamp(
            1,
            decoded.width - pxX,
          );
          final pxH = ((relBottom - relTop) * scaleY).round().clamp(
            1,
            decoded.height - pxY,
          );

          final cropped = img.copyCrop(
            decoded,
            x: pxX,
            y: pxY,
            width: pxW,
            height: pxH,
          );
          pngBytes = await compute(_encodePngFast, cropped);
        }

        // Gene - Dec, 8, 2026: guard against null pngBytes before clipboard write
        // Old: if (!mounted) return;
        if (!mounted || pngBytes == null) return;
        await _copyPngBytesWithTempFallback(pngBytes);
        if (!mounted) return;
        _mutate(() {
          _floatingSelectionRect = null;
          _floatingSelectionOriginRect = null;
        });
        widget.onShowMessage?.call('Copied selected region to clipboard!');
      } catch (e) {
        debugPrint('Error copying selection to clipboard: $e');
      }
      return;
    }

    if (!_hasExtractedSelection) {
      await _extractFloatingSelection();
    }
    if (_cutSelectionImage == null) return;

    try {
      final pngBytes = await compute(_encodePngFast, _cutSelectionImage!);
      await _copyPngBytesWithTempFallback(pngBytes);

      if (cut) {
        await _deleteFloatingSelection();
      }
      if (mounted) {
        widget.onShowMessage?.call(
          cut
              ? 'Cut selected region to clipboard!'
              : 'Copied selected region to clipboard!',
        );
      }
    } catch (e) {
      debugPrint('Error copying selection to clipboard: $e');
    }
  }

  Future<void> _performCanvasFloodFill(Offset localPos) async {
    final path = widget.imagePath;
    if (path == null || !File(path).existsSync()) return;
    try {
      // Gene - Nov, 20, 2026: Fast Rust FFI RGBA scanline fill + native ImageIO/WIC PNG write when available (10x-30x faster than Dart decode+fill+encode), with clean Dart isolate fallback.
      var snapshotted = false;
      final beforeFill = widget.onBeforeCanvasFill;

      if (RustImageCore.isAvailable && _baseImage != null) {
        final uiImg = _baseImage!;
        final pixelPos = _canvasPointToImagePixel(
          localPos,
          uiImg.width,
          uiImg.height,
        );
        if (pixelPos == null) return;

        // Gene - Nov, 22, 2026: Request straight (un-premultiplied) RGBA bytes and honor ByteData view bounds before passing pixels to Rust floodFillRgba and PNG encoders.
        // Old implementation:
        // final raw = await uiImg.toByteData(format: ui.ImageByteFormat.rawRgba);
        // if (raw != null && mounted && widget.imagePath == path) {
        //   final argb = widget.activeColor.toARGB32();
        //   final packedRgba =
        //       (((argb >> 16) & 0xFF) << 24) |
        //       (((argb >> 8) & 0xFF) << 16) |
        //       ((argb & 0xFF) << 8) |
        //       ((argb >> 24) & 0xFF);
        //   final rgba = Uint8List.fromList(raw.buffer.asUint8List());
        final raw = await uiImg.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (raw != null && mounted && widget.imagePath == path) {
          final argb = widget.activeColor.toARGB32();
          final packedRgba =
              (((argb >> 16) & 0xFF) << 24) |
              (((argb >> 8) & 0xFF) << 16) |
              ((argb & 0xFF) << 8) |
              ((argb >> 24) & 0xFF);
          final rgba = Uint8List.fromList(
            raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
          );
          // Old order ran beforeFill() before knowing whether any pixel changed or native write succeeded,
          // which risked pushing an extra undo snapshot on fallback. Run pure in-memory fill first.
          final changed = RustImageCore.floodFillRgba(
            rgba: rgba,
            width: uiImg.width,
            height: uiImg.height,
            startX: pixelPos.x,
            startY: pixelPos.y,
            fillRgbaPacked: packedRgba,
            tolerancePercent: widget.fillTolerance,
            opacity: widget.opacity,
            isGlobal: widget.isGlobalFill,
          );
          if (!changed) return;

          if (beforeFill != null) {
            await beforeFill();
            snapshotted = true;
          }
          if (!mounted || widget.imagePath != path) return;

          final savedNatively = await CaptureService.saveRgbaToPng(
            rgba: rgba,
            width: uiImg.width,
            height: uiImg.height,
            targetPath: path,
          );
          if (savedNatively) {
            if (!mounted || widget.imagePath != path) return;
            await evictImageFileFromCaches(path);
            await _loadBaseImage();
            if (mounted && widget.onPerformCanvasFill != null) {
              _suppressNextRevisionReload = true;
              widget.onPerformCanvasFill!.call(localPos);
            }
            return;
          }
        }
      }

      final bytes = await File(path).readAsBytes();
      if (!mounted) return;

      img.Image? decoded = _cachedSourceImage;
      if (decoded == null) {
        decoded = await compute(img.decodeImage, bytes);
        if (!mounted) return;
        _cachedSourceImage = decoded;
      }
      if (decoded == null) return;

      final pixelPos = _canvasPointToImagePixel(
        localPos,
        decoded.width,
        decoded.height,
      );
      if (pixelPos == null) return;

      // Snapshot the pre-fill bitmap *before* it is overwritten for undo (only once across Rust/Dart paths).
      // Old:
      // final beforeFill = widget.onBeforeCanvasFill;
      // if (beforeFill != null) await beforeFill();
      if (!snapshotted && beforeFill != null) {
        await beforeFill();
        snapshotted = true;
      }
      if (!mounted) return;

      // The fill itself runs on a worker isolate: it is a per-pixel walk of the
      // whole bitmap, plus a full PNG re-encode. Both on the UI isolate froze
      // the window for seconds on a large capture.
      final filled = await compute(floodFillPng, (
        pngBytes: bytes,
        startX: pixelPos.x,
        startY: pixelPos.y,
        fillArgb: widget.activeColor.toARGB32(),
        tolerancePercent: widget.fillTolerance,
        opacity: widget.opacity,
        isGlobal: widget.isGlobalFill,
      ));
      // Null means nothing matched the click, so there is nothing to write.
      if (filled == null) return;
      // The capture can be switched while the fill runs; writing now would put
      // one capture's pixels into another capture's file.
      if (!mounted || widget.imagePath != path) return;

      await File(path).writeAsBytes(filled);
      await evictImageFileFromCaches(path);

      await _loadBaseImage();
      if (mounted && widget.onPerformCanvasFill != null) {
        _suppressNextRevisionReload = true;
        widget.onPerformCanvasFill!.call(localPos);
      }
    } catch (e) {
      debugPrint('Error performing flood fill: $e');
    }
  }

  void _applyCrop() {
    final rect = _activeCropRect;
    if (rect == null) return;
    // Gene - Dec, 26, 2026: convert framed crop rect to unframed canvas coords expected by RenderService
    // Old implementation:
    // widget.onApplyCrop?.call(rect);
    widget.onApplyCrop?.call(_toUnframedCanvasRect(rect));
    _mutate(() {
      _activeCropRect = null;
      _cropRectIsPristine = false;
    });
    widget.onToolSelected?.call(CanvasTool.select);
  }

  void _applyCropAspectRatio(double? ratio) {
    final imageRect = _imageRect;
    final current = _activeCropRect ?? imageRect;
    if (ratio == null) {
      _mutate(() {
        _activeCropRect = imageRect;
        _cropRectIsPristine = false;
      });
      return;
    }
    final center = current.center;
    double w = current.width;
    double h = w / ratio;
    if (h > imageRect.height) {
      h = imageRect.height;
      w = h * ratio;
    }
    if (w > imageRect.width) {
      w = imageRect.width;
      h = w / ratio;
    }
    _mutate(() {
      _activeCropRect = Rect.fromCenter(center: center, width: w, height: h);
      _cropRectIsPristine = false;
    });
  }
}
