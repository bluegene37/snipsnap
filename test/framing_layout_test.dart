import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/services/render_service.dart';
import 'package:snipsnap/utils/canvas_projection.dart';
import 'package:snipsnap/utils/framing_layout.dart';

void main() {
  group('FramingLayout constants', () {
    test('exposes exact GPU cap and base titlebar height', () {
      expect(FramingLayout.maxOutputDimension, 16384.0);
      expect(FramingLayout.baseTitlebarHeight, 36.0);
    });
  });

  group('FramingLayout.compute', () {
    test('clamps unitScale between 1.0 and 2.5 based on min dimension', () {
      final small = FramingLayout.compute(
        imageSize: const Size(400, 300),
        framing: CanvasFraming.defaults,
      );
      expect(small.unitScale, 1.0);

      final base = FramingLayout.compute(
        imageSize: const Size(800, 1200),
        framing: CanvasFraming.defaults,
      );
      expect(base.unitScale, 1.0);

      final mid = FramingLayout.compute(
        imageSize: const Size(1600, 1200),
        framing: CanvasFraming.defaults,
      );
      expect(mid.unitScale, closeTo(1.5, 1e-9));

      final large = FramingLayout.compute(
        imageSize: const Size(3840, 2160),
        framing: CanvasFraming.defaults,
      );
      expect(large.unitScale, 2.5);

      final empty = FramingLayout.compute(
        imageSize: Size.zero,
        framing: CanvasFraming.defaults,
      );
      expect(empty.unitScale, 1.0);
    });

    test('computes centered auto-aspect layout without window chrome', () {
      final framing = CanvasFraming(
        enabled: true,
        padding: 48,
        inset: 16,
        cornerRadius: 14,
        rimBorderWidth: 1,
        aspectRatio: FramingAspectRatio.auto,
        windowChrome: FramingWindowChrome.none,
      );

      final layout = FramingLayout.compute(
        imageSize: const Size(800, 600),
        framing: framing,
      );

      expect(layout.imageSize, const Size(800, 600));
      expect(layout.unitScale, 1.0);
      expect(layout.scaledPadding, 48.0);
      expect(layout.scaledInset, 16.0);
      expect(layout.scaledRadius, 14.0);
      expect(layout.scaledRim, 1.0);
      expect(layout.titlebarHeight, 0.0);
      expect(layout.titlebarRect, isNull);

      expect(layout.outputSize, const Size(928, 728));
      expect(layout.cardRect, const Rect.fromLTWH(48, 48, 832, 632));
      expect(layout.insetRect, const Rect.fromLTWH(48, 48, 832, 632));
      expect(layout.contentRect, const Rect.fromLTWH(64, 64, 800, 600));
      expect(layout.contentRect.size, layout.imageSize);
    });

    test('scales titlebar height and inset with visible window chrome', () {
      final framing = CanvasFraming(
        enabled: true,
        padding: 40,
        inset: 10,
        cornerRadius: 12,
        rimBorderWidth: 2,
        windowChrome: FramingWindowChrome.macOsDark,
      );

      final layout = FramingLayout.compute(
        imageSize: const Size(1600, 1200),
        framing: framing,
      );

      expect(layout.unitScale, closeTo(1.5, 1e-9));
      expect(layout.scaledPadding, closeTo(60.0, 1e-9));
      expect(layout.scaledInset, closeTo(15.0, 1e-9));
      expect(layout.scaledRadius, closeTo(18.0, 1e-9));
      expect(layout.scaledRim, closeTo(3.0, 1e-9));
      expect(layout.titlebarHeight, closeTo(54.0, 1e-9));

      expect(layout.outputSize, const Size(1750, 1404));
      expect(layout.cardRect, const Rect.fromLTWH(60, 60, 1630, 1284));
      expect(layout.titlebarRect, const Rect.fromLTWH(60, 60, 1630, 54));
      expect(layout.insetRect, const Rect.fromLTWH(60, 114, 1630, 1230));
      expect(layout.contentRect, const Rect.fromLTWH(75, 129, 1600, 1200));
    });

    test('expands width for wider target aspect ratio (16:9)', () {
      final framing = CanvasFraming(
        enabled: true,
        padding: 50,
        inset: 0,
        aspectRatio: FramingAspectRatio.ratio16x9,
      );

      final layout = FramingLayout.compute(
        imageSize: const Size(800, 800),
        framing: framing,
      );

      expect(layout.outputSize, const Size(1600, 900));
      expect(layout.cardRect, const Rect.fromLTWH(400, 50, 800, 800));
      expect(layout.contentRect, const Rect.fromLTWH(400, 50, 800, 800));
    });

    test('expands height for taller target aspect ratio (1:1 and 9:16)', () {
      final square = FramingLayout.compute(
        imageSize: const Size(1000, 500),
        framing: CanvasFraming(
          enabled: true,
          padding: 50,
          inset: 0,
          aspectRatio: FramingAspectRatio.ratio1x1,
        ),
      );
      expect(square.outputSize, const Size(1100, 1100));
      expect(square.cardRect, const Rect.fromLTWH(50, 300, 1000, 500));
      expect(square.contentRect, const Rect.fromLTWH(50, 300, 1000, 500));

      final portrait = FramingLayout.compute(
        imageSize: const Size(800, 600),
        framing: CanvasFraming(
          enabled: true,
          padding: 0,
          inset: 0,
          aspectRatio: FramingAspectRatio.ratio9x16,
        ),
      );
      expect(portrait.outputSize, const Size(800, 1422));
      expect(portrait.contentRect, const Rect.fromLTWH(0, 411, 800, 600));
    });

    test('rounds outputSize to whole pixels', () {
      final layout = FramingLayout.compute(
        imageSize: const Size(800, 600),
        framing: CanvasFraming(
          enabled: true,
          padding: 17.3,
          inset: 5.7,
          aspectRatio: FramingAspectRatio.ratio4x5,
        ),
      );

      expect(layout.outputSize.width, layout.outputSize.width.roundToDouble());
      expect(
        layout.outputSize.height,
        layout.outputSize.height.roundToDouble(),
      );
    });

    test(
      'caps output at maxOutputDimension and shrinks inset/chrome gracefully',
      () {
        final clampedWidth = FramingLayout.compute(
          imageSize: const Size(16350, 1000),
          framing: CanvasFraming(
            enabled: true,
            padding: 48,
            inset: 40,
            windowChrome: FramingWindowChrome.macOsDark,
          ),
        );

        expect(clampedWidth.outputSize.width, FramingLayout.maxOutputDimension);
        expect(clampedWidth.contentRect.size, const Size(16350, 1000));
        expect(clampedWidth.contentRect.left, greaterThanOrEqualTo(0));
        expect(
          clampedWidth.contentRect.right,
          lessThanOrEqualTo(clampedWidth.outputSize.width),
        );
        expect(clampedWidth.cardRect.left, greaterThanOrEqualTo(0));
        expect(
          clampedWidth.cardRect.right,
          lessThanOrEqualTo(clampedWidth.outputSize.width),
        );

        final maxExact = FramingLayout.compute(
          imageSize: const Size(16384, 16384),
          framing: CanvasFraming(
            enabled: true,
            padding: 48,
            inset: 20,
            windowChrome: FramingWindowChrome.macOsDark,
          ),
        );
        expect(maxExact.outputSize, const Size(16384, 16384));
        expect(maxExact.scaledInset, 0.0);
        expect(maxExact.titlebarHeight, 0.0);
        expect(maxExact.contentRect, const Rect.fromLTWH(0, 0, 16384, 16384));

        final oversized = FramingLayout.compute(
          imageSize: const Size(20000, 10000),
          framing: CanvasFraming(
            enabled: true,
            padding: 48,
            inset: 20,
            windowChrome: FramingWindowChrome.macOsDark,
          ),
        );
        expect(oversized.outputSize.width, 20000.0);
        expect(oversized.contentRect.size, const Size(20000, 10000));
        expect(oversized.contentRect.left, 0.0);
        expect(oversized.contentRect.right, 20000.0);
      },
    );
  });

  group('FramingLayout.fitInViewport', () {
    test(
      'projects outputSize and contentRect into viewport and pairs with CanvasProjection.fromImageRect',
      () {
        final layout = FramingLayout.compute(
          imageSize: const Size(800, 600),
          framing: CanvasFraming(enabled: true, padding: 100, inset: 0),
        );
        expect(layout.outputSize, const Size(1000, 800));

        const canvasSize = Size(500, 800);
        final fit = layout.fitInViewport(canvasSize);

        expect(
          fit.outerRect,
          RenderService.imageRectInCanvas(
            imageSize: layout.outputSize,
            canvasSize: canvasSize,
          ),
        );
        expect(fit.outerRect, const Rect.fromLTWH(0, 200, 500, 400));
        expect(fit.displayScale, closeTo(0.5, 1e-9));
        expect(fit.imageRect, const Rect.fromLTWH(50, 250, 400, 300));

        final projection = CanvasProjection.fromImageRect(
          imageSize: layout.imageSize,
          canvasSize: canvasSize,
          imageRect: fit.imageRect,
        );
        expect(projection.isValid, isTrue);
        expect(projection.toImage(fit.imageRect.topLeft), Offset.zero);
        expect(
          projection.toImage(fit.imageRect.bottomRight),
          const Offset(800, 600),
        );
      },
    );

    test('returns degenerate zero record for empty canvas or empty output', () {
      final layout = FramingLayout.compute(
        imageSize: const Size(800, 600),
        framing: CanvasFraming(enabled: true, padding: 48),
      );
      final emptyCanvas = layout.fitInViewport(Size.zero);
      expect(emptyCanvas.outerRect, Rect.zero);
      expect(emptyCanvas.displayScale, 1.0);
      expect(emptyCanvas.imageRect, Rect.zero);

      final emptyLayout = FramingLayout.compute(
        imageSize: Size.zero,
        framing: CanvasFraming(enabled: true, padding: 0, inset: 0),
      );
      final emptyOutput = emptyLayout.fitInViewport(const Size(500, 500));
      expect(emptyOutput.outerRect, Rect.zero);
      expect(emptyOutput.displayScale, 1.0);
      expect(emptyOutput.imageRect, Rect.zero);
    });
  });
}
