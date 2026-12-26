import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Coordinate system used when recording a screen capture region.
enum CaptureCoordinateSpace { quartzPoints, virtualPixels }

/// Immutable record of the most recent selected screen capture region.
@immutable
class LastCaptureRegion {
  final double x;
  final double y;
  final double width;
  final double height;
  final CaptureCoordinateSpace coordinateSpace;
  final DateTime capturedAt;

  const LastCaptureRegion({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.coordinateSpace,
    required this.capturedAt,
  });

  bool get isValid =>
      x.isFinite &&
      y.isFinite &&
      width.isFinite &&
      height.isFinite &&
      width >= 8 &&
      height >= 8;

  String get dimensionsLabel => '${width.round()} x ${height.round()}';

  Rect toRect() => Rect.fromLTWH(x, y, width, height);

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'x': x,
      'y': y,
      'width': width,
      'height': height,
      'coordinateSpace': coordinateSpace.name,
      'capturedAtMs': capturedAt.millisecondsSinceEpoch,
    };
  }

  static LastCaptureRegion? fromJson(Map<String, dynamic> json) {
    final rawX = json['x'];
    final rawY = json['y'];
    final rawWidth = json['width'];
    final rawHeight = json['height'];
    if (rawX is! num || rawY is! num || rawWidth is! num || rawHeight is! num) {
      return null;
    }

    final spaceName = json['coordinateSpace'];
    final CaptureCoordinateSpace? space = _parseCoordinateSpace(spaceName);
    if (space == null) {
      return null;
    }

    final rawCapturedAt = json['capturedAtMs'];
    final capturedAt = rawCapturedAt is num && rawCapturedAt.isFinite
        ? DateTime.fromMillisecondsSinceEpoch(rawCapturedAt.toInt())
        : DateTime.fromMillisecondsSinceEpoch(0);

    final region = LastCaptureRegion(
      x: rawX.toDouble(),
      y: rawY.toDouble(),
      width: rawWidth.toDouble(),
      height: rawHeight.toDouble(),
      coordinateSpace: space,
      capturedAt: capturedAt,
    );
    return region.isValid ? region : null;
  }

  static LastCaptureRegion? fromChannelMap(Map<dynamic, dynamic> map) {
    final rawX = map['x'];
    final rawY = map['y'];
    final rawWidth = map['width'];
    final rawHeight = map['height'];
    if (rawX is! num || rawY is! num || rawWidth is! num || rawHeight is! num) {
      return null;
    }

    final rawSpace = map['coordinateSpace'];
    final CaptureCoordinateSpace? space = rawSpace == null
        ? CaptureCoordinateSpace.virtualPixels
        : _parseCoordinateSpace(rawSpace);
    if (space == null) {
      return null;
    }

    final region = LastCaptureRegion(
      x: rawX.toDouble(),
      y: rawY.toDouble(),
      width: rawWidth.toDouble(),
      height: rawHeight.toDouble(),
      coordinateSpace: space,
      capturedAt: DateTime.now(),
    );
    return region.isValid ? region : null;
  }

  static CaptureCoordinateSpace? _parseCoordinateSpace(Object? raw) {
    if (raw == CaptureCoordinateSpace.quartzPoints.name) {
      return CaptureCoordinateSpace.quartzPoints;
    }
    if (raw == CaptureCoordinateSpace.virtualPixels.name) {
      return CaptureCoordinateSpace.virtualPixels;
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LastCaptureRegion &&
        other.x == x &&
        other.y == y &&
        other.width == width &&
        other.height == height &&
        other.coordinateSpace == coordinateSpace &&
        other.capturedAt == capturedAt;
  }

  @override
  int get hashCode =>
      Object.hash(x, y, width, height, coordinateSpace, capturedAt);

  @override
  String toString() {
    return 'LastCaptureRegion(x: $x, y: $y, width: $width, height: $height, '
        'coordinateSpace: ${coordinateSpace.name}, capturedAt: $capturedAt)';
  }
}
