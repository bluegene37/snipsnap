import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/canvas_framing.dart';
import '../services/render_service.dart';

@immutable
class FramingLayout {
  static const double maxOutputDimension = 16384.0;
  static const double baseTitlebarHeight = 36.0;

  final Size imageSize;
  final Size outputSize;
  final Rect cardRect;
  final Rect? titlebarRect;
  final Rect insetRect;
  final Rect contentRect;
  final double unitScale;
  final double scaledPadding;
  final double scaledInset;
  final double scaledRadius;
  final double scaledRim;
  final double titlebarHeight;

  const FramingLayout._({
    required this.imageSize,
    required this.outputSize,
    required this.cardRect,
    required this.titlebarRect,
    required this.insetRect,
    required this.contentRect,
    required this.unitScale,
    required this.scaledPadding,
    required this.scaledInset,
    required this.scaledRadius,
    required this.scaledRim,
    required this.titlebarHeight,
  });

  factory FramingLayout.compute({
    required Size imageSize,
    required CanvasFraming framing,
  }) {
    final unitScale = imageSize.isEmpty
        ? 1.0
        : (math.min(imageSize.width, imageSize.height) / 800.0)
              .clamp(1.0, 2.5)
              .toDouble();

    final scaledPadding = framing.padding * unitScale;
    var scaledInset = framing.inset * unitScale;
    final scaledRadius = framing.cornerRadius * unitScale;
    final scaledRim = framing.rimBorderWidth * unitScale;
    var titlebarHeight = framing.windowChrome.isVisible
        ? baseTitlebarHeight * unitScale
        : 0.0;

    final rawCardWidth = imageSize.width + scaledInset * 2;
    final rawCardHeight = titlebarHeight + imageSize.height + scaledInset * 2;
    final baseOutW = rawCardWidth + scaledPadding * 2;
    final baseOutH = rawCardHeight + scaledPadding * 2;

    var outW = baseOutW;
    var outH = baseOutH;
    final targetRatio = framing.aspectRatio.ratio;
    if (targetRatio != null && baseOutW > 0 && baseOutH > 0) {
      final currentRatio = baseOutW / baseOutH;
      if (currentRatio < targetRatio) {
        outW = baseOutH * targetRatio;
        outH = baseOutH;
      } else if (currentRatio > targetRatio) {
        outW = baseOutW;
        outH = baseOutW / targetRatio;
      }
    }

    outW = outW.roundToDouble();
    outH = outH.roundToDouble();

    outW = math.max(imageSize.width, math.min(outW, maxOutputDimension));
    outH = math.max(imageSize.height, math.min(outH, maxOutputDimension));

    // Shrink inset/titlebar only when GPU clamping leaves less room than the card needs.
    if (imageSize.width + scaledInset * 2 > outW) {
      scaledInset = math.max(0.0, (outW - imageSize.width) / 2.0);
    }
    final availVerticalExtra = math.max(0.0, outH - imageSize.height);
    if (titlebarHeight + scaledInset * 2 > availVerticalExtra) {
      if (availVerticalExtra >= titlebarHeight) {
        scaledInset = math.min(
          scaledInset,
          (availVerticalExtra - titlebarHeight) / 2.0,
        );
      } else {
        scaledInset = 0.0;
        titlebarHeight = availVerticalExtra;
      }
    }

    final cardWidth = imageSize.width + scaledInset * 2;
    final cardHeight = titlebarHeight + imageSize.height + scaledInset * 2;
    final cardLeft = (outW - cardWidth) / 2.0;
    final cardTop = (outH - cardHeight) / 2.0;

    final cardRect = Rect.fromLTWH(cardLeft, cardTop, cardWidth, cardHeight);
    final titlebarRect = framing.windowChrome.isVisible
        ? Rect.fromLTWH(cardLeft, cardTop, cardWidth, titlebarHeight)
        : null;
    final insetRect = Rect.fromLTWH(
      cardLeft,
      cardTop + titlebarHeight,
      cardWidth,
      cardHeight - titlebarHeight,
    );
    final contentRect = Rect.fromLTWH(
      cardLeft + scaledInset,
      cardTop + titlebarHeight + scaledInset,
      imageSize.width,
      imageSize.height,
    );

    return FramingLayout._(
      imageSize: imageSize,
      outputSize: Size(outW, outH),
      cardRect: cardRect,
      titlebarRect: titlebarRect,
      insetRect: insetRect,
      contentRect: contentRect,
      unitScale: unitScale,
      scaledPadding: scaledPadding,
      scaledInset: scaledInset,
      scaledRadius: scaledRadius,
      scaledRim: scaledRim,
      titlebarHeight: titlebarHeight,
    );
  }

  ({Rect outerRect, double displayScale, Rect imageRect}) fitInViewport(
    Size canvasSize,
  ) {
    final outerRect = RenderService.imageRectInCanvas(
      imageSize: outputSize,
      canvasSize: canvasSize,
    );
    if (outerRect.isEmpty || outputSize.isEmpty) {
      return (outerRect: Rect.zero, displayScale: 1.0, imageRect: Rect.zero);
    }

    final displayScale = outerRect.width / outputSize.width;
    final imageRect = Rect.fromLTWH(
      outerRect.left + contentRect.left * displayScale,
      outerRect.top + contentRect.top * displayScale,
      contentRect.width * displayScale,
      contentRect.height * displayScale,
    );
    return (
      outerRect: outerRect,
      displayScale: displayScale,
      imageRect: imageRect,
    );
  }
}
