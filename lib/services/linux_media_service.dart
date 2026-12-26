// Gene - Dec, 26, 2026: Linux media service Parts A and B for capture, editing, and studio export

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
// Gene - Dec, 26, 2026: add typed_data, studio config, and zoom engine imports for Part B
import 'dart:typed_data';
import 'dart:ui';

import 'package:path/path.dart' as p;

import '../models/last_capture_region.dart';
import '../models/video_studio_config.dart';
import 'capture_service.dart' show AudioInputDevice, VideoInputDevice;
import 'video_zoom_engine.dart';

typedef LinuxProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
    });

typedef LinuxProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
    });

/// Linux CLI media backend covering audio/video device listing, region
/// screenshot capture, and screen/webcam recording lifecycle.
class LinuxMediaService {
  LinuxMediaService({
    LinuxProcessRunner? processRunner,
    LinuxProcessStarter? processStarter,
    Map<String, String>? environment,
    this.v4l2SysDir = '/sys/class/video4linux',
    this.stopTimeout = const Duration(seconds: 5),
    this.onRecordingStopped,
    this.onRecordingCancelled,
    this.onRecordingStateChanged,
    this.onStudioExportProgress,
  }) : _processRunner = processRunner ?? _defaultProcessRunner,
       _processStarter = processStarter ?? _defaultProcessStarter,
       _env = environment ?? Platform.environment;

  final LinuxProcessRunner _processRunner;
  final LinuxProcessStarter _processStarter;
  final Map<String, String> _env;
  final String v4l2SysDir;
  final Duration stopTimeout;

  void Function(Map<String, dynamic> info)? onRecordingStopped;
  void Function()? onRecordingCancelled;
  void Function(bool isPaused)? onRecordingStateChanged;
  void Function(double progress)? onStudioExportProgress;

  Process? _screenProcess;
  Process? _webcamProcess;
  String? _activeTargetPath;
  String? _activeThumbnailPath;
  String? _activeWebcamPath;
  bool _isWaylandRecording = false;
  bool _isRecording = false;
  bool _isPaused = false;
  DateTime? _recordingStartedAt;
  DateTime? _pausedAt;
  int _pausedAccumulatedMs = 0;

  // Gene - Dec, 26, 2026: studio export process and cancel state for Part B
  Process? _studioExportProcess;
  String? _activeStudioOutputPath;
  bool _studioExportCancelled = false;
  bool _isStudioExporting = false;

  bool get isRecording => _isRecording;
  bool get isPaused => _isPaused;

  static Future<ProcessResult> _defaultProcessRunner(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
  }) {
    return Process.run(executable, arguments, environment: environment);
  }

  static Future<Process> _defaultProcessStarter(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
  }) {
    return Process.start(executable, arguments, environment: environment);
  }

  bool get isWayland =>
      _env['XDG_SESSION_TYPE']?.toLowerCase() == 'wayland' ||
      (_env['WAYLAND_DISPLAY']?.isNotEmpty ?? false);

  String get x11Display =>
      (_env['DISPLAY']?.isNotEmpty ?? false) ? _env['DISPLAY']! : ':0.0';

  Future<bool> hasCommand(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    try {
      final result = await _processRunner('which', <String>[
        trimmed,
      ], environment: _env);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static List<AudioInputDevice> parsePactlSources(
    String output, {
    String? defaultSource,
  }) {
    final parsed = <({String id, String name})>[];
    final seenIds = <String>{};
    for (final rawLine in output.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final id = parts[1].trim();
      if (id.isEmpty || id.endsWith('.monitor') || !seenIds.add(id)) {
        continue;
      }
      parsed.add((id: id, name: _formatAudioSourceName(id)));
    }
    if (parsed.isEmpty) return const <AudioInputDevice>[];

    final normalizedDefault = defaultSource?.trim();
    final hasDefaultMatch =
        normalizedDefault != null &&
        normalizedDefault.isNotEmpty &&
        parsed.any((entry) => entry.id == normalizedDefault);

    return <AudioInputDevice>[
      for (var i = 0; i < parsed.length; i++)
        AudioInputDevice(
          id: parsed[i].id,
          name: parsed[i].name,
          isDefault: hasDefaultMatch
              ? parsed[i].id == normalizedDefault
              : i == 0,
        ),
    ];
  }

  static String _formatAudioSourceName(String sourceId) {
    var label = sourceId;
    for (final prefix in const <String>[
      'alsa_input.',
      'bluez_input.',
      'oss_input.',
    ]) {
      if (label.startsWith(prefix) && label.length > prefix.length) {
        label = label.substring(prefix.length);
        break;
      }
    }
    label = label.replaceAll('_', ' ').trim();
    return label.isEmpty ? sourceId : label;
  }

  static List<VideoInputDevice> parseV4l2CtlDevices(String output) {
    final entries = <({String id, String name})>[];
    final seenIds = <String>{};
    String? currentHeader;
    var capturedNodeForBlock = false;

    for (final rawLine in output.split('\n')) {
      if (rawLine.trim().isEmpty) {
        currentHeader = null;
        capturedNodeForBlock = false;
        continue;
      }
      final isIndented = rawLine.startsWith(' ') || rawLine.startsWith('\t');
      final trimmed = rawLine.trim();
      if (!isIndented && trimmed.endsWith(':')) {
        currentHeader = _formatVideoDeviceHeader(trimmed);
        capturedNodeForBlock = false;
        continue;
      }
      if (isIndented &&
          currentHeader != null &&
          !capturedNodeForBlock &&
          trimmed.startsWith('/dev/video')) {
        if (seenIds.add(trimmed)) {
          entries.add((id: trimmed, name: currentHeader));
        }
        capturedNodeForBlock = true;
      }
    }

    return <VideoInputDevice>[
      for (var i = 0; i < entries.length; i++)
        VideoInputDevice(
          id: entries[i].id,
          name: entries[i].name,
          isDefault: i == 0,
        ),
    ];
  }

  static String _formatVideoDeviceHeader(String rawHeader) {
    var label = rawHeader.trim();
    if (label.endsWith(':')) {
      label = label.substring(0, label.length - 1).trim();
    }
    // Strip trailing bus info like " (usb-0000:00:14.0-8)".
    final busMatch = RegExp(r'\s*\([^()]+\)$').firstMatch(label);
    if (busMatch != null && busMatch.start > 0) {
      label = label.substring(0, busMatch.start).trim();
    }
    return label.isEmpty ? 'Camera' : label;
  }

  static Size? parseXrandrPrimarySize(String output) {
    final patterns = <RegExp>[
      RegExp(r'current\s+(\d+)\s*x\s*(\d+)'),
      RegExp(r'(\d+)x(\d+)\+0\+0'),
      RegExp(r'primary\s+(\d+)x(\d+)\+\d+\+\d+'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(output);
      if (match == null) continue;
      final width = int.tryParse(match.group(1) ?? '');
      final height = int.tryParse(match.group(2) ?? '');
      if (width != null && height != null && width > 0 && height > 0) {
        return Size(width.toDouble(), height.toDouble());
      }
    }
    return null;
  }

  static ({int width, int height, int durationMs}) parseFfprobeVideoInfo(
    String jsonOutput,
  ) {
    try {
      final decoded = jsonDecode(jsonOutput);
      if (decoded is! Map) {
        return (width: 0, height: 0, durationMs: 0);
      }

      var width = 0;
      var height = 0;
      final streams = decoded['streams'];
      if (streams is List) {
        for (final item in streams) {
          if (item is! Map) continue;
          final rawW = item['width'];
          final rawH = item['height'];
          final parsedW = rawW is num
              ? (rawW.isFinite ? rawW.toInt() : 0)
              : (int.tryParse('$rawW') ?? 0);
          final parsedH = rawH is num
              ? (rawH.isFinite ? rawH.toInt() : 0)
              : (int.tryParse('$rawH') ?? 0);
          if (parsedW > 0 || parsedH > 0) {
            width = math.max(0, parsedW);
            height = math.max(0, parsedH);
            if (width > 0 && height > 0) break;
          }
        }
      }

      var durationMs = 0;
      final format = decoded['format'];
      if (format is Map) {
        final rawDuration = format['duration'];
        double? seconds;
        if (rawDuration is num) {
          seconds = rawDuration.toDouble();
        } else if (rawDuration is String) {
          seconds = double.tryParse(rawDuration.trim());
        }
        if (seconds != null && seconds.isFinite && seconds > 0) {
          durationMs = (seconds * 1000).round();
        }
      }

      return (width: width, height: height, durationMs: durationMs);
    } catch (_) {
      return (width: 0, height: 0, durationMs: 0);
    }
  }

  Future<List<AudioInputDevice>> listAudioInputDevices() async {
    try {
      final sourcesResult = await _processRunner('pactl', const <String>[
        'list',
        'short',
        'sources',
      ], environment: _env);
      if (sourcesResult.exitCode != 0) {
        return const <AudioInputDevice>[];
      }

      String? defaultSource;
      try {
        final defaultResult = await _processRunner('pactl', const <String>[
          'get-default-source',
        ], environment: _env);
        if (defaultResult.exitCode == 0) {
          defaultSource = defaultResult.stdout.toString().trim();
        }
      } catch (_) {}

      return parsePactlSources(
        sourcesResult.stdout.toString(),
        defaultSource: defaultSource,
      );
    } catch (_) {
      return const <AudioInputDevice>[];
    }
  }

  Future<List<VideoInputDevice>> listVideoInputDevices() async {
    final sysfsDevices = await _listVideoDevicesFromSysfs();
    if (sysfsDevices.isNotEmpty) {
      return sysfsDevices;
    }
    try {
      final result = await _processRunner('v4l2-ctl', const <String>[
        '--list-devices',
      ], environment: _env);
      if (result.exitCode != 0) {
        return const <VideoInputDevice>[];
      }
      return parseV4l2CtlDevices(result.stdout.toString());
    } catch (_) {
      return const <VideoInputDevice>[];
    }
  }

  Future<List<VideoInputDevice>> _listVideoDevicesFromSysfs() async {
    try {
      final dir = Directory(v4l2SysDir);
      if (!await dir.exists()) {
        return const <VideoInputDevice>[];
      }
      final candidates = <({int index, String path})>[];
      final videoPattern = RegExp(r'^video(\d+)$');
      await for (final entity in dir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        final match = videoPattern.firstMatch(name);
        if (match == null) continue;
        final index = int.tryParse(match.group(1) ?? '');
        if (index == null) continue;
        candidates.add((index: index, path: entity.path));
      }
      candidates.sort((a, b) => a.index.compareTo(b.index));

      final resolved = <({int index, String name})>[];
      for (final candidate in candidates) {
        try {
          final nameFile = File(p.join(candidate.path, 'name'));
          if (!await nameFile.exists()) continue;
          final label = (await nameFile.readAsString()).trim();
          if (label.isEmpty) continue;
          resolved.add((index: candidate.index, name: label));
        } catch (_) {
          continue;
        }
      }

      return <VideoInputDevice>[
        for (var i = 0; i < resolved.length; i++)
          VideoInputDevice(
            id: '/dev/video${resolved[i].index}',
            name: resolved[i].name,
            isDefault: i == 0,
          ),
      ];
    } catch (_) {
      return const <VideoInputDevice>[];
    }
  }

  Future<String?> captureRegionToFile(
    LastCaptureRegion region,
    String targetPath,
  ) async {
    if (!region.x.isFinite ||
        !region.y.isFinite ||
        !region.width.isFinite ||
        !region.height.isFinite) {
      return null;
    }

    final x = math.max(0, region.x.round());
    final y = math.max(0, region.y.round());
    final w = math.max(1, region.width.round());
    final h = math.max(1, region.height.round());

    await File(targetPath).parent.create(recursive: true);

    if (isWayland) {
      return _runCaptureCommand('grim', <String>[
        '-g',
        '$x,$y ${w}x$h',
        targetPath,
      ], targetPath);
    }

    final maimResult = await _runCaptureCommand('maim', <String>[
      '-g',
      '${w}x$h+$x+$y',
      targetPath,
    ], targetPath);
    if (maimResult != null) return maimResult;

    final importResult = await _runCaptureCommand('import', <String>[
      '-window',
      'root',
      '-crop',
      '${w}x$h+$x+$y',
      '+repage',
      targetPath,
    ], targetPath);
    if (importResult != null) return importResult;

    return _runCaptureCommand('ffmpeg', <String>[
      '-y',
      '-f',
      'x11grab',
      '-video_size',
      '${w}x$h',
      '-i',
      '$x11Display+$x,$y',
      '-frames:v',
      '1',
      targetPath,
    ], targetPath);
  }

  Future<String?> _runCaptureCommand(
    String executable,
    List<String> arguments,
    String targetPath,
  ) async {
    try {
      final result = await _processRunner(
        executable,
        arguments,
        environment: _env,
      );
      if (result.exitCode != 0) return null;
      final outFile = File(targetPath);
      if (await outFile.exists() && await outFile.length() > 0) {
        return targetPath;
      }
    } catch (_) {}
    return null;
  }

  Future<bool> startScreenRecording({
    required String targetPath,
    required String thumbnailPath,
    Rect? areaRect,
    int fps = 30,
    bool recordMic = false,
    String? micDeviceId,
    bool recordSystemAudio = false,
    bool recordWebcam = false,
    String? webcamDeviceId,
    String? webcamTargetPath,
    bool webcamMirrored = true,
  }) async {
    if (_isRecording || _screenProcess != null) {
      return false;
    }

    await File(targetPath).parent.create(recursive: true);
    await File(thumbnailPath).parent.create(recursive: true);

    final safeFps = fps.clamp(1, 120);
    final wayland = isWayland;
    final String executable;
    final List<String> args;

    if (wayland) {
      executable = 'wf-recorder';
      args = await _buildWfRecorderArgs(
        targetPath: targetPath,
        areaRect: areaRect,
        recordMic: recordMic,
        micDeviceId: micDeviceId,
        recordSystemAudio: recordSystemAudio,
      );
    } else {
      executable = 'ffmpeg';
      args = await _buildX11FfmpegArgs(
        targetPath: targetPath,
        areaRect: areaRect,
        fps: safeFps,
        recordMic: recordMic,
        micDeviceId: micDeviceId,
        recordSystemAudio: recordSystemAudio,
      );
    }

    final Process screenProc;
    try {
      screenProc = await _processStarter(executable, args, environment: _env);
    } catch (_) {
      return false;
    }

    unawaited(screenProc.stdout.drain<void>().catchError((Object _) {}));
    unawaited(screenProc.stderr.drain<void>().catchError((Object _) {}));

    _screenProcess = screenProc;
    _isWaylandRecording = wayland;
    _activeTargetPath = targetPath;
    _activeThumbnailPath = thumbnailPath;
    _activeWebcamPath = null;
    _isRecording = true;
    _isPaused = false;
    _recordingStartedAt = DateTime.now();
    _pausedAt = null;
    _pausedAccumulatedMs = 0;

    if (recordWebcam &&
        webcamTargetPath != null &&
        webcamTargetPath.isNotEmpty) {
      await _startCompanionWebcam(
        webcamDeviceId: webcamDeviceId,
        webcamTargetPath: webcamTargetPath,
        webcamMirrored: webcamMirrored,
      );
    }

    return true;
  }

  Future<List<String>> _buildWfRecorderArgs({
    required String targetPath,
    required Rect? areaRect,
    required bool recordMic,
    required String? micDeviceId,
    required bool recordSystemAudio,
  }) async {
    final args = <String>[];
    if (areaRect != null) {
      final x = math.max(0, areaRect.left.round());
      final y = math.max(0, areaRect.top.round());
      final w = _evenAlign(areaRect.width);
      final h = _evenAlign(areaRect.height);
      args.addAll(<String>['-g', '$x,$y ${w}x$h']);
    }
    if (recordMic && micDeviceId != null && micDeviceId.trim().isNotEmpty) {
      args.add('--audio=${micDeviceId.trim()}');
    } else if (recordSystemAudio) {
      final sink = await _resolveDefaultSink();
      if (sink != null) {
        args.add('--audio=$sink.monitor');
      } else {
        args.add('--audio');
      }
    } else if (recordMic) {
      args.add('--audio');
    }
    args.addAll(<String>['-f', targetPath]);
    return args;
  }

  Future<List<String>> _buildX11FfmpegArgs({
    required String targetPath,
    required Rect? areaRect,
    required int fps,
    required bool recordMic,
    required String? micDeviceId,
    required bool recordSystemAudio,
  }) async {
    final int x;
    final int y;
    final int w;
    final int h;
    if (areaRect != null) {
      x = math.max(0, areaRect.left.round());
      y = math.max(0, areaRect.top.round());
      w = _evenAlign(areaRect.width);
      h = _evenAlign(areaRect.height);
    } else {
      final screenSize = await _resolveX11ScreenSize();
      x = 0;
      y = 0;
      w = _evenAlign(screenSize.width);
      h = _evenAlign(screenSize.height);
    }

    final micSource = recordMic
        ? ((micDeviceId != null && micDeviceId.trim().isNotEmpty)
              ? micDeviceId.trim()
              : 'default')
        : null;
    final sink = recordSystemAudio ? await _resolveDefaultSink() : null;
    final sysSource = sink != null ? '$sink.monitor' : null;

    final args = <String>[
      '-y',
      '-f',
      'x11grab',
      '-framerate',
      '$fps',
      '-video_size',
      '${w}x$h',
      '-i',
      '$x11Display+$x,$y',
    ];

    if (micSource != null && sysSource != null) {
      args.addAll(<String>[
        '-f',
        'pulse',
        '-i',
        micSource,
        '-f',
        'pulse',
        '-i',
        sysSource,
        '-filter_complex',
        'amix=inputs=2:duration=longest',
      ]);
    } else if (micSource != null) {
      args.addAll(<String>['-f', 'pulse', '-i', micSource]);
    } else if (sysSource != null) {
      args.addAll(<String>['-f', 'pulse', '-i', sysSource]);
    }

    args.addAll(<String>[
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-crf',
      '22',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      targetPath,
    ]);
    return args;
  }

  static int _evenAlign(double value) {
    final rounded = value.isFinite ? value.round() : 2;
    return math.max(2, rounded - (rounded % 2));
  }

  Future<Size> _resolveX11ScreenSize() async {
    try {
      final result = await _processRunner('xrandr', const <String>[
        '--current',
      ], environment: _env);
      if (result.exitCode == 0) {
        final parsed = parseXrandrPrimarySize(result.stdout.toString());
        if (parsed != null) return parsed;
      }
    } catch (_) {}
    return const Size(1920, 1080);
  }

  Future<String?> _resolveDefaultSink() async {
    try {
      final result = await _processRunner('pactl', const <String>[
        'get-default-sink',
      ], environment: _env);
      if (result.exitCode == 0) {
        final sink = result.stdout.toString().trim();
        if (sink.isNotEmpty) return sink;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _startCompanionWebcam({
    required String? webcamDeviceId,
    required String webcamTargetPath,
    required bool webcamMirrored,
  }) async {
    try {
      String? deviceId =
          (webcamDeviceId != null && webcamDeviceId.trim().isNotEmpty)
          ? webcamDeviceId.trim()
          : null;
      if (deviceId == null) {
        final devices = await listVideoInputDevices();
        if (devices.isEmpty) return;
        deviceId = devices.first.id;
      }

      await File(webcamTargetPath).parent.create(recursive: true);
      final webcamProc = await _processStarter('ffmpeg', <String>[
        '-y',
        '-f',
        'v4l2',
        '-i',
        deviceId,
        '-c:v',
        'libx264',
        '-preset',
        'ultrafast',
        '-crf',
        '23',
        '-pix_fmt',
        'yuv420p',
        '-movflags',
        '+faststart',
        webcamTargetPath,
      ], environment: _env);
      unawaited(webcamProc.stdout.drain<void>().catchError((Object _) {}));
      unawaited(webcamProc.stderr.drain<void>().catchError((Object _) {}));
      _webcamProcess = webcamProc;
      _activeWebcamPath = webcamTargetPath;
    } catch (_) {
      _webcamProcess = null;
      _activeWebcamPath = null;
    }
  }

  Future<bool> pauseScreenRecording() async {
    final screenProc = _screenProcess;
    if (!_isRecording || _isPaused || screenProc == null) {
      return false;
    }
    _sendSignal(screenProc, ProcessSignal.sigstop);
    if (_webcamProcess != null) {
      _sendSignal(_webcamProcess!, ProcessSignal.sigstop);
    }
    _isPaused = true;
    _pausedAt = DateTime.now();
    onRecordingStateChanged?.call(true);
    return true;
  }

  Future<bool> resumeScreenRecording() async {
    final screenProc = _screenProcess;
    if (!_isRecording || !_isPaused || screenProc == null) {
      return false;
    }
    _sendSignal(screenProc, ProcessSignal.sigcont);
    if (_webcamProcess != null) {
      _sendSignal(_webcamProcess!, ProcessSignal.sigcont);
    }
    if (_pausedAt != null) {
      _pausedAccumulatedMs += DateTime.now()
          .difference(_pausedAt!)
          .inMilliseconds;
      _pausedAt = null;
    }
    _isPaused = false;
    onRecordingStateChanged?.call(false);
    return true;
  }

  Future<Map<String, dynamic>?> stopScreenRecording() async {
    final screenProc = _screenProcess;
    final targetPath = _activeTargetPath;
    final thumbnailPath = _activeThumbnailPath;
    if (!_isRecording ||
        screenProc == null ||
        targetPath == null ||
        thumbnailPath == null) {
      return null;
    }

    if (_isPaused) {
      await resumeScreenRecording();
    }

    final now = DateTime.now();
    final startedAt = _recordingStartedAt ?? now;
    final elapsedMs = math.max(
      0,
      now.difference(startedAt).inMilliseconds - _pausedAccumulatedMs,
    );

    final webcamProc = _webcamProcess;
    final webcamPath = _activeWebcamPath;
    final isWaylandRec = _isWaylandRecording;

    _resetRecordingState();

    await Future.wait<void>(<Future<void>>[
      _stopProcessGracefully(screenProc, useSigintFirst: isWaylandRec),
      if (webcamProc != null)
        _stopProcessGracefully(webcamProc, useSigintFirst: false),
    ]);

    final thumbExists = await _generateThumbnail(targetPath, thumbnailPath);
    final probed = await _probeVideoInfo(targetPath);
    final durationMs = probed.durationMs > 0 ? probed.durationMs : elapsedMs;

    var webcamWritten = false;
    if (webcamPath != null && webcamPath.isNotEmpty) {
      final webcamFile = File(webcamPath);
      if (await webcamFile.exists()) {
        if (await webcamFile.length() > 0) {
          webcamWritten = true;
        } else {
          try {
            await webcamFile.delete();
          } catch (_) {}
        }
      }
    }

    final info = <String, dynamic>{
      'filePath': targetPath,
      'thumbnailPath': thumbExists ? thumbnailPath : '',
      'durationMs': durationMs,
      'width': probed.width,
      'height': probed.height,
      if (webcamWritten) 'webcamPath': webcamPath,
    };
    onRecordingStopped?.call(info);
    return info;
  }

  Future<void> cancelScreenRecording() async {
    final screenProc = _screenProcess;
    final webcamProc = _webcamProcess;
    final targetPath = _activeTargetPath;
    final thumbnailPath = _activeThumbnailPath;
    final webcamPath = _activeWebcamPath;
    final wasPaused = _isPaused;

    _resetRecordingState();

    await Future.wait<void>(<Future<void>>[
      if (screenProc != null)
        _terminateProcess(screenProc, resumeFirst: wasPaused),
      if (webcamProc != null)
        _terminateProcess(webcamProc, resumeFirst: wasPaused),
    ]);

    for (final path in <String?>[targetPath, thumbnailPath, webcamPath]) {
      if (path == null || path.isEmpty) continue;
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }

    onRecordingCancelled?.call();
  }

  void _resetRecordingState() {
    _screenProcess = null;
    _webcamProcess = null;
    _activeTargetPath = null;
    _activeThumbnailPath = null;
    _activeWebcamPath = null;
    _isWaylandRecording = false;
    _isRecording = false;
    _isPaused = false;
    _recordingStartedAt = null;
    _pausedAt = null;
    _pausedAccumulatedMs = 0;
  }

  Future<void> _stopProcessGracefully(
    Process process, {
    required bool useSigintFirst,
  }) async {
    if (!useSigintFirst) {
      try {
        process.stdin.write('q\n');
        await process.stdin.flush();
      } catch (_) {}
      if (await _waitForExit(process)) return;
    }

    _sendSignal(process, ProcessSignal.sigint);
    if (await _waitForExit(process)) return;

    _sendSignal(process, ProcessSignal.sigterm);
    await _waitForExit(process);
  }

  Future<void> _terminateProcess(
    Process process, {
    required bool resumeFirst,
  }) async {
    if (resumeFirst) {
      _sendSignal(process, ProcessSignal.sigcont);
    }
    _sendSignal(process, ProcessSignal.sigterm);
    if (await _waitForExit(process)) return;
    _sendSignal(process, ProcessSignal.sigkill);
    await _waitForExit(process);
  }

  Future<bool> _waitForExit(Process process) async {
    try {
      await process.exitCode.timeout(stopTimeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _sendSignal(Process process, ProcessSignal signal) {
    try {
      process.kill(signal);
    } catch (_) {}
  }

  Future<bool> _generateThumbnail(
    String videoPath,
    String thumbnailPath,
  ) async {
    final thumbFile = File(thumbnailPath);
    try {
      await _processRunner('ffmpeg', <String>[
        '-y',
        '-ss',
        '0.2',
        '-i',
        videoPath,
        '-frames:v',
        '1',
        thumbnailPath,
      ], environment: _env);
      if (await thumbFile.exists() && await thumbFile.length() > 0) {
        return true;
      }
    } catch (_) {}

    try {
      await _processRunner('ffmpeg', <String>[
        '-y',
        '-i',
        videoPath,
        '-frames:v',
        '1',
        thumbnailPath,
      ], environment: _env);
      if (await thumbFile.exists() && await thumbFile.length() > 0) {
        return true;
      }
    } catch (_) {}

    return false;
  }

  Future<({int width, int height, int durationMs})> _probeVideoInfo(
    String videoPath,
  ) async {
    try {
      final result = await _processRunner('ffprobe', <String>[
        '-v',
        'error',
        '-show_entries',
        'stream=width,height:format=duration',
        '-of',
        'json',
        videoPath,
      ], environment: _env);
      if (result.exitCode != 0) {
        return (width: 0, height: 0, durationMs: 0);
      }
      return parseFfprobeVideoInfo(result.stdout.toString());
    } catch (_) {
      return (width: 0, height: 0, durationMs: 0);
    }
  }

  // Gene - Dec, 26, 2026: Part B progress parser, studio filtergraph builder, editing, and export

  static int? parseFfmpegProgressUs(String line) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('out_time_us=')) return null;
    final rawValue = trimmed.substring('out_time_us='.length).trim();
    if (rawValue.isEmpty || rawValue == 'N/A') return null;
    final parsed = int.tryParse(rawValue);
    if (parsed == null || parsed < 0) return null;
    return parsed;
  }

  static String buildStudioFilterGraph(
    Map<String, dynamic> recipe, {
    required int sourceWidth,
    required int sourceHeight,
    required bool hasBackdrop,
    required bool hasWebcam,
    int? backdropInputIndex,
    int? webcamInputIndex,
  }) {
    final outputWidth =
        _parsePositiveInt(recipe['outputWidth']) ??
        (sourceWidth > 0 ? sourceWidth : 1920);
    final outputHeight =
        _parsePositiveInt(recipe['outputHeight']) ??
        (sourceHeight > 0 ? sourceHeight : 1080);

    final rawRect = recipe['videoRect'];
    final videoRect = rawRect is Map<dynamic, dynamic> ? rawRect : null;
    final videoX = _parseDouble(videoRect?['x'])?.round() ?? 0;
    final videoY = _parseDouble(videoRect?['y'])?.round() ?? 0;
    final rawVideoW =
        _parseDouble(videoRect?['width']) ??
        _parseDouble(videoRect?['w']) ??
        outputWidth.toDouble();
    final rawVideoH =
        _parseDouble(videoRect?['height']) ??
        _parseDouble(videoRect?['h']) ??
        outputHeight.toDouble();
    final videoW = math.max(2, rawVideoW.round());
    final videoH = math.max(2, rawVideoH.round());

    final clipStartMs = math.max(0, _parseInt(recipe['startMs']) ?? 0);
    final clipEndMs = _parseInt(recipe['endMs']) ?? 0;
    final zoomEnabled =
        recipe['zoomEnabled'] == true || recipe['autoZoomEnabled'] == true;

    final activeSegments = <VideoZoomSegment>[];
    if (zoomEnabled && recipe['zoomSegments'] is List<dynamic>) {
      for (final rawSeg in recipe['zoomSegments'] as List<dynamic>) {
        if (rawSeg is! Map<dynamic, dynamic>) continue;
        final seg = VideoZoomSegment.fromJson(rawSeg);
        if (seg == null) continue;
        if (seg.endMs <= clipStartMs) continue;
        if (clipEndMs > clipStartMs && seg.startMs >= clipEndMs) continue;
        activeSegments.add(seg);
      }
      activeSegments.sort((a, b) => a.startMs.compareTo(b.startMs));
    }

    final String mainChain;
    if (activeSegments.isNotEmpty) {
      var zExpr = '1.0';
      var fxExpr = '0.5';
      var fyExpr = '0.5';
      for (var i = activeSegments.length - 1; i >= 0; i--) {
        final seg = activeSegments[i];
        final sSec = _formatSeconds(math.max(0, seg.startMs - clipStartMs));
        final eSec = _formatSeconds(math.max(0, seg.endMs - clipStartMs));
        final zVal = seg.zoomScale.toStringAsFixed(3);
        final fxVal = seg.focusX.toStringAsFixed(4);
        final fyVal = seg.focusY.toStringAsFixed(4);
        zExpr = 'if(between(t,$sSec,$eSec),$zVal,$zExpr)';
        fxExpr = 'if(between(t,$sSec,$eSec),$fxVal,$fxExpr)';
        fyExpr = 'if(between(t,$sSec,$eSec),$fyVal,$fyExpr)';
      }
      mainChain =
          "[0:v]scale=w='$videoW*($zExpr)':h='$videoH*($zExpr)':eval=frame:flags=bicubic,"
          "crop=w=$videoW:h=$videoH:x='min(max(0,($fxExpr)*iw-ow/2),iw-ow)':"
          "y='min(max(0,($fyExpr)*ih-oh/2),ih-oh)',setsar=1";
    } else {
      mainChain = '[0:v]scale=$videoW:$videoH:flags=bicubic,setsar=1';
    }

    final useBackdrop = hasBackdrop && backdropInputIndex != null;
    final useWebcam = hasWebcam && webcamInputIndex != null;

    if (!useBackdrop && !useWebcam) {
      return '$mainChain[outv]';
    }

    final parts = <String>['$mainChain[mainv]'];
    var basePad = '[mainv]';

    if (useBackdrop) {
      final nextPad = useWebcam ? '[withbg]' : '[outv]';
      parts.add(
        '[$backdropInputIndex:v][mainv]overlay=$videoX:$videoY:shortest=1$nextPad',
      );
      basePad = nextPad;
    }

    if (useWebcam) {
      final rawWebcam = recipe['webcamConfig'];
      final webcamConfig = WebcamPipConfig.fromJson(
        rawWebcam is Map<dynamic, dynamic> ? rawWebcam : null,
      );
      final bubble = VideoZoomEngine.computeWebcamRect(
        Size(videoW.toDouble(), videoH.toDouble()),
        webcamConfig,
        zoomScale: 1.0,
      );
      final bw = math.max(2, bubble.rect.width.round());
      final bh = math.max(2, bubble.rect.height.round());
      final camX = (useBackdrop ? videoX : 0) + bubble.rect.left.round();
      final camY = (useBackdrop ? videoY : 0) + bubble.rect.top.round();

      final camSteps = <String>[
        if (webcamConfig.mirrored) 'hflip',
        'scale=$bw:$bh:force_original_aspect_ratio=increase',
        'crop=$bw:$bh',
        'format=rgba',
      ];

      final cx = (bw / 2.0).toStringAsFixed(2);
      final cy = (bh / 2.0).toStringAsFixed(2);
      if (bubble.isCircle) {
        final radius = (math.min(bw, bh) / 2.0).toStringAsFixed(2);
        camSteps.add(
          "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':"
          "a='if(lte(hypot(X-$cx,Y-$cy),$radius),255,0)'",
        );
      } else if (bubble.cornerRadius > 0) {
        final cr = bubble.cornerRadius;
        final ix = math.max(0.0, bw / 2.0 - cr).toStringAsFixed(2);
        final iy = math.max(0.0, bh / 2.0 - cr).toStringAsFixed(2);
        final crStr = cr.toStringAsFixed(2);
        camSteps.add(
          "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':"
          "a='if(lte(hypot(max(0,abs(X-$cx)-$ix),max(0,abs(Y-$cy)-$iy)),$crStr),255,0)'",
        );
      }

      parts.add('[$webcamInputIndex:v]${camSteps.join(',')}[camv]');
      parts.add('$basePad[camv]overlay=$camX:$camY:eof_action=pass[outv]');
    }

    return parts.join(';');
  }

  Future<String?> extractVideoFrame({
    required String videoPath,
    required int timestampMs,
    required String outputPath,
  }) async {
    if (videoPath.isEmpty || outputPath.isEmpty) return null;
    await File(outputPath).parent.create(recursive: true);
    final sec = _formatSeconds(math.max(0, timestampMs));
    try {
      final result = await _processRunner('ffmpeg', <String>[
        '-y',
        '-ss',
        sec,
        '-i',
        videoPath,
        '-frames:v',
        '1',
        outputPath,
      ], environment: _env);
      if (result.exitCode == 0) {
        final accepted = await _acceptNonEmptyFile(outputPath);
        if (accepted != null) return accepted;
      }
    } catch (_) {}
    await _deleteFileIfExists(outputPath);
    return null;
  }

  Future<String?> trimVideo({
    required String videoPath,
    required int startMs,
    required int endMs,
    required String outputPath,
  }) async {
    if (videoPath.isEmpty || outputPath.isEmpty || endMs <= startMs) {
      return null;
    }
    await File(outputPath).parent.create(recursive: true);
    final safeStart = math.max(0, startMs);
    final startSec = _formatSeconds(safeStart);
    final durationSec = _formatSeconds(endMs - safeStart);

    try {
      final copyResult = await _processRunner('ffmpeg', <String>[
        '-y',
        '-ss',
        startSec,
        '-i',
        videoPath,
        '-t',
        durationSec,
        '-c',
        'copy',
        '-movflags',
        '+faststart',
        outputPath,
      ], environment: _env);
      if (copyResult.exitCode == 0) {
        final accepted = await _acceptNonEmptyFile(outputPath);
        if (accepted != null) return accepted;
      }
    } catch (_) {}

    await _deleteFileIfExists(outputPath);

    try {
      final encodeResult = await _processRunner('ffmpeg', <String>[
        '-y',
        '-ss',
        startSec,
        '-i',
        videoPath,
        '-t',
        durationSec,
        '-c:v',
        'libx264',
        '-preset',
        'fast',
        '-crf',
        '20',
        '-pix_fmt',
        'yuv420p',
        '-c:a',
        'aac',
        '-movflags',
        '+faststart',
        outputPath,
      ], environment: _env);
      if (encodeResult.exitCode == 0) {
        final accepted = await _acceptNonEmptyFile(outputPath);
        if (accepted != null) return accepted;
      }
    } catch (_) {}

    await _deleteFileIfExists(outputPath);
    return null;
  }

  Future<({String filePath, int durationMs})?> cutVideo({
    required String videoPath,
    required int cutStartMs,
    required int cutEndMs,
    required String outputPath,
  }) async {
    if (videoPath.isEmpty || outputPath.isEmpty || cutEndMs <= cutStartMs) {
      return null;
    }
    await File(outputPath).parent.create(recursive: true);

    final probed = await _probeMediaInfo(videoPath);
    final totalDurationMs = probed.durationMs;
    if (totalDurationMs > 0 && cutStartMs >= totalDurationMs) {
      return null;
    }

    final safeCutStart = math.max(0, cutStartMs);
    final safeCutEnd = totalDurationMs > 0
        ? cutEndMs.clamp(0, totalDurationMs)
        : cutEndMs;
    if (safeCutEnd <= safeCutStart) return null;
    if (totalDurationMs > 0 &&
        safeCutStart == 0 &&
        safeCutEnd >= totalDurationMs) {
      return null;
    }

    final hasAudio = probed.hasAudio;
    final String filterComplex;
    if (safeCutStart == 0) {
      final tailStart = _formatSeconds(safeCutEnd);
      filterComplex = hasAudio
          ? '[0:v]trim=start=$tailStart,setpts=PTS-STARTPTS[outv];'
                '[0:a]atrim=start=$tailStart,asetpts=PTS-STARTPTS[outa]'
          : '[0:v]trim=start=$tailStart,setpts=PTS-STARTPTS[outv]';
    } else if (totalDurationMs > 0 && safeCutEnd >= totalDurationMs) {
      final headEnd = _formatSeconds(safeCutStart);
      filterComplex = hasAudio
          ? '[0:v]trim=start=0:end=$headEnd,setpts=PTS-STARTPTS[outv];'
                '[0:a]atrim=start=0:end=$headEnd,asetpts=PTS-STARTPTS[outa]'
          : '[0:v]trim=start=0:end=$headEnd,setpts=PTS-STARTPTS[outv]';
    } else {
      final s1 = _formatSeconds(safeCutStart);
      final s2 = _formatSeconds(safeCutEnd);
      filterComplex = hasAudio
          ? '[0:v]trim=start=0:end=$s1,setpts=PTS-STARTPTS[v0];'
                '[0:v]trim=start=$s2,setpts=PTS-STARTPTS[v1];'
                '[0:a]atrim=start=0:end=$s1,asetpts=PTS-STARTPTS[a0];'
                '[0:a]atrim=start=$s2,asetpts=PTS-STARTPTS[a1];'
                '[v0][a0][v1][a1]concat=n=2:v=1:a=1[outv][outa]'
          : '[0:v]trim=start=0:end=$s1,setpts=PTS-STARTPTS[v0];'
                '[0:v]trim=start=$s2,setpts=PTS-STARTPTS[v1];'
                '[v0][v1]concat=n=2:v=1:a=0[outv]';
    }

    try {
      final result = await _processRunner('ffmpeg', <String>[
        '-y',
        '-i',
        videoPath,
        '-filter_complex',
        filterComplex,
        '-map',
        '[outv]',
        if (hasAudio) ...<String>['-map', '[outa]', '-c:a', 'aac'],
        '-c:v',
        'libx264',
        '-preset',
        'fast',
        '-crf',
        '20',
        '-pix_fmt',
        'yuv420p',
        '-movflags',
        '+faststart',
        outputPath,
      ], environment: _env);
      if (result.exitCode == 0) {
        final accepted = await _acceptNonEmptyFile(outputPath);
        if (accepted != null) {
          final outProbe = await _probeVideoInfo(accepted);
          final fallbackDuration = totalDurationMs > 0
              ? math.max(0, totalDurationMs - (safeCutEnd - safeCutStart))
              : 0;
          final durationMs = outProbe.durationMs > 0
              ? outProbe.durationMs
              : fallbackDuration;
          return (filePath: accepted, durationMs: durationMs);
        }
      }
    } catch (_) {}

    await _deleteFileIfExists(outputPath);
    return null;
  }

  Future<String?> exportVideoAsGif({
    required String videoPath,
    required String outputPath,
    int? startMs,
    int? endMs,
    int fps = 12,
    int maxWidth = 800,
  }) async {
    if (videoPath.isEmpty || outputPath.isEmpty) return null;
    await File(outputPath).parent.create(recursive: true);

    final safeFps = fps.clamp(1, 30);
    final safeMaxWidth = math.max(16, maxWidth);
    final safeStart = math.max(0, startMs ?? 0);

    final args = <String>[
      '-y',
      if (safeStart > 0) ...<String>['-ss', _formatSeconds(safeStart)],
      '-i',
      videoPath,
      if (endMs != null && endMs > safeStart) ...<String>[
        '-t',
        _formatSeconds(endMs - safeStart),
      ],
      '-vf',
      "fps=$safeFps,scale='min($safeMaxWidth,iw)':-1:flags=lanczos,"
          'split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse',
      outputPath,
    ];

    try {
      final result = await _processRunner('ffmpeg', args, environment: _env);
      if (result.exitCode == 0) {
        final accepted = await _acceptNonEmptyFile(outputPath);
        if (accepted != null) return accepted;
      }
    } catch (_) {}

    await _deleteFileIfExists(outputPath);
    return null;
  }

  Future<String?> exportStudioVideo(Map<String, dynamic> recipe) {
    return _runStudioExport(recipe, isGif: false);
  }

  Future<String?> exportStudioGif(Map<String, dynamic> recipe) {
    return _runStudioExport(recipe, isGif: true);
  }

  Future<void> cancelStudioVideoExport() async {
    if (!_isStudioExporting && _studioExportProcess == null) {
      return;
    }
    _studioExportCancelled = true;
    final proc = _studioExportProcess;
    final outPath = _activeStudioOutputPath;
    if (proc != null) {
      await _terminateProcess(proc, resumeFirst: false);
    }
    if (outPath != null && outPath.isNotEmpty) {
      await _deleteFileIfExists(outPath);
    }
  }

  Future<String?> _runStudioExport(
    Map<String, dynamic> recipe, {
    required bool isGif,
  }) async {
    if (_isStudioExporting) return null;

    final videoPath =
        (recipe['videoPath'] as String?) ?? (recipe['sourcePath'] as String?);
    final outputPath =
        (recipe['targetPath'] as String?) ?? (recipe['outputPath'] as String?);
    if (videoPath == null ||
        videoPath.isEmpty ||
        outputPath == null ||
        outputPath.isEmpty) {
      return null;
    }

    _isStudioExporting = true;
    _studioExportCancelled = false;
    _activeStudioOutputPath = outputPath;

    String? tempBackdropPath;
    StreamSubscription<String>? stdoutSub;

    try {
      await File(outputPath).parent.create(recursive: true);

      final probed = await _probeMediaInfo(videoPath);
      final sourceWidth = probed.width > 0
          ? probed.width
          : (_parsePositiveInt(recipe['outputWidth']) ?? 1920);
      final sourceHeight = probed.height > 0
          ? probed.height
          : (_parsePositiveInt(recipe['outputHeight']) ?? 1080);

      final startMs = math.max(0, _parseInt(recipe['startMs']) ?? 0);
      final endMs = _parseInt(recipe['endMs']) ?? 0;
      final hasDuration = endMs > startMs;
      final totalDurationMs = hasDuration
          ? (endMs - startMs)
          : (probed.durationMs > startMs ? probed.durationMs - startMs : 0);
      final totalDurationUs = totalDurationMs * 1000;

      var backdropPath = recipe['backdropPngPath'] as String?;
      if ((backdropPath == null || backdropPath.isEmpty) &&
          recipe['backdropPngBytes'] is List<int>) {
        final rawBytes = recipe['backdropPngBytes'] as List<int>;
        if (rawBytes.isNotEmpty) {
          final bytes = rawBytes is Uint8List
              ? rawBytes
              : Uint8List.fromList(rawBytes);
          final tmpFile = File(
            p.join(
              Directory.systemTemp.path,
              'snipsnap_backdrop_${DateTime.now().microsecondsSinceEpoch}.png',
            ),
          );
          await tmpFile.writeAsBytes(bytes, flush: true);
          tempBackdropPath = tmpFile.path;
          backdropPath = tmpFile.path;
        }
      }
      final hasBackdrop = backdropPath != null && backdropPath.isNotEmpty;

      final webcamPath = recipe['webcamPath'] as String?;
      final hasWebcam = webcamPath != null && webcamPath.isNotEmpty;

      var nextInputIndex = 1;
      final int? backdropInputIndex = hasBackdrop ? nextInputIndex++ : null;
      final int? webcamInputIndex = hasWebcam ? nextInputIndex++ : null;

      final baseGraph = buildStudioFilterGraph(
        recipe,
        sourceWidth: sourceWidth,
        sourceHeight: sourceHeight,
        hasBackdrop: hasBackdrop,
        hasWebcam: hasWebcam,
        backdropInputIndex: backdropInputIndex,
        webcamInputIndex: webcamInputIndex,
      );

      final int gifFps = ((_parseInt(recipe['fps']) ?? 15).clamp(5, 30));
      final filterComplex = isGif
          ? '$baseGraph;[outv]fps=$gifFps,split[gs0][gs1];[gs0]palettegen[gp];[gs1][gp]paletteuse[gifv]'
          : baseGraph;

      final args = <String>[
        '-y',
        '-progress',
        'pipe:1',
        if (startMs > 0) ...<String>['-ss', _formatSeconds(startMs)],
        if (hasDuration) ...<String>['-t', _formatSeconds(endMs - startMs)],
        '-i',
        videoPath,
        if (hasBackdrop) ...<String>['-loop', '1', '-i', backdropPath],
        if (hasWebcam) ...<String>[
          if (startMs > 0) ...<String>['-ss', _formatSeconds(startMs)],
          if (hasDuration) ...<String>['-t', _formatSeconds(endMs - startMs)],
          '-i',
          webcamPath,
        ],
        '-filter_complex',
        filterComplex,
        if (isGif) ...<String>['-map', '[gifv]', outputPath] else ...<String>[
          '-map',
          '[outv]',
          '-map',
          '0:a?',
          '-c:v',
          'libx264',
          '-preset',
          'medium',
          '-crf',
          '20',
          '-pix_fmt',
          'yuv420p',
          '-c:a',
          'aac',
          '-movflags',
          '+faststart',
          outputPath,
        ],
      ];

      final proc = await _processStarter('ffmpeg', args, environment: _env);
      if (_studioExportCancelled) {
        await _terminateProcess(proc, resumeFirst: false);
        await _deleteFileIfExists(outputPath);
        return null;
      }
      _studioExportProcess = proc;

      unawaited(proc.stderr.drain<void>().catchError((Object _) {}));

      final stdoutDone = Completer<void>();
      stdoutSub = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              if (_studioExportCancelled) return;
              final us = parseFfmpegProgressUs(line);
              if (us != null && totalDurationUs > 0) {
                onStudioExportProgress?.call(
                  (us / totalDurationUs).clamp(0.0, 1.0),
                );
              }
            },
            onError: (Object _) {
              if (!stdoutDone.isCompleted) stdoutDone.complete();
            },
            onDone: () {
              if (!stdoutDone.isCompleted) stdoutDone.complete();
            },
          );

      final exitCode = await proc.exitCode;
      await stdoutDone.future;

      if (_studioExportCancelled || exitCode != 0) {
        await _deleteFileIfExists(outputPath);
        return null;
      }

      return await _acceptNonEmptyFile(outputPath);
    } catch (_) {
      await _deleteFileIfExists(outputPath);
      return null;
    } finally {
      await stdoutSub?.cancel();
      if (_studioExportCancelled) {
        await _deleteFileIfExists(outputPath);
      }
      if (tempBackdropPath != null) {
        await _deleteFileIfExists(tempBackdropPath);
      }
      _studioExportProcess = null;
      _activeStudioOutputPath = null;
      _studioExportCancelled = false;
      _isStudioExporting = false;
    }
  }

  static int? _parseInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num && raw.isFinite) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static int? _parsePositiveInt(Object? raw) {
    final value = _parseInt(raw);
    return value != null && value > 0 ? value : null;
  }

  static double? _parseDouble(Object? raw) {
    if (raw is num && raw.isFinite) return raw.toDouble();
    if (raw is String) {
      final parsed = double.tryParse(raw.trim());
      if (parsed != null && parsed.isFinite) return parsed;
    }
    return null;
  }

  static String _formatSeconds(int ms) {
    return (math.max(0, ms) / 1000.0).toStringAsFixed(3);
  }

  static Future<String?> _acceptNonEmptyFile(String path) async {
    final file = File(path);
    if (await file.exists() && await file.length() > 0) {
      return path;
    }
    await _deleteFileIfExists(path);
    return null;
  }

  static Future<void> _deleteFileIfExists(String path) async {
    if (path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<({int width, int height, int durationMs, bool hasAudio})>
  _probeMediaInfo(String videoPath) async {
    try {
      final result = await _processRunner('ffprobe', <String>[
        '-v',
        'error',
        '-show_entries',
        'stream=codec_type,width,height:format=duration',
        '-of',
        'json',
        videoPath,
      ], environment: _env);
      if (result.exitCode != 0) {
        return (width: 0, height: 0, durationMs: 0, hasAudio: false);
      }
      final rawJson = result.stdout.toString();
      final info = parseFfprobeVideoInfo(rawJson);
      var hasAudio = false;
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map && decoded['streams'] is List) {
          for (final item in decoded['streams'] as List) {
            if (item is Map && item['codec_type'] == 'audio') {
              hasAudio = true;
              break;
            }
          }
        }
      } catch (_) {}
      return (
        width: info.width,
        height: info.height,
        durationMs: info.durationMs,
        hasAudio: hasAudio,
      );
    } catch (_) {
      return (width: 0, height: 0, durationMs: 0, hasAudio: false);
    }
  }
}
