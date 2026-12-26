import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/pii_redactor.dart';
import 'package:snipsnap/utils/constants.dart';
import 'package:snipsnap/utils/snip_theme.dart';
import 'package:snipsnap/views/dialogs/auto_redact_dialog.dart';

OcrResult _sampleOcrResult() {
  return const OcrResult(
    imageSize: Size(800, 600),
    lines: [
      OcrLine(
        text: 'Email alice@example.com and key AKIAIOSFODNN7EXAMPLE',
        boundsPx: Rect.fromLTWH(20, 20, 500, 24),
        confidence: 0.99,
      ),
      OcrLine(
        text: 'IP 192.0.2.42 and secretProjectMarker',
        boundsPx: Rect.fromLTWH(20, 60, 400, 24),
        confidence: 0.99,
      ),
    ],
  );
}

Future<void> _pumpDialog(
  WidgetTester tester, {
  required OcrResult ocrResult,
  SnipThemeMode mode = SnipThemeMode.light,
  BlurType initialBlurType = BlurType.pixelate,
  ValueChanged<AutoRedactSelection>? onApply,
}) async {
  await tester.pumpWidget(
    SnipThemeScope(
      theme: SnipTheme.forMode(mode),
      child: MaterialApp(
        home: Scaffold(
          body: AutoRedactDialog(
            ocrResult: ocrResult,
            initialBlurType: initialBlurType,
            onApply: onApply ?? (_) {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  for (final mode in SnipThemeMode.values) {
    final label = mode.name;

    testWidgets(
      '[$label] renders detected categories, previews, and applies selection',
      (tester) async {
        AutoRedactSelection? applied;
        await _pumpDialog(
          tester,
          mode: mode,
          ocrResult: _sampleOcrResult(),
          onApply: (sel) => applied = sel,
        );

        expect(find.text('Smart Auto-Redact'), findsOneWidget);
        expect(find.text('Emails'), findsOneWidget);
        expect(find.text('API Keys & Secrets'), findsOneWidget);
        expect(find.text('IP Addresses'), findsOneWidget);
        expect(find.textContaining('al***@example.com'), findsOneWidget);
        expect(find.text('Redact 3 Items'), findsOneWidget);

        // Uncheck Emails (1 item) -> count drops to 2.
        await tester.tap(find.text('Emails'));
        await tester.pump();
        expect(find.text('Redact 2 Items'), findsOneWidget);

        // Switch redaction style to Gaussian.
        await tester.tap(find.widgetWithText(ChoiceChip, 'Gaussian'));
        await tester.pump();

        await tester.tap(find.text('Redact 2 Items'));
        await tester.pump();

        expect(applied, isNotNull);
        expect(applied!.blurType, BlurType.gaussian);
        expect(applied!.matches.length, 2);
        expect(
          applied!.matches.any((m) => m.category == PiiCategory.email),
          isFalse,
        );
      },
    );
  }

  testWidgets(
    'supports custom pattern, Regex toggle, and invalid regex error',
    (tester) async {
      AutoRedactSelection? applied;
      await _pumpDialog(
        tester,
        ocrResult: _sampleOcrResult(),
        onApply: (sel) => applied = sel,
      );

      final field = find.byType(TextField);
      await tester.enterText(field, 'secretProjectMarker');
      await tester.pump();

      expect(find.text('Redact 4 Items'), findsOneWidget);

      // Enable Regex and enter invalid regex.
      await tester.tap(find.widgetWithText(FilterChip, 'Regex'));
      await tester.pump();
      await tester.enterText(field, '[bad');
      await tester.pump();

      expect(find.text('Invalid regular expression'), findsOneWidget);
      expect(find.text('Redact 3 Items'), findsOneWidget);

      // Fix regex to valid pattern.
      await tester.enterText(field, r'secretProject\w+');
      await tester.pump();
      expect(find.text('Invalid regular expression'), findsNothing);
      expect(find.text('Redact 4 Items'), findsOneWidget);

      await tester.tap(find.text('Redact 4 Items'));
      await tester.pump();

      expect(applied, isNotNull);
      expect(
        applied!.matches.any((m) => m.category == PiiCategory.custom),
        isTrue,
      );
    },
  );

  testWidgets('disables CTA when zero items selected or detected', (
    tester,
  ) async {
    AutoRedactSelection? applied;
    await _pumpDialog(
      tester,
      ocrResult: OcrResult.empty,
      onApply: (sel) => applied = sel,
    );

    expect(find.text('Redact 0 Items'), findsOneWidget);
    final button = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Redact 0 Items'),
    );
    expect(button.onPressed, isNull);

    await tester.tap(find.text('Redact 0 Items'));
    await tester.pump();
    expect(applied, isNull);
  });

  testWidgets('shows singular CTA for 1 item and Cancel does not apply', (
    tester,
  ) async {
    AutoRedactSelection? applied;
    await _pumpDialog(
      tester,
      ocrResult: const OcrResult(
        imageSize: Size(400, 200),
        lines: [
          OcrLine(
            text: 'alice@example.com',
            boundsPx: Rect.fromLTWH(10, 10, 200, 20),
            confidence: 0.99,
          ),
        ],
      ),
      onApply: (sel) => applied = sel,
    );

    expect(find.text('Redact 1 Item'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(applied, isNull);
  });
}
