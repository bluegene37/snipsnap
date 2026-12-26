// Gene - Dec, 26, 2026: unit tests for LinuxMediaService Parts A & B and CaptureService Linux routing

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snipsnap/models/last_capture_region.dart';
import 'package:snipsnap/models/video_studio_config.dart';
import 'package:snipsnap/services/capture_service.dart';
import 'package:snipsnap/services/linux_media_service.dart';
import 'package:snipsnap/services/video_zoom_engine.dart';

class _FakeIOSink implements IOSink {
  _FakeIOSink(this.onWrite);

  final void Function(String text) onWrite;

  @override
  Encoding encoding = utf8;

  final Completer<void> _doneCompleter = Completer<void>();

  @override
  void add(List<int> data) {
    onWrite(encoding.decode(data));
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future<dynamic> close() async {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  @override
  Future<dynamic> get done => _doneCompleter.future;

  @override
  Future<dynamic> flush() async {}

  @override
  void write(Object? object) {
    onWrite('$object');
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    onWrite(objects.join(separator));
  }

  @override
  void writeCharCode(int charCode) {
    onWrite(String.fromCharCode(charCode));
  }

  @override
  void writeln([Object? object = '']) {
    onWrite('$object\n');
  }
}

class _FakeProcess implements Process {
  _FakeProcess({
    this.completeOnQuit = true,
    this.completeOnSigint = true,
    this.completeOnSigterm = true,
  });

  @override
  int get pid => 4242;

  final bool completeOnQuit;
  final bool completeOnSigint;
  final bool completeOnSigterm;

  final Completer<int> _exitCompleter = Completer<int>();
  final StreamController<List<int>> stdoutController =
      StreamController<List<int>>();
  final List<ProcessSignal> signals = <ProcessSignal>[];
  final List<String> stdinWrites = <String>[];
  late final _FakeIOSink _stdin = _FakeIOSink(_handleStdinWrite);

  void emitStdout(String text) {
    if (!stdoutController.isClosed) {
      stdoutController.add(utf8.encode(text));
    }
  }

  Future<void> finish([int code = 0]) async {
    if (!stdoutController.isClosed) {
      await stdoutController.close();
    }
    if (!_exitCompleter.isCompleted) {
      _exitCompleter.complete(code);
    }
  }

  void _handleStdinWrite(String text) {
    stdinWrites.add(text);
    if (completeOnQuit && text.contains('q') && !_exitCompleter.isCompleted) {
      _exitCompleter.complete(0);
    }
  }

  Future<void> dispose() async {
    if (!stdoutController.isClosed) {
      await stdoutController.close();
    }
    await _stdin.close();
  }

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    if (signal == ProcessSignal.sigint &&
        completeOnSigint &&
        !_exitCompleter.isCompleted) {
      unawaited(finish(0));
    } else if (signal == ProcessSignal.sigterm &&
        completeOnSigterm &&
        !_exitCompleter.isCompleted) {
      unawaited(finish(0));
    } else if (signal == ProcessSignal.sigkill && !_exitCompleter.isCompleted) {
      unawaited(finish(-9));
    }
    return true;
  }

  @override
  IOSink get stdin => _stdin;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();
}

class _TrackingLinuxMediaService extends LinuxMediaService {
  _TrackingLinuxMediaService();

  final List<String> calls = <String>[];
  LastCaptureRegion? lastCapturedRegion;
  String? lastCapturedTargetPath;
  Map<String, dynamic>? lastStartArgs;
  Map<String, dynamic>? lastRecipe;

  @override
  Future<List<AudioInputDevice>> listAudioInputDevices() async {
    calls.add('listAudioInputDevices');
    return const <AudioInputDevice>[
      AudioInputDevice(id: 'linux_mic', name: 'Linux Mic', isDefault: true),
    ];
  }

  @override
  Future<List<VideoInputDevice>> listVideoInputDevices() async {
    calls.add('listVideoInputDevices');
    return const <VideoInputDevice>[
      VideoInputDevice(id: '/dev/video0', name: 'Linux Cam', isDefault: true),
    ];
  }

  @override
  Future<String?> captureRegionToFile(
    LastCaptureRegion region,
    String targetPath,
  ) async {
    calls.add('captureRegionToFile');
    lastCapturedRegion = region;
    lastCapturedTargetPath = targetPath;
    return targetPath;
  }

  @override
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
    calls.add('startScreenRecording');
    lastStartArgs = <String, dynamic>{
      'targetPath': targetPath,
      'thumbnailPath': thumbnailPath,
      'areaRect': areaRect,
      'fps': fps,
      'recordMic': recordMic,
      'micDeviceId': micDeviceId,
      'recordSystemAudio': recordSystemAudio,
      'recordWebcam': recordWebcam,
      'webcamDeviceId': webcamDeviceId,
      'webcamTargetPath': webcamTargetPath,
      'webcamMirrored': webcamMirrored,
    };
    return true;
  }

  @override
  Future<bool> pauseScreenRecording() async {
    calls.add('pauseScreenRecording');
    return true;
  }

  @override
  Future<bool> resumeScreenRecording() async {
    calls.add('resumeScreenRecording');
    return true;
  }

  @override
  Future<Map<String, dynamic>?> stopScreenRecording() async {
    calls.add('stopScreenRecording');
    return <String, dynamic>{'filePath': '/tmp/out.mp4', 'durationMs': 1200};
  }

  @override
  Future<void> cancelScreenRecording() async {
    calls.add('cancelScreenRecording');
  }

  @override
  Future<String?> extractVideoFrame({
    required String videoPath,
    required int timestampMs,
    required String outputPath,
  }) async {
    calls.add('extractVideoFrame');
    return outputPath;
  }

  @override
  Future<String?> trimVideo({
    required String videoPath,
    required int startMs,
    required int endMs,
    required String outputPath,
  }) async {
    calls.add('trimVideo');
    return outputPath;
  }

  @override
  Future<({String filePath, int durationMs})?> cutVideo({
    required String videoPath,
    required int cutStartMs,
    required int cutEndMs,
    required String outputPath,
  }) async {
    calls.add('cutVideo');
    return (filePath: outputPath, durationMs: 2500);
  }

  @override
  Future<String?> exportVideoAsGif({
    required String videoPath,
    required String outputPath,
    int? startMs,
    int? endMs,
    int fps = 12,
    int maxWidth = 800,
  }) async {
    calls.add('exportVideoAsGif');
    return outputPath;
  }

  @override
  Future<String?> exportStudioVideo(Map<String, dynamic> recipe) async {
    calls.add('exportStudioVideo');
    lastRecipe = recipe;
    return (recipe['targetPath'] as String?) ??
        (recipe['outputPath'] as String?);
  }

  @override
  Future<String?> exportStudioGif(Map<String, dynamic> recipe) async {
    calls.add('exportStudioGif');
    lastRecipe = recipe;
    return (recipe['targetPath'] as String?) ??
        (recipe['outputPath'] as String?);
  }

  @override
  Future<void> cancelStudioVideoExport() async {
    calls.add('cancelStudioVideoExport');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('snipsnap_linux_media_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Environment and tool helpers', () {
    test('detects Wayland via XDG_SESSION_TYPE or WAYLAND_DISPLAY', () {
      final bySession = LinuxMediaService(
        environment: <String, String>{'XDG_SESSION_TYPE': 'Wayland'},
      );
      final byDisplay = LinuxMediaService(
        environment: <String, String>{'WAYLAND_DISPLAY': 'wayland-0'},
      );
      final x11 = LinuxMediaService(
        environment: <String, String>{
          'XDG_SESSION_TYPE': 'x11',
          'DISPLAY': ':1',
        },
      );
      final emptyEnv = LinuxMediaService(environment: <String, String>{});

      expect(bySession.isWayland, isTrue);
      expect(byDisplay.isWayland, isTrue);
      expect(x11.isWayland, isFalse);
      expect(x11.x11Display, ':1');
      expect(emptyEnv.isWayland, isFalse);
      expect(emptyEnv.x11Display, ':0.0');
    });

    test('hasCommand runs which and handles errors', () async {
      final service = LinuxMediaService(
        processRunner: (exe, args, {environment}) async {
          if (exe == 'which' && args.first == 'ffmpeg') {
            return ProcessResult(0, 0, '/usr/bin/ffmpeg\n', '');
          }
          if (exe == 'which' && args.first == 'throw') {
            throw const ProcessException('which', <String>['throw']);
          }
          return ProcessResult(0, 1, '', '');
        },
      );

      expect(await service.hasCommand('ffmpeg'), isTrue);
      expect(await service.hasCommand('missing'), isFalse);
      expect(await service.hasCommand('throw'), isFalse);
    });
  });

  group('Static pure parsers', () {
    test('parsePactlSources skips monitors and sets default source', () {
      const sample = '''
0\talsa_output.pci-0000_00_1f.3.analog-stereo.monitor\tmodule-alsa-card.c\ts16le 2ch 48000Hz\tIDLE
1\talsa_input.pci-0000_00_1f.3.analog-stereo\tmodule-alsa-card.c\ts16le 2ch 48000Hz\tRUNNING
2\talsa_input.usb-Blue_Yeti-00.analog-stereo\tmodule-alsa-card.c\ts16le 2ch 48000Hz\tSUSPENDED
''';

      final devices = LinuxMediaService.parsePactlSources(
        sample,
        defaultSource: 'alsa_input.usb-Blue_Yeti-00.analog-stereo',
      );

      expect(devices, hasLength(2));
      expect(devices[0].id, 'alsa_input.pci-0000_00_1f.3.analog-stereo');
      expect(devices[0].isDefault, isFalse);
      expect(devices[1].id, 'alsa_input.usb-Blue_Yeti-00.analog-stereo');
      expect(devices[1].isDefault, isTrue);
      expect(devices[1].name, contains('Blue Yeti'));
    });

    test('parsePactlSources falls back to index 0 when default missing', () {
      const sample =
          '1 alsa_input.mic_one pipewire s16le\n2 alsa_input.mic_two pipewire s16le\n';

      final devices = LinuxMediaService.parsePactlSources(
        sample,
        defaultSource: 'nonexistent',
      );

      expect(devices, hasLength(2));
      expect(devices[0].isDefault, isTrue);
      expect(devices[1].isDefault, isFalse);
    });

    test('parseV4l2CtlDevices takes first /dev/video node per block', () {
      const sample = '''
Integrated Camera: Integrated C (usb-0000:00:14.0-8):
\t/dev/video0
\t/dev/video1
\t/dev/media0

Media Controller Only (platform:uvc):
\t/dev/media1

HD Pro Webcam C920 (usb-0000:00:14.0-2):
\t/dev/video2
\t/dev/video3
''';

      final devices = LinuxMediaService.parseV4l2CtlDevices(sample);

      expect(devices, hasLength(2));
      expect(devices[0].id, '/dev/video0');
      expect(devices[0].name, 'Integrated Camera: Integrated C');
      expect(devices[0].isDefault, isTrue);
      expect(devices[1].id, '/dev/video2');
      expect(devices[1].name, 'HD Pro Webcam C920');
      expect(devices[1].isDefault, isFalse);
    });

    test('parseXrandrPrimarySize handles current and +0+0 patterns', () {
      const withCurrent =
          'Screen 0: minimum 8 x 8, current 2560 x 1440, maximum 32767 x 32767\n'
          'DP-1 connected primary 2560x1440+0+0\n';
      const withoutCurrent =
          'HDMI-1 connected primary 1920x1080+0+0 527mm x 296mm';

      expect(
        LinuxMediaService.parseXrandrPrimarySize(withCurrent),
        const Size(2560, 1440),
      );
      expect(
        LinuxMediaService.parseXrandrPrimarySize(withoutCurrent),
        const Size(1920, 1080),
      );
      expect(LinuxMediaService.parseXrandrPrimarySize('no match'), isNull);
    });

    test(
      'parseFfprobeVideoInfo parses valid JSON and guards invalid values',
      () {
        const validJson = '''
{
  "streams": [
    {"width": 1920, "height": 1080}
  ],
  "format": {"duration": "12.345"}
}
''';
        final valid = LinuxMediaService.parseFfprobeVideoInfo(validJson);
        expect(valid.width, 1920);
        expect(valid.height, 1080);
        expect(valid.durationMs, 12345);

        const badDurationJson = '''
{
  "streams": [{"width": -5, "height": 720}],
  "format": {"duration": "NaN"}
}
''';
        final badDur = LinuxMediaService.parseFfprobeVideoInfo(badDurationJson);
        expect(badDur.width, 0);
        expect(badDur.height, 720);
        expect(badDur.durationMs, 0);

        const negDurationJson = '{"format": {"duration": -4.5}}';
        final negDur = LinuxMediaService.parseFfprobeVideoInfo(negDurationJson);
        expect(negDur.durationMs, 0);

        final invalidJson = LinuxMediaService.parseFfprobeVideoInfo('not json');
        expect(invalidJson, (width: 0, height: 0, durationMs: 0));
      },
    );
  });

  group('Device discovery', () {
    test(
      'listAudioInputDevices runs pactl and handles missing binary',
      () async {
        final service = LinuxMediaService(
          processRunner: (exe, args, {environment}) async {
            if (args.join(' ') == 'list short sources') {
              return ProcessResult(
                0,
                0,
                '0\talsa_input.mic_a\tdriver\n1\talsa_input.mic_b\tdriver\n',
                '',
              );
            }
            if (args.join(' ') == 'get-default-source') {
              return ProcessResult(0, 0, 'alsa_input.mic_b\n', '');
            }
            return ProcessResult(0, 1, '', '');
          },
        );

        final devices = await service.listAudioInputDevices();
        expect(devices, hasLength(2));
        expect(devices[0].isDefault, isFalse);
        expect(devices[1].id, 'alsa_input.mic_b');
        expect(devices[1].isDefault, isTrue);

        final failingService = LinuxMediaService(
          processRunner: (exe, args, {environment}) async {
            throw const ProcessException('pactl', <String>[]);
          },
        );
        expect(await failingService.listAudioInputDevices(), isEmpty);
      },
    );

    test(
      'listVideoInputDevices sorts sysfs numerically and skips empty/unreadable',
      () async {
        final sysDir = Directory(p.join(tempDir.path, 'video4linux'))
          ..createSync();
        for (final entry in <String, String?>{
          'video10': 'USB Cam 10\n',
          'video2': 'HD Webcam 2\n',
          'video0': 'Built-in Cam\n',
          'video3': '   \n',
          'video4': null,
          'media0': 'Media Node\n',
        }.entries) {
          final sub = Directory(p.join(sysDir.path, entry.key))..createSync();
          if (entry.value != null) {
            File(p.join(sub.path, 'name')).writeAsStringSync(entry.value!);
          }
        }

        final service = LinuxMediaService(
          v4l2SysDir: sysDir.path,
          processRunner: (exe, args, {environment}) async {
            fail('v4l2-ctl fallback should not run when sysfs succeeds');
          },
        );

        final devices = await service.listVideoInputDevices();
        expect(devices.map((d) => d.id).toList(), <String>[
          '/dev/video0',
          '/dev/video2',
          '/dev/video10',
        ]);
        expect(devices[0].name, 'Built-in Cam');
        expect(devices[0].isDefault, isTrue);
        expect(devices[1].isDefault, isFalse);
        expect(devices[2].isDefault, isFalse);
      },
    );

    test(
      'listVideoInputDevices falls back to v4l2-ctl when sysfs is empty',
      () async {
        final emptySys = Directory(p.join(tempDir.path, 'empty_v4l2'))
          ..createSync();

        final service = LinuxMediaService(
          v4l2SysDir: emptySys.path,
          processRunner: (exe, args, {environment}) async {
            if (exe == 'v4l2-ctl' && args.contains('--list-devices')) {
              return ProcessResult(
                0,
                0,
                'Webcam Pro (usb-1):\n\t/dev/video5\n',
                '',
              );
            }
            return ProcessResult(0, 1, '', '');
          },
        );

        final devices = await service.listVideoInputDevices();
        expect(devices, hasLength(1));
        expect(devices.first.id, '/dev/video5');
        expect(devices.first.name, 'Webcam Pro');
        expect(devices.first.isDefault, isTrue);
      },
    );
  });

  group('Repeat Last Region captureRegionToFile', () {
    final region = LastCaptureRegion(
      x: 10.4,
      y: 20.6,
      width: 300.2,
      height: 150.8,
      coordinateSpace: CaptureCoordinateSpace.virtualPixels,
      capturedAt: DateTime(2026, 12, 26),
    );

    test('uses grim on Wayland and verifies non-empty file', () async {
      final outPath = p.join(tempDir.path, 'wayland_cap.png');
      final calls = <String>[];

      final service = LinuxMediaService(
        environment: <String, String>{'XDG_SESSION_TYPE': 'wayland'},
        processRunner: (exe, args, {environment}) async {
          calls.add('$exe ${args.join(' ')}');
          await File(outPath).writeAsBytes(<int>[1, 2, 3, 4]);
          return ProcessResult(0, 0, '', '');
        },
      );

      final result = await service.captureRegionToFile(region, outPath);
      expect(result, outPath);
      expect(calls, <String>['grim -g 10,21 300x151 $outPath']);
    });

    test('X11 falls back from maim to import to ffmpeg', () async {
      final outPath = p.join(tempDir.path, 'x11_cap.png');
      final attempted = <String>[];

      final service = LinuxMediaService(
        environment: <String, String>{
          'XDG_SESSION_TYPE': 'x11',
          'DISPLAY': ':2',
        },
        processRunner: (exe, args, {environment}) async {
          attempted.add(exe);
          if (exe == 'maim') {
            return ProcessResult(0, 1, '', 'maim not found');
          }
          if (exe == 'import') {
            // Exits 0 but produces 0-byte file, so it must fall through.
            await File(outPath).writeAsBytes(const <int>[]);
            return ProcessResult(0, 0, '', '');
          }
          if (exe == 'ffmpeg') {
            expect(args, <String>[
              '-y',
              '-f',
              'x11grab',
              '-video_size',
              '300x151',
              '-i',
              ':2+10,21',
              '-frames:v',
              '1',
              outPath,
            ]);
            await File(outPath).writeAsBytes(<int>[9, 8, 7]);
            return ProcessResult(0, 0, '', '');
          }
          return ProcessResult(0, 1, '', '');
        },
      );

      final result = await service.captureRegionToFile(region, outPath);
      expect(result, outPath);
      expect(attempted, <String>['maim', 'import', 'ffmpeg']);
    });

    test('returns null when all tools fail or region is non-finite', () async {
      final outPath = p.join(tempDir.path, 'fail_cap.png');
      final service = LinuxMediaService(
        environment: <String, String>{'XDG_SESSION_TYPE': 'x11'},
        processRunner: (exe, args, {environment}) async =>
            ProcessResult(0, 1, '', 'fail'),
      );

      expect(await service.captureRegionToFile(region, outPath), isNull);

      final invalid = LastCaptureRegion(
        x: double.nan,
        y: 0,
        width: 100,
        height: 100,
        coordinateSpace: CaptureCoordinateSpace.virtualPixels,
        capturedAt: DateTime(2026),
      );
      expect(await service.captureRegionToFile(invalid, outPath), isNull);
    });
  });

  group('Screen and Webcam Recording lifecycle', () {
    test('X11 full-screen recording mixes mic and system audio', () async {
      final videoPath = p.join(tempDir.path, 'rec.mp4');
      final thumbPath = p.join(tempDir.path, 'thumb.png');
      final started = <({String exe, List<String> args, _FakeProcess proc})>[];

      final service = LinuxMediaService(
        environment: <String, String>{
          'XDG_SESSION_TYPE': 'x11',
          'DISPLAY': ':0',
        },
        processRunner: (exe, args, {environment}) async {
          if (exe == 'xrandr') {
            return ProcessResult(
              0,
              0,
              'Screen 0: minimum 8 x 8, current 1921 x 1081, maximum 16384 x 16384\n',
              '',
            );
          }
          if (exe == 'pactl' && args.join(' ') == 'get-default-sink') {
            return ProcessResult(0, 0, 'alsa_output.pci_1\n', '');
          }
          if (exe == 'ffmpeg' && args.contains('-ss')) {
            await File(thumbPath).writeAsBytes(<int>[1, 2, 3]);
            return ProcessResult(0, 0, '', '');
          }
          if (exe == 'ffprobe') {
            return ProcessResult(
              0,
              0,
              '{"streams":[{"width":1920,"height":1080}],"format":{"duration":"4.5"}}',
              '',
            );
          }
          return ProcessResult(0, 1, '', '');
        },
        processStarter: (exe, args, {environment}) async {
          final proc = _FakeProcess();
          started.add((exe: exe, args: args, proc: proc));
          return proc;
        },
      );

      Map<String, dynamic>? stoppedPayload;
      service.onRecordingStopped = (info) => stoppedPayload = info;

      final ok = await service.startScreenRecording(
        targetPath: videoPath,
        thumbnailPath: thumbPath,
        fps: 60,
        recordMic: true,
        micDeviceId: 'mic_usb',
        recordSystemAudio: true,
      );

      expect(ok, isTrue);
      // Reject duplicate start while already recording.
      expect(
        await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
        ),
        isFalse,
      );

      expect(started, hasLength(1));
      expect(started.first.exe, 'ffmpeg');
      expect(
        started.first.args,
        containsAllInOrder(<String>[
          '-y',
          '-f',
          'x11grab',
          '-framerate',
          '60',
          '-video_size',
          '1920x1080',
          '-i',
          ':0+0,0',
          '-f',
          'pulse',
          '-i',
          'mic_usb',
          '-f',
          'pulse',
          '-i',
          'alsa_output.pci_1.monitor',
          '-filter_complex',
          'amix=inputs=2:duration=longest',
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
          videoPath,
        ]),
      );

      await File(videoPath).writeAsBytes(<int>[1, 2, 3, 4]);
      final info = await service.stopScreenRecording();

      expect(started.first.proc.stdinWrites.join(), contains('q\n'));
      expect(info, isNotNull);
      expect(info!['filePath'], videoPath);
      expect(info['thumbnailPath'], thumbPath);
      expect(info['durationMs'], 4500);
      expect(info['width'], 1920);
      expect(info['height'], 1080);
      expect(info.containsKey('webcamPath'), isFalse);
      expect(stoppedPayload, info);
    });

    test(
      'Wayland area recording uses wf-recorder and even-aligns dims',
      () async {
        final videoPath = p.join(tempDir.path, 'wayland.mp4');
        final thumbPath = p.join(tempDir.path, 'wayland_thumb.png');
        final started =
            <({String exe, List<String> args, _FakeProcess proc})>[];
        var ffmpegThumbCalls = 0;

        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'wayland'},
          processRunner: (exe, args, {environment}) async {
            if (exe == 'ffmpeg') {
              ffmpegThumbCalls++;
              // Simulate 200ms thumbnail failing and 0ms fallback succeeding.
              if (!args.contains('-ss')) {
                await File(thumbPath).writeAsBytes(<int>[5, 6, 7]);
                return ProcessResult(0, 0, '', '');
              }
              return ProcessResult(0, 1, '', '');
            }
            if (exe == 'ffprobe') {
              // Simulate ffprobe failure to verify elapsedMs fallback.
              return ProcessResult(0, 1, '', 'ffprobe error');
            }
            return ProcessResult(0, 1, '', '');
          },
          processStarter: (exe, args, {environment}) async {
            final proc = _FakeProcess();
            started.add((exe: exe, args: args, proc: proc));
            return proc;
          },
        );

        final stateChanges = <bool>[];
        service.onRecordingStateChanged = stateChanges.add;

        final ok = await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
          areaRect: const Rect.fromLTWH(15.2, 25.8, 401, 203),
          recordMic: true,
          micDeviceId: 'alsa_input.mic0',
        );
        expect(ok, isTrue);
        expect(started.first.exe, 'wf-recorder');
        expect(started.first.args, <String>[
          '-g',
          '15,26 400x202',
          '--audio=alsa_input.mic0',
          '-f',
          videoPath,
        ]);

        // Pause then stop directly (must resume with SIGCONT before SIGINT).
        expect(await service.pauseScreenRecording(), isTrue);
        expect(started.first.proc.signals, <ProcessSignal>[
          ProcessSignal.sigstop,
        ]);
        expect(stateChanges, <bool>[true]);

        final info = await service.stopScreenRecording();
        expect(started.first.proc.signals, <ProcessSignal>[
          ProcessSignal.sigstop,
          ProcessSignal.sigcont,
          ProcessSignal.sigint,
        ]);
        expect(stateChanges, <bool>[true, false]);
        expect(ffmpegThumbCalls, 2);
        expect(info!['thumbnailPath'], thumbPath);
        expect(info['durationMs'], isNonNegative);
        expect(info['width'], 0);
        expect(info['height'], 0);
      },
    );

    test(
      'companion webcam starts, attaches non-empty file, and prunes 0-byte file',
      () async {
        final sysDir = Directory(p.join(tempDir.path, 'sys_cam'))..createSync();
        final cam0 = Directory(p.join(sysDir.path, 'video0'))..createSync();
        File(p.join(cam0.path, 'name')).writeAsStringSync('Cam 0\n');

        final videoPath = p.join(tempDir.path, 'screen.mp4');
        final thumbPath = p.join(tempDir.path, 'screen.png');
        final webcamPath = p.join(tempDir.path, 'webcam.mp4');
        final started =
            <({String exe, List<String> args, _FakeProcess proc})>[];

        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'x11'},
          v4l2SysDir: sysDir.path,
          processRunner: (exe, args, {environment}) async {
            if (exe == 'xrandr') {
              return ProcessResult(0, 0, 'current 1280 x 720', '');
            }
            if (exe == 'ffprobe') {
              return ProcessResult(
                0,
                0,
                '{"streams":[{"width":1280,"height":720}],"format":{"duration":"2.0"}}',
                '',
              );
            }
            return ProcessResult(0, 0, '', '');
          },
          processStarter: (exe, args, {environment}) async {
            final proc = _FakeProcess();
            started.add((exe: exe, args: args, proc: proc));
            return proc;
          },
        );

        final ok = await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
          recordWebcam: true,
          webcamTargetPath: webcamPath,
        );
        expect(ok, isTrue);
        expect(started, hasLength(2));
        expect(started[1].args, <String>[
          '-y',
          '-f',
          'v4l2',
          '-i',
          '/dev/video0',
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
          webcamPath,
        ]);

        // Case 1: 0-byte webcam file is deleted and omitted from info.
        await File(webcamPath).writeAsBytes(const <int>[]);
        final infoEmpty = await service.stopScreenRecording();
        expect(File(webcamPath).existsSync(), isFalse);
        expect(infoEmpty!.containsKey('webcamPath'), isFalse);

        // Case 2: non-empty webcam file is preserved and included in info.
        await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
          recordWebcam: true,
          webcamDeviceId: '/dev/video9',
          webcamTargetPath: webcamPath,
        );
        await File(webcamPath).writeAsBytes(<int>[10, 20, 30]);
        final infoFull = await service.stopScreenRecording();
        expect(infoFull!['webcamPath'], webcamPath);
      },
    );

    test(
      'stopScreenRecording escalates stuck process from quit to sigint to sigterm',
      () async {
        final videoPath = p.join(tempDir.path, 'stuck.mp4');
        final thumbPath = p.join(tempDir.path, 'stuck.png');
        late _FakeProcess stuckProc;

        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'x11'},
          stopTimeout: const Duration(milliseconds: 20),
          processRunner: (exe, args, {environment}) async =>
              ProcessResult(0, 1, '', ''),
          processStarter: (exe, args, {environment}) async {
            stuckProc = _FakeProcess(
              completeOnQuit: false,
              completeOnSigint: false,
              completeOnSigterm: true,
            );
            return stuckProc;
          },
        );

        await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
          areaRect: const Rect.fromLTWH(0, 0, 640, 480),
        );

        await service.stopScreenRecording();
        expect(stuckProc.stdinWrites.join(), contains('q\n'));
        expect(stuckProc.signals, <ProcessSignal>[
          ProcessSignal.sigint,
          ProcessSignal.sigterm,
        ]);
      },
    );

    test(
      'cancelScreenRecording terminates processes, deletes partials, and notifies',
      () async {
        final videoPath = p.join(tempDir.path, 'cancel.mp4');
        final thumbPath = p.join(tempDir.path, 'cancel.png');
        final webcamPath = p.join(tempDir.path, 'cancel_cam.mp4');
        await File(videoPath).writeAsBytes(<int>[1, 2]);
        await File(thumbPath).writeAsBytes(<int>[3, 4]);
        await File(webcamPath).writeAsBytes(<int>[5, 6]);

        final started = <_FakeProcess>[];
        var cancelledCalled = false;

        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'x11'},
          stopTimeout: const Duration(milliseconds: 20),
          processRunner: (exe, args, {environment}) async =>
              ProcessResult(0, 1, '', ''),
          processStarter: (exe, args, {environment}) async {
            final proc = _FakeProcess();
            started.add(proc);
            return proc;
          },
          onRecordingCancelled: () => cancelledCalled = true,
        );

        await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
          areaRect: const Rect.fromLTWH(0, 0, 800, 600),
          recordWebcam: true,
          webcamDeviceId: '/dev/video0',
          webcamTargetPath: webcamPath,
        );

        await service.cancelScreenRecording();

        expect(cancelledCalled, isTrue);
        expect(service.isRecording, isFalse);
        expect(started, hasLength(2));
        expect(started[0].signals, contains(ProcessSignal.sigterm));
        expect(started[1].signals, contains(ProcessSignal.sigterm));
        expect(File(videoPath).existsSync(), isFalse);
        expect(File(thumbPath).existsSync(), isFalse);
        expect(File(webcamPath).existsSync(), isFalse);
      },
    );

    test(
      'X11 falls back to 1920x1080 on xrandr failure and continues if webcam fails',
      () async {
        final videoPath = p.join(tempDir.path, 'fallback.mp4');
        final thumbPath = p.join(tempDir.path, 'fallback.png');
        final webcamPath = p.join(tempDir.path, 'fallback_cam.mp4');
        final emptySys = Directory(p.join(tempDir.path, 'no_cams'))
          ..createSync();
        final startedExes = <String>[];
        var screenSpawned = false;

        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'x11'},
          v4l2SysDir: emptySys.path,
          processRunner: (exe, args, {environment}) async =>
              ProcessResult(0, 1, '', 'unavailable'),
          processStarter: (exe, args, {environment}) async {
            startedExes.add(exe);
            if (!screenSpawned) {
              screenSpawned = true;
              expect(args, contains('1920x1080'));
              return _FakeProcess();
            }
            throw const ProcessException('ffmpeg', <String>[]);
          },
        );

        final ok = await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
          recordWebcam: true,
          webcamTargetPath: webcamPath,
        );
        expect(ok, isTrue);
        expect(startedExes, <String>['ffmpeg']);

        final info = await service.stopScreenRecording();
        expect(info, isNotNull);
        expect(info!.containsKey('webcamPath'), isFalse);
      },
    );

    test(
      'startScreenRecording returns false if screen process fails to start',
      () async {
        final videoPath = p.join(tempDir.path, 'spawn_fail.mp4');
        final thumbPath = p.join(tempDir.path, 'spawn_fail.png');
        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'wayland'},
          processStarter: (exe, args, {environment}) async {
            throw const ProcessException('wf-recorder', <String>[]);
          },
        );

        final ok = await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
        );
        expect(ok, isFalse);
        expect(service.isRecording, isFalse);
      },
    );

    test(
      'Wayland stopScreenRecording escalates sigint timeout to sigterm',
      () async {
        final videoPath = p.join(tempDir.path, 'wl_stuck.mp4');
        final thumbPath = p.join(tempDir.path, 'wl_stuck.png');
        late _FakeProcess stuckProc;

        final service = LinuxMediaService(
          environment: <String, String>{'XDG_SESSION_TYPE': 'wayland'},
          stopTimeout: const Duration(milliseconds: 20),
          processRunner: (exe, args, {environment}) async =>
              ProcessResult(0, 1, '', ''),
          processStarter: (exe, args, {environment}) async {
            stuckProc = _FakeProcess(
              completeOnSigint: false,
              completeOnSigterm: true,
            );
            return stuckProc;
          },
        );

        await service.startScreenRecording(
          targetPath: videoPath,
          thumbnailPath: thumbPath,
        );
        await service.stopScreenRecording();

        expect(stuckProc.signals, <ProcessSignal>[
          ProcessSignal.sigint,
          ProcessSignal.sigterm,
        ]);
      },
    );
  });

  group('Part B: parseFfmpegProgressUs & buildStudioFilterGraph', () {
    test('parseFfmpegProgressUs parses microsecond lines and rejects N/A', () {
      expect(
        LinuxMediaService.parseFfmpegProgressUs('out_time_us=1250000'),
        1250000,
      );
      expect(LinuxMediaService.parseFfmpegProgressUs('  out_time_us=0\r'), 0);
      expect(
        LinuxMediaService.parseFfmpegProgressUs('out_time_us=N/A'),
        isNull,
      );
      expect(LinuxMediaService.parseFfmpegProgressUs('frame=120'), isNull);
      expect(LinuxMediaService.parseFfmpegProgressUs('out_time_us=-5'), isNull);
      expect(
        LinuxMediaService.parseFfmpegProgressUs('out_time_us=abc'),
        isNull,
      );
    });

    test('buildStudioFilterGraph handles unframed straight scale', () {
      final graph = LinuxMediaService.buildStudioFilterGraph(
        <String, dynamic>{
          'outputWidth': 1280,
          'outputHeight': 720,
          'videoRect': <String, dynamic>{
            'x': 0.0,
            'y': 0.0,
            'width': 1280.0,
            'height': 720.0,
          },
          'zoomEnabled': false,
          'zoomSegments': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'z1',
              'startMs': 500,
              'endMs': 1500,
              'focusX': 0.3,
              'focusY': 0.4,
              'zoomScale': 2.0,
            },
          ],
        },
        sourceWidth: 1920,
        sourceHeight: 1080,
        hasBackdrop: false,
        hasWebcam: false,
      );

      expect(graph, contains('[0:v]scale=1280:720'));
      expect(graph, isNot(contains('if(between(t,')));
      expect(graph, endsWith('[outv]'));
    });

    test('buildStudioFilterGraph emits piecewise zoom when enabled', () {
      final graph = LinuxMediaService.buildStudioFilterGraph(
        <String, dynamic>{
          'startMs': 1000,
          'endMs': 6000,
          'outputWidth': 1920,
          'outputHeight': 1080,
          'videoRect': <String, dynamic>{
            'x': 0.0,
            'y': 0.0,
            'width': 1920.0,
            'height': 1080.0,
          },
          'autoZoomEnabled': true,
          'zoomSegments': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'z1',
              'startMs': 2000,
              'endMs': 4500,
              'focusX': 0.25,
              'focusY': 0.75,
              'zoomScale': 1.8,
            },
          ],
        },
        sourceWidth: 1920,
        sourceHeight: 1080,
        hasBackdrop: false,
        hasWebcam: false,
      );

      // 2000..4500 shifted by startMs=1000 becomes 1.000..3.500
      expect(graph, contains('if(between(t,1.000,3.500)'));
      expect(graph, contains('eval=frame'));
      expect(graph, contains('crop=w=1920:h=1080'));
      expect(graph, endsWith('[outv]'));
    });

    test(
      'buildStudioFilterGraph composites backdrop and mirrored/unmirrored webcam',
      () {
        final webcamConfig = const WebcamPipConfig(
          enabled: true,
          shape: WebcamShape.circle,
          corner: WebcamCorner.bottomRight,
          sizeRatio: 0.25,
          mirrored: true,
        );
        final expectedBubble = VideoZoomEngine.computeWebcamRect(
          const Size(1600, 900),
          webcamConfig,
          zoomScale: 1.0,
        );
        final expectedCamX = 160 + expectedBubble.rect.left.round();
        final expectedCamY = 90 + expectedBubble.rect.top.round();

        final mirroredGraph = LinuxMediaService.buildStudioFilterGraph(
          <String, dynamic>{
            'outputWidth': 1920,
            'outputHeight': 1080,
            'videoRect': <String, dynamic>{
              'x': 160.0,
              'y': 90.0,
              'width': 1600.0,
              'height': 900.0,
            },
            'zoomEnabled': false,
            'webcamConfig': webcamConfig.toJson(),
          },
          sourceWidth: 1920,
          sourceHeight: 1080,
          hasBackdrop: true,
          hasWebcam: true,
          backdropInputIndex: 1,
          webcamInputIndex: 2,
        );

        expect(
          mirroredGraph,
          contains('[1:v][mainv]overlay=160:90:shortest=1'),
        );
        expect(mirroredGraph, contains('[2:v]hflip,'));
        expect(
          mirroredGraph,
          contains('force_original_aspect_ratio=increase,crop='),
        );
        expect(mirroredGraph, contains('format=rgba,geq='));
        expect(mirroredGraph, contains('hypot('));
        expect(
          mirroredGraph,
          contains('overlay=$expectedCamX:$expectedCamY:eof_action=pass[outv]'),
        );

        final roundedUnmirrored = LinuxMediaService.buildStudioFilterGraph(
          <String, dynamic>{
            'outputWidth': 1280,
            'outputHeight': 720,
            'videoRect': <String, dynamic>{
              'x': 0.0,
              'y': 0.0,
              'width': 1280.0,
              'height': 720.0,
            },
            'webcamConfig': const WebcamPipConfig(
              enabled: true,
              shape: WebcamShape.roundedRect,
              corner: WebcamCorner.topLeft,
              mirrored: false,
            ).toJson(),
          },
          sourceWidth: 1280,
          sourceHeight: 720,
          hasBackdrop: false,
          hasWebcam: true,
          webcamInputIndex: 1,
        );

        expect(roundedUnmirrored, isNot(contains('hflip')));
        expect(roundedUnmirrored, contains('[1:v]scale='));
        expect(roundedUnmirrored, contains('format=rgba,geq='));
        expect(roundedUnmirrored, endsWith('[outv]'));
      },
    );
  });

  group('Part B: video editing and GIF export', () {
    test(
      'extractVideoFrame runs ffmpeg and validates non-empty file',
      () async {
        final outPath = p.join(tempDir.path, 'frame.png');
        final recordedArgs = <List<String>>[];

        final service = LinuxMediaService(
          processRunner: (exe, args, {environment}) async {
            expect(exe, 'ffmpeg');
            recordedArgs.add(args);
            await File(outPath).writeAsBytes(<int>[1, 2, 3]);
            return ProcessResult(0, 0, '', '');
          },
        );

        final res = await service.extractVideoFrame(
          videoPath: '/tmp/in.mp4',
          timestampMs: 1250,
          outputPath: outPath,
        );
        expect(res, outPath);
        expect(recordedArgs.single, <String>[
          '-y',
          '-ss',
          '1.250',
          '-i',
          '/tmp/in.mp4',
          '-frames:v',
          '1',
          outPath,
        ]);

        // 0-byte output is deleted and returns null.
        final failService = LinuxMediaService(
          processRunner: (exe, args, {environment}) async {
            await File(outPath).writeAsBytes(const <int>[]);
            return ProcessResult(0, 0, '', '');
          },
        );
        expect(
          await failService.extractVideoFrame(
            videoPath: '/tmp/in.mp4',
            timestampMs: 0,
            outputPath: outPath,
          ),
          isNull,
        );
        expect(File(outPath).existsSync(), isFalse);
      },
    );

    test('trimVideo tries stream copy then falls back to H.264/AAC', () async {
      final outPath = p.join(tempDir.path, 'trimmed.mp4');
      final calls = <List<String>>[];

      final fastService = LinuxMediaService(
        processRunner: (exe, args, {environment}) async {
          calls.add(args);
          await File(outPath).writeAsBytes(<int>[1, 2, 3]);
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(
        await fastService.trimVideo(
          videoPath: '/tmp/in.mp4',
          startMs: 1000,
          endMs: 3500,
          outputPath: outPath,
        ),
        outPath,
      );
      expect(calls, hasLength(1));
      expect(calls.single, containsAllInOrder(<String>['-c', 'copy']));

      calls.clear();
      final fallbackService = LinuxMediaService(
        processRunner: (exe, args, {environment}) async {
          calls.add(args);
          if (args.contains('copy')) {
            await File(outPath).writeAsBytes(const <int>[]);
            return ProcessResult(0, 1, '', 'copy failed');
          }
          await File(outPath).writeAsBytes(<int>[4, 5, 6]);
          return ProcessResult(0, 0, '', '');
        },
      );
      expect(
        await fallbackService.trimVideo(
          videoPath: '/tmp/in.mp4',
          startMs: 500,
          endMs: 2500,
          outputPath: outPath,
        ),
        outPath,
      );
      expect(calls, hasLength(2));
      expect(calls[1], containsAllInOrder(<String>['-c:v', 'libx264']));

      // Invalid range returns null immediately.
      expect(
        await fallbackService.trimVideo(
          videoPath: '/tmp/in.mp4',
          startMs: 2000,
          endMs: 2000,
          outputPath: outPath,
        ),
        isNull,
      );
    });

    test(
      'cutVideo probes audio stream and handles video-only vs audio recordings',
      () async {
        final outWithAudio = p.join(tempDir.path, 'cut_audio.mp4');
        final outVideoOnly = p.join(tempDir.path, 'cut_video_only.mp4');
        late List<String> audioFfmpegArgs;
        late List<String> videoOnlyFfmpegArgs;

        final audioService = LinuxMediaService(
          processRunner: (exe, args, {environment}) async {
            if (exe == 'ffprobe') {
              if (args.last == outWithAudio) {
                return ProcessResult(0, 0, '{"format":{"duration":"7.0"}}', '');
              }
              return ProcessResult(
                0,
                0,
                '{"streams":[{"codec_type":"video","width":1280,"height":720},{"codec_type":"audio"}],"format":{"duration":"10.0"}}',
                '',
              );
            }
            audioFfmpegArgs = args;
            await File(outWithAudio).writeAsBytes(<int>[1, 2, 3]);
            return ProcessResult(0, 0, '', '');
          },
        );

        final resAudio = await audioService.cutVideo(
          videoPath: '/tmp/with_audio.mp4',
          cutStartMs: 2000,
          cutEndMs: 5000,
          outputPath: outWithAudio,
        );
        expect(resAudio, isNotNull);
        expect(resAudio!.filePath, outWithAudio);
        expect(resAudio.durationMs, 7000);
        expect(audioFfmpegArgs.join(' '), contains('[0:a]atrim'));
        expect(audioFfmpegArgs, containsAllInOrder(<String>['-map', '[outa]']));

        final videoOnlyService = LinuxMediaService(
          processRunner: (exe, args, {environment}) async {
            if (exe == 'ffprobe') {
              if (args.last == outVideoOnly) {
                return ProcessResult(0, 0, '{"format":{"duration":"6.5"}}', '');
              }
              return ProcessResult(
                0,
                0,
                '{"streams":[{"codec_type":"video","width":1280,"height":720}],"format":{"duration":"8.5"}}',
                '',
              );
            }
            videoOnlyFfmpegArgs = args;
            await File(outVideoOnly).writeAsBytes(<int>[1, 2, 3]);
            return ProcessResult(0, 0, '', '');
          },
        );

        final resVideoOnly = await videoOnlyService.cutVideo(
          videoPath: '/tmp/video_only.mp4',
          cutStartMs: 1000,
          cutEndMs: 3000,
          outputPath: outVideoOnly,
        );
        expect(resVideoOnly, isNotNull);
        expect(resVideoOnly!.durationMs, 6500);
        expect(videoOnlyFfmpegArgs.join(' '), isNot(contains('0:a')));
        expect(
          videoOnlyFfmpegArgs.join(' '),
          contains('concat=n=2:v=1:a=0[outv]'),
        );
      },
    );

    test('exportVideoAsGif uses single-command palettegen/paletteuse', () async {
      final outPath = p.join(tempDir.path, 'out.gif');
      late List<String> capturedArgs;

      final service = LinuxMediaService(
        processRunner: (exe, args, {environment}) async {
          capturedArgs = args;
          await File(outPath).writeAsBytes(<int>[71, 73, 70]);
          return ProcessResult(0, 0, '', '');
        },
      );

      final res = await service.exportVideoAsGif(
        videoPath: '/tmp/in.mp4',
        outputPath: outPath,
        startMs: 1000,
        endMs: 4000,
        fps: 15,
        maxWidth: 640,
      );
      expect(res, outPath);
      expect(
        capturedArgs,
        containsAllInOrder(<String>[
          '-ss',
          '1.000',
          '-i',
          '/tmp/in.mp4',
          '-t',
          '3.000',
        ]),
      );
      final vf = capturedArgs[capturedArgs.indexOf('-vf') + 1];
      expect(
        vf,
        "fps=15,scale='min(640,iw)':-1:flags=lanczos,split[s0][s1];[s0]palettegen[p];[s1][p]paletteuse",
      );
    });
  });

  group('Part B: Pro Video Studio export & cancellation', () {
    test(
      'exportStudioVideo streams progress, writes temp backdrop, and cleans up',
      () async {
        final outPath = p.join(tempDir.path, 'studio_out.mp4');
        final progressEvents = <double>[];
        late List<String> startedArgs;
        late _FakeProcess fakeProc;
        String? tempBackdropArg;

        final service = LinuxMediaService(
          onStudioExportProgress: progressEvents.add,
          processRunner: (exe, args, {environment}) async {
            if (exe == 'ffprobe') {
              return ProcessResult(
                0,
                0,
                '{"streams":[{"codec_type":"video","width":1920,"height":1080},{"codec_type":"audio"}],"format":{"duration":"4.0"}}',
                '',
              );
            }
            return ProcessResult(0, 1, '', '');
          },
          processStarter: (exe, args, {environment}) async {
            expect(exe, 'ffmpeg');
            startedArgs = args;
            final loopIdx = args.indexOf('-loop');
            if (loopIdx >= 0 && loopIdx + 3 < args.length) {
              tempBackdropArg = args[loopIdx + 3];
              expect(File(tempBackdropArg!).existsSync(), isTrue);
            }
            fakeProc = _FakeProcess();
            scheduleMicrotask(() async {
              fakeProc.emitStdout('frame=10\nout_time_us=N/A\n');
              fakeProc.emitStdout('out_time_us=1000000\n');
              fakeProc.emitStdout('out_time_us=2000000\n');
              fakeProc.emitStdout('out_time_us=5000000\n');
              await File(outPath).writeAsBytes(<int>[1, 2, 3, 4]);
              await fakeProc.finish(0);
            });
            return fakeProc;
          },
        );

        final recipe = <String, dynamic>{
          'videoPath': '/tmp/main.mp4',
          'targetPath': outPath,
          'startMs': 1000,
          'endMs': 5000,
          'outputWidth': 1920,
          'outputHeight': 1080,
          'videoRect': <String, dynamic>{
            'x': 120.0,
            'y': 80.0,
            'width': 1680.0,
            'height': 920.0,
          },
          'backdropPngBytes': Uint8List.fromList(<int>[137, 80, 78, 71]),
          'zoomEnabled': true,
          'zoomSegments': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'z1',
              'startMs': 1500,
              'endMs': 3500,
              'focusX': 0.5,
              'focusY': 0.5,
              'zoomScale': 1.5,
            },
          ],
          'webcamPath': '/tmp/cam.mp4',
          'webcamConfig': const WebcamPipConfig(enabled: true).toJson(),
        };

        final res = await service.exportStudioVideo(recipe);
        expect(res, outPath);
        expect(
          startedArgs,
          containsAllInOrder(<String>['-progress', 'pipe:1']),
        );
        expect(
          startedArgs,
          containsAllInOrder(<String>['-map', '[outv]', '-map', '0:a?']),
        );
        expect(
          startedArgs,
          containsAllInOrder(<String>[
            '-c:v',
            'libx264',
            '-preset',
            'medium',
            '-crf',
            '20',
          ]),
        );
        expect(progressEvents, <double>[0.25, 0.5, 1.0]);
        // Temporary backdrop PNG created from bytes must be deleted on completion.
        expect(tempBackdropArg, isNotNull);
        expect(File(tempBackdropArg!).existsSync(), isFalse);
      },
    );

    test(
      'exportStudioGif chains palettegen/paletteuse and streams progress',
      () async {
        final outPath = p.join(tempDir.path, 'studio_out.gif');
        final progressEvents = <double>[];
        late List<String> startedArgs;

        final service = LinuxMediaService(
          onStudioExportProgress: progressEvents.add,
          processRunner: (exe, args, {environment}) async => ProcessResult(
            0,
            0,
            '{"streams":[{"codec_type":"video","width":1280,"height":720}],"format":{"duration":"2.0"}}',
            '',
          ),
          processStarter: (exe, args, {environment}) async {
            startedArgs = args;
            final proc = _FakeProcess();
            scheduleMicrotask(() async {
              proc.emitStdout('out_time_us=1000000\n');
              await File(outPath).writeAsBytes(<int>[71, 73, 70]);
              await proc.finish(0);
            });
            return proc;
          },
        );

        final res = await service.exportStudioGif(<String, dynamic>{
          'sourcePath': '/tmp/main.mp4',
          'outputPath': outPath,
          'startMs': 0,
          'endMs': 2000,
          'outputWidth': 1280,
          'outputHeight': 720,
          'fps': 18,
        });

        expect(res, outPath);
        expect(progressEvents, <double>[0.5]);
        final fc = startedArgs[startedArgs.indexOf('-filter_complex') + 1];
        expect(
          fc,
          contains(
            '[outv]fps=18,split[gs0][gs1];[gs0]palettegen[gp];[gs1][gp]paletteuse[gifv]',
          ),
        );
        expect(
          startedArgs,
          containsAllInOrder(<String>['-map', '[gifv]', outPath]),
        );
      },
    );

    test(
      'cancelStudioVideoExport terminates process and removes partial output',
      () async {
        final outPath = p.join(tempDir.path, 'cancelled.mp4');
        late _FakeProcess activeProc;
        final processStarted = Completer<void>();

        final service = LinuxMediaService(
          stopTimeout: const Duration(milliseconds: 20),
          processRunner: (exe, args, {environment}) async => ProcessResult(
            0,
            0,
            '{"streams":[{"codec_type":"video","width":1280,"height":720}],"format":{"duration":"5.0"}}',
            '',
          ),
          processStarter: (exe, args, {environment}) async {
            activeProc = _FakeProcess(completeOnSigterm: true);
            await File(outPath).writeAsBytes(<int>[1, 2, 3]);
            processStarted.complete();
            return activeProc;
          },
        );

        final exportFuture = service.exportStudioVideo(<String, dynamic>{
          'videoPath': '/tmp/main.mp4',
          'targetPath': outPath,
          'startMs': 0,
          'endMs': 5000,
          'outputWidth': 1280,
          'outputHeight': 720,
        });

        await processStarted.future;
        await service.cancelStudioVideoExport();
        final result = await exportFuture;

        expect(result, isNull);
        expect(activeProc.signals, contains(ProcessSignal.sigterm));
        expect(File(outPath).existsSync(), isFalse);
      },
    );

    test(
      'exportStudioVideo deletes partial file and returns null on non-zero exit',
      () async {
        final outPath = p.join(tempDir.path, 'failed.mp4');
        final service = LinuxMediaService(
          processRunner: (exe, args, {environment}) async => ProcessResult(
            0,
            0,
            '{"streams":[{"codec_type":"video","width":1280,"height":720}],"format":{"duration":"2.0"}}',
            '',
          ),
          processStarter: (exe, args, {environment}) async {
            final proc = _FakeProcess();
            scheduleMicrotask(() async {
              await File(outPath).writeAsBytes(<int>[1, 2]);
              await proc.finish(1);
            });
            return proc;
          },
        );

        final result = await service.exportStudioVideo(<String, dynamic>{
          'videoPath': '/tmp/main.mp4',
          'targetPath': outPath,
          'startMs': 0,
          'endMs': 2000,
          'outputWidth': 1280,
          'outputHeight': 720,
        });
        expect(result, isNull);
        expect(File(outPath).existsSync(), isFalse);
      },
    );
  });

  group('CaptureService Linux routing & GTK3 channel allowance', () {
    const captureChannel = MethodChannel('snipsnap/capture');
    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );

    tearDown(() {
      CaptureService.debugIsLinuxOverride = null;
      CaptureService.debugIsMacOSOverride = null;
      CaptureService.debugIsWindowsOverride = null;
      CaptureService.debugLinuxMediaServiceOverride = null;
      CaptureService.clearCallbacks();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(captureChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
    });

    test(
      'GTK3 channel methods invoke snipsnap/capture when _isLinux is true',
      () async {
        CaptureService.debugIsLinuxOverride = true;
        CaptureService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = false;

        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'isMainWindowFrontmost':
                  return false;
                case 'pinImage':
                  return 'pin_linux_1';
                case 'closeAllPins':
                  return 1;
                case 'showQuickAccessOverlay':
                  return true;
                case 'createVideoPlayer':
                  return <String, dynamic>{
                    'textureId': 7,
                    'durationMs': 1500,
                    'width': 1280,
                    'height': 720,
                    'hasAudio': true,
                  };
              }
              return null;
            });

        final service = CaptureService();
        await service.setMainWindowVisible(false);
        expect(await service.isMainWindowFrontmost(), isFalse);
        await service.setWindowTheme(darkMode: true);
        await service.setCloseToTray(true);
        expect(
          await service.pinImageToScreen(
            pngBytes: Uint8List.fromList(<int>[1, 2, 3]),
            title: 'Linux Pin',
          ),
          'pin_linux_1',
        );
        expect(await service.closeAllPins(), 1);
        expect(
          await service.showQuickAccessOverlay(
            id: 'qa_1',
            imagePath: '/tmp/a.png',
            title: 'Snap',
            isDark: true,
            autoDismissSeconds: 5,
          ),
          isTrue,
        );
        await service.dismissQuickAccessOverlay('qa_1');
        await service.dismissAllQuickAccessOverlays();
        await service.showQuickAccessFeedback('qa_1', 'Copied');

        final player = await service.createVideoPlayer('/tmp/v.mp4');
        expect(player?.textureId, 7);
        await service.playVideo(7);
        await service.pauseVideo(7);
        await service.seekVideo(7, 500);
        await service.setVideoVolume(7, 0.5);
        await service.setVideoMuted(7, true);
        await service.setVideoSpeed(7, 1.5);
        await service.disposeVideoPlayer(7);
        await service.releaseVideoPlayersForPath('/tmp/v.mp4');

        expect(calls.map((c) => c.method).toList(), <String>[
          'setMainWindowVisible',
          'isMainWindowFrontmost',
          'setWindowTheme',
          'setCloseToTray',
          'pinImage',
          'closeAllPins',
          'showQuickAccessOverlay',
          'dismissQuickAccessOverlay',
          'dismissAllQuickAccessOverlays',
          'showQuickAccessFeedback',
          'createVideoPlayer',
          'playVideo',
          'pauseVideo',
          'seekVideo',
          'setVideoVolume',
          'setVideoMuted',
          'setVideoSpeed',
          'disposeVideoPlayer',
          'releaseVideoPlayersForPath',
        ]);
      },
    );

    test(
      'Linux media methods route to LinuxMediaService without channel calls',
      () async {
        final tracking = _TrackingLinuxMediaService();
        CaptureService.debugIsLinuxOverride = true;
        CaptureService.debugIsMacOSOverride = false;
        CaptureService.debugIsWindowsOverride = false;
        CaptureService.debugLinuxMediaServiceOverride = tracking;

        final channelCalls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(captureChannel, (call) async {
              channelCalls.add(call);
              return null;
            });
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, (call) async {
              return tempDir.path;
            });

        final service = CaptureService();
        final audioDevices = await service.listAudioInputDevices();
        expect(audioDevices.single.id, 'linux_mic');
        final videoDevices = await service.listVideoInputDevices();
        expect(videoDevices.single.id, '/dev/video0');

        final region = LastCaptureRegion(
          x: 10,
          y: 20,
          width: 200,
          height: 150,
          coordinateSpace: CaptureCoordinateSpace.virtualPixels,
          capturedAt: DateTime(2026),
        );
        final capPath = await service.captureRegionToFile(region);
        expect(capPath, isNotNull);
        expect(tracking.lastCapturedRegion, region);
        expect(tracking.lastCapturedTargetPath, capPath);

        expect(
          await service.startScreenRecording(
            targetPath: '/tmp/rec.mp4',
            thumbnailPath: '/tmp/thumb.png',
            fullScreen: false,
            region: const Rect.fromLTWH(5, 6, 320, 240),
            fps: 30,
            recordAudio: true,
            microphoneDeviceId: 'mic1',
            recordSystemAudio: true,
            recordWebcam: true,
            webcamDeviceId: '/dev/video0',
            webcamTargetPath: '/tmp/cam.mp4',
            webcamMirrored: false,
          ),
          isTrue,
        );
        expect(
          tracking.lastStartArgs!['areaRect'],
          const Rect.fromLTWH(5, 6, 320, 240),
        );
        expect(tracking.lastStartArgs!['recordMic'], isTrue);
        expect(tracking.lastStartArgs!['micDeviceId'], 'mic1');
        expect(tracking.lastStartArgs!['webcamMirrored'], isFalse);

        expect(await service.pauseScreenRecording(), isTrue);
        expect(await service.resumeScreenRecording(), isTrue);
        expect(await service.stopScreenRecording(), isNotNull);
        await service.cancelScreenRecording();

        expect(
          await service.extractVideoFrame(
            videoPath: '/tmp/v.mp4',
            timestampMs: 100,
            targetPath: '/tmp/f.png',
          ),
          '/tmp/f.png',
        );
        expect(
          await service.trimVideo(
            videoPath: '/tmp/v.mp4',
            startMs: 100,
            endMs: 900,
            targetPath: '/tmp/t.mp4',
          ),
          '/tmp/t.mp4',
        );
        final cut = await service.cutVideo(
          videoPath: '/tmp/v.mp4',
          cutStartMs: 200,
          cutEndMs: 500,
          targetPath: '/tmp/c.mp4',
        );
        expect(cut?.filePath, '/tmp/c.mp4');
        expect(
          await service.exportVideoAsGif(
            videoPath: '/tmp/v.mp4',
            targetPath: '/tmp/g.gif',
            startMs: 0,
            endMs: 1000,
          ),
          '/tmp/g.gif',
        );
        expect(
          await service.exportStudioVideo(<String, dynamic>{
            'targetPath': '/tmp/studio.mp4',
          }),
          '/tmp/studio.mp4',
        );
        expect(
          await service.exportStudioGif(<String, dynamic>{
            'targetPath': '/tmp/studio.gif',
          }),
          '/tmp/studio.gif',
        );
        await service.cancelStudioExport();

        expect(channelCalls, isEmpty);
        expect(tracking.calls, <String>[
          'listAudioInputDevices',
          'listVideoInputDevices',
          'captureRegionToFile',
          'startScreenRecording',
          'pauseScreenRecording',
          'resumeScreenRecording',
          'stopScreenRecording',
          'cancelScreenRecording',
          'extractVideoFrame',
          'trimVideo',
          'cutVideo',
          'exportVideoAsGif',
          'exportStudioVideo',
          'exportStudioGif',
          'cancelStudioVideoExport',
        ]);
      },
    );

    test(
      'default LinuxMediaService forwards recording and studio progress callbacks',
      () {
        Map<String, dynamic>? stopped;
        var cancelled = false;
        bool? pausedState;
        double? progress;

        final service = CaptureService();
        service.setRecordingCallbacks(
          onStopped: (info) => stopped = info,
          onCancelled: () => cancelled = true,
          onStateChanged: (isPaused) => pausedState = isPaused,
        );
        service.setStudioExportProgressCallback((p) => progress = p);

        final linuxDefault = CaptureService.debugDefaultLinuxMediaService;
        linuxDefault.onRecordingStopped?.call(<String, dynamic>{
          'filePath': '/tmp/r.mp4',
        });
        linuxDefault.onRecordingStateChanged?.call(true);
        linuxDefault.onRecordingCancelled?.call();
        linuxDefault.onStudioExportProgress?.call(0.75);

        expect(stopped, <String, dynamic>{'filePath': '/tmp/r.mp4'});
        expect(pausedState, isTrue);
        expect(cancelled, isTrue);
        expect(progress, 0.75);
      },
    );
  });
}
