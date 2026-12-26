import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snipsnap/database/app_database.dart';
import 'package:snipsnap/models/canvas_framing.dart';
import 'package:snipsnap/services/database_service.dart';
import 'package:snipsnap/services/framing_preset_service.dart';
import 'package:snipsnap/utils/constants.dart';

void main() {
  group('CanvasFraming enums', () {
    test('FramingAspectRatio exposes exact ratios and labels', () {
      expect(FramingAspectRatio.auto.ratio, isNull);
      expect(FramingAspectRatio.auto.label, 'Auto');

      expect(FramingAspectRatio.ratio16x9.ratio, closeTo(16 / 9, 1e-9));
      expect(FramingAspectRatio.ratio16x9.label, '16:9');

      expect(FramingAspectRatio.ratio4x3.ratio, closeTo(4 / 3, 1e-9));
      expect(FramingAspectRatio.ratio4x3.label, '4:3');

      expect(FramingAspectRatio.ratio1x1.ratio, 1.0);
      expect(FramingAspectRatio.ratio1x1.label, '1:1');

      expect(FramingAspectRatio.ratio4x5.ratio, closeTo(4 / 5, 1e-9));
      expect(FramingAspectRatio.ratio4x5.label, '4:5');

      expect(FramingAspectRatio.ratio9x16.ratio, closeTo(9 / 16, 1e-9));
      expect(FramingAspectRatio.ratio9x16.label, '9:16');
    });

    test('FramingShadowPreset exposes exact labels', () {
      expect(FramingShadowPreset.none.label, 'None');
      expect(FramingShadowPreset.soft.label, 'Soft');
      expect(FramingShadowPreset.medium.label, 'Med');
      expect(FramingShadowPreset.dramatic.label, 'Deep');
    });

    test('FramingWindowChrome exposes labels and visibility', () {
      expect(FramingWindowChrome.none.label, 'None');
      expect(FramingWindowChrome.none.isVisible, isFalse);

      expect(FramingWindowChrome.macOsDark.label, 'macOS Dark');
      expect(FramingWindowChrome.macOsDark.isVisible, isTrue);

      expect(FramingWindowChrome.macOsLight.label, 'macOS Light');
      expect(FramingWindowChrome.macOsLight.isVisible, isTrue);

      expect(FramingWindowChrome.windowsDark.label, 'Win Dark');
      expect(FramingWindowChrome.windowsDark.isVisible, isTrue);

      expect(FramingWindowChrome.windowsLight.label, 'Win Light');
      expect(FramingWindowChrome.windowsLight.isVisible, isTrue);

      expect(FramingWindowChrome.browserMinimal.label, 'Browser');
      expect(FramingWindowChrome.browserMinimal.isVisible, isTrue);
    });
  });

  group('Backdrop catalog', () {
    test(
      'has 12 curated backdrops with unique IDs and aurora_violet first',
      () {
        expect(kFramingBackdrops.length, 12);
        expect(kFramingBackdrops.first.id, 'aurora_violet');

        final ids = kFramingBackdrops.map((b) => b.id).toSet();
        expect(ids.length, 12);

        for (final spec in kFramingBackdrops) {
          expect(spec.name, isNotEmpty);
          expect(spec.meshSpots, isNotEmpty);
          expect(spec.previewStops, isNotEmpty);
          for (final stop in spec.previewStops) {
            expect(stop.a, 1.0);
          }
        }
      },
    );

    test('first 5 backdrops match AppColors.framingGradients', () {
      expect(kFramingBackdrops.take(5).map((b) => b.id).toList(), <String>[
        'aurora_violet',
        'sky_indigo',
        'amber_crimson',
        'emerald_sky',
        'midnight_ink',
      ]);

      for (var i = 0; i < 5; i++) {
        final expected = AppColors.framingGradients[i] as LinearGradient;
        final actual = kFramingBackdrops[i].linearGradient;
        expect(actual.colors, expected.colors);
        expect(actual.begin, expected.begin);
        expect(actual.end, expected.end);
      }
    });

    test('backdropSpecById returns matching spec or falls back to first', () {
      final sky = backdropSpecById('sky_indigo');
      expect(sky.id, 'sky_indigo');

      final fallback = backdropSpecById('missing_backdrop_id');
      expect(fallback.id, 'aurora_violet');
      expect(fallback, kFramingBackdrops.first);
    });
  });

  group('CanvasFraming model', () {
    test('defaults match spec', () {
      const d = CanvasFraming.defaults;
      expect(d.enabled, isFalse);
      expect(d.backdropKind, FramingBackdropKind.gradient);
      expect(d.presetBackdropId, 'aurora_violet');
      expect(d.solidColor, const Color(0xFF18181B));
      expect(d.backgroundImagePath, isNull);
      expect(d.padding, 48.0);
      expect(d.inset, 0.0);
      expect(d.aspectRatio, FramingAspectRatio.auto);
      expect(d.cornerRadius, 14.0);
      expect(d.shadowPreset, FramingShadowPreset.medium);
      expect(d.rimBorderWidth, 1.0);
      expect(d.windowChrome, FramingWindowChrome.none);
      expect(d.windowTitle, '');
      expect(CanvasFraming(), d);
    });

    test('constructor and copyWith clamp numeric fields to bounds', () {
      final low = CanvasFraming(
        padding: -20,
        inset: -5,
        cornerRadius: -10,
        rimBorderWidth: -1,
      );
      expect(low.padding, CanvasFraming.minPadding);
      expect(low.inset, CanvasFraming.minInset);
      expect(low.cornerRadius, CanvasFraming.minCornerRadius);
      expect(low.rimBorderWidth, CanvasFraming.minRimBorderWidth);

      final high = CanvasFraming(
        padding: 999,
        inset: 100,
        cornerRadius: 200,
        rimBorderWidth: 10,
      );
      expect(high.padding, CanvasFraming.maxPadding);
      expect(high.inset, CanvasFraming.maxInset);
      expect(high.cornerRadius, CanvasFraming.maxCornerRadius);
      expect(high.rimBorderWidth, CanvasFraming.maxRimBorderWidth);

      final nan = CanvasFraming(
        padding: double.nan,
        inset: double.infinity,
        cornerRadius: double.negativeInfinity,
        rimBorderWidth: double.nan,
      );
      expect(nan.padding, CanvasFraming.defaults.padding);
      expect(nan.inset, CanvasFraming.defaults.inset);
      expect(nan.cornerRadius, CanvasFraming.defaults.cornerRadius);
      expect(nan.rimBorderWidth, CanvasFraming.defaults.rimBorderWidth);
    });

    test('copyWith clears nullable backgroundImagePath when passed null', () {
      final withPath = CanvasFraming(backgroundImagePath: '/tmp/wallpaper.png');
      expect(withPath.backgroundImagePath, '/tmp/wallpaper.png');

      final unchanged = withPath.copyWith(padding: 64);
      expect(unchanged.backgroundImagePath, '/tmp/wallpaper.png');
      expect(unchanged.padding, 64.0);

      final cleared = withPath.copyWith(backgroundImagePath: null);
      expect(cleared.backgroundImagePath, isNull);
    });

    test('summaryLabel formats compact summary', () {
      expect(CanvasFraming.defaults.summaryLabel, 'Auto, 48px');

      final full = CanvasFraming(
        aspectRatio: FramingAspectRatio.ratio16x9,
        windowChrome: FramingWindowChrome.macOsDark,
        padding: 64,
      );
      expect(full.summaryLabel, '16:9, macOS Dark, 64px');
    });

    test('toJson / tryFromJson / tryFromJsonString round-trip all fields', () {
      final custom = CanvasFraming(
        enabled: true,
        backdropKind: FramingBackdropKind.mesh,
        presetBackdropId: 'emerald_sky',
        solidColor: const Color(0xFF334155),
        backgroundImagePath: '/tmp/bg.jpg',
        padding: 72,
        inset: 12,
        aspectRatio: FramingAspectRatio.ratio4x5,
        cornerRadius: 20,
        shadowPreset: FramingShadowPreset.dramatic,
        rimBorderWidth: 1.5,
        windowChrome: FramingWindowChrome.windowsLight,
        windowTitle: 'Release Notes',
      );

      final jsonStr = custom.toJsonString();
      final decoded = CanvasFraming.tryFromJsonString(jsonStr);
      expect(decoded, custom);
      expect(decoded.hashCode, custom.hashCode);
    });

    test('tryFromJson and tryFromJsonString handle invalid inputs safely', () {
      expect(CanvasFraming.tryFromJson(null), isNull);
      expect(CanvasFraming.tryFromJson('not a map'), isNull);
      expect(CanvasFraming.tryFromJson(<dynamic>[1, 2]), isNull);
      expect(CanvasFraming.tryFromJsonString(null), isNull);
      expect(CanvasFraming.tryFromJsonString('   '), isNull);
      expect(CanvasFraming.tryFromJsonString('{bad json'), isNull);
      expect(CanvasFraming.tryFromJsonString('[1, 2, 3]'), isNull);

      final sanitized = CanvasFraming.tryFromJson(<String, dynamic>{
        'enabled': 'yes',
        'backdropKind': 'unknown_kind',
        'presetBackdropId': 42,
        'solidColor': 'not_an_int',
        'backgroundImagePath': 123,
        'padding': 500,
        'inset': -10,
        'aspectRatio': 'bogus',
        'cornerRadius': double.nan,
        'shadowPreset': null,
        'rimBorderWidth': 9.0,
        'windowChrome': 'missing',
        'windowTitle': 99,
      });

      expect(sanitized, isNotNull);
      expect(sanitized!.enabled, isFalse);
      expect(sanitized.backdropKind, FramingBackdropKind.gradient);
      expect(sanitized.presetBackdropId, 'aurora_violet');
      expect(sanitized.solidColor, CanvasFraming.defaults.solidColor);
      expect(sanitized.backgroundImagePath, isNull);
      expect(sanitized.padding, CanvasFraming.maxPadding);
      expect(sanitized.inset, CanvasFraming.minInset);
      expect(sanitized.aspectRatio, FramingAspectRatio.auto);
      expect(sanitized.cornerRadius, CanvasFraming.defaults.cornerRadius);
      expect(sanitized.shadowPreset, FramingShadowPreset.medium);
      expect(sanitized.rimBorderWidth, CanvasFraming.maxRimBorderWidth);
      expect(sanitized.windowChrome, FramingWindowChrome.none);
      expect(sanitized.windowTitle, '');
    });
  });

  group('FramingPreset and built-in presets', () {
    test('kBuiltInFramingPresets contains 6 unmodifiable enabled presets', () {
      expect(kBuiltInFramingPresets.length, 6);
      expect(
        () => kBuiltInFramingPresets.add(kBuiltInFramingPresets.first),
        throwsUnsupportedError,
      );

      for (final preset in kBuiltInFramingPresets) {
        expect(preset.isBuiltIn, isTrue);
        expect(preset.framing.enabled, isTrue);
      }

      expect(kBuiltInFramingPresets.map((p) => p.id).toList(), <String>[
        'preset_minimal_card',
        'preset_aurora_16x9',
        'preset_macos_dark',
        'preset_macos_light',
        'preset_browser_showcase',
        'preset_square_social',
      ]);

      expect(kBuiltInFramingPresets[0].name, 'Minimal Card');
      expect(
        kBuiltInFramingPresets[1].framing.aspectRatio,
        FramingAspectRatio.ratio16x9,
      );
      expect(
        kBuiltInFramingPresets[2].framing.windowChrome,
        FramingWindowChrome.macOsDark,
      );
      expect(
        kBuiltInFramingPresets[3].framing.windowChrome,
        FramingWindowChrome.macOsLight,
      );
      expect(
        kBuiltInFramingPresets[4].framing.windowChrome,
        FramingWindowChrome.browserMinimal,
      );
      expect(
        kBuiltInFramingPresets[5].framing.aspectRatio,
        FramingAspectRatio.ratio1x1,
      );
    });

    test('FramingPreset tryFromJson validates required fields', () {
      expect(FramingPreset.tryFromJson(null), isNull);
      expect(FramingPreset.tryFromJson(<String, dynamic>{}), isNull);
      expect(
        FramingPreset.tryFromJson(<String, dynamic>{
          'id': ' ',
          'name': 'Valid',
          'framing': CanvasFraming.defaults.toJson(),
        }),
        isNull,
      );
      expect(
        FramingPreset.tryFromJson(<String, dynamic>{
          'id': 'p1',
          'name': '',
          'framing': CanvasFraming.defaults.toJson(),
        }),
        isNull,
      );
      expect(
        FramingPreset.tryFromJson(<String, dynamic>{
          'id': 'p1',
          'name': 'Valid',
          'framing': 'invalid',
        }),
        isNull,
      );

      final preset = FramingPreset(
        id: 'p1',
        name: 'Custom Card',
        framing: CanvasFraming(enabled: true, padding: 60),
      );
      expect(FramingPreset.tryFromJson(preset.toJson()), preset);
    });
  });

  group('FramingPresetService', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      DatabaseService.db = db;
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'loadCustomPresets returns empty list when unset or corrupt',
      () async {
        expect(await FramingPresetService.loadCustomPresets(), isEmpty);

        await DatabaseService.setSetting(
          FramingPresetService.customPresetsKey,
          'not valid json',
        );
        expect(await FramingPresetService.loadCustomPresets(), isEmpty);

        await DatabaseService.setSetting(
          FramingPresetService.customPresetsKey,
          jsonEncode(<dynamic>[
            'bad_entry',
            <String, dynamic>{
              'id': '',
              'name': 'Bad',
              'framing': <String, dynamic>{},
            },
            FramingPreset(
              id: 'ok',
              name: 'Kept',
              framing: CanvasFraming(enabled: true),
              isBuiltIn: true,
            ).toJson(),
          ]),
        );

        final loaded = await FramingPresetService.loadCustomPresets();
        expect(loaded.length, 1);
        expect(loaded.first.id, 'ok');
        expect(loaded.first.name, 'Kept');
        expect(loaded.first.isBuiltIn, isFalse);
      },
    );

    test(
      'addCustomPreset, saveCustomPresets, and deleteCustomPreset persist',
      () async {
        final afterAdd1 = await FramingPresetService.addCustomPreset(
          name: '  Blog Hero  ',
          framing: CanvasFraming(enabled: false, padding: 72),
        );
        expect(afterAdd1.length, 1);
        expect(afterAdd1.first.name, 'Blog Hero');
        expect(afterAdd1.first.id, isNotEmpty);
        expect(afterAdd1.first.isBuiltIn, isFalse);
        expect(afterAdd1.first.framing.enabled, isTrue);
        expect(afterAdd1.first.framing.padding, 72.0);

        final afterAdd2 = await FramingPresetService.addCustomPreset(
          name: '   ',
          framing: CanvasFraming(padding: 32),
        );
        expect(afterAdd2.length, 2);
        expect(afterAdd2[1].name, 'Custom Preset');
        expect(afterAdd2[1].id, isNot(afterAdd2[0].id));

        final reloaded = await FramingPresetService.loadCustomPresets();
        expect(reloaded, afterAdd2);

        final afterDelete = await FramingPresetService.deleteCustomPreset(
          afterAdd1.first.id,
        );
        expect(afterDelete.length, 1);
        expect(afterDelete.first.id, afterAdd2[1].id);

        final reloadedAfterDelete =
            await FramingPresetService.loadCustomPresets();
        expect(reloadedAfterDelete, afterDelete);
      },
    );

    test(
      'loadDefaultCaptureFraming and saveDefaultCaptureFraming round-trip',
      () async {
        expect(await FramingPresetService.loadDefaultCaptureFraming(), isNull);

        final framing = CanvasFraming(
          enabled: true,
          backdropKind: FramingBackdropKind.mesh,
          presetBackdropId: 'ocean_mint',
          padding: 56,
          windowChrome: FramingWindowChrome.macOsDark,
        );
        await FramingPresetService.saveDefaultCaptureFraming(framing);

        final loaded = await FramingPresetService.loadDefaultCaptureFraming();
        expect(loaded, framing);

        await FramingPresetService.saveDefaultCaptureFraming(null);
        expect(await FramingPresetService.loadDefaultCaptureFraming(), isNull);
      },
    );
  });
}
