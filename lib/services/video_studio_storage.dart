import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../models/video_studio_config.dart';

/// Persists Pro Video Studio sidecar files and remaps timelines after edits.
class VideoStudioStorage {
  static const String sidecarSuffix = '.snipsnap.studio.json';
  static const String backupSidecarSuffix = '.snipsnap.studio.json.bak';
  static const int _minRemappedSegmentMs = 300;

  static String sidecarPathForVideo(String videoPath) {
    final dir = p.dirname(videoPath);
    final stem = p.basenameWithoutExtension(videoPath);
    return p.join(dir, '$stem$sidecarSuffix');
  }

  static String backupSidecarPathForVideo(String videoPath) {
    final dir = p.dirname(videoPath);
    final stem = p.basenameWithoutExtension(videoPath);
    return p.join(dir, '$stem$backupSidecarSuffix');
  }

  static Future<VideoStudioConfig> load(String videoPath) async {
    try {
      final file = File(sidecarPathForVideo(videoPath));
      if (!await file.exists()) {
        return VideoStudioConfig.empty;
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<dynamic, dynamic>) {
        return VideoStudioConfig.fromJson(decoded);
      }
      return VideoStudioConfig.empty;
    } catch (_) {
      return VideoStudioConfig.empty;
    }
  }

  // Gene - Dec, 26, 2026: serialize sidecar writes per path so rapid saves never collide on the .tmp file
  static final Map<String, Future<void>> _pendingSaves =
      <String, Future<void>>{};

  // static Future<void> save(String videoPath, VideoStudioConfig config) async {
  //   final sidecarPath = sidecarPathForVideo(videoPath);
  //   final sidecarFile = File(sidecarPath);
  //   if (!await sidecarFile.parent.exists()) {
  //     await sidecarFile.parent.create(recursive: true);
  //   }
  //   final tmpFile = File('$sidecarPath.tmp');
  //   await tmpFile.writeAsString(jsonEncode(config.toJson()), flush: true);
  //   await tmpFile.rename(sidecarPath);
  // }
  static Future<void> save(String videoPath, VideoStudioConfig config) {
    final sidecarPath = sidecarPathForVideo(videoPath);
    final prev = _pendingSaves[sidecarPath] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      final sidecarFile = File(sidecarPath);
      if (!await sidecarFile.parent.exists()) {
        await sidecarFile.parent.create(recursive: true);
      }
      final tmpFile = File('$sidecarPath.tmp');
      await tmpFile.writeAsString(jsonEncode(config.toJson()), flush: true);
      await tmpFile.rename(sidecarPath);
    });
    _pendingSaves[sidecarPath] = next;
    return next.whenComplete(() {
      if (identical(_pendingSaves[sidecarPath], next)) {
        _pendingSaves.remove(sidecarPath);
      }
    });
  }

  static Future<void> backupForUndo(String videoPath) async {
    final sidecar = File(sidecarPathForVideo(videoPath));
    final backup = File(backupSidecarPathForVideo(videoPath));
    if (await sidecar.exists()) {
      if (!await backup.parent.exists()) {
        await backup.parent.create(recursive: true);
      }
      await sidecar.copy(backup.path);
    } else if (await backup.exists()) {
      await backup.delete();
    }
  }

  static Future<VideoStudioConfig> restoreFromUndo(String videoPath) async {
    final sidecar = File(sidecarPathForVideo(videoPath));
    final backup = File(backupSidecarPathForVideo(videoPath));
    if (await backup.exists()) {
      try {
        await backup.rename(sidecar.path);
      } catch (_) {
        await backup.copy(sidecar.path);
        await backup.delete();
      }
      return load(videoPath);
    }
    if (await sidecar.exists()) {
      await sidecar.delete();
    }
    return VideoStudioConfig.empty;
  }

  static Future<void> delete(String videoPath) async {
    for (final path in <String>[
      sidecarPathForVideo(videoPath),
      backupSidecarPathForVideo(videoPath),
      '${sidecarPathForVideo(videoPath)}.tmp',
    ]) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }

  static VideoStudioConfig remapAfterTrim(
    VideoStudioConfig config, {
    required int startMs,
    required int endMs,
  }) {
    if (endMs <= startMs) {
      return config.copyWith(
        clickEvents: const <VideoClickEvent>[],
        keystrokeEvents: const <VideoKeystrokeEvent>[],
        zoomSegments: const <VideoZoomSegment>[],
      );
    }

    final clicks = <VideoClickEvent>[];
    for (final click in config.clickEvents) {
      if (click.timestampMs >= startMs && click.timestampMs <= endMs) {
        clicks.add(click.copyWith(timestampMs: click.timestampMs - startMs));
      }
    }

    final keystrokes = <VideoKeystrokeEvent>[];
    for (final stroke in config.keystrokeEvents) {
      if (stroke.timestampMs >= startMs && stroke.timestampMs <= endMs) {
        keystrokes.add(
          stroke.copyWith(timestampMs: stroke.timestampMs - startMs),
        );
      }
    }

    final segments = <VideoZoomSegment>[];
    for (final seg in config.zoomSegments) {
      final clippedStart = math.max(seg.startMs, startMs);
      final clippedEnd = math.min(seg.endMs, endMs);
      if (clippedEnd - clippedStart >= _minRemappedSegmentMs) {
        segments.add(
          seg.copyWith(
            startMs: clippedStart - startMs,
            endMs: clippedEnd - startMs,
          ),
        );
      }
    }

    return config.copyWith(
      clickEvents: List<VideoClickEvent>.unmodifiable(clicks),
      keystrokeEvents: List<VideoKeystrokeEvent>.unmodifiable(keystrokes),
      zoomSegments: List<VideoZoomSegment>.unmodifiable(segments),
    );
  }

  static VideoStudioConfig remapAfterCut(
    VideoStudioConfig config, {
    required int cutStartMs,
    required int cutEndMs,
  }) {
    if (cutEndMs <= cutStartMs) return config;

    final cutDuration = cutEndMs - cutStartMs;

    int mapPoint(int t) {
      if (t <= cutStartMs) return t;
      if (t >= cutEndMs) return t - cutDuration;
      return cutStartMs;
    }

    final clicks = <VideoClickEvent>[];
    for (final click in config.clickEvents) {
      if (click.timestampMs < cutStartMs) {
        clicks.add(click);
      } else if (click.timestampMs >= cutEndMs) {
        clicks.add(
          click.copyWith(timestampMs: click.timestampMs - cutDuration),
        );
      }
    }

    final keystrokes = <VideoKeystrokeEvent>[];
    for (final stroke in config.keystrokeEvents) {
      if (stroke.timestampMs < cutStartMs) {
        keystrokes.add(stroke);
      } else if (stroke.timestampMs >= cutEndMs) {
        keystrokes.add(
          stroke.copyWith(timestampMs: stroke.timestampMs - cutDuration),
        );
      }
    }

    final segments = <VideoZoomSegment>[];
    for (final seg in config.zoomSegments) {
      final newStart = mapPoint(seg.startMs);
      final newEnd = mapPoint(seg.endMs);
      if (newEnd - newStart >= _minRemappedSegmentMs) {
        segments.add(seg.copyWith(startMs: newStart, endMs: newEnd));
      }
    }

    return config.copyWith(
      clickEvents: List<VideoClickEvent>.unmodifiable(clicks),
      keystrokeEvents: List<VideoKeystrokeEvent>.unmodifiable(keystrokes),
      zoomSegments: List<VideoZoomSegment>.unmodifiable(segments),
    );
  }
}
