import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/last_capture_region.dart';

/// Persists and caches the most recent area-capture bounds for repeat capture.
class LastCaptureRegionService {
  static const String prefsKey = 'last_capture_region_json';

  LastCaptureRegion? _current;

  LastCaptureRegion? get current => _current;

  Future<LastCaptureRegion?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) {
        _current = null;
        return null;
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        _current = null;
        return null;
      }

      final parsed = LastCaptureRegion.fromJson(decoded);
      if (parsed == null || !parsed.isValid) {
        _current = null;
        return null;
      }

      _current = parsed;
      return _current;
    } on MissingPluginException catch (e) {
      debugPrint('LastCaptureRegionService load plugin error: $e');
      _current = null;
      return null;
    } catch (e) {
      debugPrint('LastCaptureRegionService load error: $e');
      _current = null;
      return null;
    }
  }

  Future<bool> record(LastCaptureRegion region) async {
    if (!region.isValid) {
      return false;
    }

    _current = region;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(region.toJson()));
    } catch (e) {
      debugPrint('LastCaptureRegionService record error: $e');
    }
    return true;
  }

  Future<void> clear() async {
    _current = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsKey);
    } catch (e) {
      debugPrint('LastCaptureRegionService clear error: $e');
    }
  }
}
