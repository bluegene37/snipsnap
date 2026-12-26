import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/canvas_framing.dart';
import 'database_service.dart';

class FramingPresetService {
  static const String customPresetsKey = 'framing_presets_v1';
  static const String defaultCaptureFramingKey = 'default_capture_framing_v1';

  static Future<List<FramingPreset>> loadCustomPresets() async {
    final raw = await DatabaseService.getSetting(customPresetsKey);
    if (raw == null || raw.trim().isEmpty) {
      return <FramingPreset>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <FramingPreset>[];

      final presets = <FramingPreset>[];
      for (final item in decoded) {
        final parsed = FramingPreset.tryFromJson(item);
        if (parsed == null) continue;
        presets.add(
          FramingPreset(
            id: parsed.id,
            name: parsed.name,
            framing: parsed.framing,
            isBuiltIn: false,
          ),
        );
      }
      return presets;
    } catch (_) {
      return <FramingPreset>[];
    }
  }

  static Future<void> saveCustomPresets(List<FramingPreset> presets) async {
    final payload = presets
        .map(
          (p) => FramingPreset(
            id: p.id,
            name: p.name,
            framing: p.framing,
            isBuiltIn: false,
          ).toJson(),
        )
        .toList();
    await DatabaseService.setSetting(customPresetsKey, jsonEncode(payload));
  }

  static Future<List<FramingPreset>> addCustomPreset({
    required String name,
    required CanvasFraming framing,
  }) async {
    final trimmed = name.trim();
    final resolvedName = trimmed.isEmpty ? 'Custom Preset' : trimmed;
    final preset = FramingPreset(
      id: const Uuid().v4(),
      name: resolvedName,
      framing: framing.copyWith(enabled: true),
      isBuiltIn: false,
    );

    final updated = <FramingPreset>[...await loadCustomPresets(), preset];
    await saveCustomPresets(updated);
    return updated;
  }

  static Future<List<FramingPreset>> deleteCustomPreset(String id) async {
    final updated = (await loadCustomPresets())
        .where((p) => p.id != id)
        .toList();
    await saveCustomPresets(updated);
    return updated;
  }

  static Future<CanvasFraming?> loadDefaultCaptureFraming() async {
    final raw = await DatabaseService.getSetting(defaultCaptureFramingKey);
    return CanvasFraming.tryFromJsonString(raw);
  }

  static Future<void> saveDefaultCaptureFraming(CanvasFraming? framing) async {
    await DatabaseService.setSetting(
      defaultCaptureFramingKey,
      framing?.toJsonString() ?? '',
    );
  }
}
