import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

const Object _unset = Object();

enum FramingBackdropKind { gradient, mesh, solid, transparent, image }

enum FramingAspectRatio {
  auto,
  ratio16x9,
  ratio4x3,
  ratio1x1,
  ratio4x5,
  ratio9x16;

  double? get ratio => switch (this) {
    FramingAspectRatio.auto => null,
    FramingAspectRatio.ratio16x9 => 16 / 9,
    FramingAspectRatio.ratio4x3 => 4 / 3,
    FramingAspectRatio.ratio1x1 => 1.0,
    FramingAspectRatio.ratio4x5 => 4 / 5,
    FramingAspectRatio.ratio9x16 => 9 / 16,
  };

  String get label => switch (this) {
    FramingAspectRatio.auto => 'Auto',
    FramingAspectRatio.ratio16x9 => '16:9',
    FramingAspectRatio.ratio4x3 => '4:3',
    FramingAspectRatio.ratio1x1 => '1:1',
    FramingAspectRatio.ratio4x5 => '4:5',
    FramingAspectRatio.ratio9x16 => '9:16',
  };
}

enum FramingShadowPreset {
  none,
  soft,
  medium,
  dramatic;

  String get label => switch (this) {
    FramingShadowPreset.none => 'None',
    FramingShadowPreset.soft => 'Soft',
    FramingShadowPreset.medium => 'Med',
    FramingShadowPreset.dramatic => 'Deep',
  };
}

enum FramingWindowChrome {
  none,
  macOsDark,
  macOsLight,
  windowsDark,
  windowsLight,
  browserMinimal;

  String get label => switch (this) {
    FramingWindowChrome.none => 'None',
    FramingWindowChrome.macOsDark => 'macOS Dark',
    FramingWindowChrome.macOsLight => 'macOS Light',
    FramingWindowChrome.windowsDark => 'Win Dark',
    FramingWindowChrome.windowsLight => 'Win Light',
    FramingWindowChrome.browserMinimal => 'Browser',
  };

  bool get isVisible => this != FramingWindowChrome.none;
}

@immutable
class MeshSpot {
  final Alignment center;
  final double radius;
  final Color color;

  const MeshSpot({
    required this.center,
    required this.radius,
    required this.color,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MeshSpot &&
        other.center == center &&
        other.radius == radius &&
        other.color.toARGB32() == color.toARGB32();
  }

  @override
  int get hashCode => Object.hash(center, radius, color.toARGB32());
}

@immutable
class FramingBackdropSpec {
  final String id;
  final String name;
  final LinearGradient linearGradient;
  final Color meshBaseColor;
  final List<MeshSpot> meshSpots;
  final List<Color> previewStops;

  const FramingBackdropSpec({
    required this.id,
    required this.name,
    required this.linearGradient,
    required this.meshBaseColor,
    required this.meshSpots,
    required this.previewStops,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FramingBackdropSpec &&
        other.id == id &&
        other.name == name &&
        other.linearGradient == linearGradient &&
        other.meshBaseColor.toARGB32() == meshBaseColor.toARGB32() &&
        listEquals(other.meshSpots, meshSpots) &&
        listEquals(other.previewStops, previewStops);
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    linearGradient,
    meshBaseColor.toARGB32(),
    Object.hashAll(meshSpots),
    Object.hashAll(previewStops),
  );
}

// First 5 match AppColors.framingGradients in lib/utils/constants.dart.
const List<FramingBackdropSpec> kFramingBackdrops = <FramingBackdropSpec>[
  FramingBackdropSpec(
    id: 'aurora_violet',
    name: 'Aurora Violet',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF8B5CF6), Color(0xFFEC4899)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF2E1065),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.75, -0.7),
        radius: 1.05,
        color: Color(0xCC8B5CF6),
      ),
      MeshSpot(
        center: Alignment(0.8, 0.75),
        radius: 1.0,
        color: Color(0xCCEC4899),
      ),
      MeshSpot(
        center: Alignment(0.25, -0.3),
        radius: 0.85,
        color: Color(0x8838BDF8),
      ),
    ],
    previewStops: <Color>[Color(0xFF8B5CF6), Color(0xFFEC4899)],
  ),
  FramingBackdropSpec(
    id: 'sky_indigo',
    name: 'Sky Indigo',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF0EA5E9), Color(0xFF6366F1)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF0F172A),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.7, -0.6),
        radius: 1.0,
        color: Color(0xCC0EA5E9),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.65),
        radius: 1.05,
        color: Color(0xCC6366F1),
      ),
      MeshSpot(
        center: Alignment(0.55, -0.65),
        radius: 0.8,
        color: Color(0x8822D3EE),
      ),
    ],
    previewStops: <Color>[Color(0xFF0EA5E9), Color(0xFF6366F1)],
  ),
  FramingBackdropSpec(
    id: 'amber_crimson',
    name: 'Amber Crimson',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFFF59E0B), Color(0xFFEF4444)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF450A0A),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.75, -0.65),
        radius: 1.0,
        color: Color(0xCCF59E0B),
      ),
      MeshSpot(
        center: Alignment(0.7, 0.7),
        radius: 1.05,
        color: Color(0xCCEF4444),
      ),
      MeshSpot(
        center: Alignment(0.35, -0.45),
        radius: 0.85,
        color: Color(0x88FB7185),
      ),
    ],
    previewStops: <Color>[Color(0xFFF59E0B), Color(0xFFEF4444)],
  ),
  FramingBackdropSpec(
    id: 'emerald_sky',
    name: 'Emerald Sky',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF10B981), Color(0xFF0EA5E9)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF064E3B),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.7, -0.65),
        radius: 1.0,
        color: Color(0xCC10B981),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.7),
        radius: 1.05,
        color: Color(0xCC0EA5E9),
      ),
      MeshSpot(
        center: Alignment(-0.2, 0.65),
        radius: 0.8,
        color: Color(0x8834D399),
      ),
    ],
    previewStops: <Color>[Color(0xFF10B981), Color(0xFF0EA5E9)],
  ),
  FramingBackdropSpec(
    id: 'midnight_ink',
    name: 'Midnight Ink',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF1E1B2E), Color(0xFF0F0D17)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF09080F),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.65, -0.6),
        radius: 1.0,
        color: Color(0xCC312E81),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.65),
        radius: 0.95,
        color: Color(0xAA1E1B4B),
      ),
      MeshSpot(
        center: Alignment(0.4, -0.45),
        radius: 0.75,
        color: Color(0x664338CA),
      ),
    ],
    previewStops: <Color>[Color(0xFF1E1B2E), Color(0xFF0F0D17)],
  ),
  FramingBackdropSpec(
    id: 'peach_sunset',
    name: 'Peach Sunset',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFFFB923C), Color(0xFFF472B6)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF7C2D12),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.7, -0.6),
        radius: 1.05,
        color: Color(0xCCFB923C),
      ),
      MeshSpot(
        center: Alignment(0.7, 0.65),
        radius: 1.0,
        color: Color(0xCCF472B6),
      ),
      MeshSpot(
        center: Alignment(-0.1, 0.7),
        radius: 0.85,
        color: Color(0x88FDE047),
      ),
    ],
    previewStops: <Color>[Color(0xFFFB923C), Color(0xFFF472B6)],
  ),
  FramingBackdropSpec(
    id: 'ocean_mint',
    name: 'Ocean Mint',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF2DD4BF), Color(0xFF2563EB)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF0F172A),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.75, -0.55),
        radius: 1.0,
        color: Color(0xCC2DD4BF),
      ),
      MeshSpot(
        center: Alignment(0.7, 0.7),
        radius: 1.05,
        color: Color(0xCC2563EB),
      ),
      MeshSpot(
        center: Alignment(0.4, -0.65),
        radius: 0.8,
        color: Color(0x8867E8F9),
      ),
    ],
    previewStops: <Color>[Color(0xFF2DD4BF), Color(0xFF2563EB)],
  ),
  FramingBackdropSpec(
    id: 'nordic_slate',
    name: 'Nordic Slate',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF475569), Color(0xFF1E293B)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF0F172A),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.7, -0.65),
        radius: 1.0,
        color: Color(0xCC64748B),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.65),
        radius: 1.0,
        color: Color(0xCC334155),
      ),
      MeshSpot(
        center: Alignment(0.35, -0.4),
        radius: 0.8,
        color: Color(0x7794A3B8),
      ),
    ],
    previewStops: <Color>[Color(0xFF475569), Color(0xFF1E293B)],
  ),
  FramingBackdropSpec(
    id: 'soft_paper',
    name: 'Soft Paper',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFFF8FAFC), Color(0xFFE2E8F0)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFFE2E8F0),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.65, -0.6),
        radius: 1.05,
        color: Color(0xCCFFFFFF),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.7),
        radius: 1.0,
        color: Color(0xCCCBD5E1),
      ),
      MeshSpot(
        center: Alignment(0.45, -0.5),
        radius: 0.85,
        color: Color(0x88E0E7FF),
      ),
    ],
    previewStops: <Color>[Color(0xFFF8FAFC), Color(0xFFE2E8F0)],
  ),
  FramingBackdropSpec(
    id: 'rose_quartz',
    name: 'Rose Quartz',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFFFDA4AF), Color(0xFFC084FC)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF4C0519),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.7, -0.6),
        radius: 1.0,
        color: Color(0xCCFDA4AF),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.7),
        radius: 1.05,
        color: Color(0xCCC084FC),
      ),
      MeshSpot(
        center: Alignment(0.2, 0.6),
        radius: 0.8,
        color: Color(0x88FBCFE8),
      ),
    ],
    previewStops: <Color>[Color(0xFFFDA4AF), Color(0xFFC084FC)],
  ),
  FramingBackdropSpec(
    id: 'forest_moss',
    name: 'Forest Moss',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF34D399), Color(0xFF065F46)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF022C22),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.7, -0.65),
        radius: 1.0,
        color: Color(0xCC34D399),
      ),
      MeshSpot(
        center: Alignment(0.75, 0.65),
        radius: 1.05,
        color: Color(0xCC047857),
      ),
      MeshSpot(
        center: Alignment(0.35, -0.45),
        radius: 0.8,
        color: Color(0x77A7F3D0),
      ),
    ],
    previewStops: <Color>[Color(0xFF34D399), Color(0xFF065F46)],
  ),
  FramingBackdropSpec(
    id: 'obsidian_glow',
    name: 'Obsidian Glow',
    linearGradient: LinearGradient(
      colors: <Color>[Color(0xFF27272A), Color(0xFF09090B)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    meshBaseColor: Color(0xFF09090B),
    meshSpots: <MeshSpot>[
      MeshSpot(
        center: Alignment(-0.65, -0.6),
        radius: 1.0,
        color: Color(0xBB3F3F46),
      ),
      MeshSpot(
        center: Alignment(0.7, 0.65),
        radius: 0.95,
        color: Color(0x886366F1),
      ),
      MeshSpot(
        center: Alignment(0.3, -0.4),
        radius: 0.75,
        color: Color(0x66A855F7),
      ),
    ],
    previewStops: <Color>[Color(0xFF27272A), Color(0xFF09090B)],
  ),
];

FramingBackdropSpec backdropSpecById(String id) {
  for (final spec in kFramingBackdrops) {
    if (spec.id == id) return spec;
  }
  return kFramingBackdrops.first;
}

@immutable
class CanvasFraming {
  static const double minPadding = 0.0;
  static const double maxPadding = 160.0;
  static const double minInset = 0.0;
  static const double maxInset = 48.0;
  static const double minCornerRadius = 0.0;
  static const double maxCornerRadius = 48.0;
  static const double minRimBorderWidth = 0.0;
  static const double maxRimBorderWidth = 2.0;

  final bool enabled;
  final FramingBackdropKind backdropKind;
  final String presetBackdropId;
  final Color solidColor;
  final String? backgroundImagePath;
  final double padding;
  final double inset;
  final FramingAspectRatio aspectRatio;
  final double cornerRadius;
  final FramingShadowPreset shadowPreset;
  final double rimBorderWidth;
  final FramingWindowChrome windowChrome;
  final String windowTitle;

  const CanvasFraming._raw({
    this.enabled = false,
    this.backdropKind = FramingBackdropKind.gradient,
    this.presetBackdropId = 'aurora_violet',
    this.solidColor = const Color(0xFF18181B),
    this.backgroundImagePath,
    this.padding = 48.0,
    this.inset = 0.0,
    this.aspectRatio = FramingAspectRatio.auto,
    this.cornerRadius = 14.0,
    this.shadowPreset = FramingShadowPreset.medium,
    this.rimBorderWidth = 1.0,
    this.windowChrome = FramingWindowChrome.none,
    this.windowTitle = '',
  });

  static const CanvasFraming defaults = CanvasFraming._raw();

  factory CanvasFraming({
    bool enabled = false,
    FramingBackdropKind backdropKind = FramingBackdropKind.gradient,
    String presetBackdropId = 'aurora_violet',
    Color solidColor = const Color(0xFF18181B),
    String? backgroundImagePath,
    double padding = 48.0,
    double inset = 0.0,
    FramingAspectRatio aspectRatio = FramingAspectRatio.auto,
    double cornerRadius = 14.0,
    FramingShadowPreset shadowPreset = FramingShadowPreset.medium,
    double rimBorderWidth = 1.0,
    FramingWindowChrome windowChrome = FramingWindowChrome.none,
    String windowTitle = '',
  }) {
    return CanvasFraming._raw(
      enabled: enabled,
      backdropKind: backdropKind,
      presetBackdropId: presetBackdropId,
      solidColor: solidColor,
      backgroundImagePath: backgroundImagePath,
      padding: _clampDouble(padding, minPadding, maxPadding, defaults.padding),
      inset: _clampDouble(inset, minInset, maxInset, defaults.inset),
      aspectRatio: aspectRatio,
      cornerRadius: _clampDouble(
        cornerRadius,
        minCornerRadius,
        maxCornerRadius,
        defaults.cornerRadius,
      ),
      shadowPreset: shadowPreset,
      rimBorderWidth: _clampDouble(
        rimBorderWidth,
        minRimBorderWidth,
        maxRimBorderWidth,
        defaults.rimBorderWidth,
      ),
      windowChrome: windowChrome,
      windowTitle: windowTitle,
    );
  }

  static double _clampDouble(
    double value,
    double min,
    double max,
    double fallback,
  ) {
    if (!value.isFinite) return fallback;
    return value.clamp(min, max).toDouble();
  }

  CanvasFraming copyWith({
    bool? enabled,
    FramingBackdropKind? backdropKind,
    String? presetBackdropId,
    Color? solidColor,
    Object? backgroundImagePath = _unset,
    double? padding,
    double? inset,
    FramingAspectRatio? aspectRatio,
    double? cornerRadius,
    FramingShadowPreset? shadowPreset,
    double? rimBorderWidth,
    FramingWindowChrome? windowChrome,
    String? windowTitle,
  }) {
    return CanvasFraming(
      enabled: enabled ?? this.enabled,
      backdropKind: backdropKind ?? this.backdropKind,
      presetBackdropId: presetBackdropId ?? this.presetBackdropId,
      solidColor: solidColor ?? this.solidColor,
      backgroundImagePath: identical(backgroundImagePath, _unset)
          ? this.backgroundImagePath
          : backgroundImagePath as String?,
      padding: padding ?? this.padding,
      inset: inset ?? this.inset,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      cornerRadius: cornerRadius ?? this.cornerRadius,
      shadowPreset: shadowPreset ?? this.shadowPreset,
      rimBorderWidth: rimBorderWidth ?? this.rimBorderWidth,
      windowChrome: windowChrome ?? this.windowChrome,
      windowTitle: windowTitle ?? this.windowTitle,
    );
  }

  String get summaryLabel {
    final parts = <String>[
      aspectRatio.label,
      if (windowChrome.isVisible) windowChrome.label,
      '${padding.round()}px',
    ];
    return parts.join(', ');
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'enabled': enabled,
      'backdropKind': backdropKind.name,
      'presetBackdropId': presetBackdropId,
      'solidColor': solidColor.toARGB32(),
      'backgroundImagePath': backgroundImagePath,
      'padding': padding,
      'inset': inset,
      'aspectRatio': aspectRatio.name,
      'cornerRadius': cornerRadius,
      'shadowPreset': shadowPreset.name,
      'rimBorderWidth': rimBorderWidth,
      'windowChrome': windowChrome.name,
      'windowTitle': windowTitle,
    };
  }

  String toJsonString() => jsonEncode(toJson());

  static CanvasFraming? tryFromJson(Object? raw) {
    if (raw is! Map) return null;

    final rawEnabled = raw['enabled'];
    final rawBackdropKind = raw['backdropKind'];
    final rawPresetId = raw['presetBackdropId'];
    final rawSolidColor = raw['solidColor'];
    final rawImagePath = raw['backgroundImagePath'];
    final rawPadding = raw['padding'];
    final rawInset = raw['inset'];
    final rawAspectRatio = raw['aspectRatio'];
    final rawCornerRadius = raw['cornerRadius'];
    final rawShadowPreset = raw['shadowPreset'];
    final rawRimWidth = raw['rimBorderWidth'];
    final rawChrome = raw['windowChrome'];
    final rawTitle = raw['windowTitle'];

    return CanvasFraming(
      enabled: rawEnabled is bool ? rawEnabled : defaults.enabled,
      backdropKind: _enumByName(
        FramingBackdropKind.values,
        rawBackdropKind,
        defaults.backdropKind,
      ),
      presetBackdropId: rawPresetId is String && rawPresetId.isNotEmpty
          ? rawPresetId
          : defaults.presetBackdropId,
      solidColor: rawSolidColor is int
          ? Color(rawSolidColor)
          : defaults.solidColor,
      backgroundImagePath: rawImagePath is String ? rawImagePath : null,
      padding: rawPadding is num ? rawPadding.toDouble() : defaults.padding,
      inset: rawInset is num ? rawInset.toDouble() : defaults.inset,
      aspectRatio: _enumByName(
        FramingAspectRatio.values,
        rawAspectRatio,
        defaults.aspectRatio,
      ),
      cornerRadius: rawCornerRadius is num
          ? rawCornerRadius.toDouble()
          : defaults.cornerRadius,
      shadowPreset: _enumByName(
        FramingShadowPreset.values,
        rawShadowPreset,
        defaults.shadowPreset,
      ),
      rimBorderWidth: rawRimWidth is num
          ? rawRimWidth.toDouble()
          : defaults.rimBorderWidth,
      windowChrome: _enumByName(
        FramingWindowChrome.values,
        rawChrome,
        defaults.windowChrome,
      ),
      windowTitle: rawTitle is String ? rawTitle : defaults.windowTitle,
    );
  }

  static CanvasFraming? tryFromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return tryFromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static T _enumByName<T extends Enum>(
    List<T> values,
    Object? rawName,
    T fallback,
  ) {
    if (rawName is! String) return fallback;
    for (final value in values) {
      if (value.name == rawName) return value;
    }
    return fallback;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CanvasFraming &&
        other.enabled == enabled &&
        other.backdropKind == backdropKind &&
        other.presetBackdropId == presetBackdropId &&
        other.solidColor.toARGB32() == solidColor.toARGB32() &&
        other.backgroundImagePath == backgroundImagePath &&
        other.padding == padding &&
        other.inset == inset &&
        other.aspectRatio == aspectRatio &&
        other.cornerRadius == cornerRadius &&
        other.shadowPreset == shadowPreset &&
        other.rimBorderWidth == rimBorderWidth &&
        other.windowChrome == windowChrome &&
        other.windowTitle == windowTitle;
  }

  @override
  int get hashCode => Object.hash(
    enabled,
    backdropKind,
    presetBackdropId,
    solidColor.toARGB32(),
    backgroundImagePath,
    padding,
    inset,
    aspectRatio,
    cornerRadius,
    shadowPreset,
    rimBorderWidth,
    windowChrome,
    windowTitle,
  );
}

@immutable
class FramingPreset {
  final String id;
  final String name;
  final CanvasFraming framing;
  final bool isBuiltIn;

  const FramingPreset({
    required this.id,
    required this.name,
    required this.framing,
    this.isBuiltIn = false,
  });

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'framing': framing.toJson(),
      'isBuiltIn': isBuiltIn,
    };
  }

  static FramingPreset? tryFromJson(Object? raw) {
    if (raw is! Map) return null;

    final rawId = raw['id'];
    final rawName = raw['name'];
    if (rawId is! String || rawId.trim().isEmpty) return null;
    if (rawName is! String || rawName.trim().isEmpty) return null;

    final framing = CanvasFraming.tryFromJson(raw['framing']);
    if (framing == null) return null;

    final rawBuiltIn = raw['isBuiltIn'];
    return FramingPreset(
      id: rawId,
      name: rawName,
      framing: framing,
      isBuiltIn: rawBuiltIn is bool ? rawBuiltIn : false,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FramingPreset &&
        other.id == id &&
        other.name == name &&
        other.framing == framing &&
        other.isBuiltIn == isBuiltIn;
  }

  @override
  int get hashCode => Object.hash(id, name, framing, isBuiltIn);
}

final List<FramingPreset> kBuiltInFramingPresets =
    List<FramingPreset>.unmodifiable(const <FramingPreset>[
      FramingPreset(
        id: 'preset_minimal_card',
        name: 'Minimal Card',
        isBuiltIn: true,
        framing: CanvasFraming._raw(
          enabled: true,
          backdropKind: FramingBackdropKind.gradient,
          presetBackdropId: 'aurora_violet',
          padding: 48.0,
          cornerRadius: 14.0,
          shadowPreset: FramingShadowPreset.medium,
          windowChrome: FramingWindowChrome.none,
        ),
      ),
      FramingPreset(
        id: 'preset_aurora_16x9',
        name: 'Aurora 16:9',
        isBuiltIn: true,
        framing: CanvasFraming._raw(
          enabled: true,
          backdropKind: FramingBackdropKind.mesh,
          presetBackdropId: 'aurora_violet',
          padding: 64.0,
          aspectRatio: FramingAspectRatio.ratio16x9,
          cornerRadius: 16.0,
          shadowPreset: FramingShadowPreset.dramatic,
        ),
      ),
      FramingPreset(
        id: 'preset_macos_dark',
        name: 'macOS Studio Dark',
        isBuiltIn: true,
        framing: CanvasFraming._raw(
          enabled: true,
          backdropKind: FramingBackdropKind.mesh,
          presetBackdropId: 'midnight_ink',
          padding: 64.0,
          cornerRadius: 14.0,
          shadowPreset: FramingShadowPreset.dramatic,
          windowChrome: FramingWindowChrome.macOsDark,
        ),
      ),
      FramingPreset(
        id: 'preset_macos_light',
        name: 'macOS Studio Light',
        isBuiltIn: true,
        framing: CanvasFraming._raw(
          enabled: true,
          backdropKind: FramingBackdropKind.gradient,
          presetBackdropId: 'soft_paper',
          padding: 64.0,
          cornerRadius: 14.0,
          shadowPreset: FramingShadowPreset.medium,
          windowChrome: FramingWindowChrome.macOsLight,
        ),
      ),
      FramingPreset(
        id: 'preset_browser_showcase',
        name: 'Browser Showcase',
        isBuiltIn: true,
        framing: CanvasFraming._raw(
          enabled: true,
          backdropKind: FramingBackdropKind.gradient,
          presetBackdropId: 'sky_indigo',
          padding: 56.0,
          cornerRadius: 12.0,
          shadowPreset: FramingShadowPreset.medium,
          windowChrome: FramingWindowChrome.browserMinimal,
        ),
      ),
      FramingPreset(
        id: 'preset_square_social',
        name: 'Square Social 1:1',
        isBuiltIn: true,
        framing: CanvasFraming._raw(
          enabled: true,
          backdropKind: FramingBackdropKind.mesh,
          presetBackdropId: 'peach_sunset',
          padding: 56.0,
          aspectRatio: FramingAspectRatio.ratio1x1,
          cornerRadius: 16.0,
          shadowPreset: FramingShadowPreset.dramatic,
        ),
      ),
    ]);
