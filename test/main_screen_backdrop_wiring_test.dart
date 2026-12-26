import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/framing_preset_service.dart';
import 'package:snipsnap/views/components/backdrop_panel.dart';
import 'package:snipsnap/views/components/header_bar.dart';
import 'package:snipsnap/views/components/inspector_panel.dart';
import 'package:snipsnap/views/editor_canvas.dart';
import 'package:snipsnap/views/main_screen.dart';
// Gene - Dec, 26, 2026: import multi-file library reader for split main_screen
import 'support/library_source.dart';

Future<({Directory dir, AppDatabase db, CaptureItem first, CaptureItem second})>
_bootWithTwoCaptures(WidgetTester tester, List<String> capturedErrors) async {
  final dir = Directory.systemTemp.createTempSync('snipsnap_backdrop_wiring');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => dir.path,
      );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.leanflutter.plugins/hotkey_manager'),
        (call) async => null,
      );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.leanflutter.plugins/hotkey_manager_event'),
        (call) async => null,
      );

  final db = AppDatabase(NativeDatabase.memory());
  DatabaseService.db = db;

  final capturesDir = Directory('${dir.path}/SnipSnap/Captures')
    ..createSync(recursive: true);

  final img1 = img.Image(width: 800, height: 600);
  img.fill(img1, color: img.ColorRgb8(230, 236, 244));
  final path1 = '${capturesDir.path}/snap_one.png';
  File(path1).writeAsBytesSync(img.encodePng(img1));

  final img2 = img.Image(width: 640, height: 480);
  img.fill(img2, color: img.ColorRgb8(245, 232, 224));
  final path2 = '${capturesDir.path}/snap_two.png';
  File(path2).writeAsBytesSync(img.encodePng(img2));

  final now = DateTime.now();
  final first = CaptureItem(
    id: 'cap_one',
    filePath: path1,
    title: 'Capture One',
    createdAt: now,
    width: 800,
    height: 600,
  );
  final second = CaptureItem(
    id: 'cap_two',
    filePath: path2,
    title: 'Capture Two',
    createdAt: now.subtract(const Duration(minutes: 1)),
    width: 640,
    height: 480,
  );

  await tester.runAsync(() async {
    await DatabaseService.saveCaptureToDb(first);
    await DatabaseService.saveCaptureToDb(second);
    await DatabaseService.setSetting('active_capture_id', first.id);

    await tester.pumpWidget(const MainScreen());
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await tester.pump();
  });
  await _settle(tester, capturedErrors, allowStylePickerAhemOverflow: true);
  return (dir: dir, db: db, first: first, second: second);
}

Finder get _canvas => find.byType(EditorCanvas);

Future<void> _settle(
  WidgetTester tester,
  List<String> capturedErrors, {
  bool allowStylePickerAhemOverflow = false,
}) async {
  await tester.pumpAndSettle();
  while (tester.takeException() != null) {}
  for (final details in capturedErrors) {
    // StylePicker has a pre-existing 20px Ahem-font row overflow on the Style
    // tab during boot; never swallow HeaderBar, BackdropPanel, InspectorPanel,
    // or any exception after switching to Backdrop.
    final isKnownStylePickerAhemOverflow =
        allowStylePickerAhemOverflow &&
        details.contains('style_picker.dart') &&
        details.contains('RenderFlex overflowed by 20 pixels') &&
        !details.contains('header_bar.dart') &&
        !details.contains('backdrop_panel.dart') &&
        !details.contains('inspector_panel.dart');
    expect(
      isKnownStylePickerAhemOverflow,
      isTrue,
      reason: 'Unexpected FlutterError during MainScreen test:\n$details',
    );
  }
  capturedErrors.clear();
}

Future<void> _drag(
  WidgetTester tester,
  List<String> capturedErrors,
  Offset from,
  Offset to,
) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump(const Duration(milliseconds: 16));
  for (var i = 1; i <= 30; i++) {
    await gesture.moveTo(Offset.lerp(from, to, i / 30)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await _settle(tester, capturedErrors);
}

Future<void> _cleanUp(
  WidgetTester tester,
  List<String> capturedErrors,
  Directory dir,
) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester, capturedErrors);
  imageCache.clear();
  imageCache.clearLiveImages();
  for (var attempt = 0; attempt < 10; attempt++) {
    try {
      dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 100));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'MainScreen toggles Backdrop tab, updates live framing, persists across switches, and preserves framing on Flatten',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedErrors = <String>[];
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        capturedErrors.add(details.toString());
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      final app = await _bootWithTwoCaptures(tester, capturedErrors);
      addTearDown(() => _cleanUp(tester, capturedErrors, app.dir));

      // Initially on Style tab with framing off.
      final initialInspector = tester.widget<InspectorPanel>(
        find.byType(InspectorPanel),
      );
      expect(initialInspector.activeTab, InspectorTab.style);
      expect(initialInspector.isBackdropEnabled, isFalse);
      expect(
        tester.widget<HeaderBar>(find.byType(HeaderBar)).isBackdropActive,
        isFalse,
      );
      expect(tester.widget<EditorCanvas>(_canvas).framing, isNull);

      // Toggle Backdrop Studio from HeaderBar: switches to Backdrop tab and enables framing.
      await tester.tap(find.byTooltip('Backdrop Studio'));
      await _settle(tester, capturedErrors);

      final openInspector = tester.widget<InspectorPanel>(
        find.byType(InspectorPanel),
      );
      expect(openInspector.activeTab, InspectorTab.backdrop);
      expect(openInspector.isBackdropEnabled, isTrue);
      expect(
        find.byKey(const ValueKey('inspector_backdrop_dot')),
        findsOneWidget,
      );
      expect(
        tester.widget<HeaderBar>(find.byType(HeaderBar)).isBackdropActive,
        isTrue,
      );
      expect(find.byType(BackdropPanel), findsOneWidget);
      expect(tester.widget<EditorCanvas>(_canvas).framing?.enabled, isTrue);

      // Apply the built-in "Aurora 16:9" preset.
      await tester.tap(find.text('Aurora 16:9'));
      await _settle(tester, capturedErrors);

      final auroraFraming = tester.widget<EditorCanvas>(_canvas).framing;
      expect(auroraFraming?.enabled, isTrue);
      expect(auroraFraming?.backdropKind, FramingBackdropKind.mesh);
      expect(auroraFraming?.aspectRatio, FramingAspectRatio.ratio16x9);
      expect(auroraFraming?.padding, 64.0);

      // Save a custom preset and verify it loads in BackdropPanel & DB.
      await tester.tap(find.text('+ Save'));
      await _settle(tester, capturedErrors);
      await tester.enterText(
        find.byKey(const ValueKey('backdrop_preset_name_field')),
        'My Studio',
      );
      await tester.tap(find.byKey(const ValueKey('backdrop_preset_confirm')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await _settle(tester, capturedErrors);

      expect(find.text('My Studio'), findsOneWidget);
      final savedPresets = await tester.runAsync(
        () => FramingPresetService.loadCustomPresets(),
      );
      expect(savedPresets?.map((p) => p.name), contains('My Studio'));

      // Toggle default-for-new-captures on and verify DB persistence.
      final defaultSwitch = find.byKey(
        const ValueKey('backdrop_apply_default_switch'),
      );
      await tester.ensureVisible(defaultSwitch);
      await _settle(tester, capturedErrors);
      await tester.tap(defaultSwitch);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await _settle(tester, capturedErrors);

      final defaultFraming = await tester.runAsync(
        () => FramingPresetService.loadDefaultCaptureFraming(),
      );
      expect(defaultFraming?.enabled, isTrue);
      expect(defaultFraming?.aspectRatio, FramingAspectRatio.ratio16x9);

      // Let the toast SnackBar dismiss so it doesn't cover the bottom gallery tray.
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester, capturedErrors);

      // Switch to Capture Two: flushes pending framing save for Capture One and clears EditorCanvas.framing.
      await tester.ensureVisible(find.text('Capture Two'));
      await tester.tap(find.text('Capture Two'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await _settle(tester, capturedErrors);

      expect(tester.widget<EditorCanvas>(_canvas).framing, isNull);
      expect(
        tester.widget<HeaderBar>(find.byType(HeaderBar)).isBackdropActive,
        isFalse,
      );

      final dbCapOne = await tester.runAsync(
        () => DatabaseService.loadCaptureByIdFromDb(app.first.id),
      );
      expect(dbCapOne?.framing?.enabled, isTrue);
      expect(dbCapOne?.framing?.aspectRatio, FramingAspectRatio.ratio16x9);

      // Switch back to Capture One: restores its persisted framing.
      await tester.ensureVisible(find.text('Capture One'));
      await tester.tap(find.text('Capture One'));
      await _settle(tester, capturedErrors);

      final restoredFraming = tester.widget<EditorCanvas>(_canvas).framing;
      expect(restoredFraming?.enabled, isTrue);
      expect(restoredFraming?.aspectRatio, FramingAspectRatio.ratio16x9);

      // Draw a shape annotation on Capture One and Flatten: annotations bake & clear, framing remains intact.
      final origin = tester
          .renderObject<RenderBox>(_canvas)
          .localToGlobal(Offset.zero);
      await tester.tapAt(
        origin + const Offset(500, 380),
        kind: PointerDeviceKind.mouse,
      );
      await _settle(tester, capturedErrors);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await _settle(tester, capturedErrors);
      await _drag(
        tester,
        capturedErrors,
        origin + const Offset(220, 220),
        origin + const Offset(380, 330),
      );
      expect(tester.widget<EditorCanvas>(_canvas).annotations, hasLength(1));

      await tester.tap(find.text('Flatten'));
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (DateTime.now().isBefore(deadline)) {
          if (tester.widget<EditorCanvas>(_canvas).annotations.isEmpty &&
              find.text('Flattening\u2026').evaluate().isEmpty) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump();
        }
      });
      await _settle(tester, capturedErrors);

      expect(tester.widget<EditorCanvas>(_canvas).annotations, isEmpty);
      final afterFlattenFraming = tester.widget<EditorCanvas>(_canvas).framing;
      expect(afterFlattenFraming?.enabled, isTrue);
      expect(afterFlattenFraming?.aspectRatio, FramingAspectRatio.ratio16x9);
      expect(afterFlattenFraming?.padding, 64.0);
    },
  );

  test(
    'MainScreen copy/pin bypass raw fast path when framing is active and flatten renders unframed',
    () {
      // Gene - Dec, 26, 2026: read main_screen library including any part files
      // final rawSource = File('lib/views/main_screen.dart').readAsStringSync();
      final rawSource = readLibrarySource('lib/views/main_screen.dart');
      final source = rawSource
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');

      String bodyOf(String sig) {
        final start = source.indexOf(sig);
        expect(start, isNot(-1), reason: 'Missing $sig');
        final end = source.indexOf('\n  }\n', start);
        expect(end, isNot(-1), reason: 'Missing end of $sig');
        return source.substring(start, end);
      }

      final copyBody = bodyOf('Future<void> _handleCopyToClipboard(');
      expect(copyBody, contains('!_hasActiveFraming'));
      expect(copyBody, contains('_renderAnnotatedBytes(includeFraming: true)'));

      final pinBody = bodyOf('Future<void> _handlePinToScreen(');
      expect(pinBody, contains('!_hasActiveFraming'));
      expect(pinBody, contains('_renderAnnotatedBytes(includeFraming: true)'));

      final flattenBody = bodyOf('Future<void> _handleFlattenCanvas(');
      expect(
        flattenBody,
        contains('final bytes = await _renderAnnotatedBytes();'),
      );
      expect(flattenBody, isNot(contains('includeFraming: true')));
    },
  );
}
