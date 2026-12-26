import 'dart:collection';

import 'package:shared_preferences/shared_preferences.dart';

import 'capture_service.dart';

/// User action reported from a native quick-access capture card.
enum QuickAccessAction {
  copy,
  edit,
  pin,
  ocr,
  save,
  dismissed;

  /// Parses a native action string into a [QuickAccessAction], or null if unknown.
  static QuickAccessAction? parse(String raw) {
    for (final action in QuickAccessAction.values) {
      if (action.name == raw) return action;
    }
    return null;
  }
}

/// Manages preferences, active card tracking, and native channel calls for quick-access overlays.
class QuickAccessOverlayService {
  static const String enabledPrefsKey = 'quick_access_overlay_enabled';
  static const String autoDismissPrefsKey =
      'quick_access_overlay_auto_dismiss_seconds';
  static const List<int> autoDismissChoices = <int>[0, 5, 8, 15];
  static const int defaultAutoDismissSeconds = 8;
  static const int defaultMaxVisibleCards = 3;
  static const List<int> _cycleOrder = <int>[8, 15, 0, 5];

  final CaptureService _captureService;
  final int maxVisibleCards;

  bool _enabled = true;
  int _autoDismissSeconds = defaultAutoDismissSeconds;
  final LinkedHashSet<String> _activeIds = LinkedHashSet<String>();

  void Function(String id, QuickAccessAction action)? onAction;

  QuickAccessOverlayService({
    required this._captureService,
    this.maxVisibleCards = defaultMaxVisibleCards,
  });

  bool get enabled => _enabled;
  int get autoDismissSeconds => _autoDismissSeconds;
  Set<String> get activeIds => Set<String>.unmodifiable(_activeIds);
  String get autoDismissLabel =>
      _autoDismissSeconds == 0 ? 'Off' : '${_autoDismissSeconds}s';

  /// Returns the next auto-dismiss duration in the 8 -> 15 -> 0 -> 5 -> 8 cycle.
  int nextAutoDismissSeconds() {
    final idx = _cycleOrder.indexOf(_autoDismissSeconds);
    if (idx < 0) return defaultAutoDismissSeconds;
    return _cycleOrder[(idx + 1) % _cycleOrder.length];
  }

  /// Loads quick-access overlay settings from [SharedPreferences].
  Future<void> loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedEnabled = prefs.getBool(enabledPrefsKey);
      if (savedEnabled != null) {
        _enabled = savedEnabled;
      }
      final savedDismiss = prefs.getInt(autoDismissPrefsKey);
      if (savedDismiss != null) {
        _autoDismissSeconds = autoDismissChoices.contains(savedDismiss)
            ? savedDismiss
            : defaultAutoDismissSeconds;
      }
    } catch (_) {
      // Keep defaults when preferences are unavailable.
    }
  }

  /// Updates whether quick-access overlays are enabled and dismisses active cards when disabled.
  Future<void> setEnabled(bool value) async {
    _enabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(enabledPrefsKey, value);
    } catch (_) {}
    if (!value) {
      await dismissAll();
    }
  }

  /// Updates and persists the auto-dismiss duration, falling back to default if invalid.
  Future<void> setAutoDismissSeconds(int seconds) async {
    final sanitized = autoDismissChoices.contains(seconds)
        ? seconds
        : defaultAutoDismissSeconds;
    _autoDismissSeconds = sanitized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(autoDismissPrefsKey, sanitized);
    } catch (_) {}
  }

  /// Shows a native quick-access card when enabled and tracks its ID locally.
  Future<bool> showCard({
    required String id,
    required String imagePath,
    required String title,
    required bool isDark,
    String? initialBadge,
  }) async {
    if (!_enabled) return false;
    final cap = maxVisibleCards < 1 ? 1 : maxVisibleCards;
    final shown = await _captureService.showQuickAccessOverlay(
      id: id,
      imagePath: imagePath,
      title: title,
      isDark: isDark,
      autoDismissSeconds: _autoDismissSeconds,
      maxVisibleCards: cap,
      initialBadge: initialBadge,
    );
    if (!shown) return false;
    if (!_enabled) {
      await _captureService.dismissQuickAccessOverlay(id);
      return false;
    }

    _activeIds.remove(id);
    _activeIds.add(id);
    while (_activeIds.length > cap) {
      _activeIds.remove(_activeIds.first);
    }
    return true;
  }

  /// Dismisses a single quick-access card by [id].
  Future<void> dismissCard(String id) async {
    _activeIds.remove(id);
    await _captureService.dismissQuickAccessOverlay(id);
  }

  /// Dismisses all active quick-access cards.
  Future<void> dismissAll() async {
    _activeIds.clear();
    await _captureService.dismissAllQuickAccessOverlays();
  }

  /// Shows brief feedback text on the quick-access card identified by [id].
  Future<void> showFeedback(String id, String message) async {
    await _captureService.showQuickAccessFeedback(id, message);
  }

  /// Handles a native action callback for [id] and notifies [onAction].
  void handleNativeAction(String id, String rawAction) {
    final action = QuickAccessAction.parse(rawAction);
    if (action == null) return;
    if (action == QuickAccessAction.dismissed) {
      _activeIds.remove(id);
    }
    onAction?.call(id, action);
  }
}
