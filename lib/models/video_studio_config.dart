import 'dart:math' as math;

/// Placement of the on-screen keystroke HUD overlay.
enum KeystrokeHudPosition {
  bottomCenter,
  bottomLeft,
  bottomRight;

  /// Parses [raw] into a [KeystrokeHudPosition], defaulting to [bottomCenter].
  static KeystrokeHudPosition parse(String? raw) {
    if (raw == KeystrokeHudPosition.bottomLeft.name) {
      return KeystrokeHudPosition.bottomLeft;
    }
    if (raw == KeystrokeHudPosition.bottomRight.name) {
      return KeystrokeHudPosition.bottomRight;
    }
    return KeystrokeHudPosition.bottomCenter;
  }
}

// Gene - Dec, 26, 2026: add webcam pip shape, corner, and config model
/// Shape mask for the webcam picture-in-picture overlay.
enum WebcamShape {
  circle,
  roundedRect,
  square;

  /// Parses [raw] into a [WebcamShape], defaulting to [circle].
  static WebcamShape parse(String? raw) {
    if (raw == WebcamShape.roundedRect.name) {
      return WebcamShape.roundedRect;
    }
    if (raw == WebcamShape.square.name) {
      return WebcamShape.square;
    }
    return WebcamShape.circle;
  }
}

/// Corner anchor for the webcam picture-in-picture overlay.
enum WebcamCorner {
  bottomLeft,
  bottomRight,
  topLeft,
  topRight;

  /// Parses [raw] into a [WebcamCorner], defaulting to [bottomLeft].
  static WebcamCorner parse(String? raw) {
    if (raw == WebcamCorner.bottomRight.name) {
      return WebcamCorner.bottomRight;
    }
    if (raw == WebcamCorner.topLeft.name) {
      return WebcamCorner.topLeft;
    }
    if (raw == WebcamCorner.topRight.name) {
      return WebcamCorner.topRight;
    }
    return WebcamCorner.bottomLeft;
  }
}

/// Configuration for the companion webcam picture-in-picture overlay.
class WebcamPipConfig {
  static const double minSizeRatio = 0.12;
  static const double maxSizeRatio = 0.34;
  static const double defaultSizeRatio = 0.22;
  static const double defaultMarginRatio = 0.04;
  static const WebcamPipConfig defaults = WebcamPipConfig();

  final bool enabled;
  final WebcamShape shape;
  final WebcamCorner corner;
  final double sizeRatio;
  final bool mirrored;
  final bool showBorder;
  final bool shrinkDuringZoom;
  final double marginRatio;

  const WebcamPipConfig({
    this.enabled = true,
    this.shape = WebcamShape.circle,
    this.corner = WebcamCorner.bottomLeft,
    this.sizeRatio = defaultSizeRatio,
    this.mirrored = true,
    this.showBorder = true,
    this.shrinkDuringZoom = true,
    this.marginRatio = defaultMarginRatio,
  });

  WebcamPipConfig copyWith({
    bool? enabled,
    WebcamShape? shape,
    WebcamCorner? corner,
    double? sizeRatio,
    bool? mirrored,
    bool? showBorder,
    bool? shrinkDuringZoom,
    double? marginRatio,
  }) {
    return WebcamPipConfig(
      enabled: enabled ?? this.enabled,
      shape: shape ?? this.shape,
      corner: corner ?? this.corner,
      sizeRatio: sizeRatio ?? this.sizeRatio,
      mirrored: mirrored ?? this.mirrored,
      showBorder: showBorder ?? this.showBorder,
      shrinkDuringZoom: shrinkDuringZoom ?? this.shrinkDuringZoom,
      marginRatio: marginRatio ?? this.marginRatio,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'enabled': enabled,
      'shape': shape.name,
      'corner': corner.name,
      'sizeRatio': sizeRatio,
      'mirrored': mirrored,
      'showBorder': showBorder,
      'shrinkDuringZoom': shrinkDuringZoom,
      'marginRatio': marginRatio,
    };
  }

  static WebcamPipConfig fromJson(Map<dynamic, dynamic>? json) {
    if (json == null) return defaults;

    final enabled = json['enabled'] is bool
        ? json['enabled'] as bool
        : defaults.enabled;

    final rawShape = json['shape'];
    final shape = WebcamShape.parse(rawShape is String ? rawShape : null);

    final rawCorner = json['corner'];
    final corner = WebcamCorner.parse(rawCorner is String ? rawCorner : null);

    final rawSize = json['sizeRatio'];
    final sizeRatio = rawSize is num && rawSize.isFinite
        ? rawSize.toDouble().clamp(minSizeRatio, maxSizeRatio)
        : defaultSizeRatio;

    final mirrored = json['mirrored'] is bool
        ? json['mirrored'] as bool
        : defaults.mirrored;

    final showBorder = json['showBorder'] is bool
        ? json['showBorder'] as bool
        : defaults.showBorder;

    final shrinkDuringZoom = json['shrinkDuringZoom'] is bool
        ? json['shrinkDuringZoom'] as bool
        : defaults.shrinkDuringZoom;

    final rawMargin = json['marginRatio'];
    final marginRatio = rawMargin is num && rawMargin.isFinite
        ? rawMargin.toDouble().clamp(0.0, 0.12)
        : defaultMarginRatio;

    return WebcamPipConfig(
      enabled: enabled,
      shape: shape,
      corner: corner,
      sizeRatio: sizeRatio,
      mirrored: mirrored,
      showBorder: showBorder,
      shrinkDuringZoom: shrinkDuringZoom,
      marginRatio: marginRatio,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is WebcamPipConfig &&
        other.enabled == enabled &&
        other.shape == shape &&
        other.corner == corner &&
        other.sizeRatio == sizeRatio &&
        other.mirrored == mirrored &&
        other.showBorder == showBorder &&
        other.shrinkDuringZoom == shrinkDuringZoom &&
        other.marginRatio == marginRatio;
  }

  @override
  int get hashCode => Object.hash(
    enabled,
    shape,
    corner,
    sizeRatio,
    mirrored,
    showBorder,
    shrinkDuringZoom,
    marginRatio,
  );
}

/// Recorded mouse click event in normalized display coordinates `[0.0, 1.0]`.
class VideoClickEvent {
  final int timestampMs;
  final double x;
  final double y;
  final String button;

  const VideoClickEvent({
    required this.timestampMs,
    required this.x,
    required this.y,
    this.button = 'left',
  });

  VideoClickEvent copyWith({
    int? timestampMs,
    double? x,
    double? y,
    String? button,
  }) {
    return VideoClickEvent(
      timestampMs: timestampMs ?? this.timestampMs,
      x: x ?? this.x,
      y: y ?? this.y,
      button: button ?? this.button,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'timestampMs': timestampMs,
      'x': x,
      'y': y,
      'button': button,
    };
  }

  static VideoClickEvent? fromJson(Map<dynamic, dynamic> map) {
    final rawTs = map['timestampMs'];
    final rawX = map['x'];
    final rawY = map['y'];
    if (rawTs is! num || !rawTs.isFinite || rawTs < 0) return null;
    if (rawX is! num || !rawX.isFinite) return null;
    if (rawY is! num || !rawY.isFinite) return null;

    final timestampMs = rawTs.toInt();

    final rawButton = map['button'];
    final button = rawButton == 'right' ? 'right' : 'left';

    return VideoClickEvent(
      timestampMs: timestampMs,
      x: rawX.toDouble().clamp(0.0, 1.0),
      y: rawY.toDouble().clamp(0.0, 1.0),
      button: button,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoClickEvent &&
        other.timestampMs == timestampMs &&
        other.x == x &&
        other.y == y &&
        other.button == button;
  }

  @override
  int get hashCode => Object.hash(timestampMs, x, y, button);
}

/// Recorded keyboard shortcut or key press event for the keystroke HUD.
class VideoKeystrokeEvent {
  final int timestampMs;
  final List<String> keys;
  final String displayLabel;

  const VideoKeystrokeEvent({
    required this.timestampMs,
    required this.keys,
    required this.displayLabel,
  });

  VideoKeystrokeEvent copyWith({
    int? timestampMs,
    List<String>? keys,
    String? displayLabel,
  }) {
    return VideoKeystrokeEvent(
      timestampMs: timestampMs ?? this.timestampMs,
      keys: keys ?? this.keys,
      displayLabel: displayLabel ?? this.displayLabel,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'timestampMs': timestampMs,
      'keys': List<String>.from(keys),
      'displayLabel': displayLabel,
    };
  }

  static VideoKeystrokeEvent? fromJson(Map<dynamic, dynamic> map) {
    final rawTs = map['timestampMs'];
    if (rawTs is! num || !rawTs.isFinite || rawTs < 0) return null;

    final timestampMs = rawTs.toInt();

    final rawDisplay = map['displayLabel'];
    final display = rawDisplay is String ? rawDisplay.trim() : '';

    final parsedKeys = <String>[];
    final rawKeys = map['keys'];
    if (rawKeys is List<dynamic>) {
      for (final item in rawKeys) {
        if (item is String) {
          final trimmed = item.trim();
          if (trimmed.isNotEmpty) {
            parsedKeys.add(trimmed);
          }
        }
      }
    }

    if (parsedKeys.isEmpty && display.isNotEmpty) {
      parsedKeys.add(display);
    }
    if (parsedKeys.isEmpty) return null;

    final effectiveLabel = display.isNotEmpty ? display : parsedKeys.join('+');

    return VideoKeystrokeEvent(
      timestampMs: timestampMs,
      keys: List<String>.unmodifiable(parsedKeys),
      displayLabel: effectiveLabel,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! VideoKeystrokeEvent) return false;
    return other.timestampMs == timestampMs &&
        other.displayLabel == displayLabel &&
        _stringListsEqual(other.keys, keys);
  }

  @override
  int get hashCode =>
      Object.hash(timestampMs, Object.hashAll(keys), displayLabel);
}

/// Time-bounded zoom window targeting a normalized focus point.
class VideoZoomSegment {
  static const double minZoomScale = 1.2;
  static const double maxZoomScale = 2.5;
  static const double defaultZoomScale = 1.75;
  static const int minDurationMs = 600;

  final String id;
  final int startMs;
  final int endMs;
  final double focusX;
  final double focusY;
  final double zoomScale;
  final bool isAutoGenerated;

  const VideoZoomSegment({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.focusX,
    required this.focusY,
    this.zoomScale = defaultZoomScale,
    this.isAutoGenerated = false,
  });

  int get durationMs => (endMs - startMs).clamp(0, 1 << 30);

  VideoZoomSegment copyWith({
    String? id,
    int? startMs,
    int? endMs,
    double? focusX,
    double? focusY,
    double? zoomScale,
    bool? isAutoGenerated,
  }) {
    return VideoZoomSegment(
      id: id ?? this.id,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      focusX: focusX ?? this.focusX,
      focusY: focusY ?? this.focusY,
      zoomScale: zoomScale ?? this.zoomScale,
      isAutoGenerated: isAutoGenerated ?? this.isAutoGenerated,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'startMs': startMs,
      'endMs': endMs,
      'focusX': focusX,
      'focusY': focusY,
      'zoomScale': zoomScale,
      'isAutoGenerated': isAutoGenerated,
    };
  }

  static VideoZoomSegment? fromJson(Map<dynamic, dynamic> map) {
    final rawStart = map['startMs'];
    final rawEnd = map['endMs'];
    final rawFocusX = map['focusX'];
    final rawFocusY = map['focusY'];
    if (rawStart is! num || !rawStart.isFinite) return null;
    if (rawEnd is! num || !rawEnd.isFinite) return null;
    if (rawFocusX is! num || !rawFocusX.isFinite) return null;
    if (rawFocusY is! num || !rawFocusY.isFinite) return null;

    final rawZoom = map['zoomScale'];
    if (rawZoom != null && (rawZoom is! num || !rawZoom.isFinite)) {
      return null;
    }

    final startMs = math.max(0, rawStart.toInt());
    final endMs = rawEnd.toInt();
    if (endMs <= startMs) return null;

    final rawId = map['id'];
    final id = rawId is String && rawId.isNotEmpty
        ? rawId
        : 'zoom_${startMs}_$endMs';

    final zoomScale = rawZoom is num
        ? rawZoom.toDouble().clamp(minZoomScale, maxZoomScale)
        : defaultZoomScale;

    return VideoZoomSegment(
      id: id,
      startMs: startMs,
      endMs: endMs,
      focusX: rawFocusX.toDouble().clamp(0.0, 1.0),
      focusY: rawFocusY.toDouble().clamp(0.0, 1.0),
      zoomScale: zoomScale,
      isAutoGenerated: map['isAutoGenerated'] == true,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoZoomSegment &&
        other.id == id &&
        other.startMs == startMs &&
        other.endMs == endMs &&
        other.focusX == focusX &&
        other.focusY == focusY &&
        other.zoomScale == zoomScale &&
        other.isAutoGenerated == isAutoGenerated;
  }

  @override
  int get hashCode => Object.hash(
    id,
    startMs,
    endMs,
    focusX,
    focusY,
    zoomScale,
    isAutoGenerated,
  );
}

/// Sidecar configuration for Pro Video Studio zoom and keystroke HUD overlays.
class VideoStudioConfig {
  static const int currentSchemaVersion = 1;
  static const VideoStudioConfig empty = VideoStudioConfig();

  // Gene - Dec, 26, 2026: add webcam pip config to VideoStudioConfig
  // final bool autoZoomEnabled;
  // final double defaultZoomScale;
  // final bool keystrokeHudEnabled;
  // final KeystrokeHudPosition keystrokeHudPosition;
  // final List<VideoClickEvent> clickEvents;
  // final List<VideoKeystrokeEvent> keystrokeEvents;
  // final List<VideoZoomSegment> zoomSegments;
  // final int schemaVersion;
  //
  // const VideoStudioConfig({
  //   this.autoZoomEnabled = false,
  //   this.defaultZoomScale = VideoZoomSegment.defaultZoomScale,
  //   this.keystrokeHudEnabled = false,
  //   this.keystrokeHudPosition = KeystrokeHudPosition.bottomCenter,
  //   this.clickEvents = const <VideoClickEvent>[],
  //   this.keystrokeEvents = const <VideoKeystrokeEvent>[],
  //   this.zoomSegments = const <VideoZoomSegment>[],
  //   this.schemaVersion = currentSchemaVersion,
  // });
  final bool autoZoomEnabled;
  final double defaultZoomScale;
  final bool keystrokeHudEnabled;
  final KeystrokeHudPosition keystrokeHudPosition;
  final List<VideoClickEvent> clickEvents;
  final List<VideoKeystrokeEvent> keystrokeEvents;
  final List<VideoZoomSegment> zoomSegments;
  final WebcamPipConfig webcam;
  final int schemaVersion;

  const VideoStudioConfig({
    this.autoZoomEnabled = false,
    this.defaultZoomScale = VideoZoomSegment.defaultZoomScale,
    this.keystrokeHudEnabled = false,
    this.keystrokeHudPosition = KeystrokeHudPosition.bottomCenter,
    this.clickEvents = const <VideoClickEvent>[],
    this.keystrokeEvents = const <VideoKeystrokeEvent>[],
    this.zoomSegments = const <VideoZoomSegment>[],
    this.webcam = WebcamPipConfig.defaults,
    this.schemaVersion = currentSchemaVersion,
  });

  bool hasActiveWebcam(bool hasWebcamFile) => hasWebcamFile && webcam.enabled;

  bool get hasActiveZoom => autoZoomEnabled && zoomSegments.isNotEmpty;
  bool get hasActiveKeystrokes =>
      keystrokeHudEnabled && keystrokeEvents.isNotEmpty;
  bool get hasAnyStudioData =>
      clickEvents.isNotEmpty ||
      keystrokeEvents.isNotEmpty ||
      zoomSegments.isNotEmpty ||
      autoZoomEnabled ||
      keystrokeHudEnabled;

  // VideoStudioConfig copyWith({
  //   bool? autoZoomEnabled,
  //   double? defaultZoomScale,
  //   bool? keystrokeHudEnabled,
  //   KeystrokeHudPosition? keystrokeHudPosition,
  //   List<VideoClickEvent>? clickEvents,
  //   List<VideoKeystrokeEvent>? keystrokeEvents,
  //   List<VideoZoomSegment>? zoomSegments,
  //   int? schemaVersion,
  // }) {
  //   return VideoStudioConfig(
  //     autoZoomEnabled: autoZoomEnabled ?? this.autoZoomEnabled,
  //     defaultZoomScale: defaultZoomScale ?? this.defaultZoomScale,
  //     keystrokeHudEnabled: keystrokeHudEnabled ?? this.keystrokeHudEnabled,
  //     keystrokeHudPosition: keystrokeHudPosition ?? this.keystrokeHudPosition,
  //     clickEvents: clickEvents ?? this.clickEvents,
  //     keystrokeEvents: keystrokeEvents ?? this.keystrokeEvents,
  //     zoomSegments: zoomSegments ?? this.zoomSegments,
  //     schemaVersion: schemaVersion ?? this.schemaVersion,
  //   );
  // }
  //
  // Map<String, dynamic> toJson() {
  //   return <String, dynamic>{
  //     'schemaVersion': schemaVersion,
  //     'autoZoomEnabled': autoZoomEnabled,
  //     'defaultZoomScale': defaultZoomScale,
  //     'keystrokeHudEnabled': keystrokeHudEnabled,
  //     'keystrokeHudPosition': keystrokeHudPosition.name,
  //     'clickEvents': clickEvents.map((e) => e.toJson()).toList(),
  //     'keystrokeEvents': keystrokeEvents.map((e) => e.toJson()).toList(),
  //     'zoomSegments': zoomSegments.map((e) => e.toJson()).toList(),
  //   };
  // }
  //
  // static VideoStudioConfig fromJson(Map<dynamic, dynamic>? json) {
  //   if (json == null) return empty;
  //
  //   final autoZoomEnabled = json['autoZoomEnabled'] is bool
  //       ? json['autoZoomEnabled'] as bool
  //       : false;
  //
  //   final rawDefaultZoom = json['defaultZoomScale'];
  //   final defaultZoomScale = rawDefaultZoom is num && rawDefaultZoom.isFinite
  //       ? rawDefaultZoom.toDouble().clamp(
  //           VideoZoomSegment.minZoomScale,
  //           VideoZoomSegment.maxZoomScale,
  //         )
  //       : VideoZoomSegment.defaultZoomScale;
  //
  //   final keystrokeHudEnabled = json['keystrokeHudEnabled'] is bool
  //       ? json['keystrokeHudEnabled'] as bool
  //       : false;
  //
  //   final rawPos = json['keystrokeHudPosition'];
  //   final keystrokeHudPosition = KeystrokeHudPosition.parse(
  //     rawPos is String ? rawPos : null,
  //   );
  //
  //   final rawSchema = json['schemaVersion'];
  //   final schemaVersion =
  //       rawSchema is num && rawSchema.isFinite && rawSchema.toInt() >= 1
  //       ? rawSchema.toInt()
  //       : currentSchemaVersion;
  //
  //   final clicks = _parseList(json['clickEvents'], VideoClickEvent.fromJson);
  //   final keystrokes = _parseList(
  //     json['keystrokeEvents'],
  //     VideoKeystrokeEvent.fromJson,
  //   );
  //   final segments = _parseList(
  //     json['zoomSegments'],
  //     VideoZoomSegment.fromJson,
  //   );
  //
  //   return VideoStudioConfig(
  //     autoZoomEnabled: autoZoomEnabled,
  //     defaultZoomScale: defaultZoomScale,
  //     keystrokeHudEnabled: keystrokeHudEnabled,
  //     keystrokeHudPosition: keystrokeHudPosition,
  //     clickEvents: List<VideoClickEvent>.unmodifiable(clicks),
  //     keystrokeEvents: List<VideoKeystrokeEvent>.unmodifiable(keystrokes),
  //     zoomSegments: List<VideoZoomSegment>.unmodifiable(segments),
  //     schemaVersion: schemaVersion,
  //   );
  // }
  VideoStudioConfig copyWith({
    bool? autoZoomEnabled,
    double? defaultZoomScale,
    bool? keystrokeHudEnabled,
    KeystrokeHudPosition? keystrokeHudPosition,
    List<VideoClickEvent>? clickEvents,
    List<VideoKeystrokeEvent>? keystrokeEvents,
    List<VideoZoomSegment>? zoomSegments,
    WebcamPipConfig? webcam,
    int? schemaVersion,
  }) {
    return VideoStudioConfig(
      autoZoomEnabled: autoZoomEnabled ?? this.autoZoomEnabled,
      defaultZoomScale: defaultZoomScale ?? this.defaultZoomScale,
      keystrokeHudEnabled: keystrokeHudEnabled ?? this.keystrokeHudEnabled,
      keystrokeHudPosition: keystrokeHudPosition ?? this.keystrokeHudPosition,
      clickEvents: clickEvents ?? this.clickEvents,
      keystrokeEvents: keystrokeEvents ?? this.keystrokeEvents,
      zoomSegments: zoomSegments ?? this.zoomSegments,
      webcam: webcam ?? this.webcam,
      schemaVersion: schemaVersion ?? this.schemaVersion,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'schemaVersion': schemaVersion,
      'autoZoomEnabled': autoZoomEnabled,
      'defaultZoomScale': defaultZoomScale,
      'keystrokeHudEnabled': keystrokeHudEnabled,
      'keystrokeHudPosition': keystrokeHudPosition.name,
      'clickEvents': clickEvents.map((e) => e.toJson()).toList(),
      'keystrokeEvents': keystrokeEvents.map((e) => e.toJson()).toList(),
      'zoomSegments': zoomSegments.map((e) => e.toJson()).toList(),
      'webcam': webcam.toJson(),
    };
  }

  static VideoStudioConfig fromJson(Map<dynamic, dynamic>? json) {
    if (json == null) return empty;

    final autoZoomEnabled = json['autoZoomEnabled'] is bool
        ? json['autoZoomEnabled'] as bool
        : false;

    final rawDefaultZoom = json['defaultZoomScale'];
    final defaultZoomScale = rawDefaultZoom is num && rawDefaultZoom.isFinite
        ? rawDefaultZoom.toDouble().clamp(
            VideoZoomSegment.minZoomScale,
            VideoZoomSegment.maxZoomScale,
          )
        : VideoZoomSegment.defaultZoomScale;

    final keystrokeHudEnabled = json['keystrokeHudEnabled'] is bool
        ? json['keystrokeHudEnabled'] as bool
        : false;

    final rawPos = json['keystrokeHudPosition'];
    final keystrokeHudPosition = KeystrokeHudPosition.parse(
      rawPos is String ? rawPos : null,
    );

    final rawSchema = json['schemaVersion'];
    final schemaVersion =
        rawSchema is num && rawSchema.isFinite && rawSchema.toInt() >= 1
        ? rawSchema.toInt()
        : currentSchemaVersion;

    final clicks = _parseList(json['clickEvents'], VideoClickEvent.fromJson);
    final keystrokes = _parseList(
      json['keystrokeEvents'],
      VideoKeystrokeEvent.fromJson,
    );
    final segments = _parseList(
      json['zoomSegments'],
      VideoZoomSegment.fromJson,
    );

    final rawWebcam = json['webcam'];
    final webcam = rawWebcam is Map<dynamic, dynamic>
        ? WebcamPipConfig.fromJson(rawWebcam)
        : WebcamPipConfig.defaults;

    return VideoStudioConfig(
      autoZoomEnabled: autoZoomEnabled,
      defaultZoomScale: defaultZoomScale,
      keystrokeHudEnabled: keystrokeHudEnabled,
      keystrokeHudPosition: keystrokeHudPosition,
      clickEvents: List<VideoClickEvent>.unmodifiable(clicks),
      keystrokeEvents: List<VideoKeystrokeEvent>.unmodifiable(keystrokes),
      zoomSegments: List<VideoZoomSegment>.unmodifiable(segments),
      webcam: webcam,
      schemaVersion: schemaVersion,
    );
  }

  static List<T> _parseList<T>(
    Object? raw,
    T? Function(Map<dynamic, dynamic>) parser,
  ) {
    if (raw is! List<dynamic>) return <T>[];
    final result = <T>[];
    for (final entry in raw) {
      if (entry is Map<dynamic, dynamic>) {
        final parsed = parser(entry);
        if (parsed != null) {
          result.add(parsed);
        }
      }
    }
    return result;
  }

  // @override
  // bool operator ==(Object other) {
  //   if (identical(this, other)) return true;
  //   return other is VideoStudioConfig &&
  //       other.autoZoomEnabled == autoZoomEnabled &&
  //       other.defaultZoomScale == defaultZoomScale &&
  //       other.keystrokeHudEnabled == keystrokeHudEnabled &&
  //       other.keystrokeHudPosition == keystrokeHudPosition &&
  //       other.schemaVersion == schemaVersion &&
  //       _listsEqual(other.clickEvents, clickEvents) &&
  //       _listsEqual(other.keystrokeEvents, keystrokeEvents) &&
  //       _listsEqual(other.zoomSegments, zoomSegments);
  // }
  //
  // @override
  // int get hashCode => Object.hash(
  //   autoZoomEnabled,
  //   defaultZoomScale,
  //   keystrokeHudEnabled,
  //   keystrokeHudPosition,
  //   schemaVersion,
  //   Object.hashAll(clickEvents),
  //   Object.hashAll(keystrokeEvents),
  //   Object.hashAll(zoomSegments),
  // );
  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoStudioConfig &&
        other.autoZoomEnabled == autoZoomEnabled &&
        other.defaultZoomScale == defaultZoomScale &&
        other.keystrokeHudEnabled == keystrokeHudEnabled &&
        other.keystrokeHudPosition == keystrokeHudPosition &&
        other.webcam == webcam &&
        other.schemaVersion == schemaVersion &&
        _listsEqual(other.clickEvents, clickEvents) &&
        _listsEqual(other.keystrokeEvents, keystrokeEvents) &&
        _listsEqual(other.zoomSegments, zoomSegments);
  }

  @override
  int get hashCode => Object.hash(
    autoZoomEnabled,
    defaultZoomScale,
    keystrokeHudEnabled,
    keystrokeHudPosition,
    webcam,
    schemaVersion,
    Object.hashAll(clickEvents),
    Object.hashAll(keystrokeEvents),
    Object.hashAll(zoomSegments),
  );
}

bool _stringListsEqual(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _listsEqual<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
