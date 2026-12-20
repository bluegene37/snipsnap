import 'dart:ui' as ui;

// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'capture_selection.dart';

/// Coffee, not the stock system blue.
///
/// The wash over the desktop is warm rather than neutral black, which reads as
/// a tint rather than a grey veil. The selection itself is knocked clear, so
/// the region actually being captured always shows its true colours — the
/// palette never lies about what you are about to grab.
class CaptureColors {
  const CaptureColors._();

  /// Roasted brown: selection outline, grip strokes, Capture button.
  static const Color coffee = Color(0xFF6F4E37);

  /// The lighter tone the button lifts to on hover.
  static const Color crema = Color(0xFFC8A27A);

  /// Warm espresso wash over everything outside the selection.
  static const Color backdrop = Color(0x6B211710);

  /// Near-black bean for the dimension badge.
  static const Color bean = Color(0xE01C1310);

  // Gene - Nov, 13, 2026: Crimson accent for Video selector button.
  static const Color crimson = Color(0xFFC22E2E);
}

/// Full-screen region picker.
///
/// Releasing the drag settles the selection instead of capturing it: the
/// region stays put with grips on every corner and edge and a Capture button
/// beside it, and nothing is grabbed until that button is pressed (or Return).
/// Escape cancels.
///
/// Written in Flutter rather than per-platform so macOS, Windows and Linux get
/// the same overlay from one implementation — the interaction rules live in
/// [CaptureSelectionModel], which is tested without a screen.
// Gene - Oct, 27, 2026: Added optional onScrollingCapture callback to CaptureOverlay for panoramic capture.
// Old implementation:
// class CaptureOverlay extends StatefulWidget {
//   const CaptureOverlay({
//     super.key,
//     required this.onCapture,
//     required this.onCancel,
//     this.background,
//     this.devicePixelRatio = 1.0,
//   });
//
//   /// The chosen region, in the overlay's logical coordinates. The caller maps
//   /// it onto the screen bitmap.
//   final ValueChanged<Rect> onCapture;
//
//   final VoidCallback onCancel;
//
//   /// Pre-captured screen bitmap shown beneath the wash. Null renders the
//   /// overlay transparent, for a window that already shows the live desktop.
//   final ui.Image? background;
//
//   /// Used only for the `1234 × 567 px` readout, so it reports real pixels
//   /// rather than logical ones.
//   final double devicePixelRatio;
// Gene - Nov, 13, 2026: Added optional onRecordVideo callback so CaptureOverlay can offer a Capture / Video selector.
// Old implementation:
// class CaptureOverlay extends StatefulWidget {
//   const CaptureOverlay({
//     super.key,
//     required this.onCapture,
//     required this.onCancel,
//     this.onScrollingCapture,
//     this.background,
//     this.devicePixelRatio = 1.0,
//   });
//
//   final ValueChanged<Rect> onCapture;
//   final VoidCallback onCancel;
//   final ValueChanged<Rect>? onScrollingCapture;
//   final ui.Image? background;
//   final double devicePixelRatio;
class CaptureOverlay extends StatefulWidget {
  const CaptureOverlay({
    super.key,
    required this.onCapture,
    required this.onCancel,
    this.onScrollingCapture,
    this.onRecordVideo,
    this.background,
    this.devicePixelRatio = 1.0,
  });

  /// The chosen region, in the overlay's logical coordinates. The caller maps
  /// it onto the screen bitmap.
  final ValueChanged<Rect> onCapture;

  final VoidCallback onCancel;

  /// Optional callback triggered when initiating panoramic scrolling capture.
  final ValueChanged<Rect>? onScrollingCapture;

  /// Optional callback triggered when switching/starting video recording.
  final ValueChanged<Rect>? onRecordVideo;

  /// Pre-captured screen bitmap shown beneath the wash. Null renders the
  /// overlay transparent, for a window that already shows the live desktop.
  final ui.Image? background;

  /// Used only for the `1234 × 567 px` readout, so it reports real pixels
  /// rather than logical ones.
  final double devicePixelRatio;

  @override
  State<CaptureOverlay> createState() => _CaptureOverlayState();
}

class _CaptureOverlayState extends State<CaptureOverlay> {
  CaptureSelectionModel? _model;
  Size _lastSize = Size.zero;
  final FocusNode _focusNode = FocusNode();

  static const double _pillWidth = 122;
  static const double _scrollPillWidth = 108;
  static const double _videoPillWidth = 108;
  static const double _controlHeight = 34;
  static const double _controlGap = 8;

  // Gene - Oct, 27, 2026: Dynamically compute button size to include Scroll button when onScrollingCapture is set.
  // Gene - Nov, 13, 2026: Include Video pill width when onRecordVideo is set.
  // Old implementation:
  // Size get _buttonSize => Size(
  //   _pillWidth +
  //       (widget.onScrollingCapture != null
  //           ? _controlGap + _scrollPillWidth
  //           : 0) +
  //       _controlGap +
  //       _controlHeight,
  //   _controlHeight,
  // );
  Size get _buttonSize => Size(
    _pillWidth +
        (widget.onScrollingCapture != null
            ? _controlGap + _scrollPillWidth
            : 0) +
        (widget.onRecordVideo != null ? _controlGap + _videoPillWidth : 0) +
        _controlGap +
        _controlHeight,
    _controlHeight,
  );

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// The model is rebuilt when the overlay is resized — a display change or a
  /// window move — because every rule in it is expressed against the bounds.
  CaptureSelectionModel _modelFor(Size size) {
    final existing = _model;
    if (existing != null && size == _lastSize) return existing;
    _lastSize = size;
    final next = CaptureSelectionModel(bounds: Offset.zero & size);
    _model = next;
    return next;
  }

  void _confirm() {
    final m = _model;
    if (m == null || !m.hasUsableSelection) return;
    widget.onCapture(m.selection!);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      widget.onCancel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _confirm();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  MouseCursor _cursorFor(CaptureSelectionModel m, Offset point) {
    if (!m.showsChrome) return SystemMouseCursors.precise;
    return switch (m.gripAt(point)) {
      SelectionGrip.left ||
      SelectionGrip.right => SystemMouseCursors.resizeLeftRight,
      SelectionGrip.top ||
      SelectionGrip.bottom => SystemMouseCursors.resizeUpDown,
      SelectionGrip.topLeft ||
      SelectionGrip.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
      SelectionGrip.topRight ||
      SelectionGrip.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
      SelectionGrip.body => SystemMouseCursors.move,
      null => SystemMouseCursors.precise,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final model = _modelFor(size);
          final buttonRect = model.showsChrome
              ? model.captureButtonRect(_buttonSize)
              : Rect.zero;

          return Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (e) =>
                      setState(() => model.pointerDown(e.localPosition)),
                  onPointerMove: (e) =>
                      setState(() => model.pointerMove(e.localPosition)),
                  onPointerUp: (e) {
                    final wasClick = model.pointerUp();
                    // Gene - Nov, 13, 2026: Select full overlay bounds and open Capture / Video selector on a click without drag.
                    // Old implementation:
                    // if (wasClick) {
                    //   widget.onCapture(Offset.zero & size);
                    //   return;
                    // }
                    if (wasClick) {
                      setState(() => model.selectFullBounds());
                      return;
                    }
                    setState(() {});
                  },
                  child: _CursorLayer(
                    resolve: (point) => _cursorFor(model, point),
                    child: CustomPaint(
                      painter: _CaptureOverlayPainter(
                        selection:
                            model.showsChrome ||
                                model.phase == OverlayPhase.drawing
                            ? model.selection
                            : null,
                        grips: model.showsChrome
                            ? model.gripTargets().values.toList()
                            : const [],
                        background: widget.background,
                        devicePixelRatio: widget.devicePixelRatio,
                      ),
                      size: Size.infinite,
                    ),
                  ),
                ),
              ),

              // Gene - Oct, 27, 2026: Render Scroll button in settled control pill row when onScrollingCapture is set.
              // Old implementation:
              // if (!buttonRect.isEmpty)
              //   Positioned(
              //     left: buttonRect.left,
              //     top: buttonRect.top,
              //     width: buttonRect.width,
              //     height: buttonRect.height,
              //     child: Row(
              //       children: [
              //         SizedBox(
              //           width: _pillWidth,
              //           height: _controlHeight,
              //           child: _CaptureButton(onPressed: _confirm),
              //         ),
              //         const SizedBox(width: _controlGap),
              //         SizedBox(
              //           width: _controlHeight,
              //           height: _controlHeight,
              //           child: _CancelButton(onPressed: widget.onCancel),
              //         ),
              //       ],
              //     ),
              //   ),
              if (!buttonRect.isEmpty)
                Positioned(
                  left: buttonRect.left,
                  top: buttonRect.top,
                  width: buttonRect.width,
                  height: buttonRect.height,
                  child: Row(
                    children: [
                      SizedBox(
                        width: _pillWidth,
                        height: _controlHeight,
                        child: _CaptureButton(onPressed: _confirm),
                      ),
                      if (widget.onScrollingCapture != null) ...[
                        const SizedBox(width: _controlGap),
                        SizedBox(
                          width: _scrollPillWidth,
                          height: _controlHeight,
                          child: _ScrollButton(
                            onPressed: () {
                              final m = _model;
                              if (m == null || !m.hasUsableSelection) return;
                              widget.onScrollingCapture!(m.selection!);
                            },
                          ),
                        ),
                      ],
                      // Gene - Nov, 13, 2026: Render Video selector button beside Capture when onRecordVideo is provided.
                      if (widget.onRecordVideo != null) ...[
                        const SizedBox(width: _controlGap),
                        SizedBox(
                          width: _videoPillWidth,
                          height: _controlHeight,
                          child: _VideoButton(
                            onPressed: () {
                              final m = _model;
                              if (m == null || !m.hasUsableSelection) return;
                              widget.onRecordVideo!(m.selection!);
                            },
                          ),
                        ),
                      ],
                      const SizedBox(width: _controlGap),
                      SizedBox(
                        width: _controlHeight,
                        height: _controlHeight,
                        child: _CancelButton(onPressed: widget.onCancel),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Tracks the pointer purely to resolve the cursor, so grips advertise what
/// they do before you press.
class _CursorLayer extends StatefulWidget {
  const _CursorLayer({required this.resolve, required this.child});

  final MouseCursor Function(Offset) resolve;
  final Widget child;

  @override
  State<_CursorLayer> createState() => _CursorLayerState();
}

class _CursorLayerState extends State<_CursorLayer> {
  MouseCursor _cursor = SystemMouseCursors.precise;

  void _update(Offset point) {
    final next = widget.resolve(point);
    if (next != _cursor) setState(() => _cursor = next);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: _cursor,
      onHover: (e) => _update(e.localPosition),
      child: widget.child,
    );
  }
}

class _CaptureButton extends StatefulWidget {
  const _CaptureButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_CaptureButton> createState() => _CaptureButtonState();
}

class _CaptureButtonState extends State<_CaptureButton> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hot = true),
      onExit: (_) => setState(() => _hot = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _hot
                ? Color.lerp(CaptureColors.coffee, CaptureColors.crema, 0.35)
                : CaptureColors.coffee,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.photo_camera_rounded, size: 16, color: Colors.white),
              SizedBox(width: 7),
              Text(
                'Capture',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Gene - Oct, 27, 2026: Added _ScrollButton for initiating panoramic scrolling capture.
class _ScrollButton extends StatefulWidget {
  const _ScrollButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_ScrollButton> createState() => _ScrollButtonState();
}

class _ScrollButtonState extends State<_ScrollButton> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hot = true),
      onExit: (_) => setState(() => _hot = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _hot
                ? Color.lerp(CaptureColors.coffee, CaptureColors.crema, 0.35)
                : CaptureColors.coffee,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.unfold_more_rounded, size: 16, color: Colors.white),
              SizedBox(width: 6),
              Text(
                'Scroll',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Gene - Nov, 13, 2026: Added _VideoButton pill for choosing video recording from the capture selection bar.
class _VideoButton extends StatefulWidget {
  const _VideoButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_VideoButton> createState() => _VideoButtonState();
}

class _VideoButtonState extends State<_VideoButton> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hot = true),
      onExit: (_) => setState(() => _hot = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _hot
                ? Color.lerp(CaptureColors.crimson, Colors.white, 0.25)
                : CaptureColors.crimson,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.videocam_rounded, size: 16, color: Colors.white),
              SizedBox(width: 6),
              Text(
                'Video',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Discards the capture. Escape and right-click already do this, but neither
/// is visible — a control next to Capture is the only way out that announces
/// itself.
class _CancelButton extends StatefulWidget {
  const _CancelButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_CancelButton> createState() => _CancelButtonState();
}

class _CancelButtonState extends State<_CancelButton> {
  bool _hot = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hot = true),
      onExit: (_) => setState(() => _hot = false),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: Semantics(
          button: true,
          label: 'Cancel capture',
          child: DecoratedBox(
            decoration: BoxDecoration(
              // Deliberately quieter than Capture: this is the way out, not
              // the thing to reach for.
              color: _hot ? CaptureColors.coffee : CaptureColors.bean,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x55000000),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: const Center(
              child: Icon(Icons.close_rounded, size: 17, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptureOverlayPainter extends CustomPainter {
  _CaptureOverlayPainter({
    required this.selection,
    required this.grips,
    required this.background,
    required this.devicePixelRatio,
  });

  final Rect? selection;
  final List<Rect> grips;
  final ui.Image? background;
  final double devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;

    final bg = background;
    if (bg != null) {
      canvas.drawImageRect(
        bg,
        Rect.fromLTWH(0, 0, bg.width.toDouble(), bg.height.toDouble()),
        full,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    final sel = selection;

    // The wash, with the selection knocked out of it. evenOdd rather than two
    // draws so the hole is exact at any zoom and the edge stays crisp.
    final wash = Path()..addRect(full);
    if (sel != null && !sel.isEmpty) wash.addRect(sel);
    wash.fillType = PathFillType.evenOdd;
    canvas.drawPath(wash, Paint()..color = CaptureColors.backdrop);

    if (sel == null || sel.isEmpty) return;

    canvas.drawRect(
      sel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white,
    );
    canvas.drawRect(
      sel.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = CaptureColors.coffee,
    );

    for (final grip in grips) {
      final rrect = RRect.fromRectAndRadius(
        grip.deflate(1),
        const Radius.circular(2),
      );
      canvas.drawRRect(rrect, Paint()..color = Colors.white);
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = CaptureColors.coffee,
      );
    }

    _paintDimensions(canvas, size, sel);
  }

  void _paintDimensions(Canvas canvas, Size size, Rect sel) {
    if (sel.width <= 40 || sel.height <= 25) return;

    final w = (sel.width * devicePixelRatio).round();
    final h = (sel.height * devicePixelRatio).round();
    final painter = TextPainter(
      text: TextSpan(
        text: '$w × $h px',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    const padH = 7.0;
    const padV = 3.0;
    final badgeW = painter.width + padH * 2;
    final badgeH = painter.height + padV * 2;

    // Above the selection, dropping inside when it reaches the top edge.
    var top = sel.top - badgeH - 6;
    if (top < 4) top = sel.top + 6;
    var left = sel.left;
    if (left + badgeW > size.width - 4) left = size.width - badgeW - 4;
    if (left < 4) left = 4;

    final badge = Rect.fromLTWH(left, top, badgeW, badgeH);
    canvas.drawRRect(
      RRect.fromRectAndRadius(badge, const Radius.circular(4)),
      Paint()..color = CaptureColors.bean,
    );
    painter.paint(canvas, Offset(left + padH, top + padV));
  }

  @override
  bool shouldRepaint(covariant _CaptureOverlayPainter old) =>
      old.selection != selection ||
      old.background != background ||
      old.devicePixelRatio != devicePixelRatio ||
      old.grips.length != grips.length ||
      !_sameGrips(old.grips, grips);

  static bool _sameGrips(List<Rect> a, List<Rect> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
