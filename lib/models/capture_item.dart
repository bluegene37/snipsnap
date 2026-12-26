import '../utils/capture_tags.dart';
import 'annotation.dart';
import 'canvas_framing.dart';

// Gene - Dec, 26, 2026: sentinel so copyWith can clear nullable fields like framing
const Object _unset = Object();

// Gene - Oct, 27, 2026: Added CaptureMediaType enum to support still image and video screen recordings.
enum CaptureMediaType {
  image,
  video;

  static CaptureMediaType fromString(String? value) {
    if (value == 'video') return CaptureMediaType.video;
    return CaptureMediaType.image;
  }
}

class CaptureItem {
  final String id;
  final String filePath;
  final String title;
  final DateTime createdAt;
  final int width;
  final int height;
  final List<Annotation> annotations;

  /// True when this capture's annotations were loaded from pre-v4 rows and
  /// still hold viewport coordinates. Cleared once converted.
  final bool annotationsNeedConversion;

  // Gene - Oct, 27, 2026: Added video recording fields for Phase 1 of screen recording.
  final CaptureMediaType mediaType;
  final int durationMs;
  final bool hasAudio;
  final String? thumbnailPath;

  // Gene - Dec, 26, 2026: optional canvas framing config persisted with the capture
  final CanvasFraming? framing;

  // Gene - Dec, 26, 2026: tag, favorite, and cached OCR text fields for library search
  final List<String> tags;
  final bool isFavorite;
  final String? ocrText;

  bool get isVideo => mediaType == CaptureMediaType.video;
  bool get isImage => mediaType == CaptureMediaType.image;

  // Gene - Oct, 27, 2026: Updated constructor to accept mediaType, durationMs, hasAudio, and thumbnailPath.
  // Old constructor:
  // CaptureItem({
  //   required this.id,
  //   required this.filePath,
  //   required this.title,
  //   required this.createdAt,
  //   this.width = 0,
  //   this.height = 0,
  //   this.annotations = const [],
  //   this.annotationsNeedConversion = false,
  // });
  // Gene - Dec, 26, 2026: accept optional CanvasFraming in CaptureItem constructor
  // CaptureItem({
  //   required this.id,
  //   required this.filePath,
  //   required this.title,
  //   required this.createdAt,
  //   this.width = 0,
  //   this.height = 0,
  //   this.annotations = const [],
  //   this.annotationsNeedConversion = false,
  //   this.mediaType = CaptureMediaType.image,
  //   this.durationMs = 0,
  //   this.hasAudio = false,
  //   this.thumbnailPath,
  // });
  // Gene - Dec, 26, 2026: add tags, isFavorite, and ocrText to CaptureItem constructor
  // CaptureItem({
  //   required this.id,
  //   required this.filePath,
  //   required this.title,
  //   required this.createdAt,
  //   this.width = 0,
  //   this.height = 0,
  //   this.annotations = const [],
  //   this.annotationsNeedConversion = false,
  //   this.mediaType = CaptureMediaType.image,
  //   this.durationMs = 0,
  //   this.hasAudio = false,
  //   this.thumbnailPath,
  //   this.framing,
  // });
  CaptureItem({
    required this.id,
    required this.filePath,
    required this.title,
    required this.createdAt,
    this.width = 0,
    this.height = 0,
    this.annotations = const [],
    this.annotationsNeedConversion = false,
    this.mediaType = CaptureMediaType.image,
    this.durationMs = 0,
    this.hasAudio = false,
    this.thumbnailPath,
    this.framing,
    this.tags = const [],
    this.isFavorite = false,
    this.ocrText,
  });

  /// True when both dimensions were recorded. Captures created before
  /// dimensions were persisted report false and must be decoded to recover.
  bool get hasDimensions => width > 0 && height > 0;

  // Gene - Oct, 27, 2026: Updated copyWith to support video recording properties.
  // Old implementation:
  // CaptureItem copyWith({
  //   String? id,
  //   String? filePath,
  //   String? title,
  //   DateTime? createdAt,
  //   int? width,
  //   int? height,
  //   List<Annotation>? annotations,
  //   bool? annotationsNeedConversion,
  // }) {
  //   return CaptureItem(
  //     id: id ?? this.id,
  //     filePath: filePath ?? this.filePath,
  //     title: title ?? this.title,
  //     createdAt: createdAt ?? this.createdAt,
  //     width: width ?? this.width,
  //     height: height ?? this.height,
  //     annotations: annotations ?? this.annotations,
  //     annotationsNeedConversion:
  //         annotationsNeedConversion ?? this.annotationsNeedConversion,
  //   );
  // }
  // Gene - Dec, 26, 2026: support updating or clearing framing via _unset sentinel in copyWith
  // CaptureItem copyWith({
  //   String? id,
  //   String? filePath,
  //   String? title,
  //   DateTime? createdAt,
  //   int? width,
  //   int? height,
  //   List<Annotation>? annotations,
  //   bool? annotationsNeedConversion,
  //   CaptureMediaType? mediaType,
  //   int? durationMs,
  //   bool? hasAudio,
  //   String? thumbnailPath,
  // }) {
  //   return CaptureItem(
  //     id: id ?? this.id,
  //     filePath: filePath ?? this.filePath,
  //     title: title ?? this.title,
  //     createdAt: createdAt ?? this.createdAt,
  //     width: width ?? this.width,
  //     height: height ?? this.height,
  //     annotations: annotations ?? this.annotations,
  //     annotationsNeedConversion:
  //         annotationsNeedConversion ?? this.annotationsNeedConversion,
  //     mediaType: mediaType ?? this.mediaType,
  //     durationMs: durationMs ?? this.durationMs,
  //     hasAudio: hasAudio ?? this.hasAudio,
  //     thumbnailPath: thumbnailPath ?? this.thumbnailPath,
  //   );
  // }
  // Gene - Dec, 26, 2026: support updating tags, isFavorite, and clearing ocrText in copyWith
  // CaptureItem copyWith({
  //   String? id,
  //   String? filePath,
  //   String? title,
  //   DateTime? createdAt,
  //   int? width,
  //   int? height,
  //   List<Annotation>? annotations,
  //   bool? annotationsNeedConversion,
  //   CaptureMediaType? mediaType,
  //   int? durationMs,
  //   bool? hasAudio,
  //   String? thumbnailPath,
  //   Object? framing = _unset,
  // }) {
  //   return CaptureItem(
  //     id: id ?? this.id,
  //     filePath: filePath ?? this.filePath,
  //     title: title ?? this.title,
  //     createdAt: createdAt ?? this.createdAt,
  //     width: width ?? this.width,
  //     height: height ?? this.height,
  //     annotations: annotations ?? this.annotations,
  //     annotationsNeedConversion:
  //         annotationsNeedConversion ?? this.annotationsNeedConversion,
  //     mediaType: mediaType ?? this.mediaType,
  //     durationMs: durationMs ?? this.durationMs,
  //     hasAudio: hasAudio ?? this.hasAudio,
  //     thumbnailPath: thumbnailPath ?? this.thumbnailPath,
  //     framing: identical(framing, _unset)
  //         ? this.framing
  //         : framing as CanvasFraming?,
  //   );
  // }
  CaptureItem copyWith({
    String? id,
    String? filePath,
    String? title,
    DateTime? createdAt,
    int? width,
    int? height,
    List<Annotation>? annotations,
    bool? annotationsNeedConversion,
    CaptureMediaType? mediaType,
    int? durationMs,
    bool? hasAudio,
    String? thumbnailPath,
    Object? framing = _unset,
    List<String>? tags,
    bool? isFavorite,
    Object? ocrText = _unset,
  }) {
    return CaptureItem(
      id: id ?? this.id,
      filePath: filePath ?? this.filePath,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      width: width ?? this.width,
      height: height ?? this.height,
      annotations: annotations ?? this.annotations,
      annotationsNeedConversion:
          annotationsNeedConversion ?? this.annotationsNeedConversion,
      mediaType: mediaType ?? this.mediaType,
      durationMs: durationMs ?? this.durationMs,
      hasAudio: hasAudio ?? this.hasAudio,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      framing: identical(framing, _unset)
          ? this.framing
          : framing as CanvasFraming?,
      tags: tags ?? this.tags,
      isFavorite: isFavorite ?? this.isFavorite,
      ocrText: identical(ocrText, _unset) ? this.ocrText : ocrText as String?,
    );
  }

  // Gene - Oct, 27, 2026: Updated toJson to serialize mediaType, durationMs, hasAudio, and thumbnailPath.
  // Old implementation:
  // Map<String, dynamic> toJson() {
  //   return {
  //     'id': id,
  //     'filePath': filePath,
  //     'title': title,
  //     'createdAt': createdAt.toIso8601String(),
  //     'width': width,
  //     'height': height,
  //   };
  // }
  // Gene - Dec, 26, 2026: serialize optional framing in CaptureItem.toJson
  // Map<String, dynamic> toJson() {
  //   return {
  //     'id': id,
  //     'filePath': filePath,
  //     'title': title,
  //     'createdAt': createdAt.toIso8601String(),
  //     'width': width,
  //     'height': height,
  //     'mediaType': mediaType.name,
  //     'durationMs': durationMs,
  //     'hasAudio': hasAudio,
  //     if (thumbnailPath != null) 'thumbnailPath': thumbnailPath,
  //   };
  // }
  // Gene - Dec, 26, 2026: include tags, isFavorite, and ocrText in CaptureItem.toJson
  // Map<String, dynamic> toJson() {
  //   return {
  //     'id': id,
  //     'filePath': filePath,
  //     'title': title,
  //     'createdAt': createdAt.toIso8601String(),
  //     'width': width,
  //     'height': height,
  //     'mediaType': mediaType.name,
  //     'durationMs': durationMs,
  //     'hasAudio': hasAudio,
  //     if (thumbnailPath != null) 'thumbnailPath': thumbnailPath,
  //     if (framing != null) 'framing': framing!.toJson(),
  //   };
  // }
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'filePath': filePath,
      'title': title,
      'createdAt': createdAt.toIso8601String(),
      'width': width,
      'height': height,
      'mediaType': mediaType.name,
      'durationMs': durationMs,
      'hasAudio': hasAudio,
      if (thumbnailPath != null) 'thumbnailPath': thumbnailPath,
      if (framing != null) 'framing': framing!.toJson(),
      if (tags.isNotEmpty) 'tags': tags,
      if (isFavorite) 'isFavorite': isFavorite,
      if (ocrText != null) 'ocrText': ocrText,
    };
  }

  // Gene - Dec, 26, 2026: deserialize optional framing in CaptureItem.fromJson
  // factory CaptureItem.fromJson(Map<String, dynamic> json) {
  //   return CaptureItem(
  //     id: json['id'] as String,
  //     filePath: json['filePath'] as String,
  //     title: json['title'] as String,
  //     createdAt: DateTime.parse(json['createdAt'] as String),
  //     width: json['width'] as int? ?? 0,
  //     height: json['height'] as int? ?? 0,
  //     mediaType: CaptureMediaType.fromString(json['mediaType'] as String?),
  //     durationMs: json['durationMs'] as int? ?? 0,
  //     hasAudio: json['hasAudio'] as bool? ?? false,
  //     thumbnailPath: json['thumbnailPath'] as String?,
  //   );
  // }
  // Gene - Dec, 26, 2026: parse tags, isFavorite, and ocrText in CaptureItem.fromJson
  // factory CaptureItem.fromJson(Map<String, dynamic> json) {
  //   return CaptureItem(
  //     id: json['id'] as String,
  //     filePath: json['filePath'] as String,
  //     title: json['title'] as String,
  //     createdAt: DateTime.parse(json['createdAt'] as String),
  //     width: json['width'] as int? ?? 0,
  //     height: json['height'] as int? ?? 0,
  //     mediaType: CaptureMediaType.fromString(json['mediaType'] as String?),
  //     durationMs: json['durationMs'] as int? ?? 0,
  //     hasAudio: json['hasAudio'] as bool? ?? false,
  //     thumbnailPath: json['thumbnailPath'] as String?,
  //     framing: CanvasFraming.tryFromJson(json['framing']),
  //   );
  // }
  factory CaptureItem.fromJson(Map<String, dynamic> json) {
    return CaptureItem(
      id: json['id'] as String,
      filePath: json['filePath'] as String,
      title: json['title'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      width: json['width'] as int? ?? 0,
      height: json['height'] as int? ?? 0,
      mediaType: CaptureMediaType.fromString(json['mediaType'] as String?),
      durationMs: json['durationMs'] as int? ?? 0,
      hasAudio: json['hasAudio'] as bool? ?? false,
      thumbnailPath: json['thumbnailPath'] as String?,
      framing: CanvasFraming.tryFromJson(json['framing']),
      tags: _parseJsonTags(json['tags']),
      isFavorite: json['isFavorite'] is bool
          ? json['isFavorite'] as bool
          : false,
      ocrText: json['ocrText'] is String ? json['ocrText'] as String : null,
    );
  }

  // Gene - Dec, 26, 2026: accept either a JSON list or comma-separated string for tags
  static List<String> _parseJsonTags(Object? raw) {
    if (raw is List) {
      return CaptureTags.normalizeAll(raw.whereType<String>());
    }
    if (raw is String) {
      return CaptureTags.parse(raw);
    }
    return const <String>[];
  }
}
