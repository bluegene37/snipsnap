import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../models/canvas_framing.dart';
import '../../utils/framing_layout.dart';
import '../../utils/snip_theme.dart';

/// Shared offscreen and viewport painter for canvas framing (backdrop,
/// drop shadow, inset margin, window chrome, content clip, and rim border).
///
/// Both the live editor canvas and [RenderService] paint through these static
/// helpers so preview and exported PNGs stay pixel-identical.
class FramingRenderer {
  const FramingRenderer._();

  // Gene - Dec, 26, 2026: allow scaling the transparency grid tile size for high-res captures
  // static void paintBackdrop(
  //   Canvas canvas,
  //   Rect outRect,
  //   CanvasFraming framing, {
  //   ui.Image? backdropImage,
  //   Color? autoEdgeColor,
  //   bool drawTransparencyGrid = false,
  //   SnipTheme? gridTheme,
  // }) {
  //   if (outRect.isEmpty) return;
  //
  //   switch (framing.backdropKind) {
  //     case FramingBackdropKind.transparent:
  //       if (!drawTransparencyGrid) return;
  //       _paintTransparencyGrid(canvas, outRect, gridTheme);
  static void paintBackdrop(
    Canvas canvas,
    Rect outRect,
    CanvasFraming framing, {
    ui.Image? backdropImage,
    Color? autoEdgeColor,
    bool drawTransparencyGrid = false,
    SnipTheme? gridTheme,
    double transparencyGridTileSize = 12.0,
  }) {
    if (outRect.isEmpty) return;

    switch (framing.backdropKind) {
      case FramingBackdropKind.transparent:
        if (!drawTransparencyGrid) return;
        _paintTransparencyGrid(
          canvas,
          outRect,
          gridTheme,
          transparencyGridTileSize: transparencyGridTileSize,
        );
      case FramingBackdropKind.solid:
        canvas.drawRect(outRect, Paint()..color = framing.solidColor);
      case FramingBackdropKind.image:
        if (backdropImage != null) {
          final srcSize = Size(
            backdropImage.width.toDouble(),
            backdropImage.height.toDouble(),
          );
          if (!srcSize.isEmpty) {
            final fitted = applyBoxFit(BoxFit.cover, srcSize, outRect.size);
            final srcRect = Alignment.center.inscribe(
              fitted.source,
              Offset.zero & srcSize,
            );
            final dstRect = Alignment.center.inscribe(
              fitted.destination,
              outRect,
            );
            canvas.drawImageRect(
              backdropImage,
              srcRect,
              dstRect,
              Paint()..filterQuality = FilterQuality.high,
            );
            return;
          }
        }
        _paintPresetGradient(canvas, outRect, framing.presetBackdropId);
      case FramingBackdropKind.gradient:
        _paintPresetGradient(canvas, outRect, framing.presetBackdropId);
      case FramingBackdropKind.mesh:
        final spec = backdropSpecById(framing.presetBackdropId);
        canvas.drawRect(outRect, Paint()..color = spec.meshBaseColor);
        for (final spot in spec.meshSpots) {
          final gradient = RadialGradient(
            center: spot.center,
            radius: spot.radius,
            colors: <Color>[spot.color, spot.color.withValues(alpha: 0.0)],
          );
          canvas.drawRect(
            outRect,
            Paint()..shader = gradient.createShader(outRect),
          );
        }
    }
  }

  static void _paintPresetGradient(
    Canvas canvas,
    Rect outRect,
    String presetId,
  ) {
    final spec = backdropSpecById(presetId);
    canvas.drawRect(
      outRect,
      Paint()..shader = spec.linearGradient.createShader(outRect),
    );
  }

  // Gene - Dec, 26, 2026: scale tile size to avoid tens of thousands of drawRect calls on 4K/5K rects
  // static void _paintTransparencyGrid(
  //   Canvas canvas,
  //   Rect outRect,
  //   SnipTheme? gridTheme,
  // ) {
  //   final lightTile = gridTheme?.canvas ?? const Color(0xFFF2F2F0);
  //   final darkTile = gridTheme?.border ?? const Color(0xFFD8D8D5);
  //   const tileSize = 12.0;
  //
  //   canvas.save();
  //   canvas.clipRect(outRect);
  //   canvas.drawRect(outRect, Paint()..color = lightTile);
  //
  //   final darkPaint = Paint()..color = darkTile;
  //   final cols = (outRect.width / tileSize).ceil();
  //   final rows = (outRect.height / tileSize).ceil();
  static void _paintTransparencyGrid(
    Canvas canvas,
    Rect outRect,
    SnipTheme? gridTheme, {
    double transparencyGridTileSize = 12.0,
  }) {
    final lightTile = gridTheme?.canvas ?? const Color(0xFFF2F2F0);
    final darkTile = gridTheme?.border ?? const Color(0xFFD8D8D5);
    var tileSize = math.max(
      12.0,
      math.max(
        transparencyGridTileSize,
        math.max(outRect.width, outRect.height) / 96.0,
      ),
    );
    const maxCells = 10000;
    var cols = (outRect.width / tileSize).ceil();
    var rows = (outRect.height / tileSize).ceil();
    if (cols * rows > maxCells) {
      tileSize *= math.sqrt((cols * rows) / maxCells);
      cols = (outRect.width / tileSize).ceil();
      rows = (outRect.height / tileSize).ceil();
    }

    canvas.save();
    canvas.clipRect(outRect);
    canvas.drawRect(outRect, Paint()..color = lightTile);

    final darkPaint = Paint()..color = darkTile;
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < cols; col++) {
        if ((row + col).isOdd) {
          canvas.drawRect(
            Rect.fromLTWH(
              outRect.left + col * tileSize,
              outRect.top + row * tileSize,
              tileSize,
              tileSize,
            ),
            darkPaint,
          );
        }
      }
    }
    canvas.restore();
  }

  static void paintCardUnderlay(
    Canvas canvas,
    FramingLayout layout,
    CanvasFraming framing, {
    Color? autoEdgeColor,
  }) {
    if (layout.cardRect.isEmpty) return;

    final u = layout.unitScale;
    final cardRRect = RRect.fromRectAndRadius(
      layout.cardRect,
      Radius.circular(layout.scaledRadius),
    );

    if (framing.shadowPreset != FramingShadowPreset.none) {
      final (
        ambientAlpha,
        ambientBlur,
        ambientDy,
        keyAlpha,
        keyBlur,
        keyDy,
      ) = switch (framing.shadowPreset) {
        FramingShadowPreset.none => (0.0, 0.0, 0.0, 0.0, 0.0, 0.0),
        FramingShadowPreset.soft => (
          0.14,
          14.0 * u,
          4.0 * u,
          0.18,
          28.0 * u,
          12.0 * u,
        ),
        FramingShadowPreset.medium => (
          0.18,
          18.0 * u,
          6.0 * u,
          0.28,
          42.0 * u,
          18.0 * u,
        ),
        FramingShadowPreset.dramatic => (
          0.24,
          26.0 * u,
          8.0 * u,
          0.42,
          64.0 * u,
          26.0 * u,
        ),
      };

      canvas.drawRRect(
        cardRRect.shift(Offset(0, ambientDy)),
        Paint()
          ..color = const Color(0xFF000000).withValues(alpha: ambientAlpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, ambientBlur),
      );
      canvas.drawRRect(
        cardRRect.shift(Offset(0, keyDy)),
        Paint()
          ..color = const Color(0xFF000000).withValues(alpha: keyAlpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, keyBlur),
      );
    }

    canvas.save();
    canvas.clipRRect(cardRRect);

    if (layout.scaledInset > 0) {
      canvas.drawRect(
        layout.insetRect,
        Paint()..color = autoEdgeColor ?? const Color(0xFFFFFFFF),
      );
    }

    final titlebar = layout.titlebarRect;
    if (titlebar != null && !titlebar.isEmpty) {
      _paintWindowChrome(canvas, titlebar, framing, u);
    }

    canvas.restore();
  }

  static void _paintWindowChrome(
    Canvas canvas,
    Rect titlebar,
    CanvasFraming framing,
    double u,
  ) {
    switch (framing.windowChrome) {
      case FramingWindowChrome.none:
        return;
      case FramingWindowChrome.macOsDark:
      case FramingWindowChrome.macOsLight:
        final isDark = framing.windowChrome == FramingWindowChrome.macOsDark;
        final bg = isDark ? const Color(0xFF232428) : const Color(0xFFF3F4F6);
        final divider =
            (isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
                .withValues(alpha: 0.08);
        final textColor = isDark
            ? const Color(0xFFE4E4E7)
            : const Color(0xFF3F3F46);

        canvas.drawRect(titlebar, Paint()..color = bg);
        _paintTitlebarDivider(canvas, titlebar, divider, u);

        const dotColors = <Color>[
          Color(0xFFFF5F56),
          Color(0xFFFFBD2E),
          Color(0xFF27C93F),
        ];
        final radius = 5.5 * u;
        for (var i = 0; i < dotColors.length; i++) {
          final cx = titlebar.left + (16.0 + i * 18.0) * u;
          canvas.drawCircle(
            Offset(cx, titlebar.center.dy),
            radius,
            Paint()..color = dotColors[i],
          );
        }

        if (framing.windowTitle.isNotEmpty) {
          _paintTitleText(
            canvas,
            titlebar,
            framing.windowTitle,
            textColor,
            fontSize: 12.0 * u,
            centered: true,
            maxWidth: math.max(0.0, titlebar.width - 140.0 * u),
            leftPadding: 0.0,
          );
        }
      case FramingWindowChrome.windowsDark:
      case FramingWindowChrome.windowsLight:
        final isDark = framing.windowChrome == FramingWindowChrome.windowsDark;
        final bg = isDark ? const Color(0xFF1F2024) : const Color(0xFFF3F4F6);
        final divider =
            (isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
                .withValues(alpha: 0.08);
        final textColor = isDark
            ? const Color(0xFFE4E4E7)
            : const Color(0xFF27272A);
        final glyphColor = isDark
            ? const Color(0xFFD4D4D8)
            : const Color(0xFF3F3F46);

        canvas.drawRect(titlebar, Paint()..color = bg);
        _paintTitlebarDivider(canvas, titlebar, divider, u);

        if (framing.windowTitle.isNotEmpty) {
          _paintTitleText(
            canvas,
            titlebar,
            framing.windowTitle,
            textColor,
            fontSize: 12.0 * u,
            centered: false,
            maxWidth: math.max(0.0, titlebar.width - 120.0 * u),
            leftPadding: 14.0 * u,
          );
        }

        final glyphPaint = Paint()
          ..color = glyphColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 * u
          ..strokeCap = StrokeCap.round;
        final cy = titlebar.center.dy;
        final half = 4.5 * u;

        final closeX = titlebar.right - 20.0 * u;
        canvas.drawLine(
          Offset(closeX - half, cy - half),
          Offset(closeX + half, cy + half),
          glyphPaint,
        );
        canvas.drawLine(
          Offset(closeX + half, cy - half),
          Offset(closeX - half, cy + half),
          glyphPaint,
        );

        final maxX = titlebar.right - 50.0 * u;
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(maxX, cy),
            width: half * 2,
            height: half * 2,
          ),
          glyphPaint,
        );

        final minX = titlebar.right - 80.0 * u;
        canvas.drawLine(
          Offset(minX - half, cy),
          Offset(minX + half, cy),
          glyphPaint,
        );
      case FramingWindowChrome.browserMinimal:
        canvas.drawRect(titlebar, Paint()..color = const Color(0xFFF4F4F5));
        _paintTitlebarDivider(
          canvas,
          titlebar,
          const Color(0xFF000000).withValues(alpha: 0.08),
          u,
        );

        final dotRadius = 4.5 * u;
        final dotPaint = Paint()..color = const Color(0xFFD4D4D8);
        for (var i = 0; i < 3; i++) {
          final cx = titlebar.left + (16.0 + i * 16.0) * u;
          canvas.drawCircle(
            Offset(cx, titlebar.center.dy),
            dotRadius,
            dotPaint,
          );
        }

        final pillWidth = math.min(titlebar.width * 0.48, 320.0 * u);
        final pillHeight = math.min(22.0 * u, titlebar.height - 6.0 * u);
        if (pillWidth > 16.0 * u && pillHeight > 6.0 * u) {
          final pillRect = Rect.fromCenter(
            center: titlebar.center,
            width: pillWidth,
            height: pillHeight,
          );
          final pillRRect = RRect.fromRectAndRadius(
            pillRect,
            Radius.circular(pillHeight / 2),
          );
          canvas.drawRRect(pillRRect, Paint()..color = const Color(0xFFFFFFFF));
          canvas.drawRRect(
            pillRRect,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.0 * u
              ..color = const Color(0xFFE4E4E7),
          );

          final urlLabel = framing.windowTitle.isEmpty
              ? 'snipsnap.local'
              : framing.windowTitle;
          _paintTitleText(
            canvas,
            pillRect,
            urlLabel,
            const Color(0xFF52525B),
            fontSize: 11.0 * u,
            centered: true,
            maxWidth: math.max(0.0, pillWidth - 16.0 * u),
            leftPadding: 0.0,
          );
        }
    }
  }

  static void _paintTitlebarDivider(
    Canvas canvas,
    Rect titlebar,
    Color color,
    double u,
  ) {
    final thickness = math.max(1.0, u);
    canvas.drawRect(
      Rect.fromLTWH(
        titlebar.left,
        titlebar.bottom - thickness,
        titlebar.width,
        thickness,
      ),
      Paint()..color = color,
    );
  }

  static void _paintTitleText(
    Canvas canvas,
    Rect bounds,
    String text,
    Color color, {
    required double fontSize,
    required bool centered,
    required double maxWidth,
    required double leftPadding,
  }) {
    if (maxWidth <= 0) return;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: maxWidth);
    try {
      final dx = centered
          ? bounds.center.dx - painter.width / 2
          : bounds.left + leftPadding;
      final dy = bounds.center.dy - painter.height / 2;
      painter.paint(canvas, Offset(dx, dy));
    } finally {
      painter.dispose();
    }
  }

  static RRect contentClipRRect(FramingLayout layout, CanvasFraming framing) {
    if (layout.scaledInset > 0) {
      return RRect.fromRectAndRadius(layout.contentRect, Radius.zero);
    }
    if (layout.titlebarRect != null) {
      return RRect.fromRectAndCorners(
        layout.contentRect,
        bottomLeft: Radius.circular(layout.scaledRadius),
        bottomRight: Radius.circular(layout.scaledRadius),
      );
    }
    return RRect.fromRectAndRadius(
      layout.contentRect,
      Radius.circular(layout.scaledRadius),
    );
  }

  static void paintCardRim(
    Canvas canvas,
    FramingLayout layout,
    CanvasFraming framing,
  ) {
    if (layout.scaledRim <= 0 || layout.cardRect.isEmpty) return;
    final rimRect = layout.cardRect.deflate(layout.scaledRim / 2);
    if (rimRect.isEmpty) return;
    final rimRadius = math.max(0.0, layout.scaledRadius - layout.scaledRim / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rimRect, Radius.circular(rimRadius)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = layout.scaledRim
        ..color = const Color(0x38FFFFFF),
    );
  }
}
