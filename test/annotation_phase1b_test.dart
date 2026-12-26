import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/models/annotation.dart';
import 'package:snipsnap/models/tool_properties.dart';
import 'package:snipsnap/tools/magnifier_tool.dart';
import 'package:snipsnap/tools/spotlight_tool.dart';
import 'package:snipsnap/tools/tool_handler.dart';
import 'package:snipsnap/utils/constants.dart';

import 'tool_handlers_test.dart' show MockToolDelegate;

DragStartDetails _dragStart(Offset pos) =>
    DragStartDetails(localPosition: pos, globalPosition: pos);
DragUpdateDetails _dragUpdate(Offset pos) =>
    DragUpdateDetails(localPosition: pos, globalPosition: pos);
DragEndDetails _dragEnd() => DragEndDetails();
TapUpDetails _tapUp(Offset pos) => TapUpDetails(
  kind: PointerDeviceKind.mouse,
  localPosition: pos,
  globalPosition: pos,
);

Annotation _baseAnnotation({
  double magnification = 2.0,
  double dimOpacity = 0.60,
  bool isHidden = false,
  bool isLocked = false,
}) {
  return Annotation(
    id: 'p1b-1',
    tool: CanvasTool.spotlight,
    color: Colors.white,
    strokeWidth: 2.0,
    startPoint: const Offset(10, 20),
    endPoint: const Offset(110, 120),
    magnification: magnification,
    dimOpacity: dimOpacity,
    isHidden: isHidden,
    isLocked: isLocked,
  );
}

void main() {
  group('Annotation Phase 1B fields and clamping', () {
    test('exposes expected bounds constants and defaults', () {
      expect(Annotation.minMagnification, 1.5);
      expect(Annotation.maxMagnification, 4.0);
      expect(Annotation.minDimOpacity, 0.20);
      expect(Annotation.maxDimOpacity, 0.90);

      final ann = _baseAnnotation();
      expect(ann.magnification, 2.0);
      expect(ann.dimOpacity, 0.60);
      expect(ann.isHidden, isFalse);
      expect(ann.isLocked, isFalse);
    });

    test('clamps magnification and dimOpacity to bounds', () {
      expect(_baseAnnotation(magnification: 0.5).magnification, 1.5);
      expect(_baseAnnotation(magnification: 8.0).magnification, 4.0);
      expect(_baseAnnotation(dimOpacity: 0.01).dimOpacity, 0.20);
      expect(_baseAnnotation(dimOpacity: 0.99).dimOpacity, 0.90);

      final copied = _baseAnnotation().copyWith(
        magnification: 10.0,
        dimOpacity: 0.05,
        isHidden: true,
        isLocked: true,
      );
      expect(copied.magnification, 4.0);
      expect(copied.dimOpacity, 0.20);
      expect(copied.isHidden, isTrue);
      expect(copied.isLocked, isTrue);
    });

    test('guards NaN and Infinity to defaults before clamping', () {
      final nanAnn = _baseAnnotation(
        magnification: double.nan,
        dimOpacity: double.nan,
      );
      expect(nanAnn.magnification, 2.0);
      expect(nanAnn.dimOpacity, 0.60);

      final posInfAnn = _baseAnnotation(
        magnification: double.infinity,
        dimOpacity: double.infinity,
      );
      expect(posInfAnn.magnification, 2.0);
      expect(posInfAnn.dimOpacity, 0.60);

      final negInfAnn = _baseAnnotation(
        magnification: double.negativeInfinity,
        dimOpacity: double.negativeInfinity,
      );
      expect(negInfAnn.magnification, 2.0);
      expect(negInfAnn.dimOpacity, 0.60);
    });

    test('equality and hashCode include new fields', () {
      final base = _baseAnnotation();
      expect(base, equals(_baseAnnotation()));
      expect(base.hashCode, equals(_baseAnnotation().hashCode));

      expect(base, isNot(equals(base.copyWith(magnification: 3.0))));
      expect(base, isNot(equals(base.copyWith(dimOpacity: 0.75))));
      expect(base, isNot(equals(base.copyWith(isHidden: true))));
      expect(base, isNot(equals(base.copyWith(isLocked: true))));
    });
  });

  group('Annotation propsJson round-trip and hardening', () {
    test('round-trips magnification, dimOpacity, isHidden, and isLocked', () {
      final original = _baseAnnotation(
        magnification: 3.25,
        dimOpacity: 0.78,
        isHidden: true,
        isLocked: true,
      );

      final decoded =
          jsonDecode(jsonEncode(original.toPropsJson()))
              as Map<String, dynamic>;
      final restored = _baseAnnotation().withPropsJson(decoded);

      expect(restored.magnification, 3.25);
      expect(restored.dimOpacity, 0.78);
      expect(restored.isHidden, isTrue);
      expect(restored.isLocked, isTrue);
    });

    test('withPropsJson never throws on malformed or wrong-type entries', () {
      const existingRect = Rect.fromLTRB(5, 6, 50, 60);
      const existingCp = Offset(12, 34);
      const existingBg = Color(0xFF112233);
      const existingFill = Color(0xFF445566);

      final base =
          _baseAnnotation(
            magnification: 2.5,
            dimOpacity: 0.55,
            isHidden: true,
            isLocked: false,
          ).copyWith(
            borderRadius: 12.0,
            blurStrength: 16.0,
            rotation: 0.4,
            shapeKind: ShapeKind.ellipse,
            lineStyle: LineStyle.dashed,
            blurType: BlurType.pixelate,
            isDoubleArrow: true,
            hasShadow: true,
            rect: existingRect,
            controlPoint: existingCp,
            backgroundColor: existingBg,
            fillColor: existingFill,
          );

      final malformed = <String, dynamic>{
        'rect': {'l': 1, 't': 'bad', 'r': double.nan, 'b': 20},
        'controlPoint': {'x': double.infinity, 'y': 10},
        'borderRadius': -5.0,
        'blurStrength': double.nan,
        'rotation': 'not-a-num',
        'magnification': double.infinity,
        'dimOpacity': 'bad',
        'shapeKind': 42,
        'lineStyle': true,
        'blurType': 'nonexistent_enum_value',
        'isDoubleArrow': 'yes',
        'hasShadow': 1,
        'isHidden': 'true',
        'isLocked': 0,
        'backgroundColor': '0xFF000000',
        'fillColor': 12.5,
      };

      final restored = base.withPropsJson(malformed);

      expect(restored.rect, existingRect);
      expect(restored.controlPoint, existingCp);
      expect(restored.borderRadius, 12.0);
      expect(restored.blurStrength, 16.0);
      expect(restored.rotation, 0.4);
      expect(restored.magnification, 2.5);
      expect(restored.dimOpacity, 0.55);
      expect(restored.shapeKind, ShapeKind.ellipse);
      expect(restored.lineStyle, LineStyle.dashed);
      expect(restored.blurType, BlurType.pixelate);
      expect(restored.isDoubleArrow, isTrue);
      expect(restored.hasShadow, isTrue);
      expect(restored.isHidden, isTrue);
      expect(restored.isLocked, isFalse);
      expect(restored.backgroundColor, existingBg);
      expect(restored.fillColor, existingFill);
    });

    test(
      'withPropsJson preserves rect and controlPoint when maps are non-Maps',
      () {
        const existingRect = Rect.fromLTRB(1, 2, 3, 4);
        const existingCp = Offset(7, 8);
        final base = _baseAnnotation().copyWith(
          rect: existingRect,
          controlPoint: existingCp,
        );

        final restored = base.withPropsJson({
          'rect': 'invalid',
          'controlPoint': [1, 2],
          'borderRadius': double.nan,
        });

        expect(restored.rect, existingRect);
        expect(restored.controlPoint, existingCp);
        expect(restored.borderRadius, base.borderRadius);
      },
    );

    test('withPropsJson preserves Phase 1B fields when keys are omitted', () {
      final base = _baseAnnotation(
        magnification: 2.8,
        dimOpacity: 0.72,
        isHidden: true,
        isLocked: true,
      );
      final restored = base.withPropsJson(const {'borderRadius': 6.0});
      expect(restored.borderRadius, 6.0);
      expect(restored.magnification, 2.8);
      expect(restored.dimOpacity, 0.72);
      expect(restored.isHidden, isTrue);
      expect(restored.isLocked, isTrue);
    });
  });

  group('ToolProperties Phase 1B defaults', () {
    test('createDefaults includes spotlight and magnifier entries', () {
      final defaults = ToolProperties.createDefaults();

      final spotlight = defaults[CanvasTool.spotlight];
      expect(spotlight, isNotNull);
      expect(spotlight!.activeColor, Colors.white);
      expect(spotlight.strokeWidth, 2.0);
      expect(spotlight.borderRadius, 10.0);
      expect(spotlight.shapeKind, ShapeKind.rectangle);
      expect(spotlight.dimOpacity, 0.60);
      expect(spotlight.opacity, 1.0);

      final magnifier = defaults[CanvasTool.magnifier];
      expect(magnifier, isNotNull);
      expect(magnifier!.activeColor, Colors.white);
      expect(magnifier.strokeWidth, 3.0);
      expect(magnifier.borderRadius, 12.0);
      expect(magnifier.shapeKind, ShapeKind.ellipse);
      expect(magnifier.magnification, 2.0);
      expect(magnifier.hasShadow, isTrue);
      expect(magnifier.opacity, 1.0);
    });

    test('copyWith updates magnification and dimOpacity', () {
      const props = ToolProperties(activeColor: Colors.white);
      expect(props.magnification, 2.0);
      expect(props.dimOpacity, 0.60);

      final updated = props.copyWith(magnification: 3.5, dimOpacity: 0.85);
      expect(updated.magnification, 3.5);
      expect(updated.dimOpacity, 0.85);
    });
  });

  group('SpotlightToolHandler', () {
    test('handlerFor maps CanvasTool.spotlight to SpotlightToolHandler', () {
      expect(
        handlerFor(CanvasTool.spotlight, MockToolDelegate()),
        isA<SpotlightToolHandler>(),
      );
    });

    test('drag creates spotlight annotation and constrains shapeKind', () {
      final delegate = MockToolDelegate()
        ..shapeKind = ShapeKind.triangle
        ..dimOpacity = 0.72;
      final handler = SpotlightToolHandler(delegate);

      handler.onPanStart(
        _dragStart(const Offset(20, 30)),
        const Offset(20, 30),
      );
      expect(delegate.currentAnnotation, isNotNull);
      expect(delegate.currentAnnotation!.tool, CanvasTool.spotlight);
      expect(delegate.currentAnnotation!.shapeKind, ShapeKind.rectangle);
      expect(delegate.currentAnnotation!.dimOpacity, 0.72);

      handler.onPanUpdate(
        _dragUpdate(const Offset(120, 90)),
        const Offset(120, 90),
      );
      handler.onPanEnd(_dragEnd());

      expect(delegate.addedAnnotations.length, 1);
      final saved = delegate.addedAnnotations.single;
      expect(saved.startPoint, const Offset(20, 30));
      expect(saved.endPoint, const Offset(120, 90));
      expect(delegate.selectedAnnotationId, saved.id);
      expect(delegate.currentAnnotation, isNull);
    });

    test('keeps ellipse shapeKind and shift-constrains to 1:1', () {
      final delegate = MockToolDelegate()
        ..shapeKind = ShapeKind.ellipse
        ..isShiftDown = true;
      final handler = SpotlightToolHandler(delegate);

      handler.onPanStart(
        _dragStart(const Offset(10, 10)),
        const Offset(10, 10),
      );
      expect(delegate.currentAnnotation!.shapeKind, ShapeKind.ellipse);

      handler.onPanUpdate(
        _dragUpdate(const Offset(90, 40)),
        const Offset(90, 40),
      );
      final end = delegate.currentAnnotation!.endPoint!;
      expect((end.dx - 10).abs(), (end.dy - 10).abs());
      expect(end, const Offset(90, 90));
    });

    test('discards tiny drags and ignores tapUp', () {
      final delegate = MockToolDelegate();
      final handler = SpotlightToolHandler(delegate);

      handler.onTapUp(_tapUp(const Offset(50, 50)), const Offset(50, 50));
      expect(delegate.addedAnnotations, isEmpty);

      handler.onPanStart(
        _dragStart(const Offset(10, 10)),
        const Offset(10, 10),
      );
      handler.onPanUpdate(
        _dragUpdate(const Offset(11, 11)),
        const Offset(11, 11),
      );
      handler.onPanEnd(_dragEnd());

      expect(delegate.addedAnnotations, isEmpty);
      expect(delegate.currentAnnotation, isNull);
    });
  });

  group('MagnifierToolHandler', () {
    test('handlerFor maps CanvasTool.magnifier to MagnifierToolHandler', () {
      expect(
        handlerFor(CanvasTool.magnifier, MockToolDelegate()),
        isA<MagnifierToolHandler>(),
      );
    });

    test('drag creates magnifier annotation with null controlPoint', () {
      final delegate = MockToolDelegate()
        ..shapeKind = ShapeKind.star
        ..magnification = 3.0;
      final handler = MagnifierToolHandler(delegate);

      handler.onPanStart(
        _dragStart(const Offset(30, 40)),
        const Offset(30, 40),
      );
      expect(delegate.currentAnnotation, isNotNull);
      expect(delegate.currentAnnotation!.tool, CanvasTool.magnifier);
      expect(delegate.currentAnnotation!.shapeKind, ShapeKind.ellipse);
      expect(delegate.currentAnnotation!.magnification, 3.0);
      expect(delegate.currentAnnotation!.controlPoint, isNull);

      handler.onPanUpdate(
        _dragUpdate(const Offset(150, 120)),
        const Offset(150, 120),
      );
      handler.onPanEnd(_dragEnd());

      expect(delegate.addedAnnotations.length, 1);
      final saved = delegate.addedAnnotations.single;
      expect(saved.startPoint, const Offset(30, 40));
      expect(saved.endPoint, const Offset(150, 120));
      expect(saved.controlPoint, isNull);
      expect(delegate.selectedAnnotationId, saved.id);
      expect(delegate.currentAnnotation, isNull);
    });

    test('keeps rectangle shapeKind and shift-constrains to 1:1', () {
      final delegate = MockToolDelegate()
        ..shapeKind = ShapeKind.rectangle
        ..isShiftDown = true;
      final handler = MagnifierToolHandler(delegate);

      handler.onPanStart(
        _dragStart(const Offset(20, 20)),
        const Offset(20, 20),
      );
      expect(delegate.currentAnnotation!.shapeKind, ShapeKind.rectangle);

      handler.onPanUpdate(
        _dragUpdate(const Offset(50, 100)),
        const Offset(50, 100),
      );
      final end = delegate.currentAnnotation!.endPoint!;
      expect((end.dx - 20).abs(), (end.dy - 20).abs());
      expect(end, const Offset(100, 100));
    });

    test('discards tiny drags and ignores tapUp', () {
      final delegate = MockToolDelegate();
      final handler = MagnifierToolHandler(delegate);

      handler.onTapUp(_tapUp(const Offset(50, 50)), const Offset(50, 50));
      expect(delegate.addedAnnotations, isEmpty);

      handler.onPanStart(
        _dragStart(const Offset(10, 10)),
        const Offset(10, 10),
      );
      handler.onPanUpdate(
        _dragUpdate(const Offset(12, 11)),
        const Offset(12, 11),
      );
      handler.onPanEnd(_dragEnd());

      expect(delegate.addedAnnotations, isEmpty);
      expect(delegate.currentAnnotation, isNull);
    });
  });
}
